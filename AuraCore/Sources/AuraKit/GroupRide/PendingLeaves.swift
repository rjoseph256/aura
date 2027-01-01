import Foundation
import AuraCore

/// Crew rides the rider has left that the server may not know about yet.
///
/// Leaving takes effect on the phone at once (`GroupRideSession.leave()`); this tells the server,
/// trying again while there is no signal. It outlives the session, whose screen is usually gone.
/// Nothing here shares a position: if every try fails, the crew sees the rider go quiet and drop off.
@MainActor
public final class PendingLeaves {
    public static let shared = PendingLeaves()

    /// 2, 4, 8, 16 and then 30 seconds apart: about an hour.
    static let maxAttempts = 120

    struct Leave {
        let rideID: UUID
        let code: JoinCode
        let backend: any GroupRideBackend
    }

    private var entries: [String: (leave: Leave, task: Task<Void, Never>)] = [:]
    private let sleep: @Sendable (Duration) async throws -> Void

    var isEmpty: Bool { entries.isEmpty }

    /// `sleep` is nil-defaulted for the reason in `GroupRideSession.sleep`'s note (ROH-110).
    init(sleep: (@Sendable (Duration) async throws -> Void)? = nil) {
        self.sleep = sleep ?? { try await Task.sleep(for: $0) }
    }

    func add(_ leave: Leave) {
        let key = leave.code.rawValue
        guard entries[key] == nil else { return }
        let task = Task { [weak self, sleep] in
            for attempt in 1...Self.maxAttempts {
                do {
                    try await leave.backend.leaveRide(rideID: leave.rideID)
                    break
                } catch GroupRideError.notMember {
                    break   // already gone, for example when an earlier answer was lost
                } catch {
                    guard !Task.isCancelled else { return }
                }
                guard attempt < Self.maxAttempts else { break }
                do { try await sleep(.seconds(min(1 << min(attempt, 5), 30))) } catch { return }
            }
            // A cancelled task has already been taken out, and its key may belong to a newer leave.
            guard !Task.isCancelled else { return }
            self?.entries[key] = nil
        }
        entries[key] = (leave, task)
    }

    /// Stops the leave for `code` and waits until no try is in flight, so a rider who joins the
    /// same ride again is not removed by a late one. Returns it so a failed join can put it back.
    func cancel(code: JoinCode) async -> Leave? {
        guard let entry = entries.removeValue(forKey: code.rawValue) else { return nil }
        entry.task.cancel()
        await entry.task.value
        return entry.leave
    }
}
