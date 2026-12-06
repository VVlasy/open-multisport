package app.openmultisport.android.ui

import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import android.net.Uri
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.clickable
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Call
import androidx.compose.material.icons.filled.Directions
import androidx.compose.material.icons.filled.Language
import androidx.compose.material.icons.filled.Place
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.content.ContextCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import app.openmultisport.android.MapSpot
import app.openmultisport.android.PlacesStore
import app.openmultisport.android.ProviderChoice
import app.openmultisport.android.R
import app.openmultisport.android.cards.CardTypeBadge
import app.openmultisport.android.cards.CardTypes
import app.openmultisport.core.model.Place
import org.maplibre.android.MapLibre
import org.maplibre.android.camera.CameraPosition
import org.maplibre.android.camera.CameraUpdateFactory
import org.maplibre.android.geometry.LatLng
import org.maplibre.android.geometry.LatLngBounds
import org.maplibre.android.location.LocationComponentActivationOptions
import org.maplibre.android.location.modes.CameraMode
import org.maplibre.android.location.modes.RenderMode
import org.maplibre.android.maps.MapLibreMap
import org.maplibre.android.maps.MapView
import org.maplibre.android.maps.Style
import org.maplibre.android.style.expressions.Expression
import org.maplibre.android.style.layers.Property
import org.maplibre.android.style.layers.PropertyFactory
import org.maplibre.android.style.layers.SymbolLayer
import org.maplibre.android.style.sources.GeoJsonOptions
import org.maplibre.android.style.sources.GeoJsonSource
import org.maplibre.geojson.Feature
import org.maplibre.geojson.FeatureCollection
import org.maplibre.geojson.Point

private const val SOURCE = "places"
private const val PINS = "place-pins"
private const val CLUSTERS = "place-clusters"
private const val COUNTS = "place-counts"
private const val COUNT_PILL = "count-pill"

/** The count layers, one for each number of cards a bubble can show - see [addPlaces]. */
private val COUNT_LAYERS: Array<String> = Array(ProviderChoice.entries.size) { "$COUNTS-${it + 1}" }

/** Some card types, each once, in the app's own order. */
private fun ordered(types: Collection<ProviderChoice>): List<ProviderChoice> = ProviderChoice.entries.filter { it in types }

/** The name of the map image that shows these cards' icons side by side. */
private fun iconName(types: Collection<ProviderChoice>): String = "icon-" + ordered(types).joinToString("-") { it.name }

