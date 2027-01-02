import Testing
import Foundation
import SidetrackCore

struct RecentPlacesTests {
    private func place(_ name: String, _ latitude: Double, _ longitude: Double) -> Place {
        Place(name: name, coordinate: Coordinate(latitude: latitude, longitude: longitude), category: .custom)
    }

    @Test func keepsRealPlacesInOrderAndDropsTheRest() throws {
        let stored = [place("Cafe", 40.44, -79.99), place("Nowhere", 1e300, 1), place("Pole", 90, 180),
                      place("Off the map", 999, 0), place("Park", -33.9, 151.2)]
        let data = try JSONEncoder().encode(stored)
        #expect(RecentPlaces.decode(data) == [stored[0], stored[2], stored[4]])
    }

    @Test func unreadableDataIsAnEmptyList() {
        #expect(RecentPlaces.decode(Data("not json".utf8)).isEmpty)
    }
}
