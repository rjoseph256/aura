// swiftlint:disable file_length
// The doc comments in this file are load-bearing incident history (ROH-110 frame sizing,
// ROH-167 begin-live latching, ROH-81 teardown semantics). Trimming them to fit the
// file ceiling would delete the reasons the code is shaped this way; the type- and
// function-body ceilings still apply in full.
import Foundation
import SidetrackCore

/// A membership-related notification the UI drains from `GroupRideSession.toasts`.
public enum GroupToastEvent: Equatable, Sendable {
    case joined(String)
    case left(String)
    case hostEnded
}

/// The group-ride session owner: create/join lifecycle, phase, the live tick layer,
/// and membership toasts (nameMap resolution + joined/left notifications). A
/// `.rideEnded` broadcast (or an authoritative `.connected` reconcile that reads
/// `endedAt`) is how a member's session learns the ride ended — it toasts
/// `.hostEnded` for a guest and dissolves the live layer.
@MainActor
@Observable
public final class GroupRideSession {
    public enum Phase: Equatable, Sendable {
        case idle, lobby, riding, ended, routeUnavailable, createFailed, needsDisplayName, joinFailed
    }

    public private(set) var phase: Phase = .idle
    public private(set) var isHost: Bool = false
    public private(set) var rideID: UUID?
    public private(set) var selfUserID: UUID?
    public private(set) var joinCode: JoinCode?
    public private(set) var route: Route?
    /// What sort of ride this is (ROH-114) — `nil` until a ride has been created or joined.
    ///
    /// Always the value the server **stored**, taken off the `GroupRide` that `create`/`join`
    /// returned. It is deliberately not re-derived from `route == nil` on this side: the server
    /// derives kind once, at create, and migration 0022 constrains the column to agree with the
    /// route, so a second derivation here would be a second authority that can disagree with the
    /// first (spec D1.3). The lobby names the kind from this (D5.4) and the riding container forks
    /// on it (D4.1).
    public private(set) var rideKind: GroupRide.Kind?
    public private(set) var peers: [RidePeer] = []
    public private(set) var isLive: Bool = false
    /// The rider's own position is coming back over the live channel; see `RideSession`.
    public private(set) var isOwnPositionLive = false
    /// userID -> display name, populated from `backend.roster(rideID:)`.
    public private(set) var nameMap: [UUID: String] = [:]
    /// Latched hues + resolved names + monograms, peers-minus-self (ROH-228). Surfaces LOOK
    /// UP; the single writer is `snapshotPeers(from:)`, so no peer can be visible without
    /// identity. `.memberLeft` releases the hue (see `RiderColorLatch`'s doc for the one
    /// stated exception).
    public private(set) var crewIdentity: CrewIdentity = .empty
    private var colorLatch = RiderColorLatch(paletteCount: SidetrackPalette.riderHues.count)
    /// Append-only membership notifications; the UI drains this.
    public private(set) var toasts: [GroupToastEvent] = []
    /// Why the most recent create/join attempt failed — ALONGSIDE the payload-free phase
    /// (see `EntryFailureReason`). Cleared at the top of every attempt; written immediately
    /// before the failure phase with no suspension between.
    public private(set) var entryFailureReason: EntryFailureReason?
    /// Re-entrancy latch for create/join — the `isEnding` shape (a double-tapped Try-again
    /// must not create two server-side rides).
    private var isEntering = false
    /// Set when the most recent `startRiding()` call failed server-side; cleared at the
    /// start of the next attempt. The lobby view surfaces this as a retry affordance.
    public private(set) var startFailed = false
    /// Set when the most recent `end()`/`leave()` call failed server-side. The HUD surfaces
    /// this as a retry affordance; `retryEndIfNeeded()` re-attempts without faking success.
    public private(set) var endFailed = false
    /// True from a waited-on end/leave tap (hostEnd/memberEnd) until it resolves. Drives the
    /// "Ending…" pill and disables the End control. Never set for a keep-riding leave.
    public private(set) var isEnding = false

