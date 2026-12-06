package app.openmultisport.android

import android.content.Context
import android.location.Geocoder
import app.openmultisport.core.model.Place
import app.openmultisport.core.model.PlaceMatch
import app.openmultisport.core.model.PlaceRef
import java.io.File
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.serialization.builtins.ListSerializer
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.long
import kotlinx.serialization.json.put

/** A place as one card lists it. */
data class PlaceListing(val type: ProviderChoice, val place: Place) {
    val key: String get() = "${type.name}/${place.id}"
}

/**
 * One spot on the map: a place, under every card that lists it. A gym that
 * is a chain's own and a partner of a network too is one spot with two cards
 * - see the shared [PlaceMatch] for how that is told.
 */
data class MapSpot(
    /** One per card type, never empty. */
    val listings: List<PlaceListing>,
) {
    val key: String = listings.joinToString("+") { it.key }
    val types: List<ProviderChoice> get() = listings.map { it.type }
    val detailed: Boolean get() = listings.all { it.place.detailed }
    val latitude: Double get() = listings.firstNotNullOfOrNull { it.place.latitude } ?: 0.0
    val longitude: Double get() = listings.firstNotNullOfOrNull { it.place.longitude } ?: 0.0

    // What any of the cards says about it, the first that does.
    val name: String? get() = listings.firstNotNullOfOrNull { it.place.name }
    val addressLine: String? get() = listings.firstNotNullOfOrNull { it.place.addressLine }
    val phone: String? get() = listings.firstNotNullOfOrNull { it.place.phone }
    val website: String? get() = listings.firstNotNullOfOrNull { it.place.website }
    val note: String? get() = listings.firstNotNullOfOrNull { it.place.note }
}

/**
 * Every card type's places, for the maps.
 *
 * A service's places change about never and are wanted where there is no
 * signal - outside a gym, in a basement car park - so they are kept on disk
 * and refreshed in the background once they are a week old. A service that
 * gives addresses without coordinates (Max Fitness) has them looked up here,
 * one at a time, and remembered. The iPhone app's `PlacesStore` is the same.
 */
object PlacesStore {

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val json = Json { ignoreUnknownKeys = true }
    private val listSerializer = ListSerializer(Place.serializer())
    private const val MAX_AGE_MILLIS = 7L * 24 * 3600 * 1000

    private val _places = MutableStateFlow<Map<ProviderChoice, List<Place>>>(emptyMap())
    val places: StateFlow<Map<ProviderChoice, List<Place>>> = _places.asStateFlow()

    private val _loading = MutableStateFlow<Set<ProviderChoice>>(emptySet())
    val loading: StateFlow<Set<ProviderChoice>> = _loading.asStateFlow()

    private val started = mutableSetOf<ProviderChoice>()
    private var naming = false
    private val askedNames = mutableSetOf<String>()

    /**
     * These card types' places that can go on a map, as spots: one for each
     * place, with a place that several of the cards list given once, under
     * all of them.
     */
    fun spots(all: Map<ProviderChoice, List<Place>>, types: List<ProviderChoice>): List<MapSpot> {
        val listings = listings(all, types)
        if (types.size < 2) return listings.map { MapSpot(listOf(it)) }
        val byKey = listings.associateBy { it.key }
        val head = HashMap<String, List<String>>()
        val rest = HashSet<String>()
        for (keys in PlaceMatch.merge(listings.map(::ref))) {
            head[keys.first()] = keys
            rest.addAll(keys.drop(1))
        }
        return listings.filter { it.key !in rest }.map { listing ->
            MapSpot(head[listing.key]?.mapNotNull(byKey::get) ?: listOf(listing))
        }
    }

    /**
     * Asks for the names that telling shared places apart needs: a feed that
     * gives pins alone (MultiSport's) says nothing of what stands beside
     * another card's gym until each such pin is asked about. A few dozen
     * questions, once; the answers are kept.
     */
    suspend fun nameNeighbours(context: Context, types: List<ProviderChoice>) {
        if (types.size < 2 || naming) return
        naming = true
        try {
            val listings = listings(_places.value, types)
            val byKey = listings.associateBy { it.key }
            for (key in PlaceMatch.unnamedNear(listings.map(::ref), limit = 200)) {
                if (!askedNames.add(key)) continue
                val listing = byKey[key] ?: continue
                detail(context, listing.type, listing.place)
                delay(120)
            }
        } finally {
            naming = false
        }
    }

    private fun listings(all: Map<ProviderChoice, List<Place>>, types: List<ProviderChoice>): List<PlaceListing> =
        types.flatMap { type -> all[type].orEmpty().filter { it.hasCoordinates }.map { PlaceListing(type, it) } }

