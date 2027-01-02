import Testing
import SidetrackCore

struct CoordinateRangeTests {
    @Test func onlyRealPlacesAreOnEarth() {
        #expect(Coordinate(latitude: 40.44, longitude: -79.99).isOnEarth)
        #expect(Coordinate(latitude: 90, longitude: -180).isOnEarth)
        #expect(!Coordinate(latitude: 90.01, longitude: 0).isOnEarth)
        #expect(!Coordinate(latitude: 0, longitude: 180.01).isOnEarth)
        #expect(!Coordinate(latitude: .nan, longitude: 0).isOnEarth)
        #expect(!Coordinate(latitude: 0, longitude: -.infinity).isOnEarth)
    }

    @Test(arguments: [1e300, -1e300, .infinity, -.infinity, .nan])
    func savedPlaceKeyIsDistinctOutsideTheMap(value: Double) {
        let odd = SavedPlaceKey(Coordinate(latitude: value, longitude: value))
        #expect(odd != SavedPlaceKey(Coordinate(latitude: 40.44, longitude: -79.99)))
    }

    @Test func savedPlaceKeyStillBucketsAtFiveDecimals() {
        let key = SavedPlaceKey(Coordinate(latitude: 40.440601, longitude: -79.995904))
        #expect(key.latE5 == 4_044_060)
        #expect(key.lonE5 == -7_999_590)
    }
}
