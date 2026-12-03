import CoreGraphics
import Foundation

struct CampusMapViewport {
    let west: Double
    let south: Double
    let east: Double
    let north: Double

    init(campus: MapCampus, fitting points: [MapPoint] = []) {
        if let first = points.first {
            let bounds = points.dropFirst().reduce((west: first.lon, south: first.lat, east: first.lon, north: first.lat)) {
                (min($0.west, $1.lon), min($0.south, $1.lat), max($0.east, $1.lon), max($0.north, $1.lat))
            }
            let centerLon = (bounds.west + bounds.east) / 2
            let centerLat = (bounds.south + bounds.north) / 2
            let halfWidth = max(0.00065, (bounds.east - bounds.west) / 2)
            let halfHeight = max(0.00055, (bounds.north - bounds.south) / 2)
            west = centerLon - halfWidth
            east = centerLon + halfWidth
            south = centerLat - halfHeight
            north = centerLat + halfHeight
        } else {
            west = campus.west
            east = campus.east
            south = campus.south
            north = campus.north
        }
    }

    func projection(size: CGSize, scale: CGFloat, offset: CGSize, heading: Double, padding: CGSize) -> (MapPoint) -> CGPoint {
        let centerLon = (west + east) / 2
        let centerLat = (south + north) / 2
        let longitudeScale = cos(centerLat * .pi / 180)
        let fit = min(max(1, size.width - 2 * padding.width) / ((east - west) * longitudeScale),
                      max(1, size.height - 2 * padding.height) / (north - south)) * scale
        let radians = heading * .pi / 180
        let cosine = cos(radians)
        let sine = sin(radians)
        return { point in
            let east = (point.lon - centerLon) * longitudeScale * fit
            let north = (point.lat - centerLat) * fit
            return CGPoint(x: size.width / 2 + offset.width + east * cosine - north * sine,
                           y: size.height / 2 + offset.height - east * sine - north * cosine)
        }
    }
}
