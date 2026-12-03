package com.upcpocket.shared.campusmap

import com.upcpocket.shared.PocketError
import com.upcpocket.shared.PocketResult
import com.upcpocket.shared.fail
import com.upcpocket.shared.pocketResult
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.hypot

@Serializable data class MapPoint(val lon: Double, val lat: Double)
@Serializable data class MapShape(val kind: String, val points: List<List<Double>>) {
    val displayPoints: List<MapPoint> get() = points.map(::point)
}
@Serializable data class MapPlace(
    val id: String, val name: String, val kind: String, val aliases: List<String>,
    val point: List<Double>? = null, val confidence: String, val parentId: String? = null,
    val region: String? = null, val accessPoint: List<Double>? = null,
) {
    val displayPoint: MapPoint? get() = point?.let(::point)
}
@Serializable data class MapNode(val id: String, val point: List<Double>)
@Serializable data class MapEdge(val from: String, val to: String, val walk: Boolean, val bike: Boolean)
@Serializable data class MapNetwork(val nodes: List<MapNode>, val edges: List<MapEdge>)
@Serializable data class MapCampus(
    val id: String, val name: String, val bounds: List<Double>, val areas: List<List<List<Double>>>,
    val geometry: List<MapShape>, val places: List<MapPlace>, val network: MapNetwork,
) {
    val west: Double get() = bounds[0]
    val south: Double get() = bounds[1]
    val east: Double get() = bounds[2]
    val north: Double get() = bounds[3]
}
@Serializable private data class Catalog(val version: Int, val campuses: List<MapCampus>)
data class MapRoute(
    val points: List<MapPoint>, val meters: Double, val seconds: Double,
    val bikeFromIndex: Int, val walkFromIndex: Int,
    val destinationEntrance: String? = null,
)

class CampusMap private constructor(val campuses: List<MapCampus>) {
    fun search(campus: String, query: String): List<MapPlace> {
        val data = campuses.firstOrNull { it.id == campus } ?: return emptyList()
        val key = normalize(query)
        if (key.isEmpty()) return emptyList()
        return data.places.filter { place ->
            place.point != null && (listOf(place.name, place.kind, place.region.orEmpty()) + place.aliases)
                .any { normalize(it).contains(key) }
        }
    }

    /** Place IDs are resolved here, including parent buildings and surveyed entrances. */
    fun routePlaces(campus: String, startPlaceId: String?, startPoint: MapPoint?, endPlaceId: String, bike: Boolean): PocketResult<MapRoute> = pocketResult {
        val data = campus(campus)
        if ((startPlaceId == null) == (startPoint == null)) fail(PocketError.INVALID_INPUT)
        val starts = if (startPoint != null) listOf(Target(startPoint, snapLimit = 50.0)) else targets(data, startPlaceId!!)
        val ends = targets(data, endPlaceId)
        plan(data, starts, ends, bike)
    }

    fun route(campus: String, start: MapPoint, end: MapPoint, bike: Boolean): PocketResult<MapRoute> = pocketResult {
        plan(campus(campus), listOf(Target(start, snapLimit = 50.0)), listOf(Target(end)), bike)
    }

    private fun campus(id: String) = campuses.firstOrNull { it.id == id } ?: fail(PocketError.INVALID_INPUT)

    companion object {
        private val format = Json { ignoreUnknownKeys = true }

        fun parse(raw: String): PocketResult<CampusMap> = try {
            val data = format.decodeFromString<Catalog>(raw)
            require(data.version == 1 && data.campuses.map { it.id }.toSet() == setOf("tdw", "gzk") && data.campuses.size == 2)
            data.campuses.forEach { c ->
                require(c.bounds.size == 4 && c.bounds[0] < c.bounds[2] && c.bounds[1] < c.bounds[3])
                require(c.areas.isNotEmpty() && c.areas.all { it.size >= 3 && it.all(::validPoint) })
                require(c.geometry.all { shape -> shape.points.all(::validPoint) })
                require(c.places.map { it.id }.distinct().size == c.places.size)
                require(c.places.all { (it.point == null || validPoint(it.point)) && (it.accessPoint == null || validPoint(it.accessPoint)) })
                val ids = c.network.nodes.map { it.id }
                require(ids.distinct().size == ids.size && c.network.nodes.all { validPoint(it.point) })
                val set = ids.toSet()
                require(c.network.edges.all { it.from in set && it.to in set })
            }
            pocketResult { CampusMap(data.campuses) }
        } catch (_: IllegalArgumentException) { pocketResult { fail(PocketError.PROTOCOL) } }
    }
}

