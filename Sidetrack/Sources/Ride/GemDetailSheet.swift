import SwiftUI
import SidetrackCore

/// The expanded view for a gem, opened by tapping its pin or peek card. Info-only in Plan 2;
/// Plan 3 adds the "Take me there" CTA below, which kicks off the guided detour (wired in
/// Task 9). `canRoute` disables the CTA while a route can't yet be computed (e.g. no GPS fix).
struct GemDetailSheet: View {
    let gem: Gem
    let distanceText: String
    var canRoute: Bool = true
    var isSavedToReturn: Bool = false
    var onTakeMeThere: () -> Void = {}
    var onSaveToReturn: () -> Void = {}

    var body: some View {
        // Info scrolls, actions stay pinned. Without the ScrollView, a gem with a photo
        // is taller than the .medium detent and the header clips under the grabber.
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 12) {
                        Image(systemName: GemPinView.symbol(for: gem.category))
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(SidetrackTheme.onAccent)
                            .frame(width: 40, height: 40)
                            .background(Circle().fill(SidetrackTheme.accent))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(gem.name).font(.title3.weight(.semibold)).foregroundStyle(SidetrackTheme.textPrimary)
                            Text("\(gem.category.rawValue.capitalized) · \(distanceText)")
                                .font(.subheadline).foregroundStyle(SidetrackTheme.textSecondary)
                        }
                    }
                    if let asset = gem.photoAsset, UIImage(named: asset) != nil {
                        VStack(alignment: .leading, spacing: 4) {
                            Image(asset).resizable().scaledToFill()
                                .frame(maxWidth: .infinity).frame(height: 180)
                                .clipShape(RoundedRectangle(cornerRadius: 16))
                            if let credit = gemPhotoCredit(gem.photoAttribution) {
                                Text(credit)
                                    .font(.caption2)
                                    .foregroundStyle(SidetrackTheme.textSecondary)
                            }
                        }
                    }
                    if let why = gem.why {
                        Text(why).font(.body).foregroundStyle(SidetrackTheme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.top, 20)
            }
            VStack(alignment: .leading, spacing: SidetrackTheme.Spacing.sm) {
                Button {
                    onSaveToReturn()
                } label: {
                    Label(isSavedToReturn ? "Saved to return" : "Save to return",
                          systemImage: isSavedToReturn ? "checkmark.circle.fill" : "arrow.uturn.backward.circle")
                        .font(.subheadline.weight(.medium))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, SidetrackTheme.Spacing.xs)
                }
                .buttonStyle(.bordered)
                .tint(isSavedToReturn ? SidetrackTheme.textSecondary : SidetrackTheme.accent)
                .disabled(isSavedToReturn)
                .accessibilityHint(isSavedToReturn
                                    ? "Already saved to your places for later"
                                    : "Saves this gem to your places so you can come back to it")
                Button {
                    onTakeMeThere()
                } label: {
                    Label("Take me there", systemImage: "location.north.line.fill")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, SidetrackTheme.Spacing.sm)
                }
                .buttonStyle(.borderedProminent)
                .tint(SidetrackTheme.accent)
                .foregroundStyle(SidetrackTheme.onAccent)
                .disabled(!canRoute)
                .accessibilityHint(canRoute
                                    ? "Starts a guided detour to this gem"
                                    : "Waiting for GPS")
                if !canRoute {
                    Text("Waiting for GPS…")
                        .font(.caption)
                        .foregroundStyle(SidetrackTheme.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .center)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, SidetrackTheme.Spacing.sm)
            .padding(.bottom, 20)
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}
