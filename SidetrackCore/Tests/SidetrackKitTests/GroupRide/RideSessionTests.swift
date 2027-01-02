import Testing
import Foundation
@testable import SidetrackKit
import SidetrackCore

@MainActor
struct RideSessionTests {
    let me = UUID(); let alex = UUID()
    let t0 = Date(timeIntervalSince1970: 1000)

    func makeSession(_ transport: InMemoryRideSessionTransport) -> RideSession {
        RideSession(rideID: UUID(), selfUserID: me, transport: transport,
                    cadence: LiveShareCadence(foregroundInterval: .seconds(2), droppedTimeout: 40))
    }

    // Event handling is tested by calling `ingest(_:)` directly — deterministic, no
    // Task.sleep wait on the stream pump. The stream-to-ingest wiring itself is covered
    // by Task 13's InMemoryRideSessionTransport test.
    @Test func ingestPositionAppliesDelta() async {
        let session = makeSession(InMemoryRideSessionTransport())
        await session.start(roster: [RidePeer(userID: alex, displayName: "Alex")])
        await session.ingest(.position(LivePositionPayload(userID: alex,
            coordinate: Coordinate(latitude: 1, longitude: 2),
            progressMeters: 100, recordedAt: t0, motionState: .moving)))
        #expect(session.peers.first { $0.userID == alex }?.progressMeters == 100)
        session.stop()
    }

    @Test func ingestMemberLeftPrunesThePeer() async {
        let session = makeSession(InMemoryRideSessionTransport())
        await session.start(roster: [RidePeer(userID: alex, displayName: "Alex")])
        await session.ingest(.memberLeft(alex))
        #expect(session.peers.contains { $0.userID == alex } == false)
        session.stop()
    }

    @Test func ingestConnectedReSeedsFromSnapshot() async {
        let transport = InMemoryRideSessionTransport()
        transport.snapshotResult = [LivePositionPayload(userID: alex,
            coordinate: Coordinate(latitude: 9, longitude: 9),
            progressMeters: 500, recordedAt: t0, motionState: .moving)]
        let session = makeSession(transport)
        await session.start(roster: [RidePeer(userID: alex, displayName: "Alex")])
        await session.ingest(.connected)
        #expect(session.peers.first { $0.userID == alex }?.progressMeters == 500)
        session.stop()
    }

    @Test func publishIfDueDrainsOwnPointsOnCadence() async {
        let transport = InMemoryRideSessionTransport()
        let session = makeSession(transport)
        await session.start(roster: [])
        session.locationDidUpdate(coordinate: Coordinate(latitude: 1, longitude: 1),
                                  progressMeters: 10, speed: 5, at: t0)
        // first call publishes (nothing has gone out yet)
        await session.publishIfDue(now: .coherent(t0), lifecycle: .foreground)
        #expect(transport.publishedBatches.count == 1)
        // immediately again: not due yet (interval 2s)
        session.locationDidUpdate(coordinate: Coordinate(latitude: 1, longitude: 1),
                                  progressMeters: 11, speed: 5, at: t0.addingTimeInterval(0.5))
        await session.publishIfDue(now: .coherent(t0.addingTimeInterval(0.5)), lifecycle: .foreground)
        #expect(transport.publishedBatches.count == 1)
        // after the interval: publishes again
        session.locationDidUpdate(coordinate: Coordinate(latitude: 1, longitude: 1),
                                  progressMeters: 12, speed: 5, at: t0.addingTimeInterval(3))
        await session.publishIfDue(now: .coherent(t0.addingTimeInterval(3)), lifecycle: .foreground)
        #expect(transport.publishedBatches.count == 2)
        session.stop()
    }

    @Test func stalenessTickFlipsSilentPeerToDroppedWithNoPayloads() async {
        let session = makeSession(InMemoryRideSessionTransport())
        await session.start(roster: [RidePeer(userID: alex, displayName: "Alex")])
        await session.ingest(.position(LivePositionPayload(userID: alex,
            coordinate: Coordinate(latitude: 1, longitude: 2),
            progressMeters: 100, recordedAt: t0, motionState: .moving)))
        // advance time only
        session.stalenessTick(now: .coherent(t0.addingTimeInterval(120)))
        #expect(session.peers.first { $0.userID == alex }?.status == .dropped)
        session.stop()
    }

    /// Rides `seconds` with one point a second, ticking as the app does.
    private func ride(_ session: RideSession, from start: Int, seconds: Int) async {
        for second in start..<(start + seconds) {
            let now = t0.addingTimeInterval(Double(second))
            session.locationDidUpdate(coordinate: Coordinate(latitude: 1, longitude: 1),
                                      progressMeters: Double(second), speed: 5, at: now)
            await session.publishIfDue(now: .coherent(now), lifecycle: .foreground)
        }
    }

    @Test func aRiderComesBackAfterALongStretchWithoutSignal() async {
        let transport = InMemoryRideSessionTransport()
        let session = makeSession(transport)
        await session.start(roster: [])
        transport.isOffline = true
        await ride(session, from: 0, seconds: 250)
        #expect(transport.publishedBatches.isEmpty)

        transport.isOffline = false
        await ride(session, from: 250, seconds: 3)
        let sent = transport.publishedBatches.flatMap { $0 }.map(\.progressMeters)
        #expect(sent.count >= 251, "only \(sent.count) points arrived after signal came back")
        #expect(sent == sent.sorted(), "the crew would see the rider jump backwards")
        session.stop()
    }

    @Test func losingSignalHalfwayThroughCatchingUpRepeatsNothing() async {
        let transport = InMemoryRideSessionTransport()
        let session = makeSession(transport)
        await session.start(roster: [])
        transport.isOffline = true
        await ride(session, from: 0, seconds: 450)
        transport.isOffline = false
        transport.goOfflineAfterPublishes = 1
        await ride(session, from: 450, seconds: 2)
        #expect(transport.publishedBatches.count == 1)
        transport.isOffline = false
        await ride(session, from: 452, seconds: 3)
        let sent = transport.publishedBatches.flatMap { $0 }.map(\.progressMeters)
        #expect(sent == (0..<sent.count).map(Double.init), "points were lost, repeated or out of order")
        #expect(sent.count >= 453)
        session.stop()
    }
}
