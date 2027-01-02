import Foundation
import SidetrackCore
import Testing
@testable import SidetrackKit

/// However a crew ride stops for a rider, no further position goes out, whatever the sender was doing
/// at that moment. These run the app's own two loops, one judging and one sending, not `tick`.
@MainActor
struct SharingStopsTests {
    enum Ending: CaseIterable {
        case riderLeaves, hostEnds, hostEndedBroadcast, serverSaysEnded
    }

    enum Sender: CaseIterable {
        /// A request is under way and still gets through, with more points waiting behind it.
        case succeedsLate
        /// A request is under way and never gets an answer.
        case hangs
        /// No signal: points are waiting for the next try.
        case waitsForSignal
        /// Points are waiting for the next interval.
        case waitsForInterval
    }

    private let transport = InMemoryRideSessionTransport()
    private let backend = InMemoryGroupRideBackend()

    @Test(arguments: Ending.allCases, Sender.allCases)
    func nothingGoesOutAfterwards(ending: Ending, sender: Sender) async throws {
        let session = try await liveSession(interval: sender == .waitsForInterval ? .seconds(1000) : .milliseconds(1))
        let sink = try #require(session.locationSink)

        // Working first, or the rest proves nothing.
        move(sink)
        try await until { transport.publishedBatches.count == 1 }

        switch sender {
        case .succeedsLate: transport.holdsPublishes = true
        case .hangs: transport.hangsOnPublish = true
        case .waitsForSignal: transport.isOffline = true
        case .waitsForInterval: break
        }
        // More than one request's worth, so a sender that goes on has something to send.
        for _ in 0..<250 { move(sink) }
        if sender != .waitsForInterval { try await until { transport.publishAttempts >= 2 } }

        try await finish(session, ending)
        let attempts = transport.publishAttempts

        // Everything that held the sender up is gone, and the rider rides on.
        transport.holdsPublishes = false
        transport.hangsOnPublish = false
        transport.isOffline = false
        for _ in 0..<20 {
            move(sink)
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(transport.publishAttempts == attempts)
        #expect(transport.publishedBatches.count == (sender == .succeedsLate ? 2 : 1))

        // Not even when asked to send: the session has stopped, not only its loops.
        await session.tick(now: RideInstant(date: Date(), monotonicSeconds: RideInstant.now.monotonicSeconds + 5000))
        #expect(transport.publishAttempts == attempts, "sent when asked")
        #expect(!session.isOwnPositionLive)
    }

    private func liveSession(interval: Duration) async throws -> GroupRideSession {
        try await backend.signIn(idToken: "t", nonce: "n", displayName: "Jamie")
        let session = GroupRideSession(backend: backend, transport: transport, displayNameProvider: { "Jamie" },
                                       cadence: LiveShareCadence(foregroundInterval: interval))
        session.tickInterval = .milliseconds(5)
        await session.create(route: nil)
        await session.startRiding()
        await session.beginLiveSession()
        #expect(session.phase == .riding)
        return session
    }

    private func finish(_ session: GroupRideSession, _ ending: Ending) async throws {
        switch ending {
        case .riderLeaves: session.leave()
        case .hostEnds: await session.end()
        case .hostEndedBroadcast: transport.emit(.rideEnded)
        case .serverSaysEnded:
            try await backend.endRide(rideID: #require(session.rideID))
            transport.emit(.connected)
        }
        try await until { session.phase == .ended }
    }

    private func move(_ sink: any GroupLocationSink) {
        sink.locationDidUpdate(coordinate: Coordinate(latitude: 1, longitude: 2),
                               progressMeters: 0, speed: 5, at: Date())
    }

    private func until(_ condition: () -> Bool) async throws {
        for _ in 0..<1000 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
        try #require(condition())
    }
}
