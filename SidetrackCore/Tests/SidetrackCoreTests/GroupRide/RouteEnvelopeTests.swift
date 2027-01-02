import Foundation
import Testing
@testable import SidetrackCore

struct RouteEnvelopeTests {
    private func route() -> Route {
        Route(id: UUID(uuidString: "00000000-0000-0000-0000-0000000000A1")!,
              origin: Coordinate(latitude: 37.7749, longitude: -122.4194),
              destination: Coordinate(latitude: 37.8044, longitude: -122.2712),
              waypoints: [Coordinate(latitude: 37.79, longitude: -122.33)],
              geometry: [Coordinate(latitude: 37.7749, longitude: -122.4194),
                         Coordinate(latitude: 37.8044, longitude: -122.2712)],
              profile: .mostPaths,
              distanceMeters: 8000,
              estimatedDurationSeconds: 1800,
              elevationGainMeters: 120.5,
              elevationProfile: [3, 12.25, 40])
    }

    private struct Row: Decodable { let route: RouteEnvelope? }

    private func routeData(_ json: String) throws -> Data? {
        try JSONDecoder().decode(Row.self, from: Data(json.utf8)).route?.data
    }

    @Test func absentValueMeansOpenRide() throws {
        #expect(try routeData("{}") == nil)
    }

    /// Anything other than nil here sends an open ride's guest to the route-unavailable screen and
    /// then out of the ride.
    @Test func jsonNullMeansOpenRide() throws {
        #expect(try routeData(#"{"route":null}"#) == nil)
        #expect(try JSONDecoder().decode(RouteEnvelope.self, from: Data("null".utf8)).data == nil)
    }

    @Test func aRealRouteSurvivesTheRoundTrip() throws {
        let original = route()
        let json = try #require(String(bytes: JSONEncoder().encode(original), encoding: .utf8))
        let data = try #require(try routeData(#"{"route":\#(json)}"#))
        #expect(try JSONDecoder().decode(Route.self, from: data) == original)
    }

    @Test func fieldsThatAreNotPartOfARouteAreLeftOut() throws {
        let json = try #require(String(bytes: JSONEncoder().encode(route()), encoding: .utf8))
        let data = try #require(try routeData(#"{"route":{"extra":{"a":[1]},\#(json.dropFirst())}"#))
        #expect(try JSONDecoder().decode(Route.self, from: data) == route())
        #expect(String(bytes: data, encoding: .utf8)?.contains("extra") == false)
    }

    /// Present but not a route: the ride still reads, and the caller sees a route it can't decode.
    @Test(arguments: [#"{"distanceMeters":8000}"#, #"{"distanceMeters":1e400}"#, "[1]", "7", #""x""#, "{}"])
    func aValueThatIsNotARouteIsNotAnOpenRide(value: String) throws {
        let data = try #require(try routeData(#"{"route":\#(value)}"#))
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(Route.self, from: data) }
    }
}
