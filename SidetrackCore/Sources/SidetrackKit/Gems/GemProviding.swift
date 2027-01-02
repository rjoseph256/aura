import Foundation
import SidetrackCore

public protocol GemProviding: Sendable {
    /// Candidate gems relevant near `coordinate`. Curated returns its whole (small) set.
    func gems(near coordinate: Coordinate) async -> [Gem]

    /// `gems(near:)`, plus whether the live source failed. The two differ because a failure and
    /// a genuinely empty area both read as "no live gems".
    func lookup(near coordinate: Coordinate) async -> GemLookup

    /// Asks only the live source again after a failed `lookup`, and returns `existing` with the
    /// new live gems merged in, or `nil` when it failed again.
    func retryLive(near coordinate: Coordinate, addingTo existing: [Gem]) async -> [Gem]?
}

/// One answer from a `GemProviding`. `liveFailed` is false for an empty but successful answer.
public struct GemLookup: Sendable, Equatable {
    public let gems: [Gem]
    public let liveFailed: Bool
    public init(gems: [Gem], liveFailed: Bool) {
        self.gems = gems
        self.liveFailed = liveFailed
    }
}

/// Defaults for sources that can't fail (curated, personal, the golden ride's empty stand-in).
extension GemProviding {
    public func lookup(near coordinate: Coordinate) async -> GemLookup {
        GemLookup(gems: await gems(near: coordinate), liveFailed: false)
    }

    public func retryLive(near coordinate: Coordinate, addingTo existing: [Gem]) async -> [Gem]? { nil }
}
