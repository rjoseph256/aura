import Foundation
import Supabase
import SidetrackCore
import SidetrackKit

/// Live Supabase implementation of the SP2 transport. Publishes via `record_track_points`
/// (which broadcasts), seeds via `ride_live_snapshot`, and bridges the ride's private
/// Realtime channel into `TransportEvent`s. Owns reconnect/backoff and re-emits
/// `.connected`/`.disconnected`. `nonisolated` — pure backend I/O under default-MainActor.
public nonisolated struct SupabaseRideSessionTransport: RideSessionTransport {
    private let client: SupabaseClient
    public init(client: SupabaseClient = SupabaseClientProvider.shared) { self.client = client }

    @MainActor
    public func liveSubscription(rideID: UUID) -> any RideLiveSubscription {
        SupabaseRideLiveSubscription(client: client, rideID: rideID)
    }

    public func snapshot(rideID: UUID) async throws -> [LivePositionPayload] {
        let snapshot: ReadableRows<SnapshotRow> = try await client
            .rpc("ride_live_snapshot", params: ["p_ride_id": rideID.uuidString])
            .execute().value
        return snapshot.rows.map { $0.toPayload() }
    }

    public func publish(rideID: UUID, points: [LivePositionPayload]) async throws {
        let formatter = ISO8601DateFormatter()
        let payload: [AnyJSON] = points.map { p in
            .object([
                "recorded_at": .string(formatter.string(from: p.recordedAt)),
                "lat": .double(p.coordinate.latitude),
                "lon": .double(p.coordinate.longitude),
                "progress_meters": .double(p.progressMeters),
                "motion_state": .string(p.motionState.rawValue)
            ])
        }
        _ = try await client.rpc("record_track_points",
            params: ["p_ride_id": AnyJSON.string(rideID.uuidString),
                     "p_points": AnyJSON.array(payload)]).execute()
    }
}

/// Wire row from ride_live_snapshot. snake_case -> domain. motion_state is not stored
/// in the snapshot, so peers seed as `.moving`; the next broadcast delta refines it.
private nonisolated struct SnapshotRow: Decodable {
    let userID: UUID
    let lat: Double
    let lon: Double
    let progressMeters: Double
    let recordedAt: Date
    enum CodingKeys: String, CodingKey {
        case userID = "user_id"
        case lat, lon
        case progressMeters = "progress_meters"
        case recordedAt = "recorded_at"
    }
    func toPayload() -> LivePositionPayload {
        LivePositionPayload(userID: userID,
                            coordinate: Coordinate(latitude: lat, longitude: lon),
                            progressMeters: progressMeters, recordedAt: recordedAt,
                            motionState: .moving)
    }
}

/// One subscription to a ride's live channel, connected until it is cancelled.
///
/// Every attempt opens a socket of its own and closes it at the end, whatever the outcome. Sharing
/// the app client's socket does not work here: the SDK hands out one channel per topic, joins it
/// again by itself after a drop, and a late answer to an old join closes the new one. With a socket
/// of its own, an attempt leaves nothing behind for the next one to trip over.
///
/// The SDK also reconnects only once, 7 s after a drop. The loop here keeps trying instead, and says
/// `.disconnected` meanwhile.
///
/// Broadcast envelope shape: the field contract is pinned by `LiveBroadcastDecoder` (SidetrackCore),
/// unit-tested against the emitting SQL; it reads the body flat or nested under `"payload"`.
/// DEVICE-VERIFY remaining: only which of those two shapes the SDK delivers.
@MainActor
private final class SupabaseRideLiveSubscription: RideLiveSubscription {
    let events: AsyncStream<TransportEvent>
    private let continuation: AsyncStream<TransportEvent>.Continuation
    private let pump: Task<Void, Never>

    init(client: SupabaseClient, rideID: UUID) {
        let (events, continuation) = AsyncStream<TransportEvent>.makeStream()
        self.events = events
        self.continuation = continuation
        pump = Task { await Self.stayConnected(client: client, rideID: rideID, events: continuation) }
    }

    func cancel() {
        pump.cancel()
        continuation.finish()
    }

    deinit {
        pump.cancel()
        continuation.finish()
    }

    private static func stayConnected(client: SupabaseClient, rideID: UUID,
                                      events: AsyncStream<TransportEvent>.Continuation) async {
        let firstDelay = Duration.seconds(1)
        var delay = firstDelay
        while !Task.isCancelled {
            if await listenOnce(client: client, rideID: rideID, events: events) { delay = firstDelay }
            guard !Task.isCancelled else { break }
            events.yield(.disconnected(LiveTransportError("live channel lost; trying again")))
            try? await Task.sleep(for: delay)
            delay = min(delay * 2, .seconds(8))
        }
        events.finish()
    }