    /// The seam the ride's `RideSessionCoordinator` publishes the rider's own position
    /// through, so peers see this rider's dot on the map. `rideSession` (the private inner
    /// live session) conforms to `GroupLocationSink`; this simply exposes it read-only for
    /// the production call site (`NavigateHUDView`) to hand to `coordinator.start(groupSink:)`.
    public var locationSink: (any GroupLocationSink)? { rideSession }

    private let backend: any GroupRideBackend
    private let transport: any RideSessionTransport
    private let displayNameProvider: @Sendable () -> String
    private let pendingLeaves: PendingLeaves
    private let cadence: LiveShareCadence
    /// How long a waited-on end/leave may hang before it's treated as a transient failure
    /// (surfaces `endFailed`). Injected (defaulted) so tests drive the timeout deterministically.
    private let endTimeout: Duration
    /// The timeout clock — injected so tests race the backend call against a controllable sleep
    /// instead of a real one.
    ///
    /// **`nil`-defaulted rather than carrying a default closure literal (ROH-110).** This is the
    /// canonical note; other sites point here.
    ///
    /// A closure written as a *default argument* is emitted as a `weak private external`
    /// (linkonce-ODR) symbol into every module that references the declaration — including the
    /// module that declares it. For an `async` closure that means two things are duplicated: the
    /// body, and the async function pointer that records how large a frame the body needs. Those
    /// copies can disagree. Here they did: 144 bytes in `SidetrackKit.build/GroupRideSession.swift.o`,
    /// 128 in each of the five test objects that called this initializer.
    ///
    /// Duplication alone is harmless — the linker keeps one of each and normally keeps a matched
    /// pair. The crash needs it to keep the size record from one object and the body from
    /// another, which is what happened in the linked test bundle: the surviving pointer said 128
    /// while the surviving body was SidetrackKit's 144-byte variant. The caller then allocates 128
    /// bytes for a frame the body writes 144 into, overrunning the task allocator's bump slab, so
    /// the next `swift_task_dealloc` fails its LIFO check and aborts the process with
    /// "freed pointer was not the last allocation".
    ///
    /// Building the closure in the initializer body emits it exactly once, in one module.
    private let sleep: @Sendable (Duration) async throws -> Void
    private let entryTimeout: Duration
    /// How often the lobby re-reads the roster so joiners appear pre-ride (ROH-227, decision 1a).
    private let lobbyPollInterval: Duration
    /// The poll's cadence clock — SEPARATE from `sleep` on purpose: `sleep` feeds `withTimeout`,
    /// whose cancelled timers are awaited, and a shared gate would broadcast those cancellations
    /// into the poll (plan-gate finding). nil-defaulted per ROH-110; see `sleep`'s note.
    private let pollSleep: @Sendable (Duration) async throws -> Void
    private var lobbyPollTask: Task<Void, Never>?
    /// True while a poll task is live. startLobbyPoll is idempotent on it: a running poll is
    /// never restarted (an interval reset on every reconcile starves the poll under flapping
    /// transport — review finding). Cleared in the same MainActor slice as loop exit; a
    /// CANCELLED exit leaves it to teardownLive, which already cleared it.
    private(set) var isLobbyPolling = false
    private var rideSession: RideSession?
    private var currentLifecycle: RideLifecycle = .foreground
    private var tickerTask: Task<Void, Never>?
    private var publisherTask: Task<Void, Never>?
    /// A test seam; the app never changes it.
    var tickInterval: Duration = .seconds(1)
    /// The event-consumption loop this session OWNS once live (so its own `ingest` — names/
    /// toasts/host-end dissolve — runs on the live stream). Torn down alongside the ticker.
    private var eventLoopTask: Task<Void, Never>?
    /// Idempotency latch for `beginLiveSession()`: the lobby `.task` and the `.riding`
    /// `.task` both call it, and it must subscribe exactly once. Reset on teardown.
    private var didBeginLive = false
    private var isRefreshingRoster = false
    public private(set) var hostID: UUID?
    /// A `startRiding()` the server hasn't confirmed yet — gates `retryStartIfNeeded()`.
    private var pendingStart = false
    /// An `end()` the server hasn't confirmed yet — gates `retryEndIfNeeded()`.
    private var pendingEnd = false
    // TODO(backoff timer): production auto-retry. Spec calls for a session-held backoff
    // Task (2s, 4s, 8s, cap 8s) started when startFailed/endFailed first sets and cancelled
    // in teardownLive, driving retryStartIfNeeded()/retryEndIfNeeded(). Deferred: a real
    // Task.sleep loop outlives a test's await points (tests finish in milliseconds, the
    // backoff would still be pending 2s+ later), which risks flaky/leaked Tasks retrying
    // against a torn-down fixture. retryStartIfNeeded()/retryEndIfNeeded() are the retry
    // primitives; today they're invoked synchronously by the UI's Retry buttons (Tasks 10/12).
    // Wiring the auto-backoff Task is a follow-up, not part of Task 8.

