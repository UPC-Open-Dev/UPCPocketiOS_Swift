import Foundation

struct MapPoint: Decodable, Equatable, Sendable {
    let lon: Double
    let lat: Double

    init(lon: Double, lat: Double) {
        self.lon = lon
        self.lat = lat
    }

    init(from decoder: Decoder) throws {
        var pair = try decoder.unkeyedContainer()
        let lon = try pair.decode(Double.self)
        let lat = try pair.decode(Double.self)
        guard pair.isAtEnd, (-180...180).contains(lon), (-90...90).contains(lat) else { throw PocketIssue.invalidResponse }
        self.init(lon: lon, lat: lat)
    }

    func distance(to point: MapPoint) -> Double {
        hypot((lon - point.lon) * cos((lat + point.lat) * .pi / 360), lat - point.lat) * 111_195
    }
}

struct MapShape: Decodable, Sendable {
    let kind: String
    let points: [MapPoint]
}

struct MapPlace: Decodable, Sendable {
    let id: String
    let name: String
    let kind: String
    let aliases: [String]
    let point: MapPoint?
    let confidence: String
    let parentId: String?
    let region: String?
    let accessPoint: MapPoint?
}

struct MapCampus: Decodable, Sendable {
    let id: String
    let name: String
    private let bounds: [Double]
    let areas: [[MapPoint]]
    let geometry: [MapShape]
    let places: [MapPlace]
    fileprivate let network: Network

    var west: Double { bounds[0] }
    var south: Double { bounds[1] }
    var east: Double { bounds[2] }
    var north: Double { bounds[3] }

    fileprivate struct Network: Decodable, Sendable {
        struct Node: Decodable, Sendable { let id: String; let point: MapPoint }
        struct Edge: Decodable, Sendable { let from: String; let to: String; let walk: Bool; let bike: Bool }
        let nodes: [Node]
        let edges: [Edge]
    }

    fileprivate var valid: Bool {
        let ids = Set(network.nodes.map(\.id))
        return bounds.count == 4 && west < east && south < north && !areas.isEmpty
            && areas.allSatisfy { $0.count >= 3 }
            && Set(places.map(\.id)).count == places.count && ids.count == network.nodes.count
            && network.edges.allSatisfy { ids.contains($0.from) && ids.contains($0.to) }
    }
}

struct MapRoute: Sendable {
    let points: [MapPoint]
    let meters: Double
    let seconds: Double
    let bikeFromIndex: Int
    let walkFromIndex: Int
    let destinationEntrance: String?
}

struct CampusMap: Sendable {
    private struct Catalog: Decodable { let version: Int; let campuses: [MapCampus] }
    let campuses: [MapCampus]
    private let routes: [String: CampusRouter]

    init(data: Data) throws {
        guard let catalog = try? JSONDecoder().decode(Catalog.self, from: data),
              catalog.version == 1, catalog.campuses.count == 2,
              Set(catalog.campuses.map(\.id)) == ["tdw", "gzk"],
              catalog.campuses.allSatisfy(\.valid) else { throw PocketIssue.invalidResponse }
        campuses = catalog.campuses
        routes = Dictionary(uniqueKeysWithValues: campuses.map { ($0.id, CampusRouter($0)) })
    }

    func search(campus: String, query: String) -> [MapPlace] {
        let key = Self.normalize(query)
        guard !key.isEmpty, let campus = campuses.first(where: { $0.id == campus }) else { return [] }
        return campus.places.filter { place in
            place.point != nil && ([place.name, place.kind, place.region ?? ""] + place.aliases)
                .contains { Self.normalize($0).contains(key) }
        }
    }

    func routePlaces(campus: String, startPlaceId: String?, startPoint: MapPoint?, endPlaceId: String,
                     bike: Bool) throws -> MapRoute {
        guard let router = routes[campus], (startPlaceId == nil) != (startPoint == nil) else { throw PocketIssue.invalidInput }
        let starts: [CampusRouter.Target]
        if let startPoint { starts = [.init(point: startPoint, limit: 50)] }
        else if let startPlaceId { starts = try router.targets(for: startPlaceId) }
        else { throw PocketIssue.invalidInput }
        return try router.plan(from: starts, to: router.targets(for: endPlaceId), bike: bike)
    }

