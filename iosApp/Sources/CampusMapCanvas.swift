import CoreLocation
import SwiftUI

struct CampusMapCanvas: View {
    struct Drawing {
        fileprivate struct Shape {
            let kind: String
            let points: [MapPoint]
        }

        fileprivate struct Landmark {
            let name: String
            let point: MapPoint
        }

        fileprivate let shapes: [Shape]
        fileprivate let landmarks: [Landmark]

        init(_ campus: MapCampus) {
            shapes = campus.geometry.map { Shape(kind: $0.kind, points: $0.points) }
            let kinds = ["gate", "library", "teaching", "food", "medical"]
            landmarks = kinds.flatMap { kind in
                campus.places.compactMap { place in
                    guard place.kind == kind, let point = place.point else { return nil }
                    return Landmark(name: place.name, point: point)
                }
            }
        }
    }

    let drawing: Drawing
    let viewport: CampusMapViewport
    let route: MapRoute?
    let start: MapPlace?
    let end: MapPlace?
    let location: CLLocationCoordinate2D?
    let scale: CGFloat
    let offset: CGSize
    var heading: Double = 0
    var bearing: Double? = nil
    var padding = CGSize(width: 26, height: 26)

    var body: some View {
        Canvas { context, size in
            let xy = viewport.projection(size: size, scale: scale, offset: offset, heading: heading, padding: padding)
            let visible = CGRect(origin: .zero, size: size)
            context.fill(Path(visible), with: .color(PocketStyle.background))
            for shape in drawing.shapes {
                let points = shape.points
                guard let first = points.first, points.count > 1 else { continue }
                var path = Path()
                path.move(to: xy(first))
                for point in points.dropFirst() { path.addLine(to: xy(point)) }
                guard visible.intersects(path.boundingRect.insetBy(dx: -2, dy: -2)) else { continue }
                switch shape.kind {
                case "building", "area", "water":
                    path.closeSubpath()
                    let color: Color = switch shape.kind {
                    case "building": .gray.opacity(0.33)
                    case "water": .cyan.opacity(0.20)
                    default: .green.opacity(0.12)
                    }
                    context.fill(path, with: .color(color))
                default:
                    context.stroke(path, with: .color(.gray.opacity(0.55)), lineWidth: 1)
                }
            }
            let locationPoint = location.map { MapPoint(lon: $0.longitude, lat: $0.latitude) }
            let destinationPoint = route?.points.last ?? end?.point
            let markerRects = [locationPoint, destinationPoint].compactMap { point in
                point.map { point in
                    let position = xy(point)
                    return CGRect(x: position.x - 18, y: position.y - 18, width: 36, height: 36)
                }
            }
            labelLandmarks(in: visible, excluding: markerRects, projection: xy, context: context)
            if let route, route.points.count > 1 {
                let points = route.points.map(xy)
                let bikeStart = Int(route.bikeFromIndex)
                let walkStart = Int(route.walkFromIndex)
                if points.indices.contains(bikeStart) {
                    let bikeEnd = points.indices.contains(walkStart) ? walkStart : points.count - 1
                    stroke(points[...bikeStart], color: .orange, dash: [5, 4], context: context)
                    stroke(points[bikeStart...bikeEnd], color: .blue, context: context)
                    if bikeStart > 0 { dot(points[bikeStart], color: .blue, context: context) }
                    if points.indices.contains(walkStart) {
                        stroke(points[walkStart...], color: .orange, dash: [5, 4], context: context)
                        dot(points[walkStart], color: .orange, context: context)
                    }
                } else {
                    stroke(points[...], color: .blue, context: context)
                }
            }
            if let point = start?.point { dot(xy(point), color: .teal, context: context) }
            if let point = destinationPoint {
                context.draw(Text(Image(systemName: "mappin.circle.fill")).font(.title2).foregroundColor(.red),
                             at: xy(point))
            }
            if let point = locationPoint {
                let center = xy(point)
                if let bearing {
                    var marker = context
                    marker.translateBy(x: center.x, y: center.y)
                    marker.rotate(by: .degrees(bearing - heading))
                    let arrow = Path { path in
                        path.move(to: CGPoint(x: 0, y: -16))
                        path.addLine(to: CGPoint(x: 10, y: 10))
                        path.addLine(to: CGPoint(x: 0, y: 6))
                        path.addLine(to: CGPoint(x: -10, y: 10))
                        path.closeSubpath()
                    }
                    marker.stroke(arrow, with: .color(.white), style: StrokeStyle(lineWidth: 4, lineJoin: .round))
                    marker.fill(arrow, with: .color(.blue))
                } else {
                    dot(center, color: .blue, context: context)
                }
            }
        }
        .accessibilityLabel("校园离线地图")
    }

    private func labelLandmarks(in visible: CGRect, excluding markers: [CGRect],
                                projection: (MapPoint) -> CGPoint, context: GraphicsContext) {
        var occupied = markers
        let safeArea = visible.insetBy(dx: 10, dy: 14)
        for landmark in drawing.landmarks {
            guard occupied.count < markers.count + 8 else { break }
            let point = projection(landmark.point)
            guard safeArea.contains(point) else { continue }
            let caption = context.resolve(Text(landmark.name).font(.caption2.weight(.medium)).foregroundColor(.secondary))
            let size = caption.measure(in: CGSize(width: 140, height: 30))
            let label = CGRect(x: point.x - size.width / 2 - 4, y: point.y - size.height / 2 - 2,
                               width: size.width + 8, height: size.height + 4)
            guard safeArea.contains(label), !occupied.contains(where: { $0.intersects(label) }) else { continue }
            context.fill(Path(roundedRect: label, cornerRadius: 4), with: .color(PocketStyle.card.opacity(0.90)))
            context.draw(caption, at: point)
            occupied.append(label.insetBy(dx: -4, dy: -4))
        }
    }

    private func stroke(_ points: ArraySlice<CGPoint>, color: Color, dash: [CGFloat] = [], context: GraphicsContext) {
        guard points.count > 1 else { return }
        var path = Path()
        path.addLines(Array(points))
        context.stroke(path, with: .color(PocketStyle.card), style: StrokeStyle(lineWidth: 8, lineCap: .round, lineJoin: .round, dash: dash))
        context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round, dash: dash))
    }

    private func dot(_ point: CGPoint, color: Color, context: GraphicsContext) {
        let frame = CGRect(x: point.x - 5, y: point.y - 5, width: 10, height: 10)
        context.fill(Path(ellipseIn: frame.insetBy(dx: -2, dy: -2)), with: .color(PocketStyle.card))
        context.fill(Path(ellipseIn: frame), with: .color(color))
    }
}
