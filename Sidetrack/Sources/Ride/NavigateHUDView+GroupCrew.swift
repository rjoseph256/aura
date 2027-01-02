import SidetrackCore
import SidetrackKit
import SwiftUI
import UIKit

/// The group-ride crew chrome `NavigateHUDView` overlays on top of its map + solo HUD
/// whenever it's hosting a group ride (`groupSession != nil`). Split into its own file
/// (rather than living in `NavigateHUDView`'s main body) purely to keep that struct's
/// body under SwiftLint's `type_body_length` ceiling — none of this changes behavior on
/// the solo path, since every property here is `nil`/`false` when `groupSession` is nil.
extension NavigateHUDView {
    /// The crew layer is only meaningful while the ride is actively live; once the host
    /// has ended it (`.ended`, D9) every group-specific element disappears and the solo
    /// HUD underneath is all that remains. Always `false` on the solo path.
    var showsGroupChrome: Bool {
        groupSession?.phase == .riding
    }

    /// Self's along-route progress: the same traveled-distance number the coordinator
    /// feeds into `groupSink.locationDidUpdate(progressMeters:)`, so the roster's "ahead/
    /// behind" math and the map's route-ribbon split agree with what peers see for us.
    var selfProgressMeters: Double {
        coordinator.stats.distanceMeters
    }

    func rosterRows(for groupSession: GroupRideSession) -> [RosterRow] {
        GroupRosterViewData.rows(peers: groupSession.peers, nameMap: groupSession.nameMap,
                                 selfUserID: groupSession.selfUserID ?? UUID(),
                                 selfProgress: selfProgressMeters, isImperial: settings.units == .imperial)
    }

    // MARK: - Group End / Leave

    /// True only when this HUD is hosting a live group ride AND the rider is that ride's
    /// host. `false` for members and on the solo path.
    var isGroupHost: Bool { groupSession?.isHost == true }

    var groupEndTitle: String {
        isGroupHost ? "End the group ride for everyone?" : "Leave the crew or end your ride?"
    }

    /// Host: dissolve the crew for everyone (`end()` calls the backend, emitting the
    /// host-left wire signal so every guest's crew chrome dissolves), then finish this
    /// rider's own ride into the summary — but only once `end()` has actually landed
    /// server-side (ROH-68). A transient failure sets `groupSession.endFailed` instead of
    /// faking success; `phase` stays `.riding`, the rider stays on this HUD, and
    /// `endFailedPill`'s Retry re-attempts via `retryEndIfNeeded()`.
    func endGroupRideAsHost() {
        Task {
            await groupSession?.end()
            await finishOwnRideIfEnded()
        }
    }

    /// Member choosing "Leave crew": drop out of the crew (chrome dissolves via phase) but
    /// keep navigating solo (D10). The ride itself is NOT ended. `leave()` takes effect at once;
    /// the server is told behind it.
    func leaveCrewKeepRiding() {
        groupSession?.leave()
    }

    /// Member choosing "End ride": leave the crew, then finish the ride. Unlike the host path
    /// there is nothing to wait for: `leave()` stops sharing at once and cannot fail.
    func endRideAsMember() {
        groupSession?.leave()
        Task { await finishOwnRideIfEnded() }
    }

    /// Finish the rider's own ride into the summary once the crew lifecycle call has landed
    /// (`phase == .ended`), deferred one run-loop past the `phase → .ended` transition so the
    /// phase-driven crew-chrome dissolve commits before the summary sheet is presented — keeping
    /// those two SwiftUI updates in separate transactions. `endRide()` is idempotent
    /// (`coordinator.finish()` guards on `isRecording`), so a late wire `.rideEnded` landing in
    /// the gap is harmless. (The end-not-ending device bug that motivated ROH-81's device pass
    /// was the HUD being rebuilt on the `.riding → .ended` transition — fixed separately in
    /// `GroupRideFlowView`; this deferral is belt-and-suspenders sequencing.)
    func finishOwnRideIfEnded() async {
        guard groupSession?.phase == .ended else { return }
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
        endRide()
    }
}

/// Announces (VoiceOver) and haptically signals a waited-on end/leave outcome — feedback the
/// top-of-screen "Ending…" pill alone can miss for a host looking at the map or using VoiceOver
/// (ROH-81). Both inputs are `Bool?` so the optional `groupSession` composes cleanly.
struct GroupEndFeedback: ViewModifier {
    let isEnding: Bool?
    let endFailed: Bool?
    func body(content: Content) -> some View {
        content
            .onChange(of: isEnding) { _, value in
                if value == true {
                    AccessibilityNotification.Announcement("Ending the group ride").post()
                }
            }
            .onChange(of: endFailed) { _, value in
                if value == true {
                    UINotificationFeedbackGenerator().notificationOccurred(.error)
                    AccessibilityNotification.Announcement("Couldn't end the group ride. Retry available.").post()
                }
            }
    }
}

extension View {
    /// Applies `GroupEndFeedback` for a group ride's `isEnding`/`endFailed` transitions.
    func groupEndFeedback(isEnding: Bool?, endFailed: Bool?) -> some View {
        modifier(GroupEndFeedback(isEnding: isEnding, endFailed: endFailed))
    }
}