private data class Target(
    val point: MapPoint,
    val door: MapPoint? = null,
    val entranceName: String? = null,
    val snapLimit: Double = 65.0,
)
private fun targets(campus: MapCampus, id: String): List<Target> {
    val place = campus.places.firstOrNull { it.id == id } ?: fail(PocketError.INVALID_INPUT)
    val host = place.parentId ?: place.id
    val candidates = if (place.kind == "entrance") listOf(place) else campus.places.filter { it.parentId == host }
    val entrances = candidates.mapNotNull { entry ->
        val door = entry.point?.let(::point) ?: return@mapNotNull null
        val access = entry.accessPoint?.let(::point) ?: return@mapNotNull null
        if (entry.kind != "entrance" || entry.confidence != "surveyed" || !inside(campus, door) ||
            !inside(campus, access) || (campus.id == "tdw" && inBuilding(campus, door))) return@mapNotNull null
        Target(access, door, entry.name, snapLimit = 1.0)
    }
    if (entrances.isNotEmpty() || place.kind == "entrance") return entrances
    val building = campus.places.firstOrNull { it.id == host } ?: return emptyList()
    return if (building.confidence in listOf("osm", "verified", "verified-area")) {
        building.point?.let { listOf(Target(point(it))) } ?: emptyList()
    } else emptyList()
}

private data class Segment(val a: Int, val b: Int)
private data class Snap(val segment: Segment, val point: MapPoint, val fraction: Double)
private data class VertexSnap(val vertex: Int, val snap: Snap, val target: Target)
private data class Arc(val to: Int, val seconds: Double)
private enum class TravelState { BEFORE_CYCLING, CYCLING, WALKING }

