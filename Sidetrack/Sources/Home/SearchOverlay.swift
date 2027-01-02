import SwiftUI
import SidetrackCore

/// The expanded search state only: a dimming scrim, the focused field (DestinationSearchView),
/// and results above everything. The container hides the sheet + launch band while this is up,
/// so nothing stacks. On pick/cancel it clears + collapses.
struct SearchOverlay: View {
    @Binding var query: String
    let onPick: (Place) -> Void
    let onCollapse: () -> Void

    @FocusState private var fieldFocused: Bool

    var body: some View {
        ZStack(alignment: .top) {
            SidetrackTheme.background.opacity(0.6)
                .ignoresSafeArea()
                .onTapGesture { collapse() }

            VStack(spacing: SidetrackTheme.Spacing.md) {
                HStack(spacing: SidetrackTheme.Spacing.sm) {
                    DestinationSearchView(query: $query, isFocused: $fieldFocused) { place in
                        onPick(place)
                        collapse()
                    }
                    Button("Cancel") { collapse() }
                        .foregroundStyle(SidetrackTheme.accent)
                        .accessibilityIdentifier("home.searchCancel")
                        .padding(.trailing, SidetrackTheme.Spacing.xxl)
                }
                Spacer(minLength: 0)
            }
            .padding(.top, SidetrackTheme.Spacing.md)
        }
        .task { fieldFocused = true }
    }

    private func collapse() {
        query = ""
        fieldFocused = false
        onCollapse()
    }
}