    /// Projects the observable `Phase` onto the three phases reconciliation reasons about;
    /// `nil` for the non-live phases (`.idle`, `.createFailed`, etc.) that don't participate.
    private var lifecyclePhase: RideLifecyclePhase? {
        switch phase {
        case .lobby: return .lobby
        case .riding: return .riding
        case .ended: return .ended
        default: return nil
        }
    }

    public init(backend: any GroupRideBackend, transport: any RideSessionTransport,
                displayNameProvider: @escaping @Sendable () -> String, cadence: LiveShareCadence = .init(),
                endTimeout: Duration = .seconds(4),
                entryTimeout: Duration = .seconds(10),
                lobbyPollInterval: Duration = .seconds(4),
                sleep: (@Sendable (Duration) async throws -> Void)? = nil,
                pollSleep: (@Sendable (Duration) async throws -> Void)? = nil,
                pendingLeaves: PendingLeaves? = nil) {
        self.backend = backend
        self.transport = transport
        self.displayNameProvider = displayNameProvider
        self.pendingLeaves = pendingLeaves ?? .shared
        self.cadence = cadence
        self.endTimeout = endTimeout
        self.entryTimeout = entryTimeout            // stored property lands in Task 4; add both
        self.lobbyPollInterval = lobbyPollInterval  // params NOW so the init is edited once
        self.sleep = sleep ?? { try await Task.sleep(for: $0) }
        self.pollSleep = pollSleep ?? { try await Task.sleep(for: $0) }
    }

    /// Called by the production call sites (the lobby `.task` and the `.riding` `.task`)
    /// once a session exists: subscribes to the live transport and OWNS the event loop so
    /// this session's `ingest` (names/toasts/host-end dissolve) runs on the live stream —
    /// `RideSession.start(roster:)` would instead spawn its own loop driving only
    /// `RideSession.ingest` (dots), so the group layer would never see names/toasts live.
    /// Idempotent (the lobby and the riding view both call it); tests may still drive
    /// `tick`/`ingest` directly for the deterministic seams.
    ///
    /// **`didBeginLive` is set before the first await on purpose — do not "fix" it.** Both
    /// call sites can be in flight at once, and latching on entry is what makes the second
    /// one return at the guard instead of opening a second subscription. Latching on success
    /// instead would let both past and subscribe twice.
    ///
    /// That placement is only safe because nothing between the latch and `startManaged` can
    /// skip the rest: `refreshRoster()` is non-throwing (it swallows the backend error with
    /// `try?` and returns `[]`), and cancellation is cooperative with no checks on this path.
    /// A failed roster fetch therefore costs display names, not the live layer —
    /// `GroupRideSessionBeginLiveTests` is the guard on that. Making `refreshRoster` throwing,
    /// or adding a cancellation check here, would turn this into a real defect: the latch
    /// would be set with no subscription, no event loop and no ticker, and every later call
    /// would return at the guard. Silent in both directions — no crew appears, and the rider
    /// publishes nothing because `tick` drives `publishIfDue`. (Investigated under ROH-167,
    /// which was filed as a live bug and closed as not one.)
    public func beginLiveSession() async {
        guard phase != .ended else { return }
        guard !didBeginLive, let session = rideSession else { return }
        didBeginLive = true

        // Populate nameMap AND capture the roster so joined-but-not-yet-moving members
        // seed presence (they show in the lobby/roster before their first position).
        let members = await refreshRoster()
        guard phase != .ended else { return }   // left or ended while the roster was loading
        let seedPeers = members.map {
            RidePeer(userID: $0.userID, displayName: $0.displayName, status: .awaiting)
        }

        let events = session.startManaged(roster: seedPeers)
        eventLoopTask = Task { [weak self] in
            for await event in events {
                await self?.ingest(event)
            }
        }
        startTicker()
        snapshotPeers(from: session)
        if phase == .lobby { startLobbyPoll() }
    }

