import Testing
import Foundation
@testable import SidetrackCore

@Test func weatherConditionIncludesUnknownFallback() {
    #expect(SidetrackWeatherCondition.allCases.contains(.unknown))
    #expect(SidetrackWeatherCondition.allCases.count == 16)
}

@Test func weatherSnapshotStoresValues() {
    let snap = WeatherSnapshot(
        temperature: Measurement(value: 22, unit: .celsius),
        condition: .clear,
        asOf: Date(timeIntervalSince1970: 1_000),
        coordinate: Coordinate(latitude: 40.44, longitude: -79.99))
    #expect(snap.condition == .clear)
    #expect(snap.temperature.value == 22)
    #expect(snap.coordinate.latitude == 40.44)
}
