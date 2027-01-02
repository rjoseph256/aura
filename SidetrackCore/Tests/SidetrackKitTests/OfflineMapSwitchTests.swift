import Foundation
import Testing
import SidetrackCore
@testable import SidetrackKit

@MainActor
struct OfflineMapSwitchTests {
    /// Runs the switch against a hand-fed network signal. Waits listed in `blocked` never end on
    /// their own; the rest end at once.
    @MainActor
    private final class Harness {
        let settings = SettingsStore(defaults: UserDefaults(suiteName: "OfflineMapSwitchTests-\(UUID().uuidString)")!)
        var isDownloaded = true
        var blocked: Set<Duration> = []
        private(set) var waits: [Duration] = []
        private(set) var lookups = 0
        private let network = AsyncStream<Bool>.makeStream()
        private var task: Task<Void, Never>?

        func start() {
            task = Task {
                await OfflineMapSwitch.run(
                    online: network.stream, settings: settings,
                    isDownloaded: { self.lookups += 1; return self.isDownloaded },
                    wait: { duration in
                        self.waits.append(duration)
                        if self.blocked.contains(duration) { try? await Task.sleep(for: .seconds(600)) }
                    })
            }
        }

        /// Feeds one signal, waits until the switch has acted on it, then lets what follows run.
        /// Polls against a deadline because the stream hops off the main actor and back.
        func send(_ isOnline: Bool, startsWait: Bool = true) async {
            let expected = waits.count + (startsWait ? 1 : 0)
            network.continuation.yield(isOnline)
            let deadline = ContinuousClock.now + .seconds(5)
            while waits.count < expected, ContinuousClock.now < deadline {
                try? await Task.sleep(for: .milliseconds(1))
            }
            #expect(waits.count == expected)
            try? await Task.sleep(for: .milliseconds(50))
        }

        func stop() { task?.cancel() }
    }

    @Test func openingTheAppOfflineSwitchesWithoutWaiting() async {
        let harness = Harness()
        harness.start()
        defer { harness.stop() }
        await harness.send(false)
        #expect(harness.settings.usesOfflineMap)
        #expect(harness.waits == [.zero])
    }

    @Test func losingSignalSwitchesAndItsReturnSwitchesBack() async {
        let harness = Harness()
        harness.start()
        defer { harness.stop() }
        await harness.send(true)
        #expect(!harness.settings.usesOfflineMap)
        await harness.send(false)
        #expect(harness.settings.usesOfflineMap)
        await harness.send(true)
        #expect(!harness.settings.usesOfflineMap)
        #expect(harness.waits == [.zero, .seconds(5), .seconds(30)])
    }

    @Test func withoutACompleteDownloadNothingChanges() async {
        let harness = Harness()
        harness.isDownloaded = false
        harness.start()
        defer { harness.stop() }
        await harness.send(true)
        await harness.send(false)
        #expect(harness.lookups == 1)
        #expect(!harness.settings.usesOfflineMap)
    }

    @Test func aBriefDropChangesNothing() async {
        let harness = Harness()
        harness.blocked = [OfflineMapSwitch.offlineWait]
        harness.start()
        defer { harness.stop() }
        await harness.send(true)
        await harness.send(false)
        await harness.send(true)
        #expect(harness.lookups == 0)
        #expect(!harness.settings.usesOfflineMap)
    }

    @Test func aSignalThatComesAndGoesKeepsTheOfflineMap() async {
        let harness = Harness()
        harness.blocked = [OfflineMapSwitch.onlineWait]
        harness.start()
        defer { harness.stop() }
        await harness.send(false)
        for _ in 0..<3 {
            await harness.send(true)
            #expect(harness.settings.usesOfflineMap)
            await harness.send(false)
            #expect(harness.settings.usesOfflineMap)
        }
    }

    @Test func repeatedReportsDoNotRestartTheWait() async {
        let harness = Harness()
        harness.blocked = [OfflineMapSwitch.onlineWait]
        harness.start()
        defer { harness.stop() }
        await harness.send(false)
        await harness.send(true)
        await harness.send(true, startsWait: false)
        #expect(harness.waits == [.zero, OfflineMapSwitch.onlineWait])
    }

    @Test func areaCoversOnlyWhatIsWhollyInside() {
        let area = OfflineMapArea.pittsburgh
        let inside = Coordinate(latitude: 40.4406, longitude: -79.9959)
        let east = Coordinate(latitude: 40.48, longitude: -79.76)
        let north = Coordinate(latitude: 40.60, longitude: -80.0)
        #expect(area.covers([inside, area.southWest, area.northEast]))
        #expect(!area.covers([inside, east]))
        #expect(!area.covers([north]))
        #expect(!area.covers([]))
    }

    @Test func aDownloadThatNeverStartedIsNotComplete() {
        #expect(OfflineMapSwitch.isComplete(completed: 12, required: 12))
        #expect(!OfflineMapSwitch.isComplete(completed: 11, required: 12))
        #expect(!OfflineMapSwitch.isComplete(completed: 0, required: 0))
    }

    @Test func lastCoordinateSkipsAnEmptyRunAfterAPause() {
        let point = TrackPoint(coordinate: Coordinate(latitude: 40.44, longitude: -79.99),
                               elevation: nil, timestamp: Date())
        #expect([RideSegment(points: [point]), RideSegment(points: [])].lastCoordinate == point.coordinate)
        #expect([RideSegment]().lastCoordinate == nil)
    }
}
