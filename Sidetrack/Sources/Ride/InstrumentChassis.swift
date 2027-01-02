import SwiftUI
import SidetrackCore
import SidetrackKit

/// The shared cockpit instrument chassis: a hero SPEED readout beside a caller-supplied
/// column of secondary instruments, on the opaque bottom-pinned panel. Navigate fills the
/// column with to-go + ETA; Explore fills it with distance + time + climb. The chassis owns
/// the optional top line (navigate's street name) and applies ONE composed VoiceOver label
/// across the secondary column, so it reads as a single utterance (the top line's own Text
/// is hidden and folded into that label). Speed stays its own composed element.
struct InstrumentChassis<Column: View>: View {
    /// Smoothed live current speed (m/s) — the hero reads this, not the ride average.
    let currentSpeedMetersPerSecond: Double
    let units: DistanceUnits
    /// Optional context line above the instruments (navigate: current street; Explore: nil).
    let topLine: String?
    /// The composed VoiceOver read for the whole secondary cluster (includes the top line).
    let columnAccessibilityLabel: String
    /// While paused, the readouts drop to secondary weight so a frozen clock looks deliberately
    /// frozen rather than broken.
    ///
    /// `SidetrackTheme.textSecondary`, never an opacity multiplier on `textPrimary`:
    /// `SidetrackPaletteContrastTests` guards the token against the panel, and it cannot see through
    /// a composition. This must also stay pure styling — adding a `Text` here would break the
    /// one-composed-VoiceOver-element invariant documented above.
    let isPaused: Bool
    @ViewBuilder let column: Column

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    private var fmt: RideStatsFormatter { RideStatsFormatter(units: units) }
    private var readoutColor: Color { isPaused ? SidetrackTheme.textSecondary : SidetrackTheme.textPrimary }

    var body: some View {
        VStack(alignment: .leading, spacing: SidetrackTheme.Spacing.xs) {
            if let topLine {
                Text(topLine)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(SidetrackTheme.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .accessibilityHidden(true) // folded into the column's composed read
            }

            // Speed hero + secondary column sit together as one centered cluster with a
            // fixed gap, so the panel's slack falls to the outer margins.
            HStack(alignment: .center, spacing: SidetrackTheme.Spacing.xxl) {
                speedInstrument
                column
                    // One composed VoiceOver read for the whole secondary cluster, so the
                    // instruments read once, not as several mechanical stops.
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(columnAccessibilityLabel)
                    .accessibilityIdentifier(RideTestID.hudStats)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        }
        // `maxHeight: .infinity` lets the instruments centre in — and shrink into — whatever
        // height the HUD gives the panel, which is how `HUDLayoutMetrics.instrumentPanelHeight`
        // stays a height the panel can honour rather than one it overruns. The shrinking has a
        // floor (`minimumScaleFactor` 0.5 on the hero, 0.7 on the instrument values), so a slot
        // below that floor is not honoured at all: the content keeps its floor height and this
        // frame reports it, and the fixed frame outside then centres an oversized panel and
        // lets it bleed past both ends. That is what a quarter-of-the-screen slot did, until
        // ROH-101 replaced it — see `RideHUDView.bottomCockpit`.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .padding(.horizontal, SidetrackTheme.Spacing.xl)
        .padding(.top, SidetrackTheme.Spacing.lg)
        .padding(.bottom, SidetrackTheme.Spacing.xl) // clear the home indicator
        .background(panelBackground)
        // A cockpit glance target: let it enlarge but cap the accessibility tail so the hero
        // speed can't swamp the whole panel.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    // Hero speed: the panel's dominant element. Realistic cycling speeds are 1–2 digits, so
    // the value can run large without overflow; `minimumScaleFactor` guards the edge case.
    private var speedInstrument: some View {
        HStack(alignment: .firstTextBaseline, spacing: SidetrackTheme.Spacing.sm) {
            Text(fmt.speedValue(currentSpeedMetersPerSecond))
                .font(SidetrackTheme.Typography.speedHero(150, relativeTo: .largeTitle))
                .foregroundStyle(readoutColor)
                .contentTransition(.numericText())
                .lineLimit(1)
                .minimumScaleFactor(0.5)
            Text(fmt.speedUnit.uppercased())
                .font(.system(.title, design: .rounded).weight(.bold))
                .foregroundStyle(SidetrackTheme.accent)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Speed")
        .accessibilityValue(SpeedRailVoice.speedValue(currentSpeedMetersPerSecond, units: units))
        .accessibilityIdentifier(RideTestID.hudSpeed)
    }

    // Opaque surface with rounded top corners + a hairline, bleeding to the bottom edge.
    // Legibility beats atmosphere in the cockpit, so the panel stays solid.
    private var panelBackground: some View {
        let shape = UnevenRoundedRectangle(
            topLeadingRadius: SidetrackTheme.Radius.xl,
            topTrailingRadius: SidetrackTheme.Radius.xl,
            style: .continuous)
        return shape
            .fill(SidetrackTheme.surface)
            .overlay(shape.stroke(SidetrackTheme.hairline(contrast), lineWidth: 1))
            .ignoresSafeArea(edges: .bottom)
    }
}

/// One secondary cockpit instrument: a large Saira value over a small caption label. Shared
/// by the navigate (to-go / ETA) and Explore (distance / time / climb) panel columns.
struct CockpitInstrument: View {
    let value: String
    let label: String
    let isPaused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(SidetrackTheme.Typography.metricCockpit(34, relativeTo: .title2))
                .foregroundStyle(isPaused ? SidetrackTheme.textSecondary : SidetrackTheme.textPrimary)
                .contentTransition(.numericText())
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(label)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(SidetrackTheme.textSecondary)
        }
        .fixedSize(horizontal: true, vertical: false)
    }
}