/**
 * A map of the places some cards get you into: one card's, on its own page,
 * or every added card's, from the app's bar.
 *
 * The pins are each card's own icon, and they gather into counted bubbles
 * when zoomed out - MultiSport alone has a few thousand. A place that several
 * cards list is one pin with each card's icon. A pin opens a sheet
 * with the place's name and address and the ways to get there; a bubble of
 * places at one address, which no zoom parts, opens a list to pick from.
 *
 * Drawn by MapLibre on OpenStreetMap data (OpenFreeMap's tiles): no key, no
 * account. The iPhone app's `PlacesMap` is the same map on MapKit.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun PlacesMap(types: List<ProviderChoice>, modifier: Modifier = Modifier) {
    val context = LocalContext.current
    val all by PlacesStore.places.collectAsStateWithLifecycle()
    val loading by PlacesStore.loading.collectAsStateWithLifecycle()
    val pins = remember(all, types) { PlacesStore.spots(all, types) }
    val currentPins by rememberUpdatedState(pins)
    var selected by remember { mutableStateOf<MapSpot?>(null) }
    var stack by remember { mutableStateOf<List<MapSpot>?>(null) }
    val dark = isSystemInDarkTheme()
    val accent = MaterialTheme.colorScheme.primary.toArgb()

    LaunchedEffect(types) { types.forEach { PlacesStore.load(context, it) } }
    // Again as places arrive: each may stand beside another card's.
    LaunchedEffect(types, pins.sumOf { it.listings.size }) { PlacesStore.nameNeighbours(context, types) }

    // Where the person is, on the map: asked for the first time a map opens.
    var locationGranted by remember { mutableStateOf(hasLocation(context)) }
    val askLocation = rememberLauncherForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) { result ->
        locationGranted = result.values.any { it }
    }
    LaunchedEffect(Unit) {
        if (!locationGranted) {
            askLocation.launch(arrayOf(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION))
        }
    }

    val mapView = remember {
        MapLibre.getInstance(context)
        MapView(context).apply { onCreate(null) }
    }
    var map by remember { mutableStateOf<MapLibreMap?>(null) }
    var style by remember { mutableStateOf<Style?>(null) }
    var framed by remember { mutableStateOf(false) }

    val lifecycle = LocalLifecycleOwner.current.lifecycle
    DisposableEffect(lifecycle, mapView) {
        val observer = LifecycleEventObserver { _, event ->
            when (event) {
                Lifecycle.Event.ON_START -> mapView.onStart()
                Lifecycle.Event.ON_RESUME -> mapView.onResume()
                Lifecycle.Event.ON_PAUSE -> mapView.onPause()
                Lifecycle.Event.ON_STOP -> mapView.onStop()
                else -> Unit
            }
        }
        lifecycle.addObserver(observer)
        onDispose {
            lifecycle.removeObserver(observer)
            mapView.onPause()
            mapView.onStop()
            mapView.onDestroy()
        }
    }

    LaunchedEffect(mapView, dark) {
        mapView.getMapAsync { ready ->
            map = ready
            ready.uiSettings.isRotateGesturesEnabled = false
            ready.uiSettings.isTiltGesturesEnabled = false
            // The Czech Republic until there is something better to show.
            if (!framed) {
                ready.cameraPosition = CameraPosition.Builder().target(LatLng(49.82, 15.47)).zoom(5.8).build()
            }
            val url = "https://tiles.openfreemap.org/styles/" + if (dark) "dark" else "liberty"
            ready.setStyle(Style.Builder().fromUri(url)) { loaded ->
                addPlaces(context, loaded, types, accent)
                style = loaded
            }
            ready.addOnMapClickListener { point ->
                val screen = ready.projection.toScreenLocation(point)
                val byKey = currentPins.associateBy { it.key }
                val cluster = ready.queryRenderedFeatures(screen, CLUSTERS, *COUNT_LAYERS).firstOrNull()
                val source = ready.style?.getSourceAs<GeoJsonSource>(SOURCE)
                if (cluster != null && source != null) {
                    val members = source.getClusterLeaves(cluster, 100, 0).features().orEmpty()
                        .mapNotNull { byKey[it.getStringProperty("key")] }
                    // Places at one address - a sports centre's several halls
                    // - or already zoomed in as far as it helps: no zoom will
                    // part them, so they are offered as a list. Otherwise the
                    // bubble opens up into what it holds.
                    if (members.isNotEmpty() && (spread(members) < 40.0 || ready.cameraPosition.zoom >= 16.5)) {
                        stack = members
                    } else {
                        val zoom = source.getClusterExpansionZoom(cluster).toDouble() + 0.5
                        ready.animateCamera(CameraUpdateFactory.newLatLngZoom(point, zoom))
                    }
                    return@addOnMapClickListener true
                }
                val pin = ready.queryRenderedFeatures(screen, PINS).firstOrNull()?.getStringProperty("key")?.let(byKey::get)
                if (pin != null) {
                    selected = pin
                    true
                } else {
                    false
                }
            }
        }
    }

    // The places, as they arrive and as addresses are found.
    LaunchedEffect(style, pins) {
        val loaded = style ?: return@LaunchedEffect
        loaded.getSourceAs<GeoJsonSource>(SOURCE)?.setGeoJson(features(pins))
        val ready = map ?: return@LaunchedEffect
        // Once: around the places themselves when they are few enough to take in.
        if (!framed && pins.isNotEmpty() && pins.size <= 60) {
            framed = true
            if (pins.size == 1) {
                ready.cameraPosition = CameraPosition.Builder().target(pins.first().latLng).zoom(13.0).build()
            } else {
                val bounds = LatLngBounds.Builder().apply { pins.forEach { include(it.latLng) } }.build()
                ready.moveCamera(CameraUpdateFactory.newLatLngBounds(bounds, 120))
            }
        }
    }

    // The person's own dot, once they have allowed it; the map starts on it.
    LaunchedEffect(style, locationGranted) {
        val loaded = style ?: return@LaunchedEffect
        val ready = map ?: return@LaunchedEffect
        if (!locationGranted) return@LaunchedEffect
        runCatching {
            @Suppress("MissingPermission")
            ready.locationComponent.apply {
                activateLocationComponent(LocationComponentActivationOptions.builder(context, loaded).build())
                isLocationComponentEnabled = true
                cameraMode = CameraMode.NONE
                renderMode = RenderMode.NORMAL
                lastKnownLocation?.let { here ->
                    if (!framed) {
                        framed = true
                        ready.cameraPosition = CameraPosition.Builder().target(LatLng(here.latitude, here.longitude)).zoom(12.5).build()
                    }
                }
            }
        }
    }

    Box(modifier.fillMaxSize()) {
        AndroidView(factory = { mapView }, modifier = Modifier.fillMaxSize())
        if (pins.isEmpty()) {
            Surface(
                shape = MaterialTheme.shapes.large,
                tonalElevation = 3.dp,
                modifier = Modifier.align(Alignment.TopCenter).padding(top = 16.dp),
            ) {
                Text(
                    stringResource(if (types.any { it in loading }) R.string.map_loading else R.string.map_empty),
                    style = MaterialTheme.typography.labelLarge,
                    modifier = Modifier.padding(horizontal = 14.dp, vertical = 8.dp),
                )
            }
        }
    }

    selected?.let { pin ->
        ModalBottomSheet(onDismissRequest = { selected = null }) {
            PlaceDetails(pin)
        }
    }
    stack?.let { members ->
        ModalBottomSheet(onDismissRequest = { stack = null }) {
            PlaceStackList(members) { pin ->
                stack = null
                selected = pin
            }
        }
    }
}

private val MapSpot.latLng: LatLng get() = LatLng(latitude, longitude)

private fun hasLocation(context: Context): Boolean =
    listOf(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION)
        .any { ContextCompat.checkSelfPermission(context, it) == PackageManager.PERMISSION_GRANTED }

/** How far apart some places are, in metres, corner to corner. */
private fun spread(pins: List<MapSpot>): Double {
    if (pins.isEmpty()) return 0.0
    val lats = pins.map { it.latitude }
    val lons = pins.map { it.longitude }
    return LatLng(lats.min(), lons.min()).distanceTo(LatLng(lats.max(), lons.max()))
}

