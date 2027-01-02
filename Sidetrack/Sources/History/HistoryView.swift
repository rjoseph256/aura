import SwiftUI
import SidetrackCore
import SidetrackKit

/// Ride history — a clean, scannable list of past rides on the near-black Sidetrack canvas.
/// Each row glances: a tinted icon badge, date + summary caption, and the hero distance numeral.
struct HistoryView: View {
    @Environment(RideStore.self) private var store
    @Environment(SettingsStore.self) private var settings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var summaries: [RideSummary] = []
    @State private var selected: Ride?
    @State private var appeared = false
    /// A ride awaiting delete confirmation. Only unfinished rides land here: the marker is what
    /// makes a rider likely to delete a row they would otherwise keep, so the confirmation
    /// answers the hazard this feature creates rather than slowing down ordinary deletes.
    @State private var pendingDelete: RideSummary?
    @ScaledMetric(relativeTo: .largeTitle) private var emptyGlyph: CGFloat = 56

    var body: some View {
        ZStack {
            SidetrackTheme.background.ignoresSafeArea()

            VStack(spacing: 0) {
                if store.isEphemeral {
                    ephemeralBanner
                }
                Group {
                    if summaries.isEmpty {
                        emptyState
                    } else {
                        rideList
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationTitle("Rides")
        .onAppear {
            // Reload on every appearance (e.g. returning from a finished ride).
            // onAppear runs synchronously and isn't cancellable like .task, so rows
            // are never left gated invisible behind an interrupted entrance flag.
            summaries = (try? store.summaries()) ?? []
            if !appeared {
                withAnimation(.easeOut(duration: 0.45)) { appeared = true }
            }
        }
        .onChange(of: store.syncRevision) {
            summaries = (try? store.summaries()) ?? []
        }
        .sheet(item: $selected) { ride in
            // `.id` so a reused content view cannot carry another ride's `ShareCardFileStore`.
            // That store is held in `@State` and mints a presentation UUID once, so a summary
            // recycled across two rides would write the second ride's cards under the first
            // ride's directory — and the sweep spares the ride it thinks is current.
            RideSummaryView(ride: ride).id(ride.id)
        }
        // An alert, not a confirmationDialog (ROH-127): raised from a swipe action, iOS 26 turns
        // the dialog into a popover anchored to the row, which drops the title and the cancel
        // button and leaves "Delete ride" as the only visible action on an irreversible delete.
        .alert("Delete this ride?",
               isPresented: Binding(get: { pendingDelete != nil },
                                    set: { if !$0 { pendingDelete = nil } }),
               presenting: pendingDelete) { summary in
            Button("Delete ride", role: .destructive) { delete(summary); pendingDelete = nil }
            Button("Keep", role: .cancel) { pendingDelete = nil }
        } message: { summary in
            Text(UnfinishedRideCopy.deleteWarning(checkpointedAt: summary.checkpointedAt))
        }
    }

    // MARK: - List

    private var rideList: some View {
        List {
            ForEach(Array(summaries.enumerated()), id: \.element.id) { index, summary in
                RideRow(summary: summary, units: settings.units)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier(RideTestID.historyRow)
                    .contentShape(Rectangle())
                    .onTapGesture { selected = try? store.ride(id: summary.id) }
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
                    .modifier(EntranceModifier(index: index, appeared: appeared, reduceMotion: reduceMotion))
                    .swipeActions(edge: .trailing, allowsFullSwipe: !summary.isUnfinished) {
                        Button(role: .destructive) {
                            if summary.isUnfinished { pendingDelete = summary } else { delete(summary) }
                        } label: {
                            Label("Delete", systemImage: "trash")
                        }
                    }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Color.clear)
    }

    private func delete(_ summary: RideSummary) {
        try? store.delete(id: summary.id)
        summaries.removeAll { $0.id == summary.id }
        // History is not reachable during a ride.
        WidgetRefresh.reload(rideStore: store, settings: settings, activeRideID: nil)
    }

    // MARK: - Empty state

    private var emptyState: some View {
        VStack(spacing: SidetrackTheme.Spacing.lg) {
            ZStack {
                // Faint accent glow behind the glyph.
                Circle()
                    .fill(SidetrackTheme.accent.opacity(0.18))
                    .frame(width: 140, height: 140)
                    .blur(radius: 44)

                Image(systemName: "point.topleft.down.curvedto.point.bottomright.up")
                    .font(.system(size: emptyGlyph, weight: .regular))
                    .foregroundStyle(SidetrackTheme.accent)
            }
            .padding(.bottom, SidetrackTheme.Spacing.xs)

            Text("No rides yet")
                .font(.system(.title3, design: .rounded).weight(.semibold))
                .foregroundStyle(SidetrackTheme.textPrimary)

            Text("Explore or navigate somewhere — your rides land here.")
                .font(.subheadline)
                .foregroundStyle(SidetrackTheme.textSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 260)
                .lineSpacing(2)
        }
        .padding()
    }

    // MARK: - Ephemeral-store banner

    private var ephemeralBanner: some View {
        HStack(spacing: SidetrackTheme.Spacing.sm) {
            Image(systemName: "exclamationmark.icloud")
                .foregroundStyle(SidetrackTheme.destructive)
            Text("Rides aren't being saved on this device.")
                .font(.footnote)
                .foregroundStyle(SidetrackTheme.textPrimary)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, SidetrackTheme.Spacing.lg)
        .padding(.vertical, SidetrackTheme.Spacing.sm)
        .frame(maxWidth: .infinity)
        .background(SidetrackTheme.surface)
    }
}

// MARK: - Row

private struct RideRow: View {
    let summary: RideSummary
    let units: DistanceUnits

    private var isNavigate: Bool { summary.kind == .navigate }
    private var symbol: String { isNavigate ? "location.north.line.fill" : "bicycle" }
    // Single-accent: both ride kinds share the accent. The free/navigate distinction is
    // carried non-chromatically — by the differing SF Symbol and its weight, not hue.
    private var symbolWeight: Font.Weight { isNavigate ? .semibold : .medium }
    private var fmt: RideStatsFormatter { RideStatsFormatter(units: units) }

    private var caption: String {
        let lead: String
        if let name = summary.destinationName, !name.isEmpty {
            lead = name
        } else {
            lead = isNavigate ? "Navigated" : "Explore"
        }
        let climb = "\(fmt.elevationValue(summary.elevationGainMeters)) \(fmt.elevationUnit)"
        return "\(lead) · \(fmt.minutes(summary.movingTimeSeconds)) · ↑ \(climb)"
    }

    private var distance: String { fmt.distanceValue(summary.distanceMeters) }

    private var distanceUnit: String { fmt.distanceUnit.uppercased() }

    @ViewBuilder
    private var leadingThumbnail: some View {
        let coords = summary.thumbnailCoordinates
        if coords.count > 1 {
            RouteThumbnail(coordinates: coords, lineColor: SidetrackTheme.accent, lineWidth: 2)
        } else {
            Image(systemName: symbol)
                .font(.headline.weight(symbolWeight))
                .foregroundStyle(SidetrackTheme.accent)
        }
    }

    var body: some View {
        // A row, then the marker on a full-width line beneath it. Not tucked into the middle
        // column: verified on an iPhone SE at AX5, where that column is ~130 pt and the label
        // broke one syllable per line. Not appended to the caption either — that is a single
        // `.lineLimit(1)` footnote, so a marker inside it would be the first thing Dynamic Type
        // truncates, for the readers least able to lose it. The row grows from ~66 pt to ~89 pt,
        // which is the point: in a list of uniform rows the marked one is visibly different
        // before a word is read.
        VStack(alignment: .leading, spacing: SidetrackTheme.Spacing.sm) {
            rowContent
            if summary.isUnfinished {
                UnfinishedRideBadge(checkpointedAt: summary.checkpointedAt)
            }
        }
        .padding(.vertical, SidetrackTheme.Spacing.md)
        .frame(minHeight: 64)
    }

    private var rowContent: some View {
        HStack(spacing: SidetrackTheme.Spacing.lg) {
            // Leading — a thumbnail of the actual route (or an accent kind badge when
            // the ride has no recorded track). Kind is shown by the symbol, not by hue.
            leadingThumbnail
                .frame(width: 54, height: 42)
                .background(SidetrackTheme.accent.opacity(0.10))
                .clipShape(RoundedRectangle(cornerRadius: SidetrackTheme.Radius.md, style: .continuous))

            // Middle — date + summary caption.
            VStack(alignment: .leading, spacing: 3) {
                Text(summary.startedAt.formatted(date: .abbreviated, time: .shortened))
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(SidetrackTheme.textPrimary)
                    .lineLimit(1)
                Text(caption)
                    .font(.footnote)
                    .foregroundStyle(SidetrackTheme.textSecondary)
                    .lineLimit(1)
            }

            Spacer(minLength: SidetrackTheme.Spacing.sm)

            // Trailing — hero distance numeral.
            VStack(alignment: .trailing, spacing: 0) {
                Text(distance)
                    .font(SidetrackTheme.Typography.metricBrand(22))
                    .foregroundStyle(SidetrackTheme.textPrimary)
                    .monospacedDigit()
                Text(distanceUnit)
                    .font(SidetrackTheme.Typography.unit)
                    .foregroundStyle(SidetrackTheme.textSecondary)
            }
        }
    }
}

// MARK: - Staggered entrance

/// Fades + slides each row up a few points, delayed by index (capped).
/// Fully bypassed under reduce-motion: rows render immediately, no offset.
private struct EntranceModifier: ViewModifier {
    let index: Int
    let appeared: Bool
    let reduceMotion: Bool

    func body(content: Content) -> some View {
        if reduceMotion {
            content
        } else {
            content
                .opacity(appeared ? 1 : 0)
                .offset(y: appeared ? 0 : 10)
                .animation(
                    .easeOut(duration: 0.4).delay(min(Double(index) * 0.04, 0.4)),
                    value: appeared
                )
        }
    }
}