    /// The sole time entry point. Publishes buffered own-points when due, ages silent
    /// peers, then snapshots the inner session's state into the observable stored props
    /// so SwiftUI repaints promptly rather than waiting for the next tick.
    public func tick(now: RideInstant) async {
        guard let session = rideSession else { return }
        await session.publishIfDue(now: now, lifecycle: currentLifecycle)
        judge(now: now)
    }

    /// The half of `tick` that never waits.
    private func judge(now: RideInstant) {
        guard let session = rideSession, phase != .ended else { return }
        session.stalenessTick(now: now)
        snapshotPeers(from: session)
        isLive = session.isLive
        isOwnPositionLive = session.isOwnPositionLive
    }

    /// Resolves membership toasts for a transport event, forwards it to the inner session,
    /// then snapshots peers/isLive. A `.position` from an unknown peer triggers a throttled
    /// roster refresh and (if a name resolves) a `.joined` toast; a motion-state change on an
    /// already-known peer is deliberately silent (D11). `.memberLeft` toasts `.left` for a
    /// normal member. `.rideStarted`/`.rideEnded` are optimistic lifecycle broadcasts —
    /// `.rideEnded` toasts `.hostEnded` for a guest, moves to `.ended`, and tears down the
    /// live layer. `.connected` triggers an authoritative `reconcileFromStatus()` re-read
    /// (corrects a phantom optimistic transition and re-derives host identity).
    public func ingest(_ event: TransportEvent) async {
        guard let session = rideSession else { return }
        switch event {
        case .position(let payload) where nameMap[payload.userID] == nil:
            await refreshRoster()
            if let name = nameMap[payload.userID] {
                toasts.append(.joined(name))
            }
        case .memberLeft(let id):
            colorLatch.release(id)
            toasts.append(.left(nameMap[id] ?? "Rider"))
        case .rideStarted:
            if let current = lifecyclePhase {
                applyLifecyclePhase(optimisticPhase(.started, current: current))
            }
        case .rideEnded:
            if !isHost { toasts.append(.hostEnded) }   // preserve the guest-facing "host ended" toast
            phase = .ended
            teardownLive(session)
        case .connected:
            await reconcileFromStatus()
        default:
            break
        }
        await session.ingest(event)
        snapshotPeers(from: session)
        isLive = session.isLive
        isOwnPositionLive = phase != .ended && session.isOwnPositionLive
    }

    /// Authoritative re-read used on connect and on foreground. Corrects a phantom optimistic
    /// transition and re-derives host identity (so a promoted host gains controls).
    public func reconcileFromStatus() async {
        guard let rideID, lifecyclePhase != nil,
              let status = try? await backend.rideStatus(rideID: rideID),
              // Read after the answer is in: the rider may have left while it was on its way.
              let current = lifecyclePhase, current != .ended else { return }
        hostID = status.hostID
        if let selfUserID { isHost = (status.hostID == selfUserID) }
        applyLifecyclePhase(authoritativePhase(status, current: current))
    }

    private func applyLifecyclePhase(_ next: RideLifecyclePhase) {
        switch next {
        case .lobby:
            phase = .lobby
            startLobbyPoll()
        case .riding: phase = .riding
        case .ended:
            phase = .ended
            teardownLive(rideSession)
        }
    }

    /// Merges the backend roster's display names into `nameMap` and returns the fetched
    /// members (so `beginLiveSession` can seed presence with everyone who has joined).
    /// Guarded by an in-flight flag so a burst of unknown-peer positions collapses into a
    /// single fetch; a coalesced call returns `[]` (its caller only needs the name merge,
    /// which the in-flight fetch is already doing).
    @discardableResult
    private func refreshRoster() async -> [RosterMember] {
        guard !isRefreshingRoster else { return [] }
        isRefreshingRoster = true
        defer { isRefreshingRoster = false }
        guard let rideID, let members = try? await backend.roster(rideID: rideID) else { return [] }
        for member in members {
            nameMap[member.userID] = member.displayName
        }
        return members
    }