    func route(campus: String, start: MapPoint, end: MapPoint, bike: Bool) throws -> MapRoute {
        guard let router = routes[campus] else { throw PocketIssue.invalidInput }
        return try router.plan(from: [.init(point: start, limit: 50)], to: [.init(point: end)], bike: bike)
    }

    private static func normalize(_ text: String) -> String {
        text.lowercased().filter { !$0.isWhitespace && !"·()（）-".contains($0) }
    }
}

private struct CampusRouter: Sendable {
    struct Target {
        let point: MapPoint
        var door: MapPoint? = nil
        var entrance: String? = nil
        var limit = 65.0
    }

    private struct Segment: Hashable, Sendable {
        let a: Int
        let b: Int
        init(_ a: Int, _ b: Int) { self.a = min(a, b); self.b = max(a, b) }
    }

    private struct Road: Sendable {
        let from: Int
        let to: Int
        let segment: Segment
        let walk: Bool
        let bike: Bool

        init(from: Int, to: Int, walk: Bool, bike: Bool) {
            self.from = from
            self.to = to
            segment = Segment(from, to)
            self.walk = walk
            self.bike = bike
        }
    }

    private struct Snap {
        let target: Target
        let segment: Segment
        let point: MapPoint
        let fraction: Double
        let vertex: Int
    }

    private struct Arc { let to: Int; let seconds: Double }
    private enum Mode: Int, CaseIterable { case beforeCycling, cycling, walking }

    private let campus: MapCampus
    private let nodes: [MapPoint]
    private let roads: [Road]
    private let walkingSegments: [Segment]
    private let cyclingSegments: [Segment]
    private let buildings: [[MapPoint]]

    init(_ campus: MapCampus) {
        self.campus = campus
        nodes = campus.network.nodes.map(\.point)
        let index = Dictionary(uniqueKeysWithValues: campus.network.nodes.enumerated().map { ($0.element.id, $0.offset) })
        roads = campus.network.edges.compactMap { edge in
            guard let from = index[edge.from], let to = index[edge.to] else { return nil }
            return Road(from: from, to: to, walk: edge.walk, bike: edge.bike)
        }
        var seenWalk = Set<Segment>()
        var seenBike = Set<Segment>()
        walkingSegments = roads.filter { $0.walk && seenWalk.insert($0.segment).inserted }.map(\.segment)
        cyclingSegments = roads.filter { ($0.walk || $0.bike) && seenBike.insert($0.segment).inserted }.map(\.segment)
        buildings = campus.id == "tdw" ? campus.geometry.filter { $0.kind == "building" && $0.points.count >= 3 }.map(\.points) : []
    }

    func targets(for id: String) throws -> [Target] {
        guard let place = campus.places.first(where: { $0.id == id }) else { throw PocketIssue.invalidInput }
        let host = place.parentId ?? place.id
        let candidates = place.kind == "entrance" ? [place] : campus.places.filter { $0.parentId == host }
        let entrances: [Target] = candidates.compactMap { entry in
            guard entry.kind == "entrance", entry.confidence == "surveyed", let door = entry.point,
                  let access = entry.accessPoint, inside(door), inside(access), !inBuilding(door) else { return nil }
            return Target(point: access, door: door, entrance: entry.name, limit: 1)
        }
        if !entrances.isEmpty || place.kind == "entrance" { return entrances }
        guard let building = campus.places.first(where: { $0.id == host }),
              ["osm", "verified", "verified-area"].contains(building.confidence),
              let point = building.point else { return [] }
        return [Target(point: point)]
    }

