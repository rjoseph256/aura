import Testing
import Foundation
import SidetrackCore
@testable import SidetrackKit

/// Leaving a crew takes effect on the phone at once; telling the server is retried behind it.
@MainActor
struct GroupRideLeaveTests {
    @MainActor private struct Guest {
        let session: GroupRideSession
        let backend: InMemoryGroupRideBackend
        let transport: InMemoryRideSessionTransport
        let pending: PendingLeaves
        let code: JoinCode
        var isMember: Bool {
            guard let rideID = session.rideID, let me = session.selfUserID else { return false }
            return backend.store.members[rideID]?.contains(me) == true
        }
    }

    /// A guest in a host's ride. `retrySleep` is the wait between two tries at the server.
    private func guest(retrySleep: (@Sendable (Duration) async throws -> Void)? = nil) async throws -> Guest {
        let hostBackend = InMemoryGroupRideBackend()
        try await hostBackend.signIn(idToken: "h", nonce: "n", displayName: "Mike")
        let host = GroupRideSession(backend: hostBackend, transport: InMemoryRideSessionTransport(),
                                    displayNameProvider: { "Mike" })
        await host.create(route: nil)
        await host.startRiding()
        let code = try #require(host.joinCode)

        let backend = InMemoryGroupRideBackend(sharing: hostBackend)
        try await backend.signIn(idToken: "g", nonce: "n", displayName: "Sara")
        let transport = InMemoryRideSessionTransport()
        let pending = PendingLeaves(sleep: retrySleep ?? { _ in await Task.yield() })
        let session = GroupRideSession(backend: backend, transport: transport,
                                       displayNameProvider: { "Sara" }, pendingLeaves: pending)
        await session.join(code: code)
        #expect(session.phase == .riding)
        return Guest(session: session, backend: backend, transport: transport, pending: pending, code: code)
    }

    private func move(_ session: GroupRideSession, sink: (any GroupLocationSink)?, at seconds: Double) async {
        let date = Date(timeIntervalSince1970: seconds)
        sink?.locationDidUpdate(coordinate: Coordinate(latitude: 1, longitude: 1),
                                progressMeters: 0, speed: 5, at: date)
        await session.tick(now: RideInstant(date: date, monotonicSeconds: seconds))
    }

    private func until(_ condition: () -> Bool) async {
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while !condition(), ContinuousClock.now < deadline { await Task.yield() }
    }

    @Test func leavingStopsSharingEvenWhenTheServerCannotBeReached() async throws {
        let guest = try await guest()
        // The ride screen keeps the sink it was handed at the start, so hold on to it here too.
        let sink = guest.session.locationSink
        await move(guest.session, sink: sink, at: 1000)
        #expect(guest.transport.publishedBatches.count == 1)

        guest.backend.store.forceLeaveError = .connectionFailed
        guest.session.leave()
        #expect(guest.session.phase == .ended)
        await move(guest.session, sink: sink, at: 2000)
        #expect(guest.transport.publishedBatches.count == 1, "a position went out after leaving")
    }

    @Test func pointsWaitingToGoOutAreDroppedOnLeave() async throws {
        let guest = try await guest()
        let sink = guest.session.locationSink
        sink?.locationDidUpdate(coordinate: Coordinate(latitude: 1, longitude: 1),
                                progressMeters: 0, speed: 5, at: Date(timeIntervalSince1970: 1000))
        guest.session.leave()
        await guest.session.tick(now: RideInstant(date: Date(timeIntervalSince1970: 1001), monotonicSeconds: 1001))
        #expect(guest.transport.publishedBatches.isEmpty)
    }

    @Test func leaveIsRetriedUntilTheServerHasIt() async throws {
        let guest = try await guest()
        guest.backend.store.forceLeaveError = .connectionFailed
        guest.session.leave()
        await until { guest.backend.store.endLeaveCallCount >= 3 }
        #expect(guest.isMember)
        guest.backend.store.forceLeaveError = nil
        await until { !guest.isMember }
        #expect(!guest.isMember)
        await until { guest.pending.isEmpty }
        #expect(guest.pending.isEmpty)
    }

    @Test func alreadyGoneCountsAsLeft() async throws {
        let guest = try await guest()
        guest.backend.store.forceLeaveError = .notMember
        guest.session.leave()
        await until { guest.pending.isEmpty }
        #expect(guest.pending.isEmpty)
        #expect(guest.backend.store.endLeaveCallCount == 1)
    }

    @Test func rejoiningCancelsAWaitingLeave() async throws {
        // Parked between two tries: the next one would remove a rider who is back in the ride.
        let guest = try await guest(retrySleep: { _ in try await Task.sleep(for: .seconds(1000)) })
        guest.backend.store.forceLeaveError = .connectionFailed
        guest.session.leave()
        await until { guest.backend.store.endLeaveCallCount == 1 }

        let again = GroupRideSession(backend: guest.backend, transport: InMemoryRideSessionTransport(),
                                     displayNameProvider: { "Sara" }, pendingLeaves: guest.pending)
        await again.join(code: guest.code)
        #expect(again.phase == .riding)
        #expect(guest.pending.isEmpty)
        #expect(guest.backend.store.endLeaveCallCount == 1)
    }

    @Test func aFailedRejoinPutsTheLeaveBack() async throws {
        let guest = try await guest(retrySleep: { _ in try await Task.sleep(for: .seconds(1000)) })
        guest.backend.store.forceLeaveError = .connectionFailed
        guest.session.leave()
        await until { guest.backend.store.endLeaveCallCount == 1 }

        guest.backend.store.forceJoinError = .connectionFailed
        guest.backend.store.forceLeaveError = nil
        let again = GroupRideSession(backend: guest.backend, transport: InMemoryRideSessionTransport(),
                                     displayNameProvider: { "Sara" }, pendingLeaves: guest.pending)
        await again.join(code: guest.code)
        #expect(again.phase == .joinFailed)
        await until { !guest.isMember }
        #expect(!guest.isMember)
    }

