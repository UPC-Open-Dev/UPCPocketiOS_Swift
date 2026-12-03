import Foundation

struct CampusRouteProgress {
    enum Action: Equatable {
        case straight, left, right, dismount, destination

        var title: String {
            switch self {
            case .straight: "沿路线直行"
            case .left: "左转"
            case .right: "右转"
            case .dismount: "下车步行"
            case .destination: "到达目的地"
            }
        }

        var symbol: String {
            switch self {
            case .straight: "arrow.up"
            case .left: "arrow.turn.up.left"
            case .right: "arrow.turn.up.right"
            case .dismount: "figure.walk"
            case .destination: "mappin.circle"
            }
        }
    }

    struct Step {
        let action: Action
        let distance: Double
    }

    struct Position {
        let alongRoute: Double
        let distanceFromRoute: Double
        let distanceToEnd: Double
    }

    private struct Coordinate {
        let east: Double
        let north: Double

        static func - (lhs: Self, rhs: Self) -> Self {
            Self(east: lhs.east - rhs.east, north: lhs.north - rhs.north)
        }

        var length: Double { hypot(east, north) }
        var bearing: Double { atan2(east, north) * 180 / .pi }

        func toward(_ end: Self, fraction: Double) -> Self {
            Self(east: east + (end.east - east) * fraction, north: north + (end.north - north) * fraction)
        }
    }

    private let origin: MapPoint
    private let longitudeMeters: Double
    private let line: [Coordinate]
    private let distances: [Double]
    private let maneuvers: [Step]
    var length: Double { distances.last ?? 0 }

    init?(route: MapRoute) {
        guard let first = route.points.first else { return nil }
        origin = first
        let longitudeMeters = 111_195 * cos(first.lat * .pi / 180)
        self.longitudeMeters = longitudeMeters
        let points = route.points.map {
            Coordinate(east: ($0.lon - first.lon) * longitudeMeters, north: ($0.lat - first.lat) * 111_195)
        }
        line = points
        var distances = [0.0]
        for (start, end) in zip(points, points.dropFirst()) {
            distances.append(distances[distances.count - 1] + (end - start).length)
        }
        self.distances = distances
        let total = distances[distances.count - 1]
        func sample(at distance: Double) -> Coordinate {
            guard let index = distances.firstIndex(where: { $0 > distance }) else { return points[points.count - 1] }
            return points[index - 1].toward(points[index], fraction: (distance - distances[index - 1]) / (distances[index] - distances[index - 1]))
        }

        var turns: [(step: Step, angle: Double)] = []
        let dismount = distances.indices.contains(Int(route.walkFromIndex)) ? distances[Int(route.walkFromIndex)] : nil
        for distance in distances where distance >= 12 && distance <= total - 12 {
            if let dismount, abs(distance - dismount) < 12 { continue }
            let point = sample(at: distance)
            let before = point - sample(at: distance - 12)
            let after = sample(at: distance + 12) - point
            let angle = Self.headingChange(from: before.bearing, to: after.bearing)
            guard abs(angle) >= 45 else { continue }
            let step = Step(action: angle > 0 ? .right : .left, distance: distance)
            if let previous = turns.last, distance - previous.step.distance < 18 {
                if abs(angle) > previous.angle { turns[turns.count - 1] = (step, abs(angle)) }
            } else {
                turns.append((step, abs(angle)))
            }
        }
        var steps = turns.map(\.step)
        if let dismount { steps.append(Step(action: .dismount, distance: dismount)) }
        steps.append(Step(action: .destination, distance: total))
        maneuvers = steps.sorted { $0.distance < $1.distance }
    }

    func position(at point: MapPoint, near previous: Double?, maximumAdvance: Double) -> Position {
        let coordinate = Coordinate(east: (point.lon - origin.lon) * longitudeMeters, north: (point.lat - origin.lat) * 111_195)
        var closest = Position(alongRoute: 0, distanceFromRoute: (coordinate - line[0]).length,
                               distanceToEnd: (coordinate - line[line.count - 1]).length)
        let floor = previous.map { max(0, $0 - 24) } ?? 0
        let ceiling = previous.map { min(length, $0 + maximumAdvance) } ?? length
        var bestDistance = Double.infinity
        for index in line.indices.dropFirst() {
            let start = distances[index - 1]
            let end = distances[index]
            let span = end - start
            guard span > 0, end >= floor, start <= ceiling else { continue }
            let delta = line[index] - line[index - 1]
            let relative = coordinate - line[index - 1]
            let projection = (relative.east * delta.east + relative.north * delta.north) / (span * span)
            let fraction = max(max(0, (floor - start) / span), min(min(1, (ceiling - start) / span), projection))
            let distance = (coordinate - line[index - 1].toward(line[index], fraction: fraction)).length
            if distance >= bestDistance { continue }
            bestDistance = distance
            closest = Position(alongRoute: start + span * fraction, distanceFromRoute: distance,
                               distanceToEnd: closest.distanceToEnd)
        }
        return closest
    }

    func nextStep(after progress: Double) -> Step {
        for step in maneuvers where step.distance >= progress - 5 {
            let distance = max(0, step.distance - progress)
            if distance > 100 { return Step(action: .straight, distance: distance) }
            return Step(action: step.action, distance: distance)
        }
        return Step(action: .destination, distance: max(0, length - progress))
    }

    static func headingChange(from: Double, to: Double) -> Double {
        (to - from + 540).truncatingRemainder(dividingBy: 360) - 180
    }
}
