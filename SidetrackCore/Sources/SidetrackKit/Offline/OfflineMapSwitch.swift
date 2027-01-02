/// Decides when maps may use the offline download, and keeps `SettingsStore.usesOfflineMap` in
/// step. The app supplies the network signal and the lookup of what is on the phone.
@MainActor
public enum OfflineMapSwitch {
    /// How long the network must be gone before switching, so a brief drop changes nothing.
    static let offlineWait: Duration = .seconds(5)
    /// How long it must be back before returning to the rider's style. Longer, because each
    /// switch reloads the map and its route line, and the offline map is the one that works
    /// while a weak signal comes and goes.
    static let onlineWait: Duration = .seconds(30)

    /// Runs until its task is cancelled or `online` ends. The first value applies at once: an app
    /// opened offline has no working map to protect.
    public static func run(online: AsyncStream<Bool>, settings: SettingsStore,
                           isDownloaded: @escaping @MainActor () async -> Bool,
                           wait: @escaping @MainActor (Duration) async -> Void) async {
        var current: Bool?
        var pending: Task<Void, Never>?
        // Repeats of the same answer are skipped, so they cannot restart a wait in progress.
        for await isOnline in online where isOnline != current {
            let delay: Duration = current == nil ? .zero : (isOnline ? onlineWait : offlineWait)
            current = isOnline
            pending?.cancel()
            pending = Task {
                await wait(delay)
                guard !Task.isCancelled else { return }
                // Looked up on each drop, so a download finished moments earlier counts.
                var usesOfflineMap = false
                if !isOnline { usesOfflineMap = await isDownloaded() }
                // Only write a real change: every map re-renders when this is set.
                guard !Task.isCancelled, settings.usesOfflineMap != usesOfflineMap else { return }
                settings.usesOfflineMap = usesOfflineMap
            }
        }
        pending?.cancel()
    }

    /// Whether a Mapbox download has everything it needs. One that failed before it learned what
    /// it needs reports 0 of 0, which is not complete.
    nonisolated public static func isComplete(completed: UInt64, required: UInt64) -> Bool {
        required > 0 && completed >= required
    }
}
