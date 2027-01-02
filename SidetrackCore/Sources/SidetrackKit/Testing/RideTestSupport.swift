import Foundation

/// Accessibility identifiers shared between the app views and the XCUITest screen objects
/// (the SidetrackUITests target links SidetrackKit), so a rename is a compile-time break in both
/// places instead of a silent CI failure.
public enum RideTestID {
    public static let hudProbe = "ride.hud.probe"
    public static let hudBack = "ride.hud.back"
    public static let hudEnd = "ride.hud.end"
    /// The cockpit pause/resume control. One identifier for both states — it is one control
    /// whose label changes (ROH-101 P7); assert the state on `hudPausedBanner`, not on this.
    public static let hudPause = "ride.hud.pause"
    /// The PAUSED state chip. Present only while paused, so ROH-103 can assert the state
    /// rather than inferring it from the control's label.
    public static let hudPausedBanner = "ride.hud.paused.banner"
    /// The cockpit's hero speed readout and its composed stats column, both on
    /// `InstrumentChassis` and so shared by the Explore and navigate panels. ROH-103 reads
    /// the rendered values rather than only the probe: the probe attributes a failure to the
    /// coordinator, these attribute it to the view. Identifiers rather than label queries —
    /// a raw "Speed" string in a test would survive a rename with no compile break.
    public static let hudSpeed = "ride.hud.speed"
    /// Both identifiers are applied inside `InstrumentChassis`, which is shared, so this one
    /// names whatever column the host HUD supplied: Explore's DISTANCE/TIME/CLIMB and
    /// navigate's TO GO/ARRIVE. Only the Explore column carries the active clock, so the
    /// clock-freeze assertions that read this label are meaningful on that path alone — the
    /// navigate column would hold its label across a pause whether the clock froze or not.
    public static let hudStats = "ride.hud.stats"
    public static let previewStart = "preview.start"
    public static let summaryDistance = "summary.distance"
    /// The summary's active-time cell. It is one combined element with an explicit label, so the
    /// label carries both numbers when the ride was paused: "Active time, 38 min. Elapsed, 48 min."
    public static let summaryActive = "summary.active"
    /// The summary's moving-time cell. It discriminates a segmented save (≈4 min) from a
    /// flattened one (≈14 min) — ROH-103's most timing-independent assertion, since moving
    /// time comes from the fixture's own stamps rather than wall clock.
    public static let summaryMoving = "summary.moving"
    public static let historyRow = "history.row"
    /// ROH-178 diagnostic: the summary's view-controller presentation state. Reports the raw chain
    /// depth alongside what the predicate is *supposed* to mean (a `UIActivityViewController` is
    /// up). The two disagree on the History path, where the summary is itself a sheet — which was
    /// the whole bug, and is why the shipping predicate keys on the activity sheet rather than depth.
    public static let summaryPresentationProbe = "summary.presentation.probe"
    /// The summary map's Replay pill (ROH-239).
    public static let replayEntry = "summary.replay"
    /// The replay cover's play/pause control. One identifier for both states.
    public static let replayPlay = "replay.play"
    /// The replay scrub band, an adjustable element whose value is the short readout.
    public static let replayBand = "replay.band"
}

/// ROH-178 diagnostic probe line. `depth` is how many view controllers deep the presentation
/// chain runs from the key window's root; `activity` is whether any of them is the share sheet.
///
/// The predicate ROH-178 removed answered `depth >= 1`; what it was used for is `activity == 1`.
/// This probe exists so a UI test can show that gap directly rather than a reviewer having to
/// reason about how SwiftUI resolves `.sheet` presentation. `predicate` carries what the shipping
/// code answers today, so the tests guard the real behaviour rather than a re-derivation of it.
public enum SharePresentationProbe {
    public struct Values: Equatable, Sendable {
        public let depth: Int
        public let hasActivitySheet: Bool
        /// What the production predicate answers. Carried separately from `hasActivitySheet` so a
        /// test asserts the shipping behaviour rather than re-deriving it — if the two ever
        /// disagree, the predicate stopped meaning what this probe says it means.
        public let predicate: Bool

        public init(depth: Int, hasActivitySheet: Bool, predicate: Bool = false) {
            self.depth = depth
            self.hasActivitySheet = hasActivitySheet
            self.predicate = predicate
        }
    }

    public static func line(depth: Int, hasActivitySheet: Bool, predicate: Bool) -> String {
        "depth=\(depth);activity=\(hasActivitySheet ? 1 : 0);predicate=\(predicate ? 1 : 0)"
    }

    public static func parse(_ line: String) -> Values? {
        var depth: Int?, activity: Int?, predicate: Int?
        for part in line.split(separator: ";") {
            let pair = part.split(separator: "=", maxSplits: 1)
            guard pair.count == 2, let value = Int(pair[1]) else { return nil }
            switch pair[0] {
            case "depth": depth = value
            case "activity": activity = value
            case "predicate": predicate = value
            default: return nil
            }
        }
        guard let depth, let activity, let predicate else { return nil }
        return Values(depth: depth, hasActivitySheet: activity == 1, predicate: predicate == 1)
    }
}

/// Machine-readable HUD probe line rendered (DEBUG + simulated rides only) so the golden
/// ride asserts raw meters/seconds instead of parsing localized display strings.
public enum RideTestProbe {
    public struct Values: Equatable, Sendable {
        public let distanceMeters: Int
        public let elapsed: Int
        public let elevationGainMeters: Int
        /// Decimetres per second, not metres: `pause(at:)` writes exactly 0, so the paused
        /// assertion is an equality, and this resolution also shows a partial-decay
        /// regression that metre truncation would round into looking correct.
        public let speedDecimetersPerSecond: Int?
        /// Live `coordinator.segments.count`. A cheap check that `resume()` ran — NOT proof
        /// of the saved shape: `resume(at:)` appends unconditionally, and the saved ride goes
        /// through `normalizedSegments`, which drops a trailing empty.
        ///
        /// The distance and moving-time bands are what prove the RECORDER segmented the ride,
        /// since a flattened one reads the chord across the stop. Nothing on any post-ride
        /// surface proves `segmentsData` itself stored segments: `RideMapper` writes stats as
        /// their own blob and the summary renders those, so the saved segment shape is only
        /// observable on the rendered map (ROH-143).
        public let segmentCount: Int?
    }

    public static func line(distanceMeters: Double, elapsed: Double,
                            elevationGainMeters: Double,
                            speedMetersPerSecond: Double, segmentCount: Int) -> String {
        "d=\(Int(distanceMeters));e=\(Int(elapsed));g=\(Int(elevationGainMeters))"
            + ";s=\(Int(speedMetersPerSecond * 10));n=\(segmentCount)"
    }

    /// `d`, `e` and `g` are required; `s` and `n` are optional so an app binary predating
    /// ROH-103 still parses. An unknown key is still a hard failure — it means the format
    /// changed in a way this parser does not understand.
    public static func parse(_ line: String) -> Values? {
        var d: Int?, e: Int?, g: Int?, s: Int?, n: Int?
        for part in line.split(separator: ";") {
            let pair = part.split(separator: "=", maxSplits: 1)
            guard pair.count == 2, let value = Int(pair[1]) else { return nil }
            switch pair[0] {
            case "d": d = value
            case "e": e = value
            case "g": g = value
            case "s": s = value
            case "n": n = value
            default: return nil
            }
        }
        guard let d, let e, let g else { return nil }
        return Values(distanceMeters: d, elapsed: e, elevationGainMeters: g,
                      speedDecimetersPerSecond: s, segmentCount: n)
    }
}
