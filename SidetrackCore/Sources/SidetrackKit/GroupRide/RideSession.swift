import Foundation
import SidetrackCore

/// The point handoff from the ride's single location stream into the group session.
/// `RideSessionCoordinator` (the sole stream owner) pushes points here; the session
/// never opens its own location stream (AsyncStream is single-consumer).
///
/// `progressMeters` is optional so a paused rider can say "I have no new progress" rather than
/// republishing a number that is no longer being computed; `nil` means unchanged.
///
/// **This does not yet change anything the crew sees.** `LivePositionPayload.progressMeters` is
/// non-optional, so the session fills the gap with the last value it published — the same bytes
/// a frozen reading would produce. So the contradiction spec D7 describes (the roster reporting
/// a rider ever further behind while their dot sits at the front) is still fully reachable for a
/// paused rider who moves. Closing it needs `paused` on the wire, which is Slice C. What this
/// buys now is the shape: the one place that decides what a stopped rider publishes.
@MainActor
public protocol GroupLocationSink: AnyObject {
    func locationDidUpdate(coordinate: Coordinate, progressMeters: Double?, speed: Double, at: Date)
}

/// The live group session: owns the receiver-side `LivePresenceState` and the local
/// outbox, consumes transport events, and publishes the rider's own points on a cadence.
/// Thin by design — all logic lives in the pure SidetrackCore types. Time is injected via
/// `publishIfDue(now:)` / `stalenessTick(now:)` (the owner's ticker supplies it), so the
/// session contains no `Date()` and no `Task.sleep`.
///
/// Those two take a `RideInstant` rather than a `Date` because the publish cadence is measured on
/// its monotonic half (ROH-151). The owner reads the clock **once** per tick and hands the same
/// instant to both, matching `RideSessionCoordinator`'s ticker.
///
/// **Presence staleness is still wall-clock, and still compares against a wire timestamp**
/// (`stalenessTick` -> `LivePresenceState.tick` -> `RidePeer.lastUpdate`, which is the publishing
/// device's `recordedAt`). That is ROH-148, deliberately left open here: the review of this change
/// established it cannot be fixed by swapping clocks, because a snapshot row's age has no
/// clock-proof client-side answer. See ROH-152.
@MainActor
public final class RideSession: GroupLocationSink {
    private let rideID: UUID
    private let selfUserID: UUID
    private let transport: any RideSessionTransport
    private let cadence: LiveShareCadence
    private let classifier: MotionClassifier

    private var presence: LivePresenceState
    private var outbox = PointOutbox()
    private var subscription: (any RideLiveSubscription)?
    private var eventTask: Task<Void, Never>?

    private var speedSamples: [SpeedSample] = []
    private var ownMotion: MotionState = .moving
    /// The monotonic reading at the last successful drain, or `nil` if nothing has gone out yet
    /// (ROH-151). Not a `Date`: subtracting two wall stamps let a backward NTP step drive the
    /// interval negative, which silenced the rider's dot on everyone else's map for the width of
    /// the step.
    private var lastPublish: TimeInterval?
    /// Most recent progress the rider published. Held across a pause, when the coordinator
    /// sends `nil` progress (see `GroupLocationSink`).
    private var lastProgressMeters: Double = 0

    /// The server refuses a larger batch (`record_track_points`, migration 0012).
    static let maxPointsPerPublish = 200

    /// Set for good once the rider has left. The ride screen keeps feeding this sink while the
    /// rider rides on alone, so the stop has to be here and not in whoever drives the ticks.
    private var hasStoppedSharing = false

    /// Live-sharing health, for a non-fatal "unavailable" surface (SP3 reads it).
    public private(set) var isLive = false

    /// The rider's own position came back from the server over the live channel a moment ago, so it is
    /// reaching the crew. A snapshot doesn't count: that is a database read, not the channel.
    public private(set) var isOwnPositionLive = false
    /// When the newest own position that came back since the last tick was recorded, by this phone's clock.
    private var ownPositionCameBack: Date?
    /// Monotonic, like `lastPublish`.
    private var ownPositionLastBack: TimeInterval?

    public init(rideID: UUID, selfUserID: UUID, transport: any RideSessionTransport,
                cadence: LiveShareCadence = .init()) {
        self.rideID = rideID
        self.selfUserID = selfUserID
        self.transport = transport
        self.cadence = cadence
        self.classifier = MotionClassifier(stoppedSpeed: cadence.stoppedSpeed,
                                           stoppedDuration: cadence.stoppedDuration)
        self.presence = LivePresenceState(roster: [], droppedTimeout: cadence.droppedTimeout)
    }

    public var peers: [RidePeer] { presence.peers }

    public func start(roster: [RidePeer]) async {
        presence = LivePresenceState(roster: roster, droppedTimeout: cadence.droppedTimeout)
        let sub = transport.liveSubscription(rideID: rideID)
        subscription = sub
        eventTask = Task { [weak self] in
            for await event in sub.events {
                await self?.ingest(event)
            }
        }
    }

