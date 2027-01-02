import SwiftUI
import SidetrackCore
import SidetrackKit

/// First-run Home: a purpose-framed location ask over a curated sample terrain, and one
/// unmistakable primary. Its own composition, not the populated layout with empty strings.
/// Tapping the primary marks onboarding complete and routes into planning (the location
/// prompt is triggered by the app's existing entry point, not a competing second CTA).
struct FirstRunHomeView: View {
    @Environment(AppRouter.self) private var router
    let renderer: TerrainSnapshotRendering
    let onStart: () -> Void

    var body: some View {
        ZStack(alignment: .bottom) {
            HomeBackdrop(renderer: renderer, camera: HomeMapCamera.initial(forRider: nil), placeName: "Pittsburgh")

            VStack(spacing: SidetrackTheme.Spacing.md) {
                Text("\(AppName.display) needs your location to map your hills")
                    .font(.system(.title3, design: .rounded).weight(.semibold))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(SidetrackTheme.textPrimary)
                Text("Sample terrain shown — your first ride maps your own.")
                    .font(.footnote)
                    .foregroundStyle(SidetrackTheme.textSecondary)
                    .multilineTextAlignment(.center)
                Button("Plan your first ride", action: onStart)
                    .buttonStyle(.ctaPrimary)
                    .accessibilityIdentifier("home.planFirstRide")
                    .padding(.top, SidetrackTheme.Spacing.sm)
            }
            .padding(.horizontal, SidetrackTheme.Spacing.xxl)
            .padding(.bottom, SidetrackTheme.Spacing.xxl)
        }
        // With no tab bar, Settings must stay reachable during onboarding (e.g. a metric
        // rider changing units before the first ride). History is omitted here — there are
        // no rides yet — so only Settings is offered, top-right, matching the populated cluster.
        .overlay(alignment: .topTrailing) {
            Button { router.push(.settings) } label: {
                Image(systemName: "gearshape.fill")
            }
            .buttonStyle(.hudControl)
            .accessibilityLabel("Settings")
            .accessibilityHint("App settings and preferences")
            .accessibilityIdentifier("home.settings")
            .padding(.horizontal, SidetrackTheme.Spacing.xxl)
        }
    }
}
