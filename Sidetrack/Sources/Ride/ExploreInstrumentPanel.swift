import SwiftUI
import SidetrackCore
import SidetrackKit

/// The Explore (free-ride) cockpit's instrument panel: a hero SPEED readout beside distance
/// ridden, elapsed time, and elevation climbed, on the shared `InstrumentChassis`. Driven by
/// the live current speed and the pure `ExploreInstrumentState` — no destination, no ETA, no
/// street — so it previews without a running ride.
struct ExploreInstrumentPanel: View {
    /// Smoothed live current speed (m/s) — the hero reads this, not the ride average.
    let currentSpeedMetersPerSecond: Double
    let units: DistanceUnits
    let state: ExploreInstrumentState
    let isPaused: Bool

    var body: some View {
        InstrumentChassis(
            currentSpeedMetersPerSecond: currentSpeedMetersPerSecond,
            units: units,
            topLine: nil,
            columnAccessibilityLabel: state.accessibilityLabel,
            isPaused: isPaused) {
            VStack(alignment: .leading, spacing: SidetrackTheme.Spacing.md) {
                CockpitInstrument(value: state.distance, label: "DISTANCE", isPaused: isPaused)
                CockpitInstrument(value: state.time, label: "TIME", isPaused: isPaused)
                CockpitInstrument(value: state.elevationGain, label: "CLIMB", isPaused: isPaused)
            }
        }
    }
}

#Preview {
    ZStack(alignment: .bottom) {
        SidetrackTheme.background.ignoresSafeArea()
        ExploreInstrumentPanel(
            currentSpeedMetersPerSecond: 8.1,
            units: .imperial,
            state: ExploreInstrumentState(
                stats: RideStats(distanceMeters: 8046.72, movingTimeSeconds: 1440,
                                 averageSpeedMetersPerSecond: 5.6, maxSpeedMetersPerSecond: 9,
                                 elevationGainMeters: 103.6),
                elapsed: 1440, units: .imperial),
            isPaused: false)
            .frame(height: CGFloat(HUDLayoutMetrics.instrumentPanelHeight))
    }
}

#Preview("Paused") {
    ZStack(alignment: .bottom) {
        SidetrackTheme.background.ignoresSafeArea()
        ExploreInstrumentPanel(
            currentSpeedMetersPerSecond: 8.1,
            units: .imperial,
            state: ExploreInstrumentState(
                stats: RideStats(distanceMeters: 8046.72, movingTimeSeconds: 1440,
                                 averageSpeedMetersPerSecond: 5.6, maxSpeedMetersPerSecond: 9,
                                 elevationGainMeters: 103.6),
                elapsed: 1440, units: .imperial),
            isPaused: true)
            .frame(height: CGFloat(HUDLayoutMetrics.instrumentPanelHeight))
    }
}
