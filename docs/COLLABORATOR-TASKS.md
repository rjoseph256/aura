# A second developer's lane

[COLLABORATOR-SETUP.md](COLLABORATOR-SETUP.md) gets a second Mac building and running Aura.
This file answers the next question: which board work that person can actually finish alone,
how their Claude Code should be set up so their sessions run the same process as the owner's,
and how they pick up work each morning without waiting to be handed a task.

Written for Andrew. Board state as of 2026-12-21.

## What makes an issue independent here

Three things gate most of the ROH board, and all three trace back to the owner rather than to
the code:

1. **Two phones and two Apple IDs.** Every group-ride and iCloud verification item needs the
   owner's device riding alongside a second one. One person cannot close them.
2. **Supabase and the Apple account.** Migrations, edge functions, the CloudKit dashboard, and
   any capability that has to be enabled on the app id all live under the owner's credentials.
   A collaborator can write the SQL but cannot apply it.
3. **One epic the owner is actively driving.** Interface & Feel is still in flight. Its cockpit,
   identity-carrier and Crew family passes have shipped; the search overlay, Home motion and a
   hygiene pass remain, so anything filed against those surfaces will collide. Pause and Segmented
   Rides is no longer off-limits as a whole: ROH-74 (manual pause) shipped 2026-08-29. What is left
   there is a follow-up tail plus unspecced auto-pause, so ask the owner before taking any of it.

An issue is in this lane when it clears all three: it builds and proves itself on one Mac plus
one iPhone, needs no backend write, and lives in files the owner's active work does not touch.

## Off the table, and why

Worth reading once so nothing here looks like an oversight.

- ROH-11, ROH-12, ROH-87, ROH-122, ROH-216, ROH-234, ROH-236 (Device Verification): all need the
  owner's device, a second identity, or both.
- ROH-108 (CloudKit production schema promotion): High, and a release gate, but it is a
  console action inside the owner's Apple developer account.
- ROH-109 (retire `trackData`): waits for the V6 dual-write window to close.
- ROH-18 (distinct join-failure messages): the single generic error is deliberate. Splitting it
  means changing `join_ride`, which is a migration on the owner's project.
- ROH-66, ROH-17, ROH-73, ROH-80, ROH-20: group-ride work that needs a migration, a second
  device, or both.
- ROH-76 (MetricKit): Canceled. The spec was killed at adversarial review on 2026-07-19. Do not
  restart it without the owner reopening the question.
- ROH-26 through ROH-30 (CarPlay, Watch, push-to-talk, Strava, sensors): each needs an
  entitlement or a third-party app registration under the owner's account.
- ROH-31 (public name, domain, trademark): a product call that belongs to the PO.

## The lane