    /// Production-only: does what `tick(now:)` does on a 1 s cadence, in two loops, so that a publish
    /// without an answer can't hold up judging who is still live. Tests never call this — they drive
    /// `tick`/`ingest` directly with injected instants.
    func startTicker() {
        let interval = tickInterval
        tickerTask = Task { [weak self] in
            // `self` is not held across the sleep, or a dropped session would never go away.
            while !Task.isCancelled, self != nil {
                self?.judge(now: .now)
                try? await Task.sleep(for: interval)
            }
        }
        publisherTask = Task { [weak self] in
            while !Task.isCancelled, self != nil {
                if let self { await self.rideSession?.publishIfDue(now: .now, lifecycle: self.currentLifecycle) }
                try? await Task.sleep(for: interval)
            }
        }
    }

    /// Single teardown path for every dissolve (host end, member leave, host-end wire
    /// signal): stops sharing and the inner session's subscription, cancels the owned event loop and
    /// ticker, and clears `didBeginLive` so a fresh session could begin again.
    private func teardownLive(_ session: RideSession?) {
        // Clear the end/leave latches so no stale chip/pending state survives a dissolve by any
        // route (host end, member leave, wire `.rideEnded`, authoritative reconcile → `.ended`).
        endFailed = false
        pendingEnd = false
        isEnding = false
        session?.stopSharing()   // cancelling the sender isn't enough: a request may still get through
        session?.stop()
        isOwnPositionLive = false
        eventLoopTask?.cancel()
        eventLoopTask = nil
        tickerTask?.cancel()
        tickerTask = nil
        publisherTask?.cancel()
        publisherTask = nil
        lobbyPollTask?.cancel()
        lobbyPollTask = nil
        isLobbyPolling = false
        didBeginLive = false
    }
}

// MARK: - Lobby roster poll & crew snapshot
extension GroupRideSession {
    /// Re-reads the roster on a cadence while the rider waits in the lobby, so a joining
    /// friend appears without a `.position` (which never flows pre-ride). Two callers reach
    /// it: `beginLiveSession` (which the lobby view's `.task` drives, covering create and
    /// join) and `applyLifecyclePhase` on an authoritative reconcile that corrects a phantom
    /// start. `create()` and `join()` write `phase = .lobby` WITHOUT calling it and rely on
    /// the view — so a future third writer of that phase must call this itself. It is
    /// deliberately not latched by `didBeginLive`; it IS idempotent on
    /// `isLobbyPolling`, so a call while a poll is already running is a no-op rather than
    /// a restart (a flapping transport that reconciles repeatedly must not keep resetting
    /// the interval — review finding: that starved the poll of ever completing one).
    /// Self-terminates on any phase exit; cancelled in `teardownLive`; idempotent with the
    /// seed because `mergeRoster` skips known members.
    private func startLobbyPoll() {
        guard !isLobbyPolling else { return }
        isLobbyPolling = true
        lobbyPollTask = Task { [weak self, pollSleep, lobbyPollInterval] in
            // `self` is not held across the sleep, as in `startTicker`.
            while !Task.isCancelled, self?.phase == .lobby {
                try? await pollSleep(lobbyPollInterval)
                guard !Task.isCancelled, let self, self.phase == .lobby else { break }
                let members = await self.refreshRoster()
                self.mergeLobbyRoster(members)
            }
            if !Task.isCancelled { self?.isLobbyPolling = false }
        }
    }

    private func mergeLobbyRoster(_ members: [RosterMember]) {
        guard phase == .lobby, let session = rideSession, !members.isEmpty else { return }
        session.mergeRoster(members.map {
            RidePeer(userID: $0.userID, displayName: $0.displayName, status: .awaiting)
        })
        snapshotPeers(from: session)
    }

