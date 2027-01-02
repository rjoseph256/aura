import Foundation
import Observation
import SidetrackCore

/// Holds the candidate gem set (loaded once, with one retry if the live source failed) and, as
/// the rider moves, republishes the ambient pins plus the active layer: at most one self-dismissing peek card / haptic per approach.
/// Suppressed while a group ride is active. Solo by construction (see RideHUDView).
@MainActor
@Observable
public final class GemDiscoveryStore {
    public private(set) var visiblePins: [Gem] = []
    public private(set) var activeCard: Gem?
    public private(set) var seenIDs: Set<String> = []
    public private(set) var riderCoordinate: Coordinate?
    public var selectedGem: Gem?
    public var isSuppressed = false {
        didSet { if isSuppressed { visiblePins = []; activeCard = nil } }
    }
    /// Consulted synchronously on the main actor each `update(at:)`. Wired by the HUD to
    /// `{ coordinator.isDetouring }`. While true, the active peek card + Tier-3 gem haptic are
    /// suppressed (turn cues own the cockpit) but pins still render and seen-state is recorded (R7).
    public var detourActive: () -> Bool = { false }

    private let provider: any GemProviding
    private let engine: GemDiscoveryEngine
    private let seen: any SeenGemStoring
    private let haptics: any GemHapticPlaying
    private var candidates: [Gem] = []
    private var state = DiscoveryState()
    private var didLoad = false
    private var liveRetry = LiveRetry.none
    /// The one-time initial load, exposed so callers/tests can await it deterministically.
    public private(set) var loadTask: Task<Void, Never>?
    /// The ride's single live retry, exposed for the same reason.
    public private(set) var retryTask: Task<Void, Never>?

    /// How long after a failed live lookup to try again.
    static let liveRetryDelay: TimeInterval = 60

    private enum LiveRetry {
        case none              // not needed, or already spent
        case failed            // the wait starts at the next location update
        case due(at: Date)
    }

    public init(provider: any GemProviding, engine: GemDiscoveryEngine = .init(),
                seen: any SeenGemStoring, haptics: any GemHapticPlaying) {
        self.provider = provider
        self.engine = engine
        self.seen = seen
        self.haptics = haptics
    }

    /// Loads the candidate set for the current rider coordinate. A no-op until the first
    /// fix — coordinate-filtering providers (live/personal) must never be queried at (0,0).
    /// Fired once from `update(at:now:)`; `now` is captured at fire-time and threaded in.
    public func load(at now: Date) async {
        guard let origin = riderCoordinate else { return }
        let lookup = await provider.lookup(near: origin)
        candidates = lookup.gems
        if lookup.liveFailed { liveRetry = .failed }
        seenIDs = seen.seenGemIDs()
        state = DiscoveryState(seenBefore: seenIDs)
        evaluate(at: origin, now: now, detouring: detourActive())
    }

    public func update(at coordinate: Coordinate, now: Date) {
        riderCoordinate = coordinate
        let detouring = detourActive()   // snapshot ONCE at entry — no mid-update re-entrancy flip
        if !didLoad {
            didLoad = true
            loadTask = Task { [now] in await load(at: now) }   // capture now at fire-time
        }
        retryLiveIfDue(at: coordinate, now: now)
        evaluate(at: coordinate, now: now, detouring: detouring)
    }

    /// The wait is timed from the first update after the failure, not from the load's `now`: a
    /// ride's first fix can carry an old timestamp, which would make the retry due at once.
    private func retryLiveIfDue(at coordinate: Coordinate, now: Date) {
        switch liveRetry {
        case .none:
            break
        case .failed:
            liveRetry = .due(at: now.addingTimeInterval(Self.liveRetryDelay))
        case .due(let date) where now >= date:
            liveRetry = .none
            // Only swaps the candidates; the next update shows them. `load` would reset `state`
            // (and the gap between cards), and could raise a card after the ride has ended.
            retryTask = Task {
                if let merged = await provider.retryLive(near: coordinate, addingTo: candidates) {
                    candidates = merged
                }
            }
        case .due:
            break
        }
    }

    private func evaluate(at coordinate: Coordinate, now: Date, detouring: Bool) {
        guard !isSuppressed else { visiblePins = []; activeCard = nil; return }
        let decision = engine.decide(from: candidates, at: coordinate, now: now, state: &state)
        visiblePins = decision.visiblePins
        if let gem = decision.activeSurfacing {
            seenIDs.insert(gem.id)
            seen.markSeen(gem.id, at: now)
            if !detouring {
                activeCard = gem
                if gem.tier == .cardHaptic { haptics.playGemSurfaced() }
            }
        }
    }

    public func dismissActiveCard() { activeCard = nil }
    public func select(_ gem: Gem) { selectedGem = gem }
    public func clearSelection() { selectedGem = nil }
}

extension GemDiscoveryStore: RideDiscoverySink {
    public func rideDidUpdateLocation(_ point: TrackPoint) {
        update(at: point.coordinate, now: point.timestamp)
    }
}
