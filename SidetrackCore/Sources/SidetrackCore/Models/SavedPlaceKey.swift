import Foundation

/// Identity for "is this spot already saved": coordinates bucketed at 5
/// decimal places (~1.1 m). Never compare raw Doubles across Mapbox code
/// paths — the RouteRanker sourceIndex fix is the precedent.
public struct SavedPlaceKey: Hashable, Sendable {
    public let latE5: Int
    public let lonE5: Int

    public init(_ coordinate: Coordinate) {
        latE5 = Self.bucket(coordinate.latitude)
        lonE5 = Self.bucket(coordinate.longitude)
    }

    /// Clamps values outside `Int`'s range.
    private static func bucket(_ degrees: Double) -> Int {
        let scaled = (degrees * 100_000).rounded()
        return Int(exactly: scaled) ?? (scaled > 0 ? .max : .min)
    }
}
