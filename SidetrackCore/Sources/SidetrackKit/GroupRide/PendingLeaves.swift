import Foundation
import SidetrackCore

/// Crew rides the rider has left that the server may not know about yet.
///
/// Leaving takes effect on the phone at once (`GroupRideSession.leave()`); this tells the server,
/// trying again while there is no signal. It outlives the session, whose screen is usually gone.
/// Nothing here shares a position: if every try fails, the crew sees the rider go quiet and drop
/// off. Kept in memory only, so closing the app drops what is still waiting.
@MainActor
public final class PendingLeaves {
    public static let shared = PendingLeaves()

    /// 2, 4, 8, 16 and then 30 seconds apart: about an hour.
    static let maxAttempts = 120

    struct Leave {
        let rideID: UUID
        let code: JoinCode
        /// Who is leaving. The server removes whoever is signed in, so a try is only made while
        /// that is this rider.
        let userID: UUID
        let backend: any GroupRideBackend
        fileprivate var key: Key { Key(code: code.rawValue, userID: userID) }
    }

    fileprivate struct Key: Hashable {
        let code: String
        let userID: UUID
    }

    private final class Entry {
        let leave: Leave
        /// True while a request is out. Such a request cannot be taken back.
        var isTrying = false
        var task: Task<Void, Never>?
        init(_ leave: Leave) { self.leave = leave }
    }

    private var entries: [Key: Entry] = [:]
    private let sleep: @Sendable (Duration) async throws -> Void

    var isEmpty: Bool { entries.isEmpty }

    /// `sleep` is nil-defaulted for the reason in `GroupRideSession.sleep`'s note (ROH-110).
    init(sleep: (@Sendable (Duration) async throws -> Void)? = nil) {
        self.sleep = sleep ?? { try await Task.sleep(for: $0) }
    }

    func add(_ leave: Leave) {
        guard entries[leave.key] == nil else { return }
        let entry = Entry(leave)
        entries[leave.key] = entry
        entry.task = Task { await self.run(entry) }
    }

    private func run(_ entry: Entry) async {
        for attempt in 1...Self.maxAttempts {
            // Only `withdraw` cancels, and it has taken the entry out already.
            if Task.isCancelled { return }
            if await isDone(entry) { break }
            guard attempt < Self.maxAttempts else { break }
            try? await sleep(.seconds(min(1 << min(attempt, 5), 30)))
        }
        entries[entry.leave.key] = nil
    }

    private func isDone(_ entry: Entry) async -> Bool {
        let leave = entry.leave
        guard leave.backend.cachedUserID == leave.userID else { return false }
        entry.isTrying = true
        defer { entry.isTrying = false }
        do {
            try await leave.backend.leaveRide(rideID: leave.rideID)
            return true
        } catch GroupRideError.notMember {
            return true   // already gone, for example when an earlier answer was lost
        } catch {
            return false
        }
    }

    /// For a rider joining `code` again: stops their waiting leave and returns it, so a join that
    /// fails can put it back. A request already on its way is waited for, not cancelled, because
    /// the server could still act on it after the join. Throws when that takes too long.
    func withdraw(code: JoinCode, userID: UUID?, patience: Duration = .seconds(10)) async throws -> Leave? {
        guard let userID else { return nil }
        let key = Key(code: code.rawValue, userID: userID)
        let deadline = ContinuousClock.now.advanced(by: patience)
        while entries[key]?.isTrying == true {
            guard ContinuousClock.now < deadline else { throw TimeoutError() }
            try await Task.sleep(for: .milliseconds(20))
        }
        guard let entry = entries.removeValue(forKey: key) else { return nil }
        entry.task?.cancel()
        return entry.leave
    }
}
