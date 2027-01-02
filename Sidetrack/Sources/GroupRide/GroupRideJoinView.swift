import SwiftUI
import UIKit
import SidetrackCore

/// The Crew screen: **two** ways into a group ride. Start one with no destination (ROH-114), or
/// enter the 8-character code a host shared. Code validation is purely local —
/// `JoinCode(rawValue:)` decides whether it is well-formed, and "Join" only enables once it is.
/// Either action replaces this screen with `.groupRide(…)`; any *server-side* rejection (wrong
/// code / full / ended / rate limited) is a distinct failure surfaced afterward by
/// `GroupRideFlowView`'s `.joinFailed` phase — this view never guesses at that outcome.
///
/// It does not autofocus. A host arriving to *start* a ride used to be met by a keyboard, eight
/// code boxes and a disabled Join, which read as "you are in the wrong place" (D2.1).
///
/// The background tap gesture still only focuses, never dismisses — the real `TextField` is
/// `.opacity(0.02)` with no height behind boxes that are `.allowsHitTesting(false)`, so
/// dismissing on background tap would shrink the entry target to a ~22 pt strip and make a
/// near-miss actively unfocus. Keyboard dismissal instead comes from a `.keyboard`-placed
/// toolbar "Done" button (ROH-229), which sits above the keyboard regardless of that strip.
struct GroupRideJoinView: View {
    @Environment(AppRouter.self) private var router
    @Environment(\.dismiss) private var dismiss

    @State private var rawInput: String
    /// What the rider asked for while still in another crew ride, held until they confirm.
    @State private var entryAwaitingLeave: GroupRideEntry?
    @FocusState private var isFocused: Bool

    private static let codeLength = 8

    /// `seed` lets previews show a partial/complete code without driving a keyboard. In
    /// production it is empty for a fresh start, the typed code on the joinFailed Try-again path
    /// (`GroupRideFlowView`, ROH-231), and the link's code when a join link opened the screen.
    init(seed: String = "") {
        _rawInput = State(initialValue: seed)
    }

    /// Uppercased, charset-filtered, length-capped as the rider types — so pasting a
    /// lowercase code or one with stray whitespace still lands in the boxes cleanly.
    private var sanitizedInput: String {
        String(rawInput.uppercased().filter { JoinCode.charset.contains($0) }.prefix(Self.codeLength))
    }

    private var joinCode: JoinCode? { JoinCode(rawValue: sanitizedInput) }
    private var isValid: Bool { joinCode != nil }

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding(.top, SidetrackTheme.Spacing.xl)

            startOpenRideButton
                .padding(.top, SidetrackTheme.Spacing.xl)
                .padding(.horizontal, SidetrackTheme.Spacing.xxl)

            orDivider
                .padding(.top, SidetrackTheme.Spacing.lg)
                .padding(.horizontal, SidetrackTheme.Spacing.xxl)

            codeEntry
                .padding(.top, SidetrackTheme.Spacing.lg)
                .padding(.horizontal, SidetrackTheme.Spacing.xxl)

