import Foundation
import SidetrackCore
import Testing
@testable import SidetrackKit

/// The crew card's "your position is going out" (ROH-305): only what came back over the live channel
/// counts, and only for as long as it keeps coming.
@MainActor
struct OwnPositionLiveTests {
    private let me = UUID()
    private let alex = UUID()
    private let t0 = Date(timeIntervalSince1970: 1000)
    private let transport = InMemoryRideSessionTransport()

    private func connectedSession() async -> RideSession {
        let session = RideSession(rideID: UUID(), selfUserID: me, transport: transport,
                                  cadence: LiveShareCadence(droppedTimeout: 40))
        await session.start(roster: [])
        await session.ingest(.connected)
        return session
    }

    private func position(of rider: UUID, at seconds: TimeInterval = 0) -> TransportEvent {
        .position(LivePositionPayload(userID: rider, coordinate: Coordinate(latitude: 1, longitude: 2),
                                      progressMeters: 0, recordedAt: t0.addingTimeInterval(seconds), motionState: .stopped))
    }

    private func tick(_ session: RideSession, at seconds: TimeInterval) {
        session.stalenessTick(now: .coherent(t0.addingTimeInterval(seconds)))
    }

    @Test func connectingAloneIsNotEnough() async {
        let session = await connectedSession()
        tick(session, at: 1)
        #expect(!session.isOwnPositionLive)
        session.stop()
    }

    @Test func ownPositionComingBackCountsUntilItStops() async {
        let session = await connectedSession()
        await session.ingest(position(of: me))
        tick(session, at: 1)
        #expect(session.isOwnPositionLive)
        tick(session, at: 41)
        #expect(session.isOwnPositionLive)
        tick(session, at: 42)
        #expect(!session.isOwnPositionLive)
        await session.ingest(position(of: me, at: 43))
        tick(session, at: 43)
        #expect(session.isOwnPositionLive)
        session.stop()
    }

    /// Coming out of a dead zone, the oldest waiting points go out first.
    @Test func anOldPositionArrivingLateDoesNotCount() async {
        let session = await connectedSession()
        await session.ingest(position(of: me, at: 0))
        tick(session, at: 700)
        #expect(!session.isOwnPositionLive)
        await session.ingest(position(of: me, at: 699))
        tick(session, at: 701)
        #expect(session.isOwnPositionLive)
        session.stop()
    }

    @Test func leavingOnAnotherDeviceEndsIt() async {
        let session = await connectedSession()
        await session.ingest(position(of: me))
        tick(session, at: 1)
        await session.ingest(.memberLeft(me))
        #expect(!session.isOwnPositionLive)
        session.stop()
    }

    @Test func aPositionThatIsNotOnTheMapDoesNotCount() async {
        let session = await connectedSession()
        await session.ingest(.position(LivePositionPayload(
            userID: me, coordinate: Coordinate(latitude: 999, longitude: 2), progressMeters: 0,
            recordedAt: t0, motionState: .moving)))
        tick(session, at: 1)
        #expect(!session.isOwnPositionLive)
        session.stop()
    }

    @Test func anotherRidersPositionDoesNotCount() async {
        let session = await connectedSession()
        await session.ingest(position(of: alex))
        tick(session, at: 1)
        #expect(!session.isOwnPositionLive)
        session.stop()
    }

    @Test func theSnapshotDoesNotCount() async {
        transport.snapshotResult = [LivePositionPayload(userID: me, coordinate: Coordinate(latitude: 1, longitude: 2),
                                                        progressMeters: 0, recordedAt: t0, motionState: .moving)]
        let session = await connectedSession()
        #expect(session.peers.contains { $0.userID == me })
        tick(session, at: 1)
        #expect(!session.isOwnPositionLive)
        session.stop()
    }

    @Test func aLostConnectionEndsItAndReconnectingAloneDoesNotBringItBack() async {
        let session = await connectedSession()
        await session.ingest(position(of: me))
        tick(session, at: 1)
        await session.ingest(.disconnected(nil))
        #expect(!session.isOwnPositionLive)
        await session.ingest(.connected)
        tick(session, at: 2)
        #expect(!session.isOwnPositionLive)
        await session.ingest(position(of: me))
        tick(session, at: 3)
        #expect(session.isOwnPositionLive)
        session.stop()
    }

    @Test func leavingEndsIt() async {
        let session = await connectedSession()
        await session.ingest(position(of: me))
        tick(session, at: 1)
        session.stopSharing()
        session.stop()
        tick(session, at: 2)
        #expect(!session.isOwnPositionLive)
    }

    /// The whole way round, as the crew card sees it: a location goes out and comes back.
    @Test func theGroupSessionPassesItOn() async throws {
        transport.echoesPublishedPositions = true
        let backend = InMemoryGroupRideBackend()
        try await backend.signIn(idToken: "t", nonce: "n", displayName: "Jamie")
        let session = GroupRideSession(backend: backend, transport: transport,
                                       displayNameProvider: { "Jamie" })
        await session.create(route: nil)
        await session.startRiding()
        await session.beginLiveSession()
        try await until { session.isLive }
        #expect(!session.isOwnPositionLive)
        session.locationSink?.locationDidUpdate(coordinate: Coordinate(latitude: 1, longitude: 2),
                                              progressMeters: 0, speed: 0, at: Date())
        try await until { session.isOwnPositionLive }
        session.leave()
        #expect(!session.isOwnPositionLive)
    }

    /// A request that hangs must not keep the line on.
    @Test func aHangingPublishDoesNotKeepItOn() async throws {
        transport.echoesPublishedPositions = true
        let backend = InMemoryGroupRideBackend()
        try await backend.signIn(idToken: "t", nonce: "n", displayName: "Jamie")
        let session = GroupRideSession(backend: backend, transport: transport,
                                       displayNameProvider: { "Jamie" },
                                       cadence: LiveShareCadence(foregroundInterval: .milliseconds(1), droppedTimeout: 0.5))
        session.tickInterval = .milliseconds(10)
        await session.create(route: nil)
        await session.startRiding()
        await session.beginLiveSession()
        func move() {
            session.locationSink?.locationDidUpdate(coordinate: Coordinate(latitude: 1, longitude: 2),
                                                    progressMeters: 0, speed: 5, at: Date())
        }
        try await until {
            move()
            return session.isOwnPositionLive
        }
        transport.hangsOnPublish = true
        move()
        try await until { !session.isOwnPositionLive }
        session.leave()
    }

    private func until(_ condition: () -> Bool) async throws {
        for _ in 0..<500 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
        #expect(condition())
    }
}
