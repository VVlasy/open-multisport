package app.openmultisport.android

import android.content.Context
import android.location.Geocoder
import app.openmultisport.core.model.Place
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