    func plan(from starts: [Target], to ends: [Target], bike: Bool) throws -> MapRoute {
        guard !starts.isEmpty, !ends.isEmpty else { throw PocketIssue.cacheMissing }
        guard starts.contains(where: { inside($0.point) }), ends.contains(where: { inside($0.point) }) else {
            throw PocketIssue.invalidInput
        }
        var points = nodes
        func add(_ targets: [Target]) throws -> [Snap] {
            var result: [Snap] = []
            for target in targets {
                try Task.checkCancellation()
                if let snap = nearest(to: target, on: bike ? cyclingSegments : walkingSegments, vertex: points.count) {
                    points.append(snap.point)
                    result.append(snap)
                }
            }
            return result
        }
        let origins = try add(starts)
        let destinations = try add(ends)
        guard !origins.isEmpty, !destinations.isEmpty else { throw PocketIssue.cacheMissing }
        let snaps = Dictionary(grouping: origins + destinations, by: \.segment)
        let modeCount = Mode.allCases.count
        func state(_ vertex: Int, _ mode: Mode) -> Int { vertex * modeCount + mode.rawValue }
        let source = points.count * modeCount
        let sink = source + 1
        var graph = [[Arc]](repeating: [], count: sink + 1)
        func addArc(_ from: Int, _ to: Int, _ seconds: Double) { graph[from].append(Arc(to: to, seconds: seconds)) }
        func addRoad(_ from: Int, _ to: Int, _ seconds: Double) {
            addArc(from, to, seconds)
            // A projection at a junction must see each incident road.
            if seconds == 0 { addArc(to, from, 0) }
        }
        for road in roads {
            let split = snaps[road.segment, default: []].sorted {
                road.from == road.segment.a ? $0.fraction < $1.fraction : $0.fraction > $1.fraction
            }
            let vertices = [road.from] + split.map(\.vertex) + [road.to]
            for (a, b) in zip(vertices, vertices.dropFirst()) {
                let meters = points[a].distance(to: points[b])
                if road.walk {
                    addRoad(state(a, .walking), state(b, .walking), meters / 1.35)
                    if bike { addRoad(state(a, .beforeCycling), state(b, .beforeCycling), meters / 1.35) }
                }
                if bike && road.bike {
                    addRoad(state(a, .cycling), state(b, .cycling), meters / 3.6)
                    if meters > 0 { addArc(state(a, .beforeCycling), state(b, .cycling), meters / 3.6) }
                    else { addRoad(state(a, .beforeCycling), state(b, .beforeCycling), 0) }
                }
            }
        }
        if bike {
            for vertex in points.indices { addArc(state(vertex, .cycling), state(vertex, .walking), 0) }
        }
        for start in origins { addArc(source, state(start.vertex, bike ? .beforeCycling : .walking), 0) }
        for end in destinations {
            let tail = end.target.door.map { end.point.distance(to: $0) } ?? 0
            addArc(state(end.vertex, .walking), sink, tail / 1.35)
            if bike && tail < 0.05 { addArc(state(end.vertex, .cycling), sink, 0) }
        }

        let path = try shortestPath(in: graph, from: source, to: sink)
        guard let last = path.states.last, let end = destinations.first(where: { $0.vertex == last / modeCount }) else {
            throw PocketIssue.cacheMissing
        }
        var route: [MapPoint] = []
        var bikeFrom = -1
        var walkFrom = -1
        func append(_ point: MapPoint) {
            if route.last.map({ $0.distance(to: point) >= 0.05 }) != false { route.append(point) }
        }
        for state in path.states {
            let mode = Mode(rawValue: state % modeCount)
            if mode == .cycling && bikeFrom < 0 { bikeFrom = route.count - 1 }
            append(points[state / modeCount])
            if bike && mode == .walking && walkFrom < 0 { walkFrom = route.count - 1 }
        }
        if let door = end.target.door { append(door) }
        let meters = zip(route, route.dropFirst()).reduce(0.0) { $0 + $1.0.distance(to: $1.1) }
        return MapRoute(points: route, meters: meters, seconds: path.seconds, bikeFromIndex: bikeFrom,
                        walkFromIndex: walkFrom, destinationEntrance: end.target.entrance)
    }

