import Testing
import SidetrackCore

struct RouteRangeTests {
    private static let odd = Coordinate(latitude: 90.1, longitude: 0)

    private func route() -> Route {
        let start = Coordinate(latitude: 40.44, longitude: -79.99)
        let end = Coordinate(latitude: 40.45, longitude: -79.98)
        return Route(origin: start, destination: end, waypoints: [start], geometry: [start, end],
                     profile: .fastest, distanceMeters: 1_400, estimatedDurationSeconds: 300,
                     elevationGainMeters: 12, elevationProfile: [220, 232])
    }

    @Test func aNormalRouteIsOnTheMap() {
        #expect(route().isOnTheMap)
        var bare = route()
        bare.waypoints = []; bare.elevationProfile = []
        bare.distanceMeters = 0; bare.estimatedDurationSeconds = 0; bare.elevationGainMeters = 0
        #expect(bare.isOnTheMap)
    }

    @Test(arguments: [\Route.origin, \Route.destination])
    func bothEndsMustBeOnEarth(end: WritableKeyPath<Route, Coordinate> & Sendable) {
        var changed = route()
        changed[keyPath: end] = Self.odd
        #expect(!changed.isOnTheMap)
    }

    @Test(arguments: [\Route.waypoints, \Route.geometry])
    func everyPointMustBeOnEarth(points: WritableKeyPath<Route, [Coordinate]> & Sendable) {
        var changed = route()
        changed[keyPath: points].append(Self.odd)
        #expect(!changed.isOnTheMap)
    }

    @Test(arguments: [\Route.distanceMeters, \Route.estimatedDurationSeconds, \Route.elevationGainMeters],
          [-1, 1e300, .infinity, .nan])
    func totalsMustBeInRange(total: WritableKeyPath<Route, Double> & Sendable, value: Double) {
        var changed = route()
        changed[keyPath: total] = value
        #expect(!changed.isOnTheMap)
    }

    @Test(arguments: [1e300, -1e300, .nan])
    func elevationsMustBeInRange(value: Double) {
        var changed = route()
        changed.elevationProfile.append(value)
        #expect(!changed.isOnTheMap)
    }
}
