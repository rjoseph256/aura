import Foundation
import SidetrackCore

/// OSM Overpass live feed. Pure URLSession (no Mapbox), so it lives in SidetrackKit and is
/// unit-testable. Any failure — offline, non-200, decode error, Overpass error remark — yields no
/// gems and sets `GemLookup.liveFailed`; discovery silently falls back to curated + personal.
/// Failures are never cached. Live gems are photoless and ≤ Tier 2.
///
/// Region-cached: results for a given cell are reused for `stalenessSeconds` (see
/// `GemRegionCache`) so a ride only pays for one Overpass round trip per region, not one
/// per `gems(near:)` call. `GemDiscoveryStore` loads once per ride, plus one retry if that load
/// failed, so v1 behavior is "live POIs fetched at ride start" — refetching
/// as the rider moves into a new region within the same ride is a future enhancement.
public struct LiveGemProvider: GemProviding {
    private let session: URLSession
    private let radiusMeters: Double
    private let endpoint: URL
    private let cache: GemRegionCache
    private let now: @Sendable () -> Date

    public init(session: URLSession = .shared, radiusMeters: Double = 1500,
                endpoint: URL = OSMOverpass.defaultEndpoint,
                cache: GemRegionCache = GemRegionCache(),
                now: @escaping @Sendable () -> Date = Date.init) {
        self.session = session
        self.radiusMeters = radiusMeters
        self.endpoint = endpoint
        self.cache = cache
        self.now = now
    }

    public func gems(near coordinate: Coordinate) async -> [Gem] {
        await lookup(near: coordinate).gems
    }

    public func lookup(near coordinate: Coordinate) async -> GemLookup {
        let gems = await cache.gems(near: coordinate, now: now()) {
            let request = OSMOverpass.request(near: coordinate, radiusMeters: radiusMeters, endpoint: endpoint)
            guard let (data, response) = try? await session.data(for: request),
                  let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  let elements = OSMOverpass.elements(from: data) else {
                return nil   // failed, not "no gems here" — the cache must not keep it
            }
            return elements.compactMap {
                OSMGemMapping.gem(id: $0.id, name: $0.name, coordinate: $0.coordinate, tags: $0.tags)
            }
        }
        return GemLookup(gems: gems ?? [], liveFailed: gems == nil)
    }
}
