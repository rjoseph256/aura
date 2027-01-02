import Foundation
import SidetrackCore
import SidetrackKit

#if DEBUG
/// Launch-argument-gated demo wiring so the group surfaces can be driven on a simulator
/// that cannot Sign in with Apple (Tier-1 evidence, ROH-225). Active ONLY when the app is
/// launched with `-sidetrackDemoGroupRides`; release builds compile none of this.
///
///   xcrun simctl launch <udid> com.rohunjoseph.aura -sidetrackDemoGroupRides [option]
///
/// Options (at most one):
///   -sidetrackDemoJoinRejected    joinRide throws .joinFailed   (rejected surface)
///   -sidetrackDemoJoinConnection  joinRide throws .connectionFailed (connection surface)
///   -sidetrackDemoJoinHang        joinRide parks ~1000s → entry timeout (loading → connection)
///   -sidetrackDemoCreateHang      createRide parks the same way (create loading → connection)
///   -sidetrackDemoCrew            after create, three riders join in-process a beat apart, so
///                            the lobby poll (ROH-227) fills the room live on the sim
///   -sidetrackDemoRemoteStart     the ride is started from elsewhere 20 s after the lobby opens:
///                            on the backend first, then as an event on the live channel
///   -sidetrackDemoEcho            the live channel connects and returns the rider's own positions
///
/// Caveat: the shared backend signs in asynchronously at first touch; a create/join within
/// the first beat of process launch can race it and surface as a rejection — the sim driver
/// should wait a moment after launch before the first tap.
@MainActor
enum GroupRideDemoMode {
    static var isActive: Bool {
        ProcessInfo.processInfo.arguments.contains("-sidetrackDemoGroupRides")
    }

    /// One shared backend per process so the flow, the name store, and the demo crew all
    /// see the same in-memory store (the GroupLobbyView-preview idiom, app-side).
    ///
    /// Spy flags are set SYNCHRONOUSLY, before the `Task` below is spawned: `store` is a
    /// plain `nonisolated` class (`InMemoryGroupRideBackend.Store`), so writing its flags
    /// here happens-before `backend` is returned from this initializer, and therefore
    /// happens-before `GroupRideFlowView`'s `.task { await invokeEntry() }` can possibly
    /// read them. Only `signIn` — genuinely async — stays inside the `Task`. Putting the
    /// flag-writes inside that same `Task` (as the brief first sketched) would race the
    /// flow's own first `create`/`join` call: on a slow scheduler the flow could reach
    /// `createRide`/`joinRide` before the spy flags were ever written, silently skipping
    /// the forced failure/hang the launch argument asked for.
    static let backend: InMemoryGroupRideBackend = {
        let backend = InMemoryGroupRideBackend()
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-sidetrackDemoJoinRejected") { backend.store.forceJoinError = .joinFailed }
        if args.contains("-sidetrackDemoJoinConnection") { backend.store.forceJoinError = .connectionFailed }
        if args.contains("-sidetrackDemoJoinHang") { backend.store.hangJoin = true }
        if args.contains("-sidetrackDemoCreateHang") { backend.store.hangCreate = true }
        Task {
            try? await backend.signIn(idToken: "demo-host", nonce: "demo", displayName: "Jamie")
        }
        return backend
    }()

    /// One transport per process, so a demo event reaches the session that subscribed.
    static let transport: InMemoryRideSessionTransport = {
        let transport = InMemoryRideSessionTransport()
        transport.echoesPublishedPositions = ProcessInfo.processInfo.arguments.contains("-sidetrackDemoEcho")
        return transport
    }()

    private static var remoteStartScheduled = false

    /// Starts the ride the way another phone's tap arrives here, without touching the session.
    static func startRemotelyIfRequested(code: JoinCode) {
        guard ProcessInfo.processInfo.arguments.contains("-sidetrackDemoRemoteStart"), !remoteStartScheduled else { return }
        remoteStartScheduled = true
        Task {
            try? await Task.sleep(for: .seconds(20))
            guard let joined = try? await backend.joinRide(code: code) else { return }
            try? await backend.startRide(rideID: joined.ride.id)
            transport.emit(.rideStarted)
        }
    }

    /// Guards `startDemoCrewIfRequested` to fire once per process. `.lobby` can be re-entered
    /// (a phantom-start round trip lands back in `.lobby`), and without this latch a second
    /// entry would replay Mara/Priya/Devon through `signIn`, which mints a fresh UUID per
    /// call — duplicate-named riders in the roster instead of a no-op.
    private static var crewKicked = false

    /// Joins three riders through the real joinRide path, one per beat, so the lobby fills
    /// through the actual roster poll rather than a seeded fixture.
    static func startDemoCrewIfRequested(code: JoinCode) {
        guard ProcessInfo.processInfo.arguments.contains("-sidetrackDemoCrew") else { return }
        guard !crewKicked else { return }
        crewKicked = true
        Task {
            for (index, name) in ["Mara", "Priya", "Devon"].enumerated() {
                try? await Task.sleep(for: .seconds(2 + index * 3))
                let guest = InMemoryGroupRideBackend(sharing: backend)
                try? await guest.signIn(idToken: "demo-\(name)", nonce: "demo", displayName: name)
                _ = try? await guest.joinRide(code: code)
            }
        }
    }
}
#endif