    /// THE one writer for `peers` — keeps the latch and `crewIdentity` atomic with the
    /// snapshot (a fifth ad-hoc `peers =` write was the failure mode the plan gate flagged).
    private func snapshotPeers(from session: RideSession) {
        peers = session.peers
        colorLatch.latch(peerIDs: peers.map(\.userID).filter { $0 != selfUserID })
        crewIdentity = CrewIdentity.derive(peers: peers, selfUserID: selfUserID,
                                           nameMap: nameMap, colors: colorLatch.assignments)
    }
}

// MARK: - Entry & start (create / join / startRiding)
//
// Same-file extension purely for SwiftLint's `type_body_length` ceiling (the main body
// measured 232/250 before this slice), following the End / Leave extension's precedent
// below. Private stored-state access is unaffected; behavior is identical.
extension GroupRideSession {
    /// Creates a ride. `inputRoute` is nil for a destination-free ride (ROH-114); the backend
    /// then stores a genuine absence, so a joining guest gets nil rather than bytes.
    public func create(route inputRoute: Route?) async {
        guard DisplayName.normalized(displayNameProvider()) != nil else {
            phase = .needsDisplayName
            return
        }
        guard !isEntering else { return }
        isEntering = true
        defer { isEntering = false }
        entryFailureReason = nil
        phase = .idle   // a retry re-enters the loading surface
        do {
            let resolvedSelfUserID = try await withTimeout(entryTimeout, sleep: sleep) { [backend] in
                try await backend.currentUserID()
            }
            let routeData = try inputRoute.map { try JSONEncoder().encode($0) }
            let ride = try await withTimeout(entryTimeout, sleep: sleep) { [backend] in
                try await backend.createRide(route: routeData)
            }
            rideID = ride.id
            joinCode = ride.joinCode
            route = inputRoute
            rideKind = ride.kind
            hostID = ride.hostID
            selfUserID = resolvedSelfUserID
            isHost = (ride.hostID == resolvedSelfUserID)
            rideSession = RideSession(rideID: ride.id, selfUserID: resolvedSelfUserID,
                                      transport: transport, cadence: cadence)
            phase = .lobby
        } catch {
            entryFailureReason = EntryFailure.isConnectionFailure(error) ? .connectionFailed : .rejected
            phase = .createFailed
        }
    }

    public func join(code: JoinCode) async {
        guard DisplayName.normalized(displayNameProvider()) != nil else {
            phase = .needsDisplayName
            return
        }
        guard !isEntering else { return }
        isEntering = true
        defer { isEntering = false }
        entryFailureReason = nil
        phase = .idle
        // Coming back to a ride whose leave is still being retried: that retry must not land now.
        let interruptedLeave: PendingLeaves.Leave?
        do {
            interruptedLeave = try await pendingLeaves.withdraw(code: code, userID: backend.cachedUserID)
        } catch {
            entryFailureReason = .connectionFailed
            phase = .joinFailed
            return
        }
        let resolvedSelfUserID: UUID
        let joined: JoinedRide
        do {
            (resolvedSelfUserID, joined) = try await withTimeout(entryTimeout, sleep: sleep) { [backend] in
                let uid = try await backend.currentUserID()
                let ride = try await backend.joinRide(code: code)
                return (uid, ride)
            }
        } catch {
            entryFailureReason = EntryFailure.isConnectionFailure(error) ? .connectionFailed : .rejected
            phase = .joinFailed
            if let interruptedLeave { pendingLeaves.add(interruptedLeave) }
            return
        }
        // Three-way, and the two failure-looking cases must NOT be collapsed (ROH-114).
        // nil route = an open ride, by design → proceed with `route` nil.
        // Bytes that will not decode, or a route that is not on the map = a corrupt payload
        // → error out AND leave the ride.
        // Reading absence as corruption bounces every guest out of an open ride and removes
        // them server-side; reading corruption as absence turns a lost route into a silent
        // destination-free ride, which is data loss wearing a feature's clothes.
        var decodedRoute: Route?
        if let routeBytes = joined.route {
            guard let decoded = try? JSONDecoder().decode(Route.self, from: routeBytes),
                  decoded.isOnTheMap else {
                phase = .routeUnavailable
                try? await backend.leaveRide(rideID: joined.ride.id)
                return
            }
            decodedRoute = decoded
        }
        adopt(joined, route: decodedRoute, selfUserID: resolvedSelfUserID)
    }