private fun features(pins: List<MapSpot>): FeatureCollection = FeatureCollection.fromFeatures(
    pins.map { pin ->
        Feature.fromGeometry(Point.fromLngLat(pin.longitude, pin.latitude)).apply {
            addStringProperty("key", pin.key)
            addStringProperty("icon", iconName(pin.types))
            // For the bubbles: which cards a gathering of places is on.
            ProviderChoice.entries.forEach { addNumberProperty("has_${it.name}", if (it in pin.types) 1 else 0) }
        }
    },
)

/** Every way of picking some of the card types: what a pin or a bubble can be on. */
private fun combinations(): List<List<ProviderChoice>> {
    val all = ProviderChoice.entries
    return (1 until (1 shl all.size)).map { mask -> all.filterIndexed { index, _ -> mask and (1 shl index) != 0 } }
}

private const val ICON_DP = 34
private const val EDGE_DP = 1.5f
private const val BUBBLE_SCALE = 1.2f

/**
 * The source and its layers: single places by their cards' icons, bubbles by
 * the icons of every card their places are on, and a count.
 */
private fun addPlaces(context: Context, style: Style, types: List<ProviderChoice>, accent: Int) {
    val combinations = combinations()
    combinations.forEach { style.addImage(iconName(it), strip(context, it)) }

    // Each bubble counts its places per card type, so it can show the cards
    // they are on.
    val options = GeoJsonOptions().withCluster(true).withClusterMaxZoom(17).withClusterRadius(46)
    ProviderChoice.entries.forEach { type ->
        options.withClusterProperty("n_${type.name}", Expression.literal("+"), Expression.get("has_${type.name}"))
    }
    style.addSource(GeoJsonSource(SOURCE, FeatureCollection.fromFeatures(emptyList<Feature>()), options))

    style.addLayer(
        SymbolLayer(PINS, SOURCE).withFilter(Expression.not(Expression.has("point_count"))).withProperties(
            PropertyFactory.iconImage(Expression.get("icon")),
            PropertyFactory.iconAllowOverlap(true),
            PropertyFactory.iconIgnorePlacement(true),
        ),
    )

    // A bubble wears the icons of exactly the cards its places are on.
    fun present(type: ProviderChoice) = Expression.gt(Expression.get("n_${type.name}"), Expression.literal(0))
    val cases = combinations.flatMap { combination ->
        val exactly = ProviderChoice.entries.map { if (it in combination) present(it) else Expression.not(present(it)) }
        listOf<Expression>(Expression.all(*exactly.toTypedArray()), Expression.literal(iconName(combination)))
    }
    style.addLayer(
        SymbolLayer(CLUSTERS, SOURCE).withFilter(Expression.has("point_count")).withProperties(
            PropertyFactory.iconImage(Expression.switchCase(*cases.toTypedArray(), Expression.literal(iconName(ProviderChoice.entries)))),
            PropertyFactory.iconSize(BUBBLE_SCALE),
            PropertyFactory.iconAllowOverlap(true),
            PropertyFactory.iconIgnorePlacement(true),
        ),
    )

    // The count, as a badge at the bubble's top right corner: a dark pill
    // drawn around the number, both moved there together. The corner is
    // further out the more cards the bubble shows, and a layer's shift is one
    // number for all it draws - so there is a layer for each number of cards.
    style.addImage(COUNT_PILL, pill(context))
    val cards = Expression.sum(
        *ProviderChoice.entries.map { Expression.switchCase(present(it), Expression.literal(1), Expression.literal(0)) }.toTypedArray(),
    )
    COUNT_LAYERS.forEachIndexed { index, layer ->
        val corner = arrayOf(stripWidthDp(index + 1) * BUBBLE_SCALE / 2 - 3.4f, -17f)
        style.addLayer(
            SymbolLayer(layer, SOURCE)
                .withFilter(Expression.all(Expression.has("point_count"), Expression.eq(cards, Expression.literal(index + 1))))
                .withProperties(
                    PropertyFactory.textField(Expression.toString(Expression.get("point_count_abbreviated"))),
                    // A font the tile service has: the engine's default is not
                    // served there, and a missing font holds back every symbol.
                    PropertyFactory.textFont(arrayOf("Noto Sans Bold")),
                    PropertyFactory.textSize(12f),
                    PropertyFactory.textColor(android.graphics.Color.WHITE),
                    PropertyFactory.textAllowOverlap(true),
                    PropertyFactory.textIgnorePlacement(true),
                    PropertyFactory.textTranslate(corner),
                    PropertyFactory.iconImage(COUNT_PILL),
                    PropertyFactory.iconTextFit(Property.ICON_TEXT_FIT_BOTH),
                    PropertyFactory.iconTextFitPadding(arrayOf(1f, 6f, 1f, 6f)),
                    PropertyFactory.iconAllowOverlap(true),
                    PropertyFactory.iconIgnorePlacement(true),
                    PropertyFactory.iconTranslate(corner),
                ),
        )
    }
}

