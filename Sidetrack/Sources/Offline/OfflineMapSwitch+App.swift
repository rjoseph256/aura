import Foundation
import Network
import SidetrackKit
import MapboxMaps

/// The app's half of `OfflineMapSwitch`: the real network signal and the Mapbox lookups.
extension OfflineMapSwitch {
    private static let offlineManager = OfflineManager()

    static func run(updating settings: SettingsStore) async {
        await run(online: networkUpdates(), settings: settings,
                  isDownloaded: {
                      // Both: the tiles draw nothing without the style, which downloads separately.
                      guard await isPittsburghDownloaded() else { return false }
                      return await isDarkStyleDownloaded()
                  },
                  wait: { try? await Task.sleep(for: $0) })
    }

    private static func networkUpdates() -> AsyncStream<Bool> {
        #if DEBUG
        if let seconds = SimulatedRideConfig.currentSimulatedOfflineDelay { return simulatedDrop(after: seconds) }
        #endif
        return AsyncStream { continuation in
            let monitor = NWPathMonitor()
            monitor.pathUpdateHandler = { @Sendable path in continuation.yield(path.status == .satisfied) }
            continuation.onTermination = { @Sendable _ in monitor.cancel() }
            monitor.start(queue: .global(qos: .utility))
        }
    }

    // The SDK calls both completions off the main thread, so they are `@Sendable`
    // (see OfflineMapManager).

    private static func isPittsburghDownloaded() async -> Bool {
        await withCheckedContinuation { continuation in
            TileStore.default.tileRegion(forId: OfflineMapManager.regionId) { @Sendable result in
                let region = try? result.get()
                continuation.resume(returning: region.map {
                    isComplete(completed: $0.completedResourceCount, required: $0.requiredResourceCount)
                } ?? false)
            }
        }
    }

    private static func isDarkStyleDownloaded() async -> Bool {
        await withCheckedContinuation { continuation in
            offlineManager.stylePack(for: .dark) { @Sendable result in
                let pack = try? result.get()
                continuation.resume(returning: pack.map {
                    isComplete(completed: $0.completedResourceCount, required: $0.requiredResourceCount)
                } ?? false)
            }
        }
    }

    #if DEBUG
    /// Stands in for airplane mode in the simulator, which shares the Mac's network.
    private static func simulatedDrop(after seconds: Double) -> AsyncStream<Bool> {
        AsyncStream { continuation in
            continuation.yield(true)
            let task = Task {
                try? await Task.sleep(for: .seconds(seconds))
                continuation.yield(false)
            }
            continuation.onTermination = { @Sendable _ in task.cancel() }
        }
    }
    #endif
}
