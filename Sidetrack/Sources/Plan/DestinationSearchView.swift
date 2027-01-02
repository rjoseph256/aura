import SwiftUI
import MapboxSearch
import MapboxMaps
import CoreLocation
import SidetrackCore
import SidetrackKit

/// Applies `.focused` only when a binding is supplied, so legacy callers can omit it while
/// the search overlay opts in to programmatic focus.
private struct OptionalFocused: ViewModifier {
    let binding: FocusState<Bool>.Binding?
    func body(content: Content) -> some View {
        if let binding { content.focused(binding) } else { content }
    }
}

// MARK: - DestinationSearchView

/// A live-search field backed by Mapbox PlaceAutocomplete.
/// Debounces keystrokes (~300 ms), fetches suggestions for queries ≥ 2 chars,
/// then resolves the coordinate on selection via `placeAutocomplete.select(suggestion:)`.
struct DestinationSearchView: View {
    @Binding var query: String
    /// Optional external focus control (the search overlay drives this to raise the keyboard);
    /// omitted by legacy callers.
    var isFocused: FocusState<Bool>.Binding?
    let onPick: (Place) -> Void

    @Environment(SavedPlacesStore.self) private var savedPlaces

    @State private var suggestions: [PlaceAutocomplete.Suggestion] = []
    @State private var isLoading: Bool = false
    @State private var errorMessage: String?
    @State private var debounceTask: Task<Void, Never>?

    private var savedMatches: [SavedPlace] {
        SavedPlaceMatcher.matches(query: query, in: savedPlaces.places)
    }

    // The Search SDK does NOT read MapboxOptions.accessToken; it requires an explicit
    // token (or Info.plist MBXAccessToken). We pass the token configured at launch.
    private let placeAutocomplete = PlaceAutocomplete(accessToken: MapboxOptions.accessToken)

    var body: some View {
        VStack(spacing: 0) {
            // Search field
            HStack(spacing: SidetrackTheme.Spacing.sm) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(SidetrackTheme.textSecondary)
                    .font(.body.weight(.medium))

                TextField("", text: $query, prompt:
                    Text("Where to?")
                        .foregroundColor(SidetrackTheme.textPrimary.opacity(0.65))
                )
                .foregroundStyle(SidetrackTheme.textPrimary)
                .font(.body)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .submitLabel(.search)
                .modifier(OptionalFocused(binding: isFocused))
                .accessibilityIdentifier("home.searchField")

                if !query.isEmpty {
                    Button {
                        query = ""
                        suggestions = []
                        errorMessage = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(SidetrackTheme.textSecondary)
                            .font(.callout)
                    }
                    .accessibilityLabel("Clear search")
                }

                if isLoading {
                    ProgressView()
                        .tint(SidetrackTheme.accent)
                        .scaleEffect(0.85)
                }
            }
            .frame(minHeight: 56)
            .padding(.horizontal, SidetrackTheme.Spacing.lg)
            .background(SidetrackTheme.surface)
            .clipShape(RoundedRectangle(cornerRadius: SidetrackTheme.Radius.lg, style: .continuous))
            .padding(.horizontal, SidetrackTheme.Spacing.xxl)

            // Results list (only visible when typing)
            if !query.isEmpty {
                if !savedMatches.isEmpty {
                    VStack(alignment: .leading, spacing: SidetrackTheme.Spacing.xs) {
                        Text("Saved")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(SidetrackTheme.textSecondary)
                            .textCase(.uppercase)
                            .tracking(0.5)
                            .padding(.horizontal, SidetrackTheme.Spacing.lg)
                            .padding(.top, SidetrackTheme.Spacing.sm)

                        LazyVStack(spacing: 0) {
                            ForEach(savedMatches) { saved in
                                SavedMatchRow(saved: saved) {
                                    onPick(saved.place)
                                    query = ""
                                    suggestions = []
                                }
                                if saved.id != savedMatches.last?.id {
                                    Divider()
                                        .background(SidetrackTheme.border)
                                        .padding(.leading, 60)
                                }
                            }
                        }
                    }
                    .background(SidetrackTheme.surface.opacity(0.5))
                    .clipShape(RoundedRectangle(cornerRadius: SidetrackTheme.Radius.md, style: .continuous))
                    .padding(.horizontal, SidetrackTheme.Spacing.xxl)
                    .padding(.top, SidetrackTheme.Spacing.sm)
                }

                if let error = errorMessage {
                    Text(error)
                        .font(.subheadline)
                        .foregroundStyle(SidetrackTheme.textSecondary)
                        .padding(.vertical, SidetrackTheme.Spacing.xl)
                        .padding(.horizontal, SidetrackTheme.Spacing.xxl)
                } else {
                    LazyVStack(spacing: 0) {
                        ForEach(suggestions, id: \.rowKey) { suggestion in
                            SuggestionRow(suggestion: suggestion) {
                                resolveSuggestion(suggestion)
                            }
                            if suggestion.rowKey != suggestions.last?.rowKey {
                                Divider()
                                    .background(SidetrackTheme.border)
                                    .padding(.leading, 60)
                            }
                        }
                    }
                    .background(SidetrackTheme.surface.opacity(0.5))
                    .clipShape(RoundedRectangle(cornerRadius: SidetrackTheme.Radius.md, style: .continuous))
                    .padding(.horizontal, SidetrackTheme.Spacing.xxl)
                    .padding(.top, SidetrackTheme.Spacing.sm)
                }
            }
        }
        .onChange(of: query) { _, newValue in
            scheduleSearch(for: newValue)
        }
    }

    // MARK: - Search

    private func scheduleSearch(for text: String) {
        debounceTask?.cancel()
        suggestions = []
        errorMessage = nil

        guard text.count >= 2 else {
            isLoading = false
            return
        }

        debounceTask = Task {
            try? await Task.sleep(nanoseconds: 300_000_000) // 300 ms debounce
            guard !Task.isCancelled else { return }
            await fetchSuggestions(for: text)
        }
    }

    @MainActor
    private func fetchSuggestions(for text: String) async {
        isLoading = true
        defer { isLoading = false }

        await withCheckedContinuation { continuation in
            placeAutocomplete.suggestions(for: text) { result in
                switch result {
                case .success(let items):
                    suggestions = items
                    errorMessage = nil
                case .failure(let error):
                    suggestions = []
                    errorMessage = "Search failed: \(error.localizedDescription)"
                }
                continuation.resume()
            }
        }
    }

    // MARK: - Selection & resolution

    private func resolveSuggestion(_ suggestion: PlaceAutocomplete.Suggestion) {
        // If the suggestion already carries a coordinate, use it immediately
        if let coord = suggestion.coordinate, CLLocationCoordinate2DIsValid(coord) {
            let place = Place(
                name: suggestion.name,
                subtitle: suggestion.description,
                coordinate: Coordinate(latitude: coord.latitude, longitude: coord.longitude),
                category: inferCategory(from: suggestion)
            )
            onPick(place)
            query = ""
            suggestions = []
            return
        }

        // Otherwise call select to resolve the full result (network round-trip)
        isLoading = true
        placeAutocomplete.select(suggestion: suggestion) { result in
            DispatchQueue.main.async {
                isLoading = false
                switch result {
                case .success(let resolved):
                    guard let coord = resolved.coordinate,
                          CLLocationCoordinate2DIsValid(coord) else {
                        errorMessage = "Could not resolve location."
                        return
                    }
                    let place = Place(
                        name: resolved.name,
                        subtitle: suggestion.description,
                        coordinate: Coordinate(latitude: coord.latitude, longitude: coord.longitude),
                        category: inferCategory(from: suggestion, resolved: resolved)
                    )
                    onPick(place)
                    query = ""
                    suggestions = []
                case .failure(let error):
                    errorMessage = "Could not load location: \(error.localizedDescription)"
                }
            }
        }
    }

    // MARK: - Category inference

    private func inferCategory(
        from suggestion: PlaceAutocomplete.Suggestion,
        resolved: PlaceAutocomplete.Result? = nil
    ) -> Place.Category {
        let cats = resolved?.categories ?? suggestion.categories
        let ids  = resolved?.categoryIds ?? suggestion.categoryIds
        let all  = (cats + ids).map { $0.lowercased() }

        for token in all {
            if token.contains("brewery") || token.contains("bar") || token.contains("beer") {
                return .brewery
            }
            if token.contains("park") || token.contains("trail") || token.contains("hiking") ||
               token.contains("nature") || token.contains("recreation") {
                return .trailhead
            }
        }

        // Fall back on result type
        switch suggestion.placeType {
        case .address: return .address
        default:       return .custom
        }
    }
}

