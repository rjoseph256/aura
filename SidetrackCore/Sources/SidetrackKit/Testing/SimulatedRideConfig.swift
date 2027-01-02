import Foundation

/// Launch-argument contract for the golden-ride harness (ROH-92). Pure parser so it is
/// unit-testable; the app's DEBUG-only call sites read the `current` statics.
/// Unknown or malformed values — including a fixture name `SimulatedRideFixture` does not
/// know — degrade to "absent" (real location) rather than crashing.
public struct SimulatedRideConfig: Equatable, Sendable {
    /// Fixture selector, e.g. "golden" → GoldenRideFixture.
    public let fixture: String
    /// Wall-clock playback compression; ride timestamps (and thus stats) are unaffected.
    public let speedMultiplier: Double

    public static let defaultMultiplier: Double = 30

    public init(fixture: String, speedMultiplier: Double) {
        self.fixture = fixture
        self.speedMultiplier = speedMultiplier
    }

    /// "-sidetrackSimulatedRide <fixture> [-sidetrackSimulatedRideMultiplier <n>]" → config, else nil.
    public static func parse(arguments: [String]) -> SimulatedRideConfig? {
        guard let index = arguments.firstIndex(of: "-sidetrackSimulatedRide"),
              arguments.indices.contains(index + 1) else { return nil }
        let fixture = arguments[index + 1]
        // Spec D1: an unknown name must read as "no harness" at every `current != nil` site,
        // not just at the ride stream. Otherwise a typo gives you the probe, scripted guidance
        // and no ambient location tier, over a ride recording real GPS — which reads in CI as
        // "distance never reached" 90 s later. (The in-memory store is not one of those sites;
        // it keys off its own `-sidetrackInMemoryRideStore` flag.)
        guard !fixture.hasPrefix("-"), SimulatedRideFixture.isKnown(fixture) else { return nil }
        var multiplier = defaultMultiplier
        if let mIndex = arguments.firstIndex(of: "-sidetrackSimulatedRideMultiplier"),
           arguments.indices.contains(mIndex + 1),
           let value = Double(arguments[mIndex + 1]), value > 0 {
            multiplier = value
        }
        return SimulatedRideConfig(fixture: fixture, speedMultiplier: multiplier)
    }

    /// "-sidetrackInMemoryRideStore" → deterministic in-memory RideStore for UI tests.
    public static func forcesInMemoryStore(arguments: [String]) -> Bool {
        arguments.contains("-sidetrackInMemoryRideStore")
    }

    /// "-skipOrphanSweep" → suppress the launch and foreground orphan-Live-Activity sweeps
    /// (ROH-124), so a device pass can exercise the sweep inside `start()` on its own. Without
    /// this, the launch sweep fires on the first frame and clears the ghost before a rider could
    /// tap Start, and every later step passes whether or not the other call sites exist.
    /// Deliberately does not reach that third call site.
    public static func suppressesOrphanSweep(arguments: [String]) -> Bool {
        arguments.contains("-skipOrphanSweep")
    }

    /// "-skipLaunchOrphanSweep" → suppress only the launch sweep, leaving the foreground one
    /// live. Without this the foreground call site cannot be positively verified at all: the only
    /// way to reach it is with a ghost that survived launch, and the launch sweep would have
    /// taken it. Implied by `-skipOrphanSweep`, which suppresses both.
    public static func suppressesLaunchOrphanSweep(arguments: [String]) -> Bool {
        arguments.contains("-skipLaunchOrphanSweep") || suppressesOrphanSweep(arguments: arguments)
    }

    /// "-sidetrackSeedLongRide" → DEBUG builds insert `SyntheticRide.threeHour` into the store at
    /// launch, so the replay's cap regime (ROH-239 spec §9) is reachable in a simulator. Honored
    /// ONLY with an ephemeral store: the persistent store mirrors to the developer's real iCloud.
    public static func seedsLongRide(arguments: [String]) -> Bool {
        arguments.contains("-sidetrackSeedLongRide")
    }

    /// "-sidetrackSeedUnfinishedRide" → DEBUG builds insert `SyntheticRide.unfinished` at launch, so
    /// History's unfinished-ride delete confirmation (ROH-127) is reachable from a UI test. Same
    /// ephemeral-store-only rule as the long-ride seed.
    public static func seedsUnfinishedRide(arguments: [String]) -> Bool {
        arguments.contains("-sidetrackSeedUnfinishedRide")
    }

    /// "-sidetrackSimulatedOfflineAfter <seconds>" → DEBUG builds report the network as lost that
    /// long after launch. The simulator shares the Mac's network, so this is how the offline map
    /// switch is seen there. Only the signal is faked; the download lookup and waits are real.
    public static func simulatedOfflineDelay(arguments: [String]) -> Double? {
        guard let index = arguments.firstIndex(of: "-sidetrackSimulatedOfflineAfter"),
              arguments.indices.contains(index + 1),
              let seconds = Double(arguments[index + 1]), seconds >= 0 else { return nil }
        return seconds
    }

    /// Process-wide values, parsed once. MainActor confines the lazy statics under Swift 6.
    @MainActor public static let current = parse(arguments: ProcessInfo.processInfo.arguments)
    @MainActor public static let currentForcesInMemoryStore =
        forcesInMemoryStore(arguments: ProcessInfo.processInfo.arguments)
    @MainActor public static let currentSuppressesOrphanSweep =
        suppressesOrphanSweep(arguments: ProcessInfo.processInfo.arguments)
    @MainActor public static let currentSuppressesLaunchOrphanSweep =
        suppressesLaunchOrphanSweep(arguments: ProcessInfo.processInfo.arguments)
    @MainActor public static let currentSimulatedOfflineDelay =
        simulatedOfflineDelay(arguments: ProcessInfo.processInfo.arguments)
    @MainActor public static let currentSeedsLongRide = seedsLongRide(arguments: ProcessInfo.processInfo.arguments)
    @MainActor public static let currentSeedsUnfinishedRide =
        seedsUnfinishedRide(arguments: ProcessInfo.processInfo.arguments)
}
