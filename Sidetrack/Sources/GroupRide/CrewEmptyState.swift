import SwiftUI
import SidetrackCore

/// The shared crew waiting state (ROH-230) — three variants, one voice, selected by ROLE
/// at the roster (every group rider has a code, so code-presence selects nothing). The
/// lobby variant shows no code (the code card sits directly above it).
struct CrewEmptyState: View {
    enum Variant: Equatable {
        case lobby
        case rosterHost(code: String)
        case rosterGuest
    }
    let variant: Variant
    /// The rider's own position is coming back from the server (ROH-305). Alone, it is the only sign
    /// that sharing works.
    var isOwnPositionLive = false
    @Environment(\.dynamicTypeSize) private var typeSize

    /// The ride card has a height limit, so at the largest text sizes the words get the icon's room.
    private var isTight: Bool { variant != .lobby && typeSize.isAccessibilitySize }

    var body: some View {
        VStack(spacing: SidetrackTheme.Spacing.xs) {
            if !isTight {
                Image(systemName: "person.2.wave.2")
                    .font(.title2)
                    .foregroundStyle(SidetrackTheme.textSecondary)
            }
            Text("Waiting for your crew…")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(SidetrackTheme.textPrimary)
            switch variant {
            case .lobby:
                EmptyView()
            case let .rosterHost(code):
                JoinCodeText(code: code, size: 22, textStyle: .title3, color: SidetrackTheme.accent)
                    .padding(.top, SidetrackTheme.Spacing.xs)
                // Both lines together would push the code up under the turn banner.
                if !(isTight && isOwnPositionLive) {
                    Text("Share this code so they can join.")
                        .font(.footnote)
                        .foregroundStyle(SidetrackTheme.textSecondary)
                }
            case .rosterGuest:
                Text("Riders join from the ride they were invited to.")
                    .font(.footnote)
                    .foregroundStyle(SidetrackTheme.textSecondary)
            }
            if isOwnPositionLive {
                Label("Live: your position is going out", systemImage: "dot.radiowaves.left.and.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(SidetrackTheme.accent)
                    .padding(.top, SidetrackTheme.Spacing.xs)
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, SidetrackTheme.Spacing.sm)
        .padding(.vertical, isTight ? SidetrackTheme.Spacing.sm : SidetrackTheme.Spacing.xl)
    }
}

#Preview("Variants") {
    VStack {
        CrewEmptyState(variant: .lobby)
        CrewEmptyState(variant: .rosterHost(code: "MX4T7Q2A"))
        CrewEmptyState(variant: .rosterHost(code: "MX4T7Q2A"), isOwnPositionLive: true)
        CrewEmptyState(variant: .rosterGuest)
    }
    .background(SidetrackTheme.background)
    .preferredColorScheme(.dark)
}