    private func nearest(to target: Target, on segments: [Segment], vertex: Int) -> Snap? {
        guard inside(target.point) else { return nil }
        var nearest: Snap?
        var bestDistance = target.limit
        for segment in segments {
            let a = nodes[segment.a]
            let b = nodes[segment.b]
            let scale = cos((a.lat + b.lat) * .pi / 360)
            let dx = (b.lon - a.lon) * scale
            let dy = b.lat - a.lat
            let length = dx * dx + dy * dy
            let projection = length == 0 ? 0
                : min(1, max(0, ((target.point.lon - a.lon) * scale * dx + (target.point.lat - a.lat) * dy) / length))
            let point: MapPoint
            switch projection {
            case 0: point = a
            case 1: point = b
            default: point = MapPoint(lon: a.lon + (b.lon - a.lon) * projection, lat: a.lat + (b.lat - a.lat) * projection)
            }
            let distance = point.distance(to: target.point)
            guard distance <= bestDistance, nearest == nil || distance < bestDistance, !inBuilding(point) else { continue }
            bestDistance = distance
            nearest = Snap(target: target, segment: segment, point: point, fraction: projection, vertex: vertex)
        }
        return nearest
    }

    private func shortestPath(in graph: [[Arc]], from source: Int, to sink: Int) throws -> (states: [Int], seconds: Double) {
        var costs = [Double](repeating: .infinity, count: graph.count)
        var previous = [Int](repeating: -1, count: graph.count)
        var heap = RouteQueue()
        costs[source] = 0
        heap.push(vertex: source, cost: 0)
        while let next = heap.pop() {
            try Task.checkCancellation()
            guard next.cost == costs[next.vertex] else { continue }
            if next.vertex == sink { break }
            for arc in graph[next.vertex] {
                let cost = next.cost + arc.seconds
                if cost < costs[arc.to] {
                    costs[arc.to] = cost
                    previous[arc.to] = next.vertex
                    heap.push(vertex: arc.to, cost: cost)
                }
            }
        }
        guard costs[sink].isFinite else { throw PocketIssue.cacheMissing }
        var states: [Int] = []
        var current = previous[sink]
        while current != source && current >= 0 {
            states.append(current)
            current = previous[current]
        }
        return (states.reversed(), costs[sink])
    }

    private func inside(_ point: MapPoint) -> Bool { campus.areas.contains { Self.contains($0, point) } }
    private func inBuilding(_ point: MapPoint) -> Bool { buildings.contains { Self.contains($0, point) } }

    private static func contains(_ polygon: [MapPoint], _ point: MapPoint) -> Bool {
        guard var previous = polygon.last else { return false }
        var inside = false
        for current in polygon {
            if (current.lat > point.lat) != (previous.lat > point.lat),
               point.lon < (previous.lon - current.lon) * (point.lat - current.lat)
                    / (previous.lat - current.lat) + current.lon {
                inside.toggle()
            }
            previous = current
        }
        return inside
    }
}

private struct RouteQueue {
    private var entries: [(vertex: Int, cost: Double)] = []

    mutating func push(vertex: Int, cost: Double) {
        entries.append((vertex, cost))
        var child = entries.count - 1
        while child > 0 {
            let parent = (child - 1) / 2
            guard precedes(child, parent) else { break }
            entries.swapAt(child, parent)
            child = parent
        }
    }

    mutating func pop() -> (vertex: Int, cost: Double)? {
        guard !entries.isEmpty else { return nil }
        entries.swapAt(0, entries.count - 1)
        let result = entries.removeLast()
        var parent = 0
        while parent * 2 + 1 < entries.count {
            let left = parent * 2 + 1
            let right = left + 1
            let child = right < entries.count && precedes(right, left) ? right : left
            guard precedes(child, parent) else { break }
            entries.swapAt(child, parent)
            parent = child
        }
        return result
    }

    private func precedes(_ a: Int, _ b: Int) -> Bool {
        (entries[a].cost, entries[a].vertex) < (entries[b].cost, entries[b].vertex)
    }
}
