import Testing
import Foundation
import SidetrackCore
@testable import SidetrackKit

@MainActor
struct MapStyleDefaultTests {
    private let downtown = Coordinate(latitude: 40.4406, longitude: -79.9959)
    /// East of the downloaded box.
    private let oakmont = Coordinate(latitude: 40.48, longitude: -79.76)

    private func emptyDefaults() -> UserDefaults {
        // A unique suite name yields a fresh, empty domain — no removal needed.
        UserDefaults(suiteName: "MapStyleDefaultTests-\(UUID().uuidString)")!
    }

    @Test func defaultsToTerrainWhenNothingStored() {
        #expect(SettingsStore(defaults: emptyDefaults()).mapStyle == .terrain)
    }

    @Test func keepsAnExplicitStoredChoice() {
        let d = emptyDefaults()
        d.set("dark", forKey: "mapStyle")
        #expect(SettingsStore(defaults: d).mapStyle == .dark)
        d.set("standard", forKey: "mapStyle")
        #expect(SettingsStore(defaults: d).mapStyle == .standard)
    }

    @Test func unknownStoredValueFallsBackToTerrain() {
        let d = emptyDefaults()
        d.set("bogus", forKey: "mapStyle")
        #expect(SettingsStore(defaults: d).mapStyle == .terrain)
    }

    @Test func terrainRoundTripsThroughRawValue() {
        #expect(MapStyle(rawValue: "auraTerrain") == .terrain)
        #expect(MapStyle.terrain.rawValue == "auraTerrain")
    }

    @Test func offlineMapShowsDarkWithoutChangingTheSavedChoice() {
        let d = emptyDefaults()
        let fake = FakeKeyValueStore()
        let store = SettingsStore(defaults: d, sync: fake)
        store.mapStyle = .standard
        store.usesOfflineMap = true
        #expect(store.displayedMapStyle(showing: [downtown]) == .dark)
        #expect(store.displayedMapStyle(showing: [downtown, oakmont]) == .standard)
        #expect(store.mapStyle == .standard)
        #expect(d.string(forKey: "mapStyle") == "standard")
        #expect(fake.string(forKey: "mapStyle") == "standard")
        store.usesOfflineMap = false
        #expect(store.displayedMapStyle(showing: [downtown]) == .standard)
    }

    @Test func remoteTerrainAppliesThroughTheSyncPath() {
        let fake = FakeKeyValueStore()
        let store = SettingsStore(defaults: emptyDefaults(), sync: fake)
        store.mapStyle = .dark                       // local diverges from the new default
        fake.seed("auraTerrain", forKey: "mapStyle") // a peer switched to terrain
        let changed = store.applyRemoteChange(KeyValueChange(keys: ["mapStyle"], reason: .server))
        #expect(store.mapStyle == .terrain)
        #expect(changed == ["mapStyle"])
    }
}
