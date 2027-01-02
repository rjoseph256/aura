import SwiftUI
import CoreLocation
import SidetrackCore
import SidetrackKit

/// The replay cover (spec D7). Owns the playback state; the map and the controls each run their
/// own `TimelineView`, so the map's body never encloses the row. `context.date` renders; every
/// mutation takes `Date()`.
struct RideReplayView: View {
    let ride: Ride
    let timeline: ReplayTimeline
    let band: ReplayBandContent
    let lines: [[CLLocationCoordinate2D]]

    @Environment(\.dismiss) private var dismiss
    @Environment(SettingsStore.self) private var settings
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var playback: ReplayPlayback
    @State private var lastAnnouncedHold: ReplayPhase?

    init(ride: Ride, timeline: ReplayTimeline, band: ReplayBandContent, lines: [[CLLocationCoordinate2D]]) {
        self.ride = ride
        self.timeline = timeline
        self.band = band
        self.lines = lines
        _playback = State(initialValue: ReplayPlayback(playbackDuration: timeline.playbackDuration))
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            ReplayMap(timeline: timeline, lines: lines, playback: playback)
                // 200 pt, 120 at accessibility sizes, where the stacked readouts below take the
                // height (spec §5/D7, A10, v2.4).
                .frame(minHeight: typeSize.isAccessibilitySize ? 120 : 200, maxHeight: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: SidetrackTheme.Radius.xl, style: .continuous))
                .padding(.horizontal, SidetrackTheme.Spacing.lg)
            controls
                .padding(.horizontal, SidetrackTheme.Spacing.xl)
                .padding(.top, SidetrackTheme.Spacing.lg)
                .padding(.bottom, SidetrackTheme.Spacing.xl)
        }
        .background(SidetrackTheme.background.ignoresSafeArea())
    }

    private var topBar: some View {
        HStack(alignment: .top, spacing: SidetrackTheme.Spacing.md) {
            Button { dismiss() } label: { Image(systemName: "xmark") }
                .buttonStyle(.hudControl(active: false))
                .accessibilityLabel("Close")
            VStack(alignment: .leading, spacing: SidetrackTheme.Spacing.xs) {
                Text(ride.startedAt.formatted(date: .abbreviated, time: .shortened))
                    .font(.headline)
                    .foregroundStyle(SidetrackTheme.textPrimary)
                    // One line at accessibility sizes: the stacked instrument row (spec D5) needs
                    // that vertical budget, and the cover's `VStack` has no room to spare once the
                    // title also grows to two lines — that pushed the top bar up under the status
                    // bar with the map already at its 200 pt floor. Two lines at standard sizes,
                    // same as before.
                    .lineLimit(typeSize.isAccessibilitySize ? 1 : 2)
                    // Without this, at standard sizes the second line `.lineLimit(2)` allows was
                    // measured away before layout and the title truncated to one line with an
                    // ellipsis instead of actually wrapping.
                    .fixedSize(horizontal: false, vertical: true)
                Text(ReplayReadout.subtitle(for: ride))
                    .font(.subheadline)
                    .foregroundStyle(SidetrackTheme.secondaryText(contrast))
                    .lineLimit(1)
                if ride.isUnfinished {
                    UnfinishedRideBadge(checkpointedAt: ride.checkpointedAt, style: .full)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, SidetrackTheme.Spacing.lg)
        .padding(.vertical, SidetrackTheme.Spacing.md)
    }

    private var controls: some View {
        TimelineView(.animation(paused: !playback.isPlaying)) { context in
            let now = context.date
            let fraction = playback.fraction(at: now)
            // The row re-samples at 4 Hz so numerals do not blur at high rate (spec D5); the
            // band's thumb, tag, and spoken value follow the frame.
            let rowDate = Date(timeIntervalSinceReferenceDate: (now.timeIntervalSinceReferenceDate * 4).rounded(.down) / 4)
            let rowSample = timeline.sample(at: playback.fraction(at: rowDate))
            let rowReadout = ReplayReadout(sample: rowSample, timeline: timeline, units: settings.units)
            let bandReadout = ReplayReadout(sample: timeline.sample(at: fraction), timeline: timeline, units: settings.units)
            let ended = playback.isPlaying && playback.hasEnded(at: now)
            VStack(spacing: SidetrackTheme.Spacing.lg) {
                ReplayInstrumentRow(readout: rowReadout)
                ReplayScrubBand(content: band, timeline: timeline, playback: playback,
                                readout: bandReadout, fraction: fraction)
                playButton
            }
            .onChange(of: ended) { _, isEnded in
                if isEnded { playback.settle() }
            }
            .onChange(of: rowSample.phase) { _, phase in
                // A VoiceOver rider's only channel for a stop reached under play (spec §5). Reset
                // between holds so two identical stops are both announced.
                guard case .hold = phase else { lastAnnouncedHold = nil; return }
                guard playback.isPlaying, phase != lastAnnouncedHold, let text = rowReadout.holdText else { return }
                lastAnnouncedHold = phase
                AccessibilityAnnouncer.announce(text)
            }
        }
    }

    private var playButton: some View {
        Button { playback.togglePlay(now: Date()) } label: {
            Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
                .font(.title2.weight(.bold))
                .foregroundStyle(SidetrackTheme.background)
                .frame(width: 56, height: 56)
                .background(SidetrackTheme.accent, in: Circle())
        }
        .accessibilityLabel(playback.isPlaying ? "Pause replay" : "Play replay")
        .accessibilityIdentifier(RideTestID.replayPlay)
    }
}