// MARK: - SuggestionRow

private struct SuggestionRow: View {
    let suggestion: PlaceAutocomplete.Suggestion
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: SidetrackTheme.Spacing.lg) {
                Image(systemName: rowIcon)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(SidetrackTheme.accent)
                    .frame(width: 28)

                VStack(alignment: .leading, spacing: 2) {
                    Text(suggestion.name)
                        .font(.callout.weight(.medium))
                        .foregroundStyle(SidetrackTheme.textPrimary)
                        .lineLimit(1)
                    if let desc = suggestion.description, !desc.isEmpty {
                        Text(desc)
                            .font(.footnote)
                            .foregroundStyle(SidetrackTheme.textSecondary)
                            .lineLimit(1)
                    }
                }
                Spacer()
            }
            .frame(minHeight: 56)
            .padding(.horizontal, SidetrackTheme.Spacing.lg)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var rowIcon: String {
        let cats = (suggestion.categories + suggestion.categoryIds).map { $0.lowercased() }
        for token in cats {
            if token.contains("brewery") || token.contains("bar") || token.contains("beer") {
                return "mug.fill"
            }
            if token.contains("park") || token.contains("trail") || token.contains("hiking") {
                return "figure.hiking"
            }
        }
        switch suggestion.placeType {
        case .address: return "mappin.circle.fill"
        default:       return "mappin"
        }
    }
}

// MARK: - SavedMatchRow

private struct SavedMatchRow: View {
    let saved: SavedPlace
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: SidetrackTheme.Spacing.lg) {
                Image(systemName: saved.kind == .home ? "house.fill" : "star.fill")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(SidetrackTheme.accent)
                    .frame(width: 28)

                VStack(alignment: .leading, spacing: 2) {
                    Text(saved.kind == .home ? "Home" : saved.name)
                        .font(.callout.weight(.medium))
                        .foregroundStyle(SidetrackTheme.textPrimary)
                        .lineLimit(1)
                    if let line = saved.kind == .home ? saved.name : saved.subtitle {
                        Text(line)
                            .font(.footnote)
                            .foregroundStyle(SidetrackTheme.textSecondary)
                            .lineLimit(1)
                    }
                }
                Spacer()
            }
            .frame(minHeight: 56)
            .padding(.horizontal, SidetrackTheme.Spacing.lg)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }
}

private extension PlaceAutocomplete.Suggestion {
    /// Stable content key for SwiftUI list identity. The type exposes no id, and the
    /// previous array-offset key churned row identity as results streamed in. Name +
    /// description + coordinate is stable across a re-fetch of the same place.
    var rowKey: String {
        let lat = coordinate?.latitude ?? 0
        let lon = coordinate?.longitude ?? 0
        return "\(name)|\(description ?? "")|\(lat),\(lon)"
    }
}