    /// Takes on a ride the server has let this rider into.
    private func adopt(_ joined: JoinedRide, route: Route?, selfUserID: UUID) {
        rideID = joined.ride.id
        joinCode = joined.ride.joinCode
        self.route = route
        rideKind = joined.ride.kind
        hostID = joined.ride.hostID
        self.selfUserID = selfUserID
        isHost = (joined.ride.hostID == selfUserID)
        rideSession = RideSession(rideID: joined.ride.id, selfUserID: selfUserID,
                                  transport: transport, cadence: cadence)
        let status = RideLifecycleStatus(hostID: joined.ride.hostID,
                                         startedAt: joined.ride.startedAt, endedAt: joined.ride.endedAt)
        switch authoritativePhase(status, current: .lobby) {
        case .riding: phase = .riding
        default:      phase = .lobby
        }
    }

    /// Host-only: asks the backend to mark the ride started (stamps `started_at` durably),
    /// then advances to `.riding` only once the server confirms. On failure sets
    /// `startFailed` and stays in `.lobby` — the lobby view's Retry re-invokes this.
    public func startRiding() async { await attemptStart() }

    private func attemptStart() async {
        guard let rideID else { return }
        startFailed = false
        do {
            try await backend.startRide(rideID: rideID)
            guard phase != .ended else { return }
            phase = .riding
            pendingStart = false
        } catch {
            guard phase != .ended else { return }
            startFailed = true
            pendingStart = true
        }
    }

    /// Re-attempts a pending `startRiding()`. Bound to the lobby's Retry affordance (and, in
    /// production, an auto-backoff Task — see the TODO above).
    public func retryStartIfNeeded() async {
        guard pendingStart else { return }
        pendingStart = false
        await attemptStart()
    }
}

// MARK: - End / Leave lifecycle
//
// Split into a same-file extension purely to keep `GroupRideSession`'s primary body under
// SwiftLint's `type_body_length` ceiling; same-file access to the private stored state is
// unaffected. Behavior is identical to living in the main declaration.
extension GroupRideSession {
    /// Leaves the crew, whether or not the rider's own ride goes on. On this phone it is done when
    /// this returns: sharing has stopped and the live layer is gone. `PendingLeaves` tells the
    /// server, however long that takes, so a rider without signal is not still on the crew's map.
    /// The rider's own recording is not touched.
    public func leave() {
        phase = .ended
        teardownLive(rideSession)
        guard let rideID, let joinCode, let selfUserID else { return }
        pendingLeaves.add(.init(rideID: rideID, code: joinCode, userID: selfUserID, backend: backend))
    }

    /// Host only: ends the ride for everyone, without ever faking success. `.ended` is set only when
    /// the server confirms, or says the caller is no longer the host. Shows a pending state and,
    /// on a hang past `endTimeout` or any transient throw, surfaces `endFailed` (the Retry chip)
    /// while keeping the chrome.
    public func end() async {
        guard let rideID else { phase = .ended; teardownLive(rideSession); return }
        guard !isEnding else { return }
        endFailed = false
        isEnding = true
        defer { isEnding = false }
        do {
            try await withTimeout(endTimeout, sleep: sleep) { [backend] in
                try await backend.endRide(rideID: rideID)
            }
            phase = .ended
            teardownLive(rideSession)
        } catch GroupRideError.notHost, GroupRideError.notMember {
            // Already gone server-side (or a lost-response retry) — treat as success.
            phase = .ended
            teardownLive(rideSession)
        } catch {
            // TimeoutError OR any transient throw. Not if the ride has already ended out from
            // under us (a racing wire `.rideEnded` or a reconcile can flip `.ended` while we
            // were suspended — don't relatch).
            if phase != .ended {
                endFailed = true
                pendingEnd = true
            }
        }
    }

    /// Re-attempts a pending end. Bound to a Retry button (and, in production, an auto-backoff
    /// Task — see the TODO above).
    public func retryEndIfNeeded() async {
        guard pendingEnd else { return }
        pendingEnd = false
        await end()
    }
}
