import SidetrackCore

/// The box an offline download covers. Outside it the downloaded style has no tiles.
public struct OfflineMapArea: Sendable {
    public let southWest: Coordinate
    public let northEast: Coordinate

    public static let pittsburgh = OfflineMapArea(
        southWest: Coordinate(latitude: 40.36, longitude: -80.10),
        northEast: Coordinate(latitude: 40.50, longitude: -79.86))

    /// True when there is at least one coordinate and every one is inside the box. A map with
    /// nothing to place yet is not known to be covered, so it counts as outside.
    public func covers(_ coordinates: some Sequence<Coordinate>) -> Bool {
        var isEmpty = true
        for coordinate in coordinates {
            isEmpty = false
            guard (southWest.latitude...northEast.latitude).contains(coordinate.latitude),
                  (southWest.longitude...northEast.longitude).contains(coordinate.longitude) else { return false }
        }
        return !isEmpty
    }
}

public extension [RideSegment] {
    /// The newest recorded point, which on a live ride is where the rider is.
    var lastCoordinate: Coordinate? {
        last(where: { !$0.points.isEmpty })?.points.last?.coordinate
    }
}