    /// Like `start(roster:)`, but does NOT spawn the internal event loop — it seeds the
    /// roster, opens the subscription (stored so `stop()` still cancels it), and hands the
    /// event stream back to the caller. `GroupRideSession` uses this so IT owns the loop
    /// and its own `ingest` (names/toasts/host-end dissolve) runs on the live stream,
    /// rather than only `RideSession.ingest` (dots) as with `start(roster:)`.
    public func startManaged(roster: [RidePeer]) -> AsyncStream<TransportEvent> {
        presence = LivePresenceState(roster: roster, droppedTimeout: cadence.droppedTimeout)
        let sub = transport.liveSubscription(rideID: rideID)
        subscription = sub
        return sub.events
    }

    /// The lobby poll's merge seam (ROH-227): newly-joined members appear in presence with
    /// status `.awaiting`, exactly as the seed roster would have carried them.
    public func mergeRoster(_ members: [RidePeer]) {
        presence.merge(roster: members)
    }

    /// The deterministic event seam. The production event task and the tests both call
    /// this; tests call it directly so event handling needs no `Task.sleep` to settle.
    public func ingest(_ event: TransportEvent) async {
        switch event {
        case .position(let payload):
            presence.apply(payload, now: payload.recordedAt)
            if payload.userID == selfUserID, payload.isOnTheMap { ownPositionCameBack = payload.recordedAt }
        case .memberLeft(let userID):
            presence.remove(userID: userID)
            if userID == selfUserID { forgetOwnPosition() }   // left on another device
        case .connected:
            isLive = true
            await reseed()
        case .disconnected:
            isLive = false
            forgetOwnPosition()
        case .rideStarted, .rideEnded:
            // Lifecycle reconciliation lands in a later task (optimisticPhase/
            // authoritativePhase wiring); this session doesn't track lifecycle phase yet.
            break
        }
    }

    private func reseed() async {
        guard let rows = try? await transport.snapshot(rideID: rideID) else { return }
        for row in rows { presence.apply(row, now: row.recordedAt) }
    }

    // MARK: GroupLocationSink

    public func locationDidUpdate(coordinate: Coordinate, progressMeters: Double?,
                                  speed: Double, at: Date) {
        guard !hasStoppedSharing else { return }
        speedSamples.append(SpeedSample(speed: speed, at: at))
        let cutoff = at.addingTimeInterval(-cadence.stoppedDuration * 2)
        speedSamples.removeAll { $0.at < cutoff }
        ownMotion = classifier.classify(speedSamples, now: at)
        // The wire payload has to carry a number, so a paused rider's last published progress
        // is held rather than reset — they have not moved backwards, they have stopped moving.
        if let progressMeters { lastProgressMeters = progressMeters }
        outbox.add(LivePositionPayload(userID: selfUserID, coordinate: coordinate,
                                       progressMeters: lastProgressMeters, recordedAt: at,
                                       motionState: ownMotion))
    }

    /// Called by the owner's ticker. Publishes the buffered own-points when the cadence
    /// interval (for the current motion + lifecycle) has elapsed.
    public func publishIfDue(now instant: RideInstant, lifecycle: RideLifecycle) async {
        guard !outbox.isEmpty else { return }
        let now = instant.monotonicSeconds
        // Duration -> seconds WITHOUT truncation. `.components.seconds` is whole seconds
        // only, so a sub-second foregroundInterval (the spec's "lowerable to ~1s") would
        // otherwise collapse to 0 and defeat the throttle.
        let c = cadence.interval(for: ownMotion, lifecycle: lifecycle).components
        let interval = Double(c.seconds) + Double(c.attoseconds) / 1e18
        if let lastPublish, now - lastPublish < interval { return }
        var unsent = outbox.drain()[...]
        lastPublish = now
        // After a gap in signal there can be more waiting than the server takes at once. Oldest
        // first, so the crew ends up with the newest position.
        while !unsent.isEmpty {
            let batch = unsent.prefix(Self.maxPointsPerPublish)
            do {
                try await transport.publish(rideID: rideID, points: Array(batch))
            } catch {
                // Re-buffer on failure; the next due tick retries. Not if the rider left meanwhile.
                if !hasStoppedSharing { outbox.restore(unsent) }
                return
            }
            guard !hasStoppedSharing else { return }
            unsent = unsent.dropFirst(batch.count)
        }
    }

    /// Called by the owner's ticker to age silent peers to `dropped`.
    /// The rider's own position is judged by the same limit.
    public func stalenessTick(now instant: RideInstant) {
        presence.tick(now: instant.date)
        // After a gap the oldest waiting points go out first; those say nothing about now.
        if let recordedAt = ownPositionCameBack,
           instant.date.timeIntervalSince(recordedAt) <= cadence.droppedTimeout {
            ownPositionLastBack = instant.monotonicSeconds
        }
        ownPositionCameBack = nil
        isOwnPositionLive = ownPositionLastBack.map {
            isLive && instant.monotonicSeconds - $0 <= cadence.droppedTimeout
        } ?? false
    }

    private func forgetOwnPosition() {
        ownPositionCameBack = nil
        ownPositionLastBack = nil
        isOwnPositionLive = false
    }

    /// Nothing more of this rider's goes out, including points still waiting. Not reversible:
    /// joining again makes a new session.
    public func stopSharing() {
        hasStoppedSharing = true
        _ = outbox.drain()
    }

    public func stop() {
        eventTask?.cancel(); eventTask = nil
        subscription?.cancel(); subscription = nil
        isLive = false
        forgetOwnPosition()
    }
}
