import SwiftUI
import SidetrackCore
import SidetrackKit

/// Compact next-maneuver preview shown under the turn band ("then → Highland Ave"), so the
/// rider can plan one turn ahead. Decorative for VoiceOver — its "then …" text is composed
/// into the turn card's single accessibility label by `TurnCardPresenter`, so the chip itself
/// is hidden to avoid a double read.
struct ThenChip: View {
    let next: NextManeuver

    var body: some View {
        HStack(spacing: SidetrackTheme.Spacing.xs) {
            Text("then")
                .font(.caption.weight(.semibold))
                .foregroundStyle(SidetrackTheme.textSecondary)
            Image(systemName: ManeuverIcon.symbol(for: next.maneuver))
                .font(.caption.weight(.bold))
                .foregroundStyle(SidetrackTheme.accent)
            Text(next.label)
                .font(.caption.weight(.semibold))
                .foregroundStyle(SidetrackTheme.textPrimary)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .padding(.horizontal, SidetrackTheme.Spacing.md)
        .padding(.vertical, SidetrackTheme.Spacing.xs)
        .mapChip(Capsule())
        .accessibilityHidden(true)
    }
}

#Preview {
    ZStack {
        SidetrackTheme.background.ignoresSafeArea()
        ThenChip(next: NextManeuver(maneuver: Maneuver(kind: .turn, modifier: .left),
                                    label: "Highland Ave"))
    }
}
