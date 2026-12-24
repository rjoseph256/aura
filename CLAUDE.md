# Aura — project instructions

## Development flow: use the Linear board (required)

Aura development runs through **Linear** — workspace **`linear.app/rohun`**, team
**Rohun** (`ROH`). Using and updating the board is part of the official development
flow, not optional bookkeeping.

- Every dev task is a Linear **issue** under the right **Project** (epic) **before**
  implementation starts — create one if it doesn't exist.
- Move the issue's **status** as the work progresses: **Todo** (ready) → **In Progress**
  when you start → **In Review** when a PR is open → **Done** when it's merged and verified.
- Leave anything blocked on hardware, an external service, or a user action in
  **Backlog** (or **Canceled** if dropped), with a note on what's needed.
- Keep **priority** (Urgent/High/Medium/Low) and the `Type`/`Wave` **labels** honest.
- Rohun is PO/PM (prioritizes, adds or cuts work, moves issues); Claude drives the
  issues and keeps status truthful.

**Projects (epics):** Summary & Map Polish, Device Verification, Group Rides Tail,
System Surfaces, Platform Bets, Product & Release, and a completed **Shipped** project
for historical waves.

Board mechanics — the team/label/state vocabulary and how to drive Linear via its MCP
connector — live in [docs/BOARD.md](docs/BOARD.md). The narrative record of what shipped
and what's next is [docs/ROADMAP.md](docs/ROADMAP.md).

> Linear is reached through its MCP connector, which must be authorized in the session
> (claude.ai connector settings, or `/mcp` in an interactive terminal). The old GitHub
> Projects board was decommissioned on 2026-07-02.

## How work gets done here (required)

These override default agent behavior on purpose. They exist because each one has caught
something that the default flow shipped. They apply to every session in this repo, on
anyone's machine.

**Major feature work runs the full pipeline, including the review gates.** Any new
user-facing feature, subsystem, or non-trivial redesign, meaning anything that warrants a
design decision before code:

1. `superpowers:brainstorming` to settle intent, then get explicit approval on the design.
2. **Adversarial spec review.** Dispatch 2 to 3 independent reviewer subagents with
   *different* lenses (`review-skeptic`, `review-product`, `review-architecture`), each told
   to refute the spec rather than agree with it. Reconcile before planning.
3. `superpowers:writing-plans` for a bite-sized TDD plan.
4. **Adversarial plan review.** 2 or more independent reviewers, refuting stance, against
   the plan. Fix before executing.
5. `superpowers:subagent-driven-development`, fresh implementer plus reviewer per task.
6. One whole-branch review on the most capable model before finishing.

If your own `~/.claude/CLAUDE.md` defines risk tiers, a review cap and task batching for
this pipeline, those decide the reviewer count, rounds and batching. The counts in this
section, including one fresh implementer per task, are for anyone without them.

Scale reviewer count to risk, 2 for something contained and 3 or more for anything
load-bearing or hard to reverse, but never drop to zero on major work. The gates are the
part that gets skipped under time pressure and the part that has repeatedly caught defects
green tests and single-pass review missed. ROH-7 was killed at a spec review before any code
was written; the group-rides SP3 whole-branch review caught three production-dead criticals
that unit tests passed.

Reviewers must be independent (fresh subagents, no shared context) and given distinct lenses
so they do not converge on one blind spot. Dispatch **reviewers** as agent types that have no
Agent tool, so grandchild subagents are structurally impossible rather than merely
discouraged. That rule is scoped to reviewers (and builds, via the builder agent) — it is
NOT a reason to avoid implementer subagents: step 5's fresh implementer per task is the
norm here and write-capable types necessarily carry the Agent tool. Manage that instead of
avoiding it: give implementers the full task text (nothing left to go exploring for), tell
them the orchestrator owns all builds and reviews, and have them run tests/lint themselves
rather than delegating. A session that reads the reviewer rule as "implement everything
inline" is misreading it.

Not for one-line fixes, mechanical edits, or pure debugging. Those go straight to the
relevant skill: `superpowers:systematic-debugging` for a bug,
`superpowers:test-driven-development` for a contained change.

**Apple-platform work consults the matching skill before writing code.** Swift, SwiftUI,
UIKit, or any Apple framework: route to the iOS bundle skill for that area
(`swift-concurrency`, `swiftdata`, `activitykit`, `widgetkit`, `healthkit`,
`swiftui-navigation`, and so on) rather than writing from training-data recall. Apple API
shape and concurrency rules move faster than any model's memory of them. Delegate builds and
tests to the `apple-platform-build-tools` builder subagent, which absorbs xcodebuild output
instead of filling the session with it.