    @Test func aRefusingServerIsNotAskedForever() async throws {
        let guest = try await guest()
        guest.backend.store.forceLeaveError = .notAuthenticated
        guest.session.leave()
        await until { guest.pending.isEmpty }
        #expect(guest.backend.store.endLeaveCallCount == PendingLeaves.maxAttempts)
    }

    @Test func aLeaveTheServerAlreadyHasIsWaitedForBeforeRejoining() async throws {
        let guest = try await guest()
        let landed = AsyncGate()
        guest.backend.store.beforeLeaveLands = { await landed.wait() }
        guest.session.leave()
        await until { guest.backend.store.endLeaveCallCount == 1 }

        let again = GroupRideSession(backend: guest.backend, transport: InMemoryRideSessionTransport(),
                                     displayNameProvider: { "Sara" }, pendingLeaves: guest.pending)
        let joins = guest.backend.store.joinCallCount
        let joining = Task { await again.join(code: guest.code) }
        try await Task.sleep(for: .milliseconds(60))
        #expect(guest.backend.store.joinCallCount == joins, "joined while the leave was still out")
        landed.open()
        await joining.value
        #expect(again.phase == .riding)
        #expect(guest.isMember, "the late leave removed a rider who had come back")
    }

    @Test func aWaitingLeaveIsNotSentForAnotherAccount() async throws {
        let guest = try await guest()
        let left = try #require(guest.session.selfUserID)
        let rideID = try #require(guest.session.rideID)
        guest.backend.store.forceLeaveError = .connectionFailed
        guest.session.leave()
        await until { guest.backend.store.endLeaveCallCount >= 1 }

        try await guest.backend.signIn(idToken: "o", nonce: "n", displayName: "Other")
        let other = try #require(guest.backend.cachedUserID)
        _ = try await guest.backend.joinRide(code: guest.code)
        guest.backend.store.forceLeaveError = nil
        await until { guest.pending.isEmpty }
        #expect(guest.backend.store.members[rideID]?.contains(other) == true)
        #expect(guest.backend.store.members[rideID]?.contains(left) == true)
    }

    @Test func aLateStatusAnswerDoesNotUndoLeaving() async throws {
        let guest = try await guest()
        let asked = AsyncGate()
        let answer = AsyncGate()
        guest.backend.store.beforeStatusReturns = { asked.open(); await answer.wait() }
        let reconcile = Task { await guest.session.reconcileFromStatus() }
        await asked.wait()
        guest.session.leave()
        answer.open()
        await reconcile.value
        #expect(guest.session.phase == .ended)
    }

    @Test func aLateStartAnswerDoesNotUndoLeaving() async throws {
        let backend = InMemoryGroupRideBackend()
        try await backend.signIn(idToken: "h", nonce: "n", displayName: "Mike")
        let host = GroupRideSession(backend: backend, transport: InMemoryRideSessionTransport(),
                                    displayNameProvider: { "Mike" }, pendingLeaves: PendingLeaves())
        await host.create(route: nil)
        let asked = AsyncGate()
        let answer = AsyncGate()
        backend.store.beforeStartReturns = { asked.open(); await answer.wait() }
        let starting = Task { await host.startRiding() }
        await asked.wait()
        host.leave()
        answer.open()
        await starting.value
        #expect(host.phase == .ended)
        #expect(!host.startFailed)
    }

    @Test func leavingWhileTheRosterLoadsDoesNotGoLive() async throws {
        let guest = try await guest()
        let asked = AsyncGate()
        let answer = AsyncGate()
        guest.backend.store.beforeRosterReturns = { asked.open(); await answer.wait() }
        let goingLive = Task { await guest.session.beginLiveSession() }
        await asked.wait()
        guest.session.leave()
        answer.open()
        await goingLive.value
        guest.transport.emit(.connected)
        for _ in 0..<50 { await Task.yield() }
        #expect(!guest.transport.hasSubscriber, "opened the crew's live channel after leaving")
        #expect(!guest.session.isLive)
    }

    /// The host leaving hands a member the ride. A member's exit still only leaves it.
    @Test func leavingAfterBeingPromotedDoesNotEndTheRideForEveryone() async throws {
        let guest = try await guest()
        let rideID = try #require(guest.session.rideID)
        let ride = try #require(guest.backend.store.rides[rideID])
        guest.backend.store.rides[rideID] = ride.replacing(hostID: try #require(guest.session.selfUserID))
        await guest.session.reconcileFromStatus()
        #expect(guest.session.isHost)
        guest.session.leave()
        await until { !guest.isMember }
        #expect(guest.backend.store.rides[rideID]?.status == .active)
    }

    @Test func aDroppedLobbySessionGoesAway() async throws {
        let backend = InMemoryGroupRideBackend()
        try await backend.signIn(idToken: "h", nonce: "n", displayName: "Mike")
        var session: GroupRideSession? = GroupRideSession(
            backend: backend, transport: InMemoryRideSessionTransport(), displayNameProvider: { "Mike" },
            lobbyPollInterval: .milliseconds(20))
        await session?.create(route: nil)
        await session?.beginLiveSession()
        // Long enough for the ticker and the poll to be asleep, which is when they used to hold on.
        try await Task.sleep(for: .milliseconds(100))
        weak let dropped = session
        session = nil
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while dropped != nil, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        #expect(dropped == nil)
    }
}
