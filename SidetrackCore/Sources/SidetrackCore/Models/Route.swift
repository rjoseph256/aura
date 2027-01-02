import Foundation

public struct Route: Identifiable, Codable, Equatable, Sendable {
    public enum Profile: String, Codable, Sendable {
        case mostPaths, fastest, flattest
    }
    public var id: UUID
    public var origin: Coordinate
    public var destination: Coordinate
    public var waypoints: [Coordinate]
    public var geometry: [Coordinate]
    public var profile: Profile
    public var distanceMeters: Double
    public var estimatedDurationSeconds: Double
    public var elevationGainMeters: Double
    /// Elevation (meters) sampled at evenly-spaced points along `geometry` — the source
    /// for the route's preview sparkline. Empty when terrain elevation was unavailable.
    public var elevationProfile: [Double]

    public init(id: UUID = UUID(), origin: Coordinate, destination: Coordinate,
                waypoints: [Coordinate], geometry: [Coordinate], profile: Profile,
                distanceMeters: Double, estimatedDurationSeconds: Double, elevationGainMeters: Double,
                elevationProfile: [Double] = []) {
        self.id = id; self.origin = origin; self.destination = destination
        self.waypoints = waypoints; self.geometry = geometry; self.profile = profile
        self.distanceMeters = distanceMeters
        self.estimatedDurationSeconds = estimatedDurationSeconds
        self.elevationGainMeters = elevationGainMeters
        self.elevationProfile = elevationProfile
    }
}

extension Route {
    /// Whether every point is on Earth and every number is in range. Checked on a route that
    /// came from someone else.
    public var isOnTheMap: Bool {
        origin.isOnEarth && destination.isOnEarth
            && waypoints.allSatisfy(\.isOnEarth) && geometry.allSatisfy(\.isOnEarth)
            && [distanceMeters, estimatedDurationSeconds, elevationGainMeters]
                .allSatisfy(Geo.rideTotals.contains)
            && elevationProfile.allSatisfy { Geo.rideTotals.contains(abs($0)) }
    }
}