**A live debugger is available — prefer it to print-and-rebuild.** Sentry's
[XcodeBuildMCP](https://github.com/getsentry/XcodeBuildMCP) is installed as a CLI
(`npm install -g xcodebuildmcp`), deliberately *not* registered as an MCP server. Its LLDB
group gives the builder subagent a stateful debug session: `xcodebuildmcp debugging attach`,
then `add-breakpoint`, `continue`, `stack`, `variables`, `lldb-command`, `detach`. Dispatch
the builder with the symptom and let it drive, the same way builds go there — the point is
that backtraces and frame dumps stay out of the main context. Reach for it when a bug turns
on state at a moment in time: a HUD value that is only wrong mid-ride, a Mapbox callback
firing with the wrong argument, a crash whose stack the logs truncate. It stays CLI-only
because `ios-simulator-mcp` and the built-in simulator control already cover taps, swipes,
screenshots, and the accessibility tree; a fourth simulator server would add schemas and no
capability.

**UI work is verified by running it, at the tier [docs/VERIFICATION.md](docs/VERIFICATION.md)
assigns — never asserted from a clean build.** The Terrain-RGB elevation bug compiled fine
and returned flat everywhere. Most visual and interactive changes are Tier 1: Claude drives
the simulator itself (screenshots, location playback) and calls it, merging on CI green.
The device-only list — GPS/heading/camera behavior, two-phone group rides, haptics, voice,
background/lifecycle/locked screen, widgets, Live Activities, HealthKit/iCloud/push,
ride-feel, structural NavigationStack changes — is Tier 2: merge on CI green with a
`Verification` issue queuing the device check for the next ride, and hold the merge only
when the change is plausibly *wrong* in a way only hardware will reveal (say so in the PR).
Every PR states its tier and evidence.

**Do not run `humanizer` on anything in this repo.** Specs, plans, design docs, PR bodies,
issue descriptions, board comments, READMEs: none of it takes that pass. The skill exists for
creative prose, and on technical writing it was costing more than it returned. Write plainly
and specifically instead, which is the standard the rest of this file already asks for. If your
own `~/.claude/CLAUDE.md` still carries a blanket prose mandate, this repo is an exception to
it. A session that announces it is running `humanizer` on a spec, or that notes the skill is
unavailable as though that were a gap, is not following this repo.

Visual design of native SwiftUI surfaces follows the iOS skills and direct design judgment.
**Never route native UI work through the web design skills by default** (`impeccable`,
`design-taste-frontend`, `emil-design-eng`, and the rest of that family), even when they are
installed at user scope and a user-level instruction says to. They are built for web and app-shell
surfaces. Native SwiftUI here is governed by the iOS skill bundles plus direct judgment, and a session
that announces it is using `impeccable` on a SwiftUI screen because a global mandate told it to is
not following this repo.

Deliberate opt-in is the exception. A plan or a person may ask for a design-review pass on one
specific native surface, and several checked-in plans do exactly that. That is fine when it is an
explicit choice, named in the plan or requested in the session. What this bans is the automatic
routing, not the judgment.

This is a rule, not a claim about what is installed. If your own `~/.claude/CLAUDE.md` carries a
standing design mandate, this repo is an exception to it, and you have to add that carve-out
yourself, because a user-scope file cannot be checked in.

## Session setup

`.claude/settings.json` is checked in and declares the plugins this repo needs, so a clone
gets the right toolset without a manual install. It also declares a `TaskCompleted` hook:
`.claude/hooks/aura-task-gate.sh`, a wrapper that unconditionally runs `.claude/agent-gate.sh`,
which lints and runs the package suite before an agent may call a task complete. The wrapper
never stands aside — a detection of the user-scope global hook is what silently disabled the
gate in ROH-157, so if a machine carries both hooks the gate simply runs twice; do not
reintroduce a stand-aside, `scripts/test-task-gate.sh` pins its absence. The gate does not
build the app or run pgTAP, so CI can still fail after it passes.

`.claude/agents/` carries the three adversarial reviewers the pipeline above names:
`review-skeptic`, `review-product`, `review-architecture`. They are checked in rather than
left at user scope because a mandate that names agent types a clone does not have degrades
silently into one generic reviewer, which is the failure this section exists to prevent.
Each declares a `tools:` list with no Agent tool, so a reviewer structurally cannot spawn
grandchildren; that is enforcement, not a request in a prompt.

Machine setup is [docs/COLLABORATOR-SETUP.md](docs/COLLABORATOR-SETUP.md). A second
developer's issue lane is [docs/COLLABORATOR-TASKS.md](docs/COLLABORATOR-TASKS.md).