[ROH-123](https://linear.app/rohun/issue/ROH-123), the one-time pass that brought the second
machine onto the repo's process config, is done (PR #126). On any new machine, confirm the four
reviewers and the plugins below actually load before starting work. Skipping that check is how the
first pipeline on the second machine ran a generic reviewer instead of the checked-in ones.

**Device work is blocked for now.** Aura does not yet sign on Andrew's Mac
([ROH-183](https://linear.app/rohun/issue/ROH-183)), so nothing that needs Andrew's phone can
be finished until that closes. Simulator and package work is unaffected.

### Assigned to Andrew

| Issue | State | What it is waiting on |
|---|---|---|
| [ROH-13](https://linear.app/rohun/issue/ROH-13) | Todo | A PO answer to the scoping question on the issue |
| [ROH-183](https://linear.app/rohun/issue/ROH-183) | Backlog | Which Apple ID Xcode on Andrew's Mac is signed into |
| [ROH-140](https://linear.app/rohun/issue/ROH-140) | Backlog | ROH-183. Partly covered already; the owner's comment lists what is left |
| [ROH-237](https://linear.app/rohun/issue/ROH-237) | Backlog | A plan and its review gate, and ROH-115 first |
| [ROH-238](https://linear.app/rohun/issue/ROH-238) | Backlog | ROH-237, then its own plan and review gate |

ROH-237 and ROH-238 finish the group-explore work. Their code can be written alone, but the
two-phone check stays with the owner.

### Open to take

Ranked. None of these has an assignee.

| Issue | Size | Why it is safe to take |
|---|---|---|
| [ROH-113](https://linear.app/rohun/issue/ROH-113) | M | Contained AuraKit bug with genuine design work in it |
| [ROH-77](https://linear.app/rohun/issue/ROH-77) | M | Refactor for testability, no live backend needed |
| [ROH-115](https://linear.app/rohun/issue/ROH-115) | M | Profiling, answer first and fix only if warranted. Unblocks ROH-237 |
| [ROH-78](https://linear.app/rohun/issue/ROH-78) | M | Contained fix, and the PO decision is recorded on the issue |
| [ROH-14](https://linear.app/rohun/issue/ROH-14) | L | Real feature, self-contained. Needs one phone, so ROH-183 first |
| [ROH-21](https://linear.app/rohun/issue/ROH-21) | M | Lives entirely in AuraWidgets |
| [ROH-23](https://linear.app/rohun/issue/ROH-23) + [ROH-56](https://linear.app/rohun/issue/ROH-56) | M | Haptics pair, pure engine plus one setting. Feel check needs ROH-183 |

### ROH-104 (Low, Bug) — swallowed decode failures in the migration plan

Shipped 2026-07-29 in PR #110, the first issue taken in this lane. Left here as a worked
example rather than as available work.

What made it more than the one-word edit the issue described: an empty `trackData` blob is a
ride with no track, not a corrupt one, so asserting on every decode failure would have trapped
at container-open on the launch path. The fix separates four outcomes where the old code could
express two. That distinction is the kind of thing a review of the design can surface before the
code is written.

### ROH-13 (Medium) — the V1 `.unique` check

Narrowed on 2026-07-29, and the issue description now leads with the change, so read it before
starting. The first half of the original ask already shipped:
`AuraCore/Tests/AuraKitTests/SchemaInvariantTests.swift` runs in package CI and already asserts
that every attribute is optional or defaulted and that nothing carries `.unique` or a
relationship.

What is left is the second half. That suite pins the current schema only (V7), so nothing yet
confirms the frozen `RideSchemaV1` `.unique` never trips the CloudKit mirror during the V1 to V2
`didMigrate`.

Do not start it yet. A local container cannot validate CloudKit's rules, so this half may not be
device-independent after all. Andrew's 2026-07-29 comment asks the PO whether a narrower package
assertion is enough or whether it should move to a device pass, and that is unanswered.

The trap to know before writing it: a new suite that materializes a V1 entity while the
migration suites hold `RideSchemaV2.RideRecord` hits the process-global CoreData entity cache
under the same name. That is the ROH-65 hazard, and it crashed CI from an unrelated suite once
already. `SchemaInvariantTests` carries `.swiftDataSerialized` for exactly this reason.

### ROH-113 (Medium) — a timed-out Overpass fetch poisons the gem cache

`CompositeGemProvider.livePath` races the live provider against a 2s timeout, then cancels.
The cancelled child keeps running: `LiveGemProvider.gems` wraps `session.data(for:)` in `try?`
so the cancellation is swallowed and the closure returns `[]`, and `GemRegionCache.gems` caches
that unconditionally with no `Task.isCancelled` check. One slow round trip caches zero gems for
that cell for ten minutes, with no retry and no signal.

The design work is real, not incidental: "no gems in this cell" is a legitimate cacheable
answer, so failure and emptiness have to become distinguishable before either fix works. Both
files are in `AuraCore/Sources/AuraKit/Gems/` and the owner's active work touches neither.

### ROH-77 (Medium) — make the RPC error mapping testable

`SupabaseGroupRideBackend` maps Postgres `not host` and `not a member` raises to
`GroupRideError.notHost` and `.notMember`, which `GroupRideSession.finishRide` depends on for
its already-gone-is-success branch. The AuraKit tests structurally cannot catch a regression
because `InMemoryGroupRideBackend` throws the typed errors directly. A revert to a raw
`PostgrestError` would stay green and be dead in production, which is exactly the Critical this
came out of.

Take the first option in the issue: extract the mapping into a small testable helper and feed
it `PostgrestError`-shaped inputs. The second half of the issue, confirming at runtime that
supabase-swift puts the raw `RAISE` text in `PostgrestError.message`, needs a live round trip.
Leave that on the issue for the owner's next device pass and say so in the PR.

### ROH-115 (Low, Chore) — measure the ribbon's per-frame copying

`TrackRibbon.pieces(segments:)` maps every `TrackPoint` to a `Coordinate` for the whole ride,
then `routeRibbon` in `RideMapView` maps all of them again into `CLLocationCoordinate2D`, and
`RideHUDView` reads `@Observable` segments, so every recorded fix reruns both passes.

This one is a measurement, not a fix. ROH-105 retired a phantom performance number without
producing a real one, and the point here is to produce the real one before deciding whether
caching against a segment-count signature is worth it. ROH-237 names this as a prerequisite,
because its peer layer would re-evaluate the ribbon about 30 times a second. Replaying the
golden-ride fixture scaled up is the cheap path. An honest "measured, it costs nothing, closing"
is a good outcome.

### ROH-78 (Medium) — gate `onArrive` during a group ride

`NavigateHUDView` sets `guidance.onArrive = { endRide() }`, which runs the local finish
unconditionally. A host reaching the destination gets popped to the summary while `session.end()`
never fires, so guests wait in `.riding` until they leave or the ride expires.

The PO call the issue left open is answered as of 2026-07-29 and recorded on it: arrival
detaches that rider only, never ends the ride for everyone. It routes through the existing
member-leave path whether the arriving rider is the host or not.

That answer leaves one thing to resolve rather than absorb quietly. A host who arrives and
detaches leaves a live ride with no host in the HUD, and nothing fires `ride_ended` until the
ride expires or the last member leaves. Host transfer is ROH-17 and is out of scope, so either
keep the arriving host attached to the crew layer or name the gap in the PR and hand it to
ROH-17. The logic itself goes behind a pure helper with unit tests. Two-device confirmation
stays with the owner.

### ROH-14 (Medium) — QR-code join

The largest genuinely solo item on the board. `aura://join?code=` deep links and manual 8-char
entry already work, so this adds a camera scanner surface and a code display, not a protocol.
Testable alone by showing the QR on the simulator and scanning it with the phone. It needs
camera permission plumbing and a usage string, which is app-target work, not an account-level
capability.

### ROH-21 (Low) and ROH-22 — widget configurability

ROH-21 is `AppIntentConfiguration` over the existing static widgets and stays inside
AuraWidgets. Verify on the device or simulator. Skip ROH-22's push-reload half, which needs
APNs under the owner's account, unless the Control Center control is split out first.

### ROH-23 + ROH-56 (Low) — the haptics pair

ROH-23 turns the single 150 m approach cue into a multi-stage countdown, which is an extension
of the pure `TurnHapticEngine` plus its once-per-maneuver guard. ROH-56 adds a strength setting
covering both turn haptics and gem surfacing. They share the same files and the same device
verification session, so taking them together is cheaper than taking either alone. Feel is a
device-only judgment, and one phone is enough for it.

## Board discipline

Same rules as [BOARD.md](BOARD.md), plus two that only matter with more than one person on it:

- Assign the issue in Linear before starting, and move it to In Progress. That is how the other
  person knows not to pick it up. One In Progress issue at a time.
- Branch from `main` with the `gitBranchName` Linear generates for the issue, open a PR, and
  merge once CI is green. Do not push to `main`.

## Same process, on the other machine

Most of this is now checked in, so a clone gets it. That was not true when this file was
written, and the difference is worth understanding rather than trusting blindly.

### What arrives with the clone

- **The standing mandates** are in the repo's [CLAUDE.md](../CLAUDE.md), under "How work gets
  done here": a process sized to the risk (small fixes need no spec, plan or reviewers), iOS-skill
  routing before writing Swift, and UI verified by running it, at the tier
  [VERIFICATION.md](VERIFICATION.md) assigns. Every session in this repo reads them.
  Note that `humanizer` is now banned here rather than required, so the missing install that
  earlier PR bodies apologised for is no longer worth mentioning.
- **The four reviewers** that process names are in `.claude/agents/`: `review-skeptic`,
  `review-architecture`, `review-product`, `review-security`. They are checked in rather than
  left at user scope because a mandate naming agents a clone does not have degrades quietly
  into one generic reviewer, which is the failure that prompted all of this. Each declares a
  `tools:` list with no Agent tool, so a reviewer cannot spawn grandchildren by construction.
- **The plugins** are declared in `.claude/settings.json`: `superpowers`,
  `apple-platform-build-tools`, `ios-build-verify`, and five iOS skill bundles from the
  `swift-ios-skills` marketplace (`swiftui-skills`, `swift-core-skills`, `ios-engineering-skills`,
  `ios-app-framework-skills`, `ios-data-framework-skills`). The bundles replaced the single
  `all-ios-skills` plugin on 2026-09-19. Claude Code will ask you to trust the marketplaces on
  first run, which is expected. Approve them. The iOS bundles matter most day to day.
  `apple-platform-build-tools` provides the `builder` subagent that absorbs xcodebuild output, and
  delegating builds to it is what keeps a session's context from filling with logs.

  **Declaring them is not the same as getting them, and on the second machine it was not.** As of
  2026-08-02 only `superpowers` had installed unattended
  ([ROH-160](https://linear.app/rohun/issue/ROH-160), still open). Expect to check, and to repair
  by hand:

  - `apple-platform-build-tools` registered in `~/.claude/plugins/installed_plugins.json` with the
    right scope and project path, but the `installPath` directory it pointed at had never been
    created. The repair was to copy the marketplace clone into the recorded `installPath` and write
    the `.claude-plugin/plugin.json` that a working install has and that repo does not ship. The
    old `all-ios-skills` plugin failed the same way. The five bundles that replaced it have not
    been checked on a second machine.
  - `ios-build-verify` never registered at all. Its marketplace clones and then nothing follows: no
    cache entry, no `installed_plugins.json` record, no skill. The cause is still unknown. Two
    candidates have been ruled out: both its manifests are well-formed, and the
    `{"source": "url"}` shape its marketplace uses is the same shape `superpowers` uses
    successfully. Treat it as unavailable rather than as tooling you can plan around.

  Verify rather than assume: `~/.claude/plugins/installed_plugins.json` should carry a record for
  each plugin, and the `installPath` in that record should be a directory that actually exists and
  contains `.claude-plugin/plugin.json`. A missing skill at the moment you need it reads as the
  model ignoring the mandate, which is the failure mode this whole document exists to prevent.
- **The quality gate.** `.claude/settings.json` declares a `TaskCompleted` hook running
  `.claude/hooks/aura-task-gate.sh`, which runs `.claude/agent-gate.sh`: SwiftLint strict, the
  package suite with `--no-parallel`, the guard scripts (explore-rename, terrain-style,
  single-active-definition, monotonic-instants), and the task-gate handoff suite when that
  machinery itself changes. An agent that tries to call a task done with any of those red gets
  blocked and told why. The gate does not build the app or run pgTAP, both too slow per task, so
  CI can still fail after it passes. `AURA_SKIP_AGENT_GATE=1` skips it entirely — scope that to
  a single command when you need it; exported from a profile it recreates ROH-157 by hand.

### What does not, and cannot

**Linear.** The MCP connector is per-user OAuth. A workspace invite does not give that person's
Claude Code access to the board. They authorize it themselves in claude.ai connector settings or
with `/mcp` in an interactive terminal. Until they do, their sessions cannot move issues, and
keeping the board honest is part of the flow rather than optional bookkeeping.

**The global `TaskCompleted` hook, optionally.** You do not need one for Aura; the checked-in
project hook covers this repo. A global hook at `~/.claude/hooks/agent-gate.sh` shaped like the
one this repo's flow assumes (the stock one runs `<repo>/.claude/agent-gate.sh` as a project
override) will also run this repo's gate, so a machine carrying both runs the gate twice per
task. The two runs are concurrent — hooks for one event run in parallel — and serialize on
SwiftPM's build lock; warm that costs tens of seconds, cold it is two builds back to back, and
a failure is reported by both hooks, so expect the blocked-task text doubled.

That duplication is deliberate. The wrapper used to detect the global hook and step aside, but
its whole test was whether a file at that path was executable, so a zero-byte file there turned
Aura's gate off entirely with no message anywhere (ROH-157), and two attempts at a trustworthy
detection both failed adversarial review. `scripts/test-task-gate.sh` now pins the absence: no
arrangement of that path, no settings file, and no lost executable bit makes the wrapper skip
the gate, and CI runs that suite.

If the double run bothers you, put the stand-aside in your GLOBAL hook, not here — that is the
side where guessing wrong is safe, because the checked-in project hook still runs the gate no
matter what the global one decides. The stock edit is one line early in
`~/.claude/hooks/agent-gate.sh`:

```sh
# Aura carries its own TaskCompleted wrapper (ROH-157): let the project hook run the gate.
[[ -f .claude/hooks/aura-task-gate.sh ]] && exit 0
```

Unregistering the global hook instead also works but costs you its gate in every other repo.
Leave the project hook alone; it is what a fresh clone relies on.

**Picking up changes to `.claude/` mid-session.** Project configuration is read once, at session
start. A `git pull` that updates `.claude/settings.json`, `.claude/agents/`, or the hook scripts
does not reach the session you are sitting in — you have to start a new one. Nothing warns you.
The first reviewer-dispatch attempt on ROH-123 failed exactly this way, with
`Agent type 'review-skeptic' not found` in a session that had pulled the agents moments earlier.
The dangerous version of this is silent rather than loud: a session started before the reviewers
existed does not error, it just falls back to a single generic review pass, which is the original
failure the checked-in config was meant to end. After pulling anything under `.claude/`, restart
before you trust the mandate.

**The web design skills, and your own global mandate.** Never route native SwiftUI work through the
web design skills by default (`impeccable`, `design-taste-frontend`, `emil-design-eng`, and the rest
of that family), even when they are installed on your machine and your own instructions say to. The
exception is a deliberate opt-in: a plan or a person may ask for a design-review pass on one specific
native surface. The rule and its reasoning are in [CLAUDE.md](../CLAUDE.md), under "How work gets
done here".

If your own `~/.claude/CLAUDE.md` carries a standing design mandate, add a carve-out for this repo
to it by hand. A user-scope file cannot be checked in, so nothing in the clone can do it for you.

The skills are not vendored here either. Only `impeccable` (Apache 2.0) and `humanizer` (MIT) carry
a license, and this repo is public.

### Repo gates that are easy to trip

The gate catches the last two automatically now. They are still worth knowing, because reading
a blocked-task message is slower than not tripping it.

- `xcodegen generate` after every clone, branch switch, and `project.yml` change. A stale
  project fails with `cannot find X in scope` in files you did not touch, which reads like
  broken code. Nothing catches this for you.
- SwiftLint pinned to 0.64.1, not Homebrew's current. `scripts/lint.sh` runs it. There is a
  custom rule banning `async` closure default arguments (ROH-110); if it fires, default the
  parameter to nil and build the closure inside the module rather than working around the rule.
- `swift test --no-parallel` in `AuraCore`. Any new suite that builds a SwiftData container
  needs the `.swiftDataSerialized` trait, or it flakes against every other suite that registers
  the same entity descriptions. `scripts/golden-ride.sh` is the local end-to-end ride gate.

## A daily routine of your own

The owner has a private artifact that reads the live board each morning and lays out about six
development routes, each with a copy-ready session-start prompt. Same idea works here, filtered
to the independent lane so nothing surfaces that needs a second phone.

Paste this into a fresh Claude Code session in the Aura repo, once. Authorize the Linear
connector first, or it will build the page against a board it cannot read.

```
Set up a daily "Aura dev routes" briefing for me, the same way the repo describes in
docs/COLLABORATOR-TASKS.md.

Build it in two parts:

1. A private web artifact. Read docs/COLLABORATOR-TASKS.md and docs/BOARD.md first, then
   query the live Linear board (workspace linear.app/rohun, team "Rohun", key ROH) for
   Todo / In Progress / Backlog issues and the projects. Lay out about five development
   routes I could take today, ranked, with the strongest as a featured pick. For each
   route give me: the ROH issue IDs linked to linear.app, a one-line "why now", an
   effort and risk line, the current state chip, and a fully self-contained session-start
   prompt in a collapsible block that I can copy into a fresh session.

   Filter hard. Only surface issues that pass the three independence gates in
   COLLABORATOR-TASKS.md: no second device or second Apple ID, no Supabase migration or
   Apple-account action, and no collision with the Interface & Feel work still in flight
   (search overlay, Home motion, hygiene). Leave out Pause & Segmented Rides issues unless
   the owner has cleared them, and leave out Season Room, which is a different app. If an issue is assigned to someone else or already In Progress, leave it out.
   If fewer than five qualify, show fewer and say so rather than padding the list.

   Every generated prompt must tell the new session to follow the Aura dev flow: move the
   Linear issue to In Progress before starting, size the process to the risk as CLAUDE.md
   describes (small fixes need no spec, plan or reviewers; major changes name
   their risk tier), consult the matching iOS bundle skill before writing Swift, and verify at
   the tier docs/VERIFICATION.md assigns.

   Design it dark with a lime #C8FA4B accent and monospace issue IDs, matching Aura's own
   identity. Load the artifact-design skill before you write the page. Save the HTML to
   ~/.claude/artifacts/aura-dev-routes.html and publish it with the Artifact tool. Tell me
   the URL it lands on.

2. A scheduled task named aura-dev-routes that reruns this every morning at 7am and
   redeploys to that same artifact URL by passing it as the `url` parameter, so the link
   never changes. The task must re-query Linear each run, re-derive the routes against the
   same filter, and preserve the page design rather than redesigning it. If the Linear
   connector is not authorized in a given run, it should refresh what it can, republish,
   and say clearly that the board could not be reached and the routes may be stale.

Then run the task once so I can approve the Linear and Artifact tool calls up front.
```

Two things about the scheduled task worth knowing: it fires only while the app is open, and
catches up on the next launch if it missed. And the "run it once now" step at the end is not
optional. Approving those tool calls interactively is what lets the unattended runs work.