private fun plan(campus: MapCampus, starts: List<Target>, ends: List<Target>, bike: Boolean): MapRoute {
    if (starts.isEmpty() || ends.isEmpty()) fail(PocketError.CACHE_MISSING)
    if (starts.none { inside(campus, it.point) } || ends.none { inside(campus, it.point) }) fail(PocketError.INVALID_INPUT)
    val points = campus.network.nodes.map { point(it.point) }.toMutableList()
    val indexes = campus.network.nodes.mapIndexed { index, node -> node.id to index }.toMap()
    val indexed = campus.network.edges.map { Triple(indexes.getValue(it.from), indexes.getValue(it.to), it) }
    fun segment(a: Int, b: Int) = Segment(minOf(a, b), maxOf(a, b))
    val segments = indexed.filter { it.third.walk || (bike && it.third.bike) }
        .map { segment(it.first, it.second) }.distinct()
    fun snap(target: Target): Snap? {
        if (!inside(campus, target.point)) return null
        return segments.mapNotNull { edge ->
            val a = points[edge.a]; val b = points[edge.b]
            val scale = cos((a.lat + b.lat) * PI / 360)
            val dx = (b.lon - a.lon) * scale; val dy = b.lat - a.lat
            val length = dx * dx + dy * dy
            val t = if (length == 0.0) 0.0 else (((target.point.lon - a.lon) * scale * dx + (target.point.lat - a.lat) * dy) / length).coerceIn(0.0, 1.0)
            val projection = when (t) {
                0.0 -> a
                1.0 -> b
                else -> MapPoint(a.lon + (b.lon - a.lon) * t, a.lat + (b.lat - a.lat) * t)
            }
            val d = distance(projection, target.point)
            if (d > target.snapLimit || (campus.id == "tdw" && inBuilding(campus, projection))) null else d to Snap(edge, projection, t)
        }.minByOrNull { it.first }?.second
    }
    val snaps = mutableListOf<VertexSnap>()
    fun addTargets(targets: List<Target>): List<VertexSnap> = targets.mapNotNull { target ->
        val snapped = snap(target) ?: return@mapNotNull null
        val vertex = points.size
        points.add(snapped.point)
        VertexSnap(vertex, snapped, target).also(snaps::add)
    }
    val origins = addTargets(starts)
    val destinations = addTargets(ends)
    if (origins.isEmpty() || destinations.isEmpty()) fail(PocketError.CACHE_MISSING)
    val modeCount = TravelState.entries.size
    fun state(vertex: Int, mode: TravelState) = vertex * modeCount + mode.ordinal
    fun vertex(state: Int) = state / modeCount
    val beforeCycling = TravelState.BEFORE_CYCLING
    val cycling = TravelState.CYCLING
    val walking = TravelState.WALKING
    val source = points.size * modeCount
    val sink = source + 1
    val graph = Array(sink + 1) { mutableListOf<Arc>() }
    fun arc(from: Int, to: Int, seconds: Double) { graph[from].add(Arc(to, seconds)) }
    fun roadArc(from: Int, to: Int, seconds: Double) {
        arc(from, to, seconds)
        // A snap that falls on a junction shares that point with all incident roads.
        if (seconds == 0.0) arc(to, from, 0.0)
    }
    // Insert projected points only on their original edge; crossing segments never become junctions.
    val snapsBySegment = snaps.groupBy { it.snap.segment }
    indexed.forEach { (from, to, edge) ->
        val key = segment(from, to)
        val split = snapsBySegment[key].orEmpty().sortedBy { if (from == key.a) it.snap.fraction else 1 - it.snap.fraction }
        val vertices = listOf(from) + split.map { it.vertex } + to
        vertices.zipWithNext().forEach { (a, b) ->
            val d = distance(points[a], points[b])
            if (edge.walk) {
                roadArc(state(a, walking), state(b, walking), d / 1.35)
                if (bike) roadArc(state(a, beforeCycling), state(b, beforeCycling), d / 1.35)
            }
            if (bike && edge.bike) {
                roadArc(state(a, cycling), state(b, cycling), d / 3.6)
                if (d > 0.0) arc(state(a, beforeCycling), state(b, cycling), d / 3.6)
                else roadArc(state(a, beforeCycling), state(b, beforeCycling), 0.0)
            }
        }
    }
    if (bike) for (vertex in points.indices) arc(state(vertex, cycling), state(vertex, walking), 0.0)
    val initial = if (bike) beforeCycling else walking
    origins.forEach { arc(source, state(it.vertex, initial), 0.0) }
    destinations.forEach { end ->
        val tail = end.target.door?.let { distance(points[end.vertex], it) } ?: 0.0
        arc(state(end.vertex, walking), sink, tail / 1.35)
        if (bike && tail < 0.05) arc(state(end.vertex, cycling), sink, 0.0)
    }
    val costs = DoubleArray(graph.size) { Double.POSITIVE_INFINITY }
    val previous = IntArray(graph.size) { -1 }
    val visited = BooleanArray(graph.size)
    costs[source] = 0.0
    for (iteration in graph.indices) {
        var u = -1
        for (candidate in graph.indices) if (!visited[candidate] && (u < 0 || costs[candidate] < costs[u])) u = candidate
        if (u < 0 || !costs[u].isFinite() || u == sink) break
        visited[u] = true
        graph[u].forEach { edge ->
            val next = costs[u] + edge.seconds
            if (next < costs[edge.to]) { costs[edge.to] = next; previous[edge.to] = u }
        }
    }
    if (!costs[sink].isFinite()) fail(PocketError.CACHE_MISSING)
    val selected = previous[sink]
    val destination = destinations.first { it.vertex == vertex(selected) }
    val states = mutableListOf<Int>()
    var cursor = selected
    while (cursor != source && cursor >= 0) { states.add(cursor); cursor = previous[cursor] }
    states.reverse()
    val routePoints = mutableListOf<MapPoint>()
    var bikeFrom = -1
    var walkFrom = -1
    states.forEach { state ->
        val mode = TravelState.entries[state % modeCount]
        if (mode == cycling && bikeFrom < 0) bikeFrom = routePoints.lastIndex
        val p = points[vertex(state)]
        if (routePoints.lastOrNull()?.let { distance(it, p) >= 0.05 } != false) routePoints.add(p)
        if (bike && mode == walking && walkFrom < 0) walkFrom = routePoints.lastIndex
    }
    destination.target.door?.let { if (distance(routePoints.last(), it) >= 0.05) routePoints.add(it) }
    val meters = routePoints.zipWithNext().sumOf { (a, b) -> distance(a, b) }
    return MapRoute(routePoints, meters, costs[sink], bikeFrom, walkFrom, destination.target.entranceName)
}

private fun normalize(value: String) = value.lowercase().filterNot { it.isWhitespace() || it in "·()（）-" }
private fun validPoint(p: List<Double>) = p.size == 2 && p[0] in -180.0..180.0 && p[1] in -90.0..90.0
private fun point(p: List<Double>) = MapPoint(p[0], p[1])
private fun distance(a: MapPoint, b: MapPoint) = hypot((a.lon - b.lon) * cos((a.lat + b.lat) * PI / 360), a.lat - b.lat) * 111195
private fun contains(poly: List<List<Double>>, p: MapPoint): Boolean {
    var result = false
    var j = poly.lastIndex
    for (i in poly.indices) {
        val a = poly[i]; val b = poly[j]
        if ((a[1] > p.lat) != (b[1] > p.lat) && p.lon < (b[0] - a[0]) * (p.lat - a[1]) / (b[1] - a[1]) + a[0]) result = !result
        j = i
    }
    return result
}
private fun inside(campus: MapCampus, p: MapPoint) = campus.areas.any { contains(it, p) }
private fun inBuilding(campus: MapCampus, p: MapPoint) = campus.geometry.any { it.kind == "building" && it.points.size >= 3 && contains(it.points, p) }
