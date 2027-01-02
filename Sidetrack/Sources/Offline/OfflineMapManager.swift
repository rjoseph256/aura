import Foundation
import CoreLocation
import MapboxMaps
import SidetrackKit

/// Downloads a Pittsburgh tile region (dark style, z10–16) for offline display.
@MainActor
final class OfflineMapManager: ObservableObject {
    enum Phase: Equatable { case idle, downloading, finished, failed(String) }

    @Published var phase: Phase = .idle
    @Published var progress: Double = 0   // 0...1

    // The box comes from the package, so the download and the offline switch cannot disagree.
    static let sw = CLLocationCoordinate2D(latitude: OfflineMapArea.pittsburgh.southWest.latitude,
                                           longitude: OfflineMapArea.pittsburgh.southWest.longitude)
    static let ne = CLLocationCoordinate2D(latitude: OfflineMapArea.pittsburgh.northEast.latitude,
                                           longitude: OfflineMapArea.pittsburgh.northEast.longitude)

    private let tileStore = TileStore.default
    private let offlineManager = OfflineManager()
    private var download: Cancelable?
    static let regionId = "aura.pittsburgh"

    func downloadPittsburgh() {
        guard phase != .downloading else { return }
        phase = .downloading
        progress = 0

        // Closed bbox ring: SW → SE → NE → NW → SW
        let ring = [
            Self.sw,
            CLLocationCoordinate2D(latitude: Self.sw.latitude, longitude: Self.ne.longitude),
            Self.ne,
            CLLocationCoordinate2D(latitude: Self.ne.latitude, longitude: Self.sw.longitude),
            Self.sw
        ]
        let geometry = Geometry.polygon(Polygon([ring]))

        let descriptor = offlineManager.createTilesetDescriptor(
            for: TilesetDescriptorOptions(styleURI: .dark, zoomRange: 10...16, tilesets: nil))

        guard let loadOptions = TileRegionLoadOptions(
            geometry: geometry, descriptors: [descriptor], acceptExpired: true) else {
            phase = .failed("Could not build tile region load options")
            return
        }

        // The SDK calls these closures off the main thread. `@Sendable` stops them inheriting
        // this class's main-actor isolation, which Swift 6 enforces with a crash at runtime.
        download = tileStore.loadTileRegion(
            forId: Self.regionId,
            loadOptions: loadOptions,
            progress: { @Sendable [weak self] progress in
                let fraction = progress.requiredResourceCount > 0
                    ? Double(progress.completedResourceCount) / Double(progress.requiredResourceCount) : 0
                Task { @MainActor [weak self] in self?.progress = min(max(fraction, 0), 1) }
            },
            completion: { @Sendable [weak self] result in
                let failure: String?
                switch result {
                case .success: failure = nil
                case .failure(let error): failure = error.localizedDescription
                }
                Task { @MainActor [weak self] in self?.tilesEnded(failure: failure) }
            })
    }

    /// The tiles are in; fetch the dark style. `OfflineMapSwitch` needs both, so the screen must
    /// not say "Downloaded" until both are here.
    private func tilesEnded(failure: String?) {
        guard phase == .downloading else { return }   // cancelled meanwhile
        if let failure { phase = .failed(failure); return }
        progress = 1
        guard let options = StylePackLoadOptions(glyphsRasterizationMode: .ideographsRasterizedLocally) else {
            phase = .failed("Could not build style pack load options")
            return
        }
        download = offlineManager.loadStylePack(for: .dark, loadOptions: options, completion: { @Sendable [weak self] result in
            let failure: String?
            switch result {
            case .success: failure = nil
            case .failure(let error): failure = error.localizedDescription
            }
            Task { @MainActor [weak self] in
                guard let self, self.phase == .downloading else { return }
                self.phase = failure.map { .failed($0) } ?? .finished
            }
        })
    }

    /// Cancels an in-flight download so the manager isn't kept alive by the tile store
    /// after its view goes away. Safe to call when idle.
    func cancel() {
        download?.cancel()
        download = nil
        if phase == .downloading { phase = .idle }
    }
}
