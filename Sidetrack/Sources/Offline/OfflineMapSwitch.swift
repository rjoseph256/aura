import Foundation
import Network
import SidetrackKit
import MapboxMaps

/// Keeps `SettingsStore.usesOfflineMap` true while the phone has no network and the Pittsburgh
/// download is complete, so every map shows the one style that download covers.
enum OfflineMapSwitch {
    /// Runs until its task is cancelled. The download is looked up each time the network drops,
    /// so one finished moments earlier counts and nothing has to be remembered between launches.
    static func run(updating settings: SettingsStore) async {
        for await path in NWPathMonitor() {
            var usesOfflineMap = false
            if path.status != .satisfied { usesOfflineMap = await isPittsburghDownloaded() }
            // Only write a real change: every map re-renders when this is set.
            if settings.usesOfflineMap != usesOfflineMap { settings.usesOfflineMap = usesOfflineMap }
        }
    }

    private static func isPittsburghDownloaded() async -> Bool {
        let regionId = OfflineMapManager.regionId
        return await withCheckedContinuation { continuation in
            // `@Sendable` because the SDK calls back off the main thread (see OfflineMapManager).
            TileStore.default.allTileRegions { @Sendable result in
                let regions = (try? result.get()) ?? []
                continuation.resume(returning: regions.contains {
                    $0.id == regionId && $0.completedResourceCount >= $0.requiredResourceCount
                })
            }
        }
    }
}