    private fun ref(listing: PlaceListing) = PlaceRef(
        key = listing.key,
        group = listing.type.name,
        name = listing.place.name,
        latitude = listing.place.latitude ?: 0.0,
        longitude = listing.place.longitude ?: 0.0,
    )

    /**
     * Loads a type's places: from disk at once, from its service when there
     * is nothing on disk or it has grown old. Safe to call again.
     */
    fun load(context: Context, type: ProviderChoice) {
        if (!started.add(type)) return
        val app = context.applicationContext
        scope.launch {
            val stored = withContext(Dispatchers.IO) { read(app, type) }
            if (stored != null) set(type, stored.second)
            val fresh = stored != null && System.currentTimeMillis() - stored.first < MAX_AGE_MILLIS
            if (!fresh || stored?.second.isNullOrEmpty()) fetch(app, type)
            locate(app, type)
        }
    }

    private suspend fun fetch(app: Context, type: ProviderChoice) {
        _loading.update { it + type }
        try {
            val loaded = runCatching { CoreEnvironment.sportsProvider(app, type).loadPlaces() }.getOrNull()
            if (loaded.isNullOrEmpty()) return
            // Coordinates found here before are kept: the service has none to
            // give. So is a name that was asked for one place at a time.
            val known = _places.value[type].orEmpty().associateBy { it.id }
            val merged = loaded.map { place ->
                val old = known[place.id] ?: return@map place
                when {
                    !place.detailed && old.detailed -> old
                    !place.hasCoordinates && old.street == place.street ->
                        place.copy(latitude = old.latitude, longitude = old.longitude)
                    else -> place
                }
            }
            set(type, merged)
            withContext(Dispatchers.IO) { write(app, type, merged, System.currentTimeMillis()) }
        } finally {
            _loading.update { it - type }
        }
    }

    /** Finds coordinates for the places that came with an address alone. */
    @Suppress("DEPRECATION")
    private suspend fun locate(app: Context, type: ProviderChoice) {
        if (!Geocoder.isPresent()) return
        val geocoder = Geocoder(app)
        for (place in _places.value[type].orEmpty()) {
            if (place.hasCoordinates) continue
            val address = place.addressLine ?: continue
            val found = withContext(Dispatchers.IO) {
                runCatching { geocoder.getFromLocationName("$address, Czechia", 1) }.getOrNull()?.firstOrNull()
            }
            if (found != null) {
                val list = _places.value[type].orEmpty().map {
                    if (it.id == place.id) it.copy(latitude = found.latitude, longitude = found.longitude) else it
                }
                set(type, list)
                withContext(Dispatchers.IO) { write(app, type, list, null) }
            }
            delay(400)
        }
    }

    /**
     * One place in full: its name, address and contacts, asked of the
     * service when the map feed gave only a pin. Remembered.
     */
    suspend fun detail(context: Context, type: ProviderChoice, place: Place): Place {
        if (place.detailed) return place
        val app = context.applicationContext
        val loaded = runCatching { CoreEnvironment.sportsProvider(app, type).loadPlace(place.id) }.getOrNull() ?: return place
        val full = loaded.copy(
            latitude = loaded.latitude ?: place.latitude,
            longitude = loaded.longitude ?: place.longitude,
        )
        val list = _places.value[type].orEmpty().map { if (it.id == place.id) full else it }
        set(type, list)
        withContext(Dispatchers.IO) { write(app, type, list, null) }
        return full
    }

    private fun set(type: ProviderChoice, list: List<Place>) {
        _places.update { it + (type to list) }
    }

    // ── Disk ───────────────────────────────────────────────────────────

    /** Demo and live places apart, as their accounts are. */
    private fun file(app: Context, type: ProviderChoice): File {
        val directory = File(app.filesDir, "places").apply { mkdirs() }
        return File(directory, CoreEnvironment.storageId(type, CoreEnvironment.backend(app, type)) + ".json")
    }

    private fun read(app: Context, type: ProviderChoice): Pair<Long, List<Place>>? = runCatching {
        val root = json.parseToJsonElement(file(app, type).readText()).jsonObject
        val fetchedAt = root.getValue("fetchedAt").jsonPrimitive.long
        fetchedAt to json.decodeFromJsonElement(listSerializer, root.getValue("places"))
    }.getOrNull()

    /** [fetchedAt] null keeps the time the list was last fetched. */
    private fun write(app: Context, type: ProviderChoice, list: List<Place>, fetchedAt: Long?) {
        runCatching {
            val time = fetchedAt ?: read(app, type)?.first ?: System.currentTimeMillis()
            val root = buildJsonObject {
                put("fetchedAt", time)
                put("places", json.encodeToJsonElement(listSerializer, list))
            }
            file(app, type).writeText(root.toString())
        }
    }
}