/** How wide a strip of that many card icons is, in dp. */
private fun stripWidthDp(cards: Int): Float = EDGE_DP + cards * (ICON_DP - 2 * EDGE_DP + EDGE_DP)

/** The count badge's ground: a dark round shape, stretched around its number. */
private fun pill(context: Context): Bitmap {
    val size = (16 * context.resources.displayMetrics.density).toInt()
    val bitmap = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
    Canvas(bitmap).drawOval(
        RectF(0f, 0f, size.toFloat(), size.toFloat()),
        Paint(Paint.ANTI_ALIAS_FLAG).apply { color = android.graphics.Color.argb(235, 20, 20, 20) },
    )
    return bitmap
}

/**
 * Card icons side by side on a white rounded tile, for the map: one card's
 * icon alone, or every card's that a place - or a bubble of places - is on.
 */
private fun strip(context: Context, types: List<ProviderChoice>): Bitmap {
    val density = context.resources.displayMetrics.density
    val side = ICON_DP * density
    val edge = EDGE_DP * density
    val inner = side - 2 * edge
    val radius = side * 0.24f
    val bitmap = Bitmap.createBitmap((stripWidthDp(types.size) * density).toInt(), side.toInt(), Bitmap.Config.ARGB_8888)
    val canvas = Canvas(bitmap)
    canvas.drawRoundRect(
        RectF(0f, 0f, bitmap.width.toFloat(), bitmap.height.toFloat()),
        radius,
        radius,
        Paint(Paint.ANTI_ALIAS_FLAG).apply { color = android.graphics.Color.WHITE },
    )
    types.forEachIndexed { index, type ->
        val left = edge + index * (inner + edge)
        val box = RectF(left, edge, left + inner, edge + inner)
        canvas.save()
        canvas.clipPath(Path().apply { addRoundRect(box, radius - edge, radius - edge, Path.Direction.CW) })
        val drawable = CardTypes.account(type).iconRes?.let { ContextCompat.getDrawable(context, it) }
        if (drawable != null) {
            drawable.setBounds(box.left.toInt(), box.top.toInt(), box.right.toInt(), box.bottom.toInt())
            drawable.draw(canvas)
        } else {
            canvas.drawColor(android.graphics.Color.DKGRAY)
        }
        canvas.restore()
    }
    return bitmap
}

/** The icons of the cards a place is on, side by side. */
@Composable
private fun CardBadges(types: List<ProviderChoice>, size: androidx.compose.ui.unit.Dp) {
    Row(horizontalArrangement = Arrangement.spacedBy(size * 0.18f)) {
        ordered(types).forEach { CardTypeBadge(CardTypes.account(it), size) }
    }
}

