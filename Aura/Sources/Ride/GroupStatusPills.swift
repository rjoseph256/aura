import AuraKit
import SwiftUI

/// The stacked crew status pills (ending / reconnecting / end-failed), shared by both ride
/// screens. Each screen places them where nothing covers them: under the turn card on a route
/// ride (ROH-81), above the controls on an open one.
struct GroupStatusPills: View {
    let session: GroupRideSession
    /// Runs after a Retry that the server confirmed or refused again; finishes the rider's own ride
    /// if the crew ride is over.
    let onRetried: () async -> Void

    var body: some View {
        VStack(spacing: AuraTheme.Spacing.sm) {
            if session.isEnding { endingPill }
            if !session.isLive { reconnectingPill }
            if session.endFailed { endFailedPill }
        }
    }

    /// Immediate acknowledgment that a host's end is in flight (ROH-81).
    private var endingPill: some View {
        HStack(spacing: AuraTheme.Spacing.sm) {
            ProgressView().controlSize(.small).tint(AuraTheme.accent)
            Text("Ending…")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(AuraTheme.textPrimary)
        }
        .modifier(PillChrome())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Ending the group ride")
    }

    private var reconnectingPill: some View {
        Label("Reconnecting…", systemImage: "wifi.exclamationmark")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(AuraTheme.textPrimary)
            .modifier(PillChrome())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Reconnecting to the group ride")
    }

    /// Non-blocking affordance for a transient `end()` failure (ROH-68): the rider stays on the
    /// ride screen until the server confirms, and this is how they retry without losing their place.
    private var endFailedPill: some View {
        HStack(spacing: AuraTheme.Spacing.sm) {
            Label("Couldn't end", systemImage: "exclamationmark.triangle")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(AuraTheme.textPrimary)
            Button("Retry") {
                Task {
                    await session.retryEndIfNeeded()
                    await onRetried()
                }
            }
            .font(.subheadline.weight(.bold))
            .foregroundStyle(AuraTheme.accent)
        }
        .modifier(PillChrome())
        .accessibilityElement(children: .contain)
    }

    private struct PillChrome: ViewModifier {
        func body(content: Content) -> some View {
            content
                .padding(.horizontal, AuraTheme.Spacing.md)
                .padding(.vertical, AuraTheme.Spacing.sm)
                .mapChip(Capsule())
        }
    }
}
