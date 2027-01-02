import Foundation
import Testing
@testable import SidetrackCore

struct GroupRideCodableTests {
    @Test func groupRideRoundTrips() throws {
        let code = try #require(JoinCode(rawValue: "ABCDEFGH"))
        let ride = GroupRide(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!,
            hostID: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!,
            joinCode: code,
            kind: .open,
            status: .active,
            createdAt: Date(timeIntervalSince1970: 0)
        )
        let data = try JSONEncoder().encode(ride)
        let back = try JSONDecoder().decode(GroupRide.self, from: data)
        #expect(back == ride)
    }

    @Test func remoteTrackPointRoundTrips() throws {
        let point = RemoteTrackPoint(
            userID: UUID(uuidString: "00000000-0000-0000-0000-000000000003")!,
            coordinate: Coordinate(latitude: 37.7749, longitude: -122.4194),
            recordedAt: Date(timeIntervalSince1970: 1000),
            progressMeters: 500.0
        )
        let data = try JSONEncoder().encode(point)
        let back = try JSONDecoder().decode(RemoteTrackPoint.self, from: data)
        #expect(back == point)
    }

    @Test func groupRideCarriesLifecycleTimestamps() throws {
        let started = Date(timeIntervalSince1970: 100)
        let ended = Date(timeIntervalSince1970: 200)
        let ride = GroupRide(id: UUID(), hostID: UUID(), joinCode: JoinCode(rawValue: "ABCDEFGH")!,
                             kind: .route, status: .ended, createdAt: Date(timeIntervalSince1970: 0),
                             startedAt: started, endedAt: ended)
        let round = try JSONDecoder().decode(GroupRide.self, from: JSONEncoder().encode(ride))
        #expect(round.startedAt == started)
        #expect(round.endedAt == ended)
    }

    @Test func groupRideDefaultsLifecycleToNil() {
        let ride = GroupRide(id: UUID(), hostID: UUID(), joinCode: JoinCode(rawValue: "ABCDEFGH")!,
                             kind: .route, status: .active, createdAt: Date(timeIntervalSince1970: 0))
        #expect(ride.startedAt == nil)
        #expect(ride.endedAt == nil)
    }
}