    /// Joins the channel and passes its events on until the connection is lost or the task is
    /// cancelled. Returns whether the connection held for a while, so a server that accepts a join
    /// and hangs up at once is not asked again every second.
    private static func listenOnce(client: SupabaseClient, rideID: UUID,
                                   events: AsyncStream<TransportEvent>.Continuation) async -> Bool {
        let realtime = makeRealtimeClient(for: client)
        // Lowercased via RideTopic: Postgres broadcasts to 'ride:' || uuid::text (lowercase)
        // and Realtime topics are case-sensitive, so uuidString here received nothing.
        let channel = realtime.channel(RideTopic.name(rideID: rideID)) { $0.isPrivate = true }
        let readers = readers(of: channel, into: events)   // before joining, to miss nothing
        let opening = Task { await realtime.connect() }
        defer {
            if realtime.status == .connected { realtime.disconnect() }
            Task {
                // A socket that is still opening is closed once it is open: closed earlier, the SDK
                // loses track of it. Client and channel hold each other until the channel is removed.
                await opening.value
                realtime.disconnect()
                await realtime.removeChannel(channel)
            }
        }
        return await withTaskCancellationHandler {
            await finished(opening, within: .seconds(15))
            guard !Task.isCancelled, realtime.status == .connected else { return false }
            // In a task of its own, so that leaving closes the socket and never cancels the SDK's
            // wait for the server; see `connectionLost`.
            do { try await Task { try await channel.subscribeWithError() }.value } catch { return false }
            guard !Task.isCancelled else { return false }
            events.yield(.connected)
            let connectedAt = ContinuousClock.now

            await withTaskGroup(of: Void.self) { group in
                for read in readers { group.addTask { await read() } }
                group.addTask { await connectionLost(realtime, channel) }
                await group.next()
                group.cancelAll()
            }
            return ContinuousClock.now - connectedAt > .seconds(10)
        } onCancel: {
            Task { if realtime.status == .connected { realtime.disconnect() } }
        }
    }

    /// Returns when the connection is gone, up to a second late. The broadcast streams stay open
    /// then. It asks instead of using the SDK's `statusChange` streams on purpose: in 2.50.0,
    /// cancelling a task that waits in one while the SDK publishes a status can deadlock, and here
    /// that would freeze the main thread in the middle of a ride.
    private static func connectionLost(_ realtime: RealtimeClientV2, _ channel: RealtimeChannelV2) async {
        while !Task.isCancelled, realtime.status == .connected, channel.status == .subscribed {
            try? await Task.sleep(for: .seconds(1))
        }
    }

    /// Waits for `task`, but no longer than `limit`, and not past cancellation. The task goes on.
    private static func finished(_ task: Task<Void, Never>, within limit: Duration) async {
        let (ended, end) = AsyncStream<Void>.makeStream()
        let waiting = Task {
            await task.value
            end.finish()
        }
        let timer = Task {
            try? await Task.sleep(for: limit)
            end.finish()
        }
        for await _ in ended {}
        waiting.cancel()
        timer.cancel()
    }

    /// One loop per broadcast, each passing its events on until cancelled.
    private static func readers(of channel: RealtimeChannelV2,
                                into events: AsyncStream<TransportEvent>.Continuation)
        -> [@Sendable () async -> Void] {
        let positions = channel.broadcastStream(event: "position")
        let lefts = channel.broadcastStream(event: "member_left")
        // Optimistic lifecycle broadcasts: the event name alone is the signal.
        let started = channel.broadcastStream(event: "ride_started")
        let ended = channel.broadcastStream(event: "ride_ended")
        return [
            {
                for await message in positions {
                    if let payload = await livePosition(from: message) { events.yield(.position(payload)) }
                }
            },
            {
                for await message in lefts {
                    if let id = await memberLeftUserID(from: message) { events.yield(.memberLeft(id)) }
                }
            },
            { for await _ in started { events.yield(.rideStarted) } },
            { for await _ in ended { events.yield(.rideEnded) } }
        ]
    }

    private static func makeRealtimeClient(for client: SupabaseClient) -> RealtimeClientV2 {
        RealtimeClientV2(
            url: SupabaseClientProvider.url.appendingPathComponent("realtime/v1"),
            options: RealtimeClientOptions(
                headers: ["apikey": SupabaseClientProvider.key],
                reconnectDelay: 3600,   // never by itself: `stayConnected` does it
                // `listenOnce` connects. A join that finds the socket gone must fail, not wait out
                // the hour above.
                connectOnSubscribe: false,
                maxRetryAttempts: 1,
                // Asked again at every heartbeat, which is how a ride outlasts one token.
                accessToken: {
                    if let fresh = try? await client.auth.session.accessToken { return fresh }
                    return client.auth.currentSession?.accessToken
                },
                handleAppLifecycle: false))
    }

    // The broadcast field contract and the flat-vs-nested-"payload" envelope handling live
    // in `LiveBroadcastDecoder` (SidetrackCore), unit-tested byte-for-byte against the SQL that
    // emits these messages (migrations 0012/0015). We re-encode the SDK's `[String: AnyJSON]`
    // message to JSON and hand it there, so a rename on either side is caught by CI rather
    // than a two-device ride. `[String: AnyJSON]` is Encodable.
    // DEVICE-VERIFY (unchanged): which envelope shape the pinned SDK version delivers — the
    // decoder's flat/nested fallback handles either.
    private static func livePosition(from message: [String: AnyJSON]) -> LivePositionPayload? {
        guard let data = try? JSONEncoder().encode(message) else { return nil }
        return LiveBroadcastDecoder.position(fromJSON: data)
    }

    private static func memberLeftUserID(from message: [String: AnyJSON]) -> UUID? {
        guard let data = try? JSONEncoder().encode(message) else { return nil }
        return LiveBroadcastDecoder.memberLeft(fromJSON: data)
    }
}

/// Sendable error for `.disconnected` (bare `Error` is not Sendable, and TransportEvent
/// crosses the actor boundary). The reconnect loop wraps caught errors in this type.
public struct LiveTransportError: Error, Sendable {
    public let message: String
    public init(_ message: String) { self.message = message }
}