/** The spot with each of its cards' listings asked for in full. */
private suspend fun MapSpot.filledIn(context: Context): MapSpot =
    MapSpot(listings.map { if (it.place.detailed) it else it.copy(place = PlacesStore.detail(context, it.type, it.place)) })

/** One place, opened from its pin: whose it is, where it is, how to get there. */
@Composable
private fun PlaceDetails(pin: MapSpot) {
    val context = LocalContext.current
    var place by remember(pin.key) { mutableStateOf(pin) }
    // The map feed gives a pin without a name: it is asked for here.
    LaunchedEffect(pin.key) { place = pin.filledIn(context) }
    // Every card that gets you in here.
    val typeNames = ordered(pin.types).map { CardTypes.account(it).name() }.joinToString(" · ")

    Column(
        verticalArrangement = Arrangement.spacedBy(14.dp),
        modifier = Modifier.fillMaxWidth().padding(start = 20.dp, end = 20.dp, bottom = 28.dp),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            CardBadges(pin.types, 34.dp)
            Column {
                val name = place.name
                if (name != null) {
                    Text(name, style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.SemiBold)
                } else {
                    CircularProgressIndicator(strokeWidth = 2.dp, modifier = Modifier.padding(vertical = 4.dp))
                }
                Text(typeNames, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }
        place.addressLine?.let { address ->
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Icon(Icons.Default.Place, contentDescription = null, tint = MaterialTheme.colorScheme.onSurfaceVariant)
                Text(address, style = MaterialTheme.typography.bodyMedium)
            }
        }
        place.note?.let {
            Text(it, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 3, overflow = TextOverflow.Ellipsis)
        }
        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            val latitude = place.latitude
            val longitude = place.longitude
            Button(onClick = {
                val label = Uri.encode(place.name ?: typeNames)
                open(context, Intent(Intent.ACTION_VIEW, Uri.parse("geo:$latitude,$longitude?q=$latitude,$longitude($label)")))
            }) {
                Icon(Icons.Default.Directions, contentDescription = null)
                Text(stringResource(R.string.map_directions), modifier = Modifier.padding(start = 6.dp))
            }
            place.phone?.let { phone ->
                OutlinedButton(onClick = { open(context, Intent(Intent.ACTION_DIAL, Uri.parse("tel:" + phone.filterNot { it.isWhitespace() }))) }) {
                    Icon(Icons.Default.Call, contentDescription = stringResource(R.string.map_call))
                }
            }
            place.website?.let { website ->
                OutlinedButton(onClick = { open(context, Intent(Intent.ACTION_VIEW, Uri.parse(website))) }) {
                    Icon(Icons.Default.Language, contentDescription = stringResource(R.string.map_website))
                }
            }
        }
    }
}

/**
 * The places behind one bubble that no zoom parts: each by name, to open,
 * with the cards it is on at the row's end.
 */
@Composable
private fun PlaceStackList(members: List<MapSpot>, onPick: (MapSpot) -> Unit) {
    val context = LocalContext.current
    var shown by remember(members) { mutableStateOf(members) }
    // The map feed gives pins without names: each is asked for here.
    LaunchedEffect(members) {
        members.forEachIndexed { index, pin ->
            if (!pin.detailed) {
                val full = pin.filledIn(context)
                shown = shown.toMutableList().also { it[index] = full }
            }
        }
    }
    Column(Modifier.fillMaxWidth().padding(bottom = 20.dp)) {
        Text(
            stringResource(R.string.map_places_here, members.size),
            style = MaterialTheme.typography.titleMedium,
            fontWeight = FontWeight.SemiBold,
            modifier = Modifier.padding(horizontal = 20.dp, vertical = 8.dp),
        )
        LazyColumn {
            items(shown, key = { it.key }) { pin ->
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                    modifier = Modifier.fillMaxWidth().clickable { onPick(pin) }.padding(horizontal = 20.dp, vertical = 10.dp),
                ) {
                    Column(Modifier.weight(1f)) {
                        Text(
                            pin.name ?: stringResource(R.string.map_loading),
                            style = MaterialTheme.typography.bodyLarge,
                            fontWeight = FontWeight.Medium,
                        )
                        pin.addressLine?.let {
                            Text(it, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        }
                    }
                    CardBadges(pin.types, 30.dp)
                }
            }
        }
    }
}

private fun open(context: Context, intent: Intent) {
    runCatching { context.startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) }
}