            pasteButton
                .padding(.top, SidetrackTheme.Spacing.lg)

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(SidetrackTheme.background.ignoresSafeArea())
        // Tap anywhere to focus the code field. NOT inverted to dismiss — see the type's doc
        // comment: the real TextField is a ~22 pt strip, so dismiss-on-background-tap would make
        // a near-miss unfocus rather than focus.
        .contentShape(Rectangle())
        .onTapGesture { isFocused = true }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: SidetrackTheme.Spacing.sm) {
                joinButton
                if !isValid {
                    // Inset past the trailing edge: iOS floats the keyboard toolbar's Done
                    // button as a pill over this strip, and an un-inset caption renders with
                    // its tail hidden behind it (measured on device-class sims, ROH-229).
                    Text("Enter the 8-character code from your host.")
                        .font(.footnote)
                        .foregroundStyle(SidetrackTheme.textSecondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 72)
                } else {
                    Text("Everyone in this ride sees your name, and your location while you ride.")
                        .font(.footnote)
                        .foregroundStyle(SidetrackTheme.textSecondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, SidetrackTheme.Spacing.xxl)
            .padding(.top, SidetrackTheme.Spacing.sm)
            .padding(.bottom, SidetrackTheme.Spacing.lg)
            .background(SidetrackTheme.background)
        }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
                    .foregroundStyle(SidetrackTheme.textSecondary)
            }
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { isFocused = false }
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        // The crew ride this screen was opened over has started. It records and shares from that
        // moment, so the rider goes back to it instead of looking at a code form.
        .onChange(of: router.isRideUnderWay) { _, isUnderWay in
            if isUnderWay { returnToStartedRide() }
        }
        // On its own as well, for a link that opened this screen in the moment between the start
        // and the first recorded point.
        .onChange(of: router.isRideActive) { _, isActive in
            if isActive { returnToStartedRide() }
        }
        .alert("Leave your current crew ride?", isPresented: isAskingToLeave,
               presenting: entryAwaitingLeave) { entry in
            Button("Leave", role: .destructive) { router.replaceTopWithGroupRide(entry) }
            Button("Stay", role: .cancel) {}
        } message: { _ in
            Text(leavingConsequence)
        }
    }

    private var isAskingToLeave: Binding<Bool> {
        Binding(get: { entryAwaitingLeave != nil }, set: { if !$0 { entryAwaitingLeave = nil } })
    }

    // MARK: - Header

    private var header: some View {
        VStack(spacing: SidetrackTheme.Spacing.xs) {
            Text("Crew")
                .font(.title2.weight(.bold))
                .foregroundStyle(SidetrackTheme.textPrimary)
            Text("Start a ride together, or enter a code to join one")
                .font(.subheadline)
                .foregroundStyle(SidetrackTheme.textSecondary)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, SidetrackTheme.Spacing.xxl)
    }

    // MARK: - Start an open ride

    /// Starts a crew ride with no destination (ROH-114 D2.2).
    ///
    /// `replaceTopWithGroupRide`, never `startGroupRide`: the latter *pushes*, leaving this code
    /// screen underneath, so Back from the lobby would land the host on a code form with a
    /// keyboard; and signed out it stashes the intent without popping, so sign-in resumes on top
    /// of this stale screen. `replaceTopWithGroupRide` exists for exactly this and applies the
    /// same sign-in gate.
    private var startOpenRideButton: some View {
        Button("Start a ride") {
            enter(.create(route: nil, place: nil))
        }
        .buttonStyle(.ctaPrimary)
        .accessibilityIdentifier("crew.startOpenRide")
    }

    private var orDivider: some View {
        HStack(spacing: SidetrackTheme.Spacing.sm) {
            Rectangle().fill(SidetrackTheme.border).frame(height: 1)
            Text("or join with a code")
                .font(.caption)
                .foregroundStyle(SidetrackTheme.textSecondary)
                .fixedSize()
            Rectangle().fill(SidetrackTheme.border).frame(height: 1)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: - Code entry

    /// A single hidden `TextField` drives focus + input; the visible boxes are purely
    /// derived from `sanitizedInput`, so there's one source of truth for what's been typed.
    private var codeEntry: some View {
        ZStack {
            TextField("", text: $rawInput)
                .keyboardType(.asciiCapable)
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
                .submitLabel(.join)
                .focused($isFocused)
                .opacity(0.02) // present for input/focus/paste; invisible to the eye
                .onChange(of: rawInput) { _, _ in rawInput = sanitizedInput }
                .onSubmit(attemptJoin)
                .accessibilityHidden(true)

            HStack(spacing: SidetrackTheme.Spacing.xs) {
                ForEach(0..<Self.codeLength, id: \.self) { index in
                    codeBox(at: index)
                }
            }
            .allowsHitTesting(false)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Join code")
        .accessibilityValue(sanitizedInput.isEmpty ? "empty" : spokenCode)
        .accessibilityHint("8 character code")
    }

    private var spokenCode: String {
        sanitizedInput.map(String.init).joined(separator: " ")
    }

    private func codeBox(at index: Int) -> some View {
        let characters = Array(sanitizedInput)
        let character = index < characters.count ? String(characters[index]) : ""
        let isNextToType = index == characters.count && isFocused

        return Text(character)
            .font(SidetrackTheme.Typography.metricCockpit(20, relativeTo: .title3))
            .foregroundStyle(SidetrackTheme.textPrimary)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(SidetrackTheme.surface, in: RoundedRectangle(cornerRadius: SidetrackTheme.Radius.sm))
            .overlay(
                RoundedRectangle(cornerRadius: SidetrackTheme.Radius.sm)
                    .strokeBorder(isNextToType ? SidetrackTheme.accent : SidetrackTheme.border, lineWidth: isNextToType ? 2 : 1)
            )
    }

    // MARK: - Paste

    private var pasteButton: some View {
        Button {
            if let clipboardString = UIPasteboard.general.string {
                rawInput = JoinCodePaste.extract(clipboardString)
            }
        } label: {
            Label("Paste code", systemImage: "doc.on.clipboard")
                .font(.subheadline.weight(.semibold))
        }
        .buttonStyle(.plain)
        .foregroundStyle(SidetrackTheme.accent)
    }

    // MARK: - Join CTA

    private var joinButton: some View {
        Button("Join") {
            attemptJoin()
        }
        .buttonStyle(.ctaPrimary)
        .disabled(!isValid)
    }

    private var leavingConsequence: String {
        let hasOthers = (router.openCrewRide?.peers.count ?? 0) > 1
        return hasOthers
            ? "You can be in one crew ride at a time. The others stay in it."
            : "You can be in one crew ride at a time. You're the only one in this one, so it ends."
    }

    private func returnToStartedRide() {
        entryAwaitingLeave = nil
        router.closeJoinScreen()
    }

    private func attemptJoin() {
        guard let joinCode else { return }
        enter(.join(joinCode))
    }

    private func enter(_ entry: GroupRideEntry) {
        isFocused = false
        guard !router.isRideActive else { router.closeJoinScreen(); return }
        if let open = router.openCrewRide {
            if case let .join(code) = entry, code == open.joinCode {
                router.closeJoinScreen()   // already in this one: back to it
            } else {
                entryAwaitingLeave = entry
            }
            return
        }
        // Single path mutation — NOT dismiss() + startGroupRide(). This screen is a pushed
        // destination, so dismiss() and a router push both mutate the same NavigationStack path
        // in one runloop tick and reconcile into a blank, broken push (the manual-join dead-end
        // seen on device). replaceTopWithGroupRide swaps this screen for the group ride in one
        // write and routes through the same auth gate as the deep-link path.
        router.replaceTopWithGroupRide(entry)
    }
}

#Preview("Empty") {
    NavigationStack {
        GroupRideJoinView()
    }
    .environment(AppRouter())
    .preferredColorScheme(.dark)
}

#Preview("Partial entry") {
    NavigationStack {
        GroupRideJoinView(seed: "AB3K9")
    }
    .environment(AppRouter())
    .preferredColorScheme(.dark)
}

#Preview("Valid code") {
    NavigationStack {
        GroupRideJoinView(seed: "AB3KQ9RT")
    }
    .environment(AppRouter())
    .preferredColorScheme(.dark)
}
