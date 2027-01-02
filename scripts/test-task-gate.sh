#!/usr/bin/env bash
# ROH-157: prove .claude/hooks/aura-task-gate.sh always runs the project gate.
#
# It used to stand aside whenever an executable file existed at
# ~/.claude/hooks/agent-gate.sh, on the theory that a global hook there would run
# the project gate instead. A zero-byte file was enough to satisfy that, so Sidetrack's
# gate silently stopped running: no lint, no tests, no guard scripts, nothing
# changed in the repo, and no message anywhere.
#
# The fix deleted the decision rather than improving it, so what needs pinning is
# an absence: no arrangement of that path, no settings file, no lost executable
# bit on the gate makes the wrapper skip it. Inside a Sidetrack-shaped repo the gate
# runs or the task is blocked loudly; the suite exists to fail the moment someone
# reintroduces a silent exit.
#
# "Ran" is observed through a stubbed project gate that records its own invocation,
# never inferred from the wrapper's exit code — a wrapper that dies before doing
# anything also exits without running the gate, and the two must not look alike.
# The stub honours AURA_SKIP_AGENT_GATE the way the real gate does, so a wrapper
# that injects the escape hatch into the gate's environment reads as "did not run".
set -uo pipefail
cd "$(dirname "$0")/.." || exit 2

# Exported GIT_* variables (a `git rebase --exec`, a run from inside a git hook,
# tooling that sets GIT_DIR) would make the lab's `git rev-parse` resolve to the
# REAL repo, whose gate runs this script. That is a recursion this suite must not
# depend on luck to avoid. CLAUDE_CONFIG_DIR would let the ambient environment
# reach past the lab's synthetic HOME, and the skip variables would blind the
# stub gates. All defensive, all cheap.
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_OBJECT_DIRECTORY
unset CLAUDE_CONFIG_DIR CLAUDE_PROJECT_DIR
unset AURA_SKIP_AGENT_GATE CLAUDE_SKIP_AGENT_GATE
# Ambient git configuration is another way in: GIT_CONFIG_GLOBAL / _SYSTEM /
# _COUNT and XDG_CONFIG_HOME all reach the lab's git invocations no matter what
# HOME is set to.
unset GIT_CONFIG_GLOBAL GIT_CONFIG_SYSTEM GIT_CONFIG_COUNT XDG_CONFIG_HOME

WRAPPER="$PWD/.claude/hooks/aura-task-gate.sh"
[[ -f "$WRAPPER" ]] || { echo "FAIL: $WRAPPER missing"; exit 2; }

LAB="$(mktemp -d)" && [[ -d "$LAB" ]] || { echo "FAIL: mktemp -d failed"; exit 2; }
# TERM/INT too: the gate runs this suite under a timeout, and bash does not run
# EXIT traps on an uncaught SIGTERM — a timed-out run would leak the lab tree.
# On a FAILING run the lab is preserved and its path printed: a failure whose
# evidence deletes itself cannot be diagnosed, only re-rolled (seen once as an
# unreproducible one-in-fourteen failure during the ROH-159 review).
trap 'if [[ "${failures:-0}" -eq 0 ]]; then rm -rf "$LAB"; else echo "suite lab preserved for diagnosis: $LAB"; fi' EXIT
# A hung-and-killed suite is the LEAST reproducible failure class — exactly
# the one whose evidence must survive, so TERM/INT preserve the lab too. The
# cost is a leaked temp tree per killed run; the OS temp cleaner owns those.
trap 'echo "suite lab preserved after kill: $LAB" >&2; exit 143' TERM INT
# If TMPDIR ever sits inside a git repo (Linux mktemp honours TMPDIR; macOS
# usually pins it elsewhere), discovery from $LAB/notarepo would walk up out of
# the lab, find that repo, and run whatever gate it carries. The ceiling stops
# discovery at the lab boundary; probed directly: with an enclosing repo around
# the lab, rev-parse fails inside it exactly as the scenarios assume.
export GIT_CEILING_DIRECTORIES="$LAB"
failures=0
pass() { printf '  ok    %-50s %s\n' "$1" "$2"; }
fail() { printf '  FAIL  %-50s %s\n' "$1" "$2"; failures=$((failures + 1)); }

# The registration is the most fragile link: if .claude/settings.json stops
# declaring the wrapper as a TaskCompleted hook, nothing below ever runs again on
# a fresh session, and no lab scenario can see that. Pin the real file.
check_registration() {
  local ok
  ok="$(python3 - <<'EOF' 2>/dev/null
import json
cfg = json.load(open(".claude/settings.json"))
cmds = [h.get("command", "")
        for m in cfg.get("hooks", {}).get("TaskCompleted", [])
        for h in m.get("hooks", [])]
hit = [c for c in cmds if "aura-task-gate.sh" in c]
print("ok" if hit and all(c.strip().startswith("bash ") for c in hit) else "bad")
EOF
)"
  if [[ "$ok" == ok ]]; then
    pass "settings.json registers the wrapper" "TaskCompleted -> bash aura-task-gate.sh"
  else
    fail "settings.json registers the wrapper" "no bash-invoked TaskCompleted entry names aura-task-gate.sh"
  fi
}

# A throwaway repo whose project gate records that it ran and exits $1.
# gate_mode: exec (default), nonexec, or missing.
make_repo() {
  local rc="${1:-0}" gate_mode="${2:-exec}" repo="${LAB:?}/repo"
  rm -rf "$repo"; mkdir -p "$repo/.claude/hooks"
  git -C "$repo" init -q
  cp "$WRAPPER" "$repo/.claude/hooks/aura-task-gate.sh"
  chmod +x "$repo/.claude/hooks/aura-task-gate.sh"
  if [[ "$gate_mode" != missing ]]; then
    cat >"$repo/.claude/agent-gate.sh" <<EOF
#!/usr/bin/env bash
[[ -n "\${AURA_SKIP_AGENT_GATE:-}" ]] && exit 0
touch "${LAB:?}/PROJECT_GATE_RAN"
echo "stub gate output"
exit $rc
EOF
    if [[ "$gate_mode" == nonexec ]]; then chmod -x "$repo/.claude/agent-gate.sh"
    else chmod +x "$repo/.claude/agent-gate.sh"; fi
  fi
  printf '%s\n' "$repo"
}

# $1 = the global hook's shape, $2 = whether a settings file registers it.
make_home() {
  local hook="$1" reg="$2" home="${LAB:?}/home" h
  rm -rf "$home"; mkdir -p "$home/.claude/hooks"
  h="$home/.claude/hooks/agent-gate.sh"
  case "$hook" in
    absent) ;;
    empty)      : >"$h"; chmod +x "$h" ;;
    nonexec)    printf '#!/bin/sh\nexec ./.claude/agent-gate.sh\n' >"$h"; chmod -x "$h" ;;
    delegating) printf '#!/bin/sh\nexec ./.claude/agent-gate.sh\n' >"$h"; chmod +x "$h" ;;
  esac
  if [[ "$reg" == registered ]]; then
    printf '{"hooks":{"TaskCompleted":[{"hooks":[{"command":"~/.claude/hooks/agent-gate.sh"}]}]}}\n' \
      >"$home/.claude/settings.json"
  fi
  printf '%s\n' "$home"
}

# scenario <name> <hook> <reg> [extra env assignments...]
scenario() {
  local name="$1" hook="$2" reg="$3"; shift 3
  local repo home rc
  repo="$(make_repo 0)"; home="$(make_home "$hook" "$reg")"
  rm -f "$LAB/PROJECT_GATE_RAN"
  ( cd "$repo" && env HOME="$home" "$@" bash ./.claude/hooks/aura-task-gate.sh </dev/null >/dev/null 2>&1 ); rc=$?
  if [[ ! -e "$LAB/PROJECT_GATE_RAN" ]]; then
    fail "$name" "the gate did not run (exit $rc)"
  elif [[ $rc -ne 0 ]]; then
    fail "$name" "gate ran but the wrapper exited $rc, not 0"
  else
    pass "$name" "gate ran"
  fi
}

# ROH-187: parsing the registration pins the string, but only EXECUTING it
# proves the command line the harness actually runs reaches the gate. The hooks
# reference lists where CLAUDE_PROJECT_DIR is set yet never guarantees it for
# every session type (headless, SDK, scheduled), and an unset or empty variable
# in the unguarded form becomes `bash /.claude/hooks/...` -> exit 127 -> a
# NON-blocking hook error: the ROH-157 silent-ungated-pass shape through the
# one link the by-path scenarios cannot see. The lab unsets CLAUDE_PROJECT_DIR
# globally for hermeticity, so the "set" case reintroduces it explicitly here,
# per scenario, rather than loosening the global unset.
registration_scenario() {  # <name> <set|unset|empty>
  local name="$1" mode="$2" cmd repo home rc
  cmd="$(python3 - <<'EOF' 2>/dev/null
import json
cfg = json.load(open(".claude/settings.json"))
for m in cfg.get("hooks", {}).get("TaskCompleted", []):
    for h in m.get("hooks", []):
        c = h.get("command", "")
        if "aura-task-gate.sh" in c:
            print(c)
            raise SystemExit
EOF
)"
  if [[ -z "$cmd" ]]; then
    fail "$name" "could not extract the registered command from settings.json"
    return
  fi
  repo="$(make_repo 0)"; home="$(make_home absent unregistered)"
  rm -f "$LAB/PROJECT_GATE_RAN"; mkdir -p "$repo/sub"
  case "$mode" in
    set)   ( cd "$repo" && env -u CLAUDE_PROJECT_DIR HOME="$home" CLAUDE_PROJECT_DIR="$repo" bash -c "$cmd" </dev/null >/dev/null 2>&1 ) ;;
    unset) ( cd "$repo" && env -u CLAUDE_PROJECT_DIR HOME="$home" bash -c "$cmd" </dev/null >/dev/null 2>&1 ) ;;
    empty) ( cd "$repo" && env -u CLAUDE_PROJECT_DIR HOME="$home" CLAUDE_PROJECT_DIR= bash -c "$cmd" </dev/null >/dev/null 2>&1 ) ;;
    # The subdir modes are the discriminating ones: cwd != project root is the
    # only shape where the variable does real work, so a registration that
    # quietly ignores it (bash ./.claude/...) can only be caught from here.
    subdir-set)   ( cd "$repo/sub" && env -u CLAUDE_PROJECT_DIR HOME="$home" CLAUDE_PROJECT_DIR="$repo" bash -c "$cmd" </dev/null >/dev/null 2>&1 ) ;;
    subdir-unset) ( cd "$repo/sub" && env -u CLAUDE_PROJECT_DIR HOME="$home" bash -c "$cmd" </dev/null >/dev/null 2>&1 ) ;;
  esac; rc=$?
  if [[ "$mode" == subdir-unset ]]; then
    # With the variable unset AND cwd off the root, the wrapper may be
    # unreachable — that is allowed, but only as a BLOCK (exit 2), never as a
    # silent ungated pass. Running the gate normally is also fine.
    if [[ -e "$LAB/PROJECT_GATE_RAN" && $rc -eq 0 ]] || [[ $rc -eq 2 ]]; then
      pass "$name" "no silent ungated pass (exit $rc)"
    else
      fail "$name" "silent ungated pass shape: gate ran=$([[ -e $LAB/PROJECT_GATE_RAN ]] && echo yes || echo no), exit $rc"
    fi
  elif [[ ! -e "$LAB/PROJECT_GATE_RAN" ]]; then
    fail "$name" "the registered command did not run the gate (exit $rc)"
  elif [[ $rc -ne 0 ]]; then
    fail "$name" "gate ran but the registered command exited $rc, not 0"
  else
    pass "$name" "registered command reached the gate"
  fi
}

echo "aura-task-gate.sh — registration"
check_registration
registration_scenario "registered command runs, CLAUDE_PROJECT_DIR set"   set
registration_scenario "registered command runs, CLAUDE_PROJECT_DIR unset" unset
registration_scenario "registered command runs, CLAUDE_PROJECT_DIR empty" empty
registration_scenario "registered command from a subdir, var set"         subdir-set
registration_scenario "registered command from a subdir, var unset"       subdir-unset

echo "aura-task-gate.sh — the gate always runs"

# The four shapes ROH-157 reproduced. Two of them used to skip the gate entirely;
# the "registered AND delegating" one is what made a stand-aside look reasonable
# in the first place. The config-dir arrangement is the "smarter" reintroduction
# a future stand-aside would most plausibly key on.
scenario "no global hook"                            absent     unregistered
scenario "executable global hook, unregistered"      delegating unregistered
scenario "global hook present but not executable"    nonexec    registered
scenario "zero-byte executable global hook"          empty      unregistered
scenario "global hook registered AND delegating"     delegating registered
scenario "hook via CLAUDE_CONFIG_DIR + XDG dirs"     delegating registered \
  "CLAUDE_CONFIG_DIR=$LAB/home/.claude" "XDG_CONFIG_HOME=$LAB/home"

# The project gate's own state must never produce a silent skip: a lost exec bit
# still runs (the wrapper invokes it through bash), and a missing gate blocks
# loudly instead of passing.
run_gate_nonexec() {
  local repo home rc
  repo="$(make_repo 0 nonexec)"; home="$(make_home absent unregistered)"
  rm -f "$LAB/PROJECT_GATE_RAN"
  ( cd "$repo" && HOME="$home" bash ./.claude/hooks/aura-task-gate.sh </dev/null >/dev/null 2>&1 ); rc=$?
  if [[ -e "$LAB/PROJECT_GATE_RAN" && $rc -eq 0 ]]; then
    pass "project gate without exec bit still runs" "gate ran"
  else
    fail "project gate without exec bit still runs" "ran=$([[ -e $LAB/PROJECT_GATE_RAN ]] && echo yes || echo no), exit $rc"
  fi
}
run_gate_nonexec

run_gate_missing() {
  local repo home out rc
  repo="$(make_repo 0 missing)"; home="$(make_home absent unregistered)"
  out="$( cd "$repo" && HOME="$home" bash ./.claude/hooks/aura-task-gate.sh </dev/null 2>&1 >/dev/null )"; rc=$?
  if [[ $rc -eq 2 ]] && grep -q "missing" <<<"$out"; then
    pass "missing project gate blocks loudly" "exit 2 with reason"
  else
    fail "missing project gate blocks loudly" "expected exit 2 + message, got $rc: $out"
  fi
}
run_gate_missing

echo "aura-task-gate.sh — hook protocol"

# The header calls the stdin drain load-bearing. Assert it: whatever the wrapper
# leaves unread would still be waiting for the next reader.
run_drain() {
  local repo home leftover
  repo="$(make_repo 0)"; home="$(make_home absent unregistered)"
  leftover="$( cd "$repo" && printf 'HOOK_PAYLOAD_JSON\n' |
    { HOME="$home" bash ./.claude/hooks/aura-task-gate.sh >/dev/null 2>&1; cat; } )"
  if [[ -z "$leftover" ]]; then
    pass "stdin payload is drained" "nothing left for the next reader"
  else
    fail "stdin payload is drained" "left behind: $leftover"
  fi
}
run_drain

# A failing project gate has to block, and say why — for the exit code the real
# gate uses (2) and for codes it does not (a crashed or missing-toolchain gate).
run_failing_gate() {
  local code="$1" repo home out rc
  repo="$(make_repo "$code")"; home="$(make_home absent unregistered)"
  out="$( cd "$repo" && HOME="$home" bash ./.claude/hooks/aura-task-gate.sh </dev/null 2>&1 >/dev/null )"; rc=$?
  if [[ $rc -eq 2 ]] && grep -q "stub gate output" <<<"$out"; then
    pass "gate exit $code blocks" "wrapper exit 2, stderr forwarded"
  else
    fail "gate exit $code blocks" "expected exit 2 with output, got $rc: $out"
  fi
}
run_failing_gate 2
run_failing_gate 1
run_failing_gate 127

# Outside a repo there is nothing to gate: fail open rather than block a task.
run_outside_repo() {
  local home rc repo dir="$LAB/notarepo"
  repo="$(make_repo 0)"; mkdir -p "$dir"; home="$(make_home absent unregistered)"
  # The lab's copy, not the live one: the live wrapper would find the real repo if
  # mktemp ever landed inside one, and the real gate runs this script.
  ( cd "$dir" && HOME="$home" bash "$repo/.claude/hooks/aura-task-gate.sh" </dev/null >/dev/null 2>&1 ); rc=$?
  if [[ $rc -eq 0 ]]; then
    pass "outside a git repo, fails open" "exit 0"
  else
    fail "outside a git repo, fails open" "expected exit 0, got $rc"
  fi
}
run_outside_repo

# A repo that does NOT carry the wrapper is someone else's checkout: stay out of
# the way even though it has no gate.
run_foreign_repo() {
  local home rc dir="$LAB/foreignrepo" repo
  repo="$(make_repo 0)"; home="$(make_home absent unregistered)"
  rm -rf "$dir"; mkdir -p "$dir"; git -C "$dir" init -q
  ( cd "$dir" && HOME="$home" bash "$repo/.claude/hooks/aura-task-gate.sh" </dev/null >/dev/null 2>&1 ); rc=$?
  if [[ $rc -eq 0 ]]; then
    pass "foreign repo without the wrapper, fails open" "exit 0"
  else
    fail "foreign repo without the wrapper, fails open" "expected exit 0, got $rc"
  fi
}
run_foreign_repo

# `set -u` plus an unset HOME used to abort the wrapper before it decided anything,
# and a TaskCompleted hook exiting 1 lets the task through ungated.
run_home_unset() {
  local repo rc
  repo="$(make_repo 0)"; rm -f "$LAB/PROJECT_GATE_RAN"
  ( cd "$repo" && env -u HOME bash ./.claude/hooks/aura-task-gate.sh </dev/null >/dev/null 2>&1 ); rc=$?
  if [[ -e "$LAB/PROJECT_GATE_RAN" && $rc -eq 0 ]]; then
    pass "HOME unset still runs the gate" "exit 0"
  else
    fail "HOME unset still runs the gate" "ran=$([[ -e $LAB/PROJECT_GATE_RAN ]] && echo yes || echo no), exit $rc"
  fi
}
run_home_unset

echo "agent-gate.sh — the survey must not skip published work (ROH-156)"

# These scenarios run the PRODUCTION path — the real wrapper invoking the real
# gate — inside a Sidetrack-shaped lab repo with a real origin. The first round of
# ROH-156 review proved two things these labs now encode:
#   - Asserting on streams the wrapper discards proves nothing. Announcements
#     are asserted on what the wrapper actually lets through.
#   - "Inspected" is observed via PATH stubs recording their own invocation,
#     and "the whole tree was surveyed" via a recording stub at
#     scripts/test-task-gate.sh in the lab: the handoff guard fires only when
#     the survey reached the tracked tree, so a fallback that surveys less than
#     the whole tree cannot fake it.
# The labs run under a synthetic HOME like every other scenario here — the
# ambient ~/.gitconfig (commit.gpgsign, core.hooksPath) must not reach the lab's
# git calls, and these are the only scenarios that run git commit at all.
REAL_GATE="$PWD/.claude/agent-gate.sh"
REAL_WRAPPER="$PWD/.claude/hooks/aura-task-gate.sh"
SURVEY_HOME="${LAB:?}/survey-home"; mkdir -p "$SURVEY_HOME"
sgit() { env HOME="$SURVEY_HOME" git "$@"; }

make_survey_lab() {  # [default_branch]
  local branch="${1:-main}" root="${LAB:?}/survey" w
  rm -rf "$root"; mkdir -p "$root/bin"
  printf '#!/bin/bash\necho "swiftlint $*" >> "%s/INVOKED"; exit 0\n' "$root" >"$root/bin/swiftlint"
  printf '#!/bin/bash\necho "swift $*" >> "%s/INVOKED"; exit 0\n' "$root" >"$root/bin/swift"
  chmod +x "$root/bin/swiftlint" "$root/bin/swift"
  sgit init -q --bare "$root/origin.git"
  sgit clone -q "$root/origin.git" "$root/work" 2>/dev/null
  w="$root/work"
  sgit -C "$w" config user.email lab@example.invalid
  sgit -C "$w" config user.name lab
  sgit -C "$w" checkout -q -b "$branch"
  # Sidetrack-shaped: a Swift source tree, a SidetrackCore dir for the test cd, inert
  # guard scripts, the REAL wrapper and gate as the lab's own machinery, and a
  # recording stub where the handoff suite would be (it also terminates the
  # gate->suite->gate recursion at depth one inside the lab).
  mkdir -p "$w/Sidetrack/Sources" "$w/scripts" "$w/SidetrackCore" "$w/.claude/hooks"
  printf 'enum Seed {}\n' >"$w/Sidetrack/Sources/Seed.swift"
  printf 'notes\n' >"$w/NOTES.md"
  : >"$w/SidetrackCore/.keep"   # tracked, so clones of the lab get the dir too
  local g
  for g in check-explore-rename check-terrain-style check-single-active-definition check-monotonic-instants; do
    printf '#!/bin/bash\necho "guard %s" >> "%s/INVOKED"; exit 0\n' "$g" "$root" >"$w/scripts/$g.sh"
  done
  printf '#!/bin/bash\necho "handoff-suite" >> "%s/INVOKED"; exit 0\n' "$root" >"$w/scripts/test-task-gate.sh"
  cp "$REAL_GATE" "$w/.claude/agent-gate.sh"
  cp "$REAL_WRAPPER" "$w/.claude/hooks/aura-task-gate.sh"
  sgit -C "$w" add -A
  sgit -C "$w" commit -qm baseline
  sgit -C "$w" push -q origin "$branch"
  # Production clones carry refs/remotes/origin/HEAD; the labs must too, or the
  # gate's preferred baseline candidate is never exercised here.
  sgit -C "$w" remote set-head origin "$branch"
  printf '%s\n' "$root"
}

# Streams are captured separately on purpose: the wrapper's contract is
# stdout on success (the debug log is where a passing hook's stdout goes) and
# stderr on a block (what the agent is shown). A message on the wrong stream is
# a message in the wrong place, and a merged capture could not see that.
run_survey() {  # <root> [workdir]; sets SURVEY_RC, SURVEY_OUT, SURVEY_ERR, SURVEY_INVOKED
  local root="$1" w="${2:-$1/work}"
  rm -f "$root/INVOKED"
  SURVEY_OUT="$( cd "$w" && env HOME="$SURVEY_HOME" PATH="$root/bin:$PATH" \
    bash ./.claude/hooks/aura-task-gate.sh </dev/null 2>"$root/ERR" )"; SURVEY_RC=$?
  SURVEY_ERR="$(cat "$root/ERR" 2>/dev/null || true)"
  SURVEY_INVOKED="$(cat "$root/INVOKED" 2>/dev/null || true)"
}

inspected()  { grep -q '^swiftlint' <<<"$SURVEY_INVOKED" && grep -q '^swift test' <<<"$SURVEY_INVOKED"; }
whole_tree() { grep -q '^handoff-suite' <<<"$SURVEY_INVOKED"; }
survey_diag() { printf 'exit %s, invoked=[%s], out=[%s], err=[%s]' "$SURVEY_RC" "${SURVEY_INVOKED//$'\n'/, }" "${SURVEY_OUT//$'\n'/ | }" "${SURVEY_ERR//$'\n'/ | }"; }

# ROH-156 case 1: work committed and pushed on main, tree clean, HEAD ==
# origin/main. The change survey is empty at exactly the moment the code left
# the machine unverified — the gate must widen to the whole tree, and say so
# through the wrapper, where an agent can actually encounter it.
survey_published_clean() {
  local root expected; root="$(make_survey_lab)"
  printf 'struct A {}\n' >"$root/work/Sidetrack/Sources/A.swift"
  sgit -C "$root/work" add -A && sgit -C "$root/work" commit -qm work && sgit -C "$root/work" push -q origin main
  # The announced count is the teeth of "whole tree": a fallback that surveys a
  # subset, or drops the union with the change survey, announces a wrong number.
  expected="$(sgit -C "$root/work" ls-files | wc -l | tr -d ' ')"
  run_survey "$root"
  if [[ $SURVEY_RC -eq 0 ]] && inspected && whole_tree && grep -q 'published tip' <<<"$SURVEY_OUT" \
      && grep -q "($expected files)" <<<"$SURVEY_OUT"; then
    pass "published tip, clean tree: inspects whole tree" "lint+tests+handoff ran, $expected files announced"
  else
    fail "published tip, clean tree: inspects whole tree" "expected ($expected files); $(survey_diag)"
  fi
}
survey_published_clean

# The self-disarm trap: at the published tip, one line of incidental non-Swift
# dirt (the shape swift test itself leaves in SidetrackCore/Package.resolved) must
# not suppress the fallback. Emptiness is not the trigger; being at the
# published tip is.
survey_published_with_dirt() {
  local root expected; root="$(make_survey_lab)"
  printf 'struct A {}\n' >"$root/work/Sidetrack/Sources/A.swift"
  sgit -C "$root/work" add -A && sgit -C "$root/work" commit -qm work && sgit -C "$root/work" push -q origin main
  printf 'stray\n' >>"$root/work/NOTES.md"
  printf 'brand new\n' >"$root/work/UNTRACKED.md"
  # Union pinned by arithmetic: every tracked file plus the one untracked file.
  expected="$(( $(sgit -C "$root/work" ls-files | wc -l | tr -d ' ') + 1 ))"
  run_survey "$root"
  if [[ $SURVEY_RC -eq 0 ]] && inspected && whole_tree && grep -q "($expected files)" <<<"$SURVEY_OUT"; then
    pass "published tip + non-Swift dirt still inspects" "fallback not suppressed, union intact"
  else
    fail "published tip + non-Swift dirt still inspects" "expected ($expected files); $(survey_diag)"
  fi
}
survey_published_with_dirt

# A branch name is not a discriminator: a feature branch sitting at the
# published tip is byte-identical in git whether it got there by a reviewed
# merge or a direct `git push HEAD:main`. Both inspect — that is the deliberate
# cost of not being gameable by a rename.
survey_published_feature_branch() {
  local root; root="$(make_survey_lab)"
  printf 'struct A {}\n' >"$root/work/Sidetrack/Sources/A.swift"
  sgit -C "$root/work" add -A && sgit -C "$root/work" commit -qm work && sgit -C "$root/work" push -q origin main
  sgit -C "$root/work" checkout -q -b claude/at-tip
  run_survey "$root"
  if [[ $SURVEY_RC -eq 0 ]] && inspected && whole_tree; then
    pass "feature branch at published tip inspects" "SHA match, not branch name"
  else
    fail "feature branch at published tip inspects" "$(survey_diag)"
  fi
}
survey_published_feature_branch

# Detached HEAD at the published tip (bisect, rebase mid-flight) is the same
# published state and must inspect too.
survey_published_detached() {
  local root; root="$(make_survey_lab)"
  sgit -C "$root/work" checkout -q --detach
  run_survey "$root"
  if [[ $SURVEY_RC -eq 0 ]] && inspected && whole_tree; then
    pass "detached HEAD at published tip inspects" "SHA match survives detachment"
  else
    fail "detached HEAD at published tip inspects" "$(survey_diag)"
  fi
}
survey_published_detached

# master-default repos resolve their baseline too.
survey_published_master() {
  local root; root="$(make_survey_lab master)"
  run_survey "$root"
  if [[ $SURVEY_RC -eq 0 ]] && inspected && whole_tree && grep -q 'published tip' <<<"$SURVEY_OUT"; then
    pass "master-default repo inspects at published tip" "origin/master resolved"
  else
    fail "master-default repo inspects at published tip" "$(survey_diag)"
  fi
}
survey_published_master

# The genuinely benign shape: HEAD strictly BEHIND the published tip (a feature
# tip after someone else's merge advanced main). Nothing new exists to check,
# so skipping stays correct — but the skip must be visible through the wrapper,
# because a silent no-op is indistinguishable from inspected-and-passed.
survey_behind_tip_skips_visibly() {
  local root; root="$(make_survey_lab)"
  printf 'enum Seed2 {}\n' >"$root/work/Sidetrack/Sources/Seed2.swift"
  sgit -C "$root/work" add -A && sgit -C "$root/work" commit -qm advance && sgit -C "$root/work" push -q origin main
  sgit -C "$root/work" checkout -q -b claude/behind HEAD~1
  run_survey "$root"
  if [[ $SURVEY_RC -eq 0 && -z "$SURVEY_INVOKED" ]] && grep -q 'nothing to inspect' <<<"$SURVEY_OUT"; then
    pass "tip strictly behind published main skips visibly" "skip announced through wrapper"
  else
    fail "tip strictly behind published main skips visibly" "$(survey_diag)"
  fi
}
survey_behind_tip_skips_visibly

# Regression pin on the ordinary path: unpushed work on a feature branch keeps
# inspecting exactly as before — no whole-tree widening, no skip message.
survey_branch_unpushed() {
  local root; root="$(make_survey_lab)"
  sgit -C "$root/work" checkout -q -b claude/wip
  printf 'struct B {}\n' >"$root/work/Sidetrack/Sources/B.swift"
  sgit -C "$root/work" add -A && sgit -C "$root/work" commit -qm wip
  run_survey "$root"
  if [[ $SURVEY_RC -eq 0 ]] && inspected && ! whole_tree \
      && ! grep -q 'whole tracked tree\|nothing to inspect' <<<"$SURVEY_OUT"; then
    pass "unpushed feature work inspects as before" "lint+tests ran, survey not widened"
  else
    fail "unpushed feature work inspects as before" "$(survey_diag)"
  fi
}
survey_branch_unpushed

# A checkout where no baseline resolves at all (single-branch clone of a
# feature branch) cannot certify "nothing new to verify", so it must fail safe
# into the whole-tree survey rather than skip.
survey_no_baseline() {
  local root w; root="$(make_survey_lab)"
  sgit -C "$root/work" checkout -q -b feature
  printf 'struct C {}\n' >"$root/work/Sidetrack/Sources/C.swift"
  sgit -C "$root/work" add -A && sgit -C "$root/work" commit -qm feature-work
  sgit -C "$root/work" push -q origin feature
  w="$root/single"
  sgit clone -q --single-branch -b feature "$root/origin.git" "$w" 2>/dev/null
  run_survey "$root" "$w"
  if [[ $SURVEY_RC -eq 0 ]] && inspected && whole_tree; then
    pass "unresolvable baseline fails safe into whole tree" "inspected despite no origin/main"
  else
    fail "unresolvable baseline fails safe into whole tree" "$(survey_diag)"
  fi
}
survey_no_baseline

# A LOCAL main must not shadow that fail-safe: with the origin/* refs gone but
# a local main present (deleted refs, or an origin configured and never
# fetched), the baseline degrades to a ref that proves nothing about what was
# published. The gate must widen, not skip — a one-command ref deletion that
# turns the gate off is the ROH-157 silent-disable class all over again.
survey_local_main_shadow() {
  local root; root="$(make_survey_lab)"
  sgit -C "$root/work" update-ref -d refs/remotes/origin/main
  sgit -C "$root/work" symbolic-ref -d refs/remotes/origin/HEAD 2>/dev/null || true
  run_survey "$root"
  if [[ $SURVEY_RC -eq 0 ]] && inspected && whole_tree; then
    pass "local main cannot shadow the origin fail-safe" "deleted origin refs still inspect"
  else
    fail "local main cannot shadow the origin fail-safe" "$(survey_diag)"
  fi
}
survey_local_main_shadow

# A stale origin/HEAD naming a SUPERSET branch is the trap: the first-resolved
# baseline then already contains HEAD, so the three-dot diff is empty AND the
# first ref's SHA differs from HEAD — both signals quiet at once. The published
# check must compare HEAD against every origin candidate, not just the first.
survey_stale_origin_head() {
  local root; root="$(make_survey_lab)"
  sgit -C "$root/work" checkout -q -b stale
  printf 'enum Ahead {}\n' >"$root/work/Sidetrack/Sources/Ahead.swift"
  sgit -C "$root/work" add -A && sgit -C "$root/work" commit -qm ahead
  sgit -C "$root/work" push -q origin stale
  sgit -C "$root/work" remote set-head origin stale
  sgit -C "$root/work" checkout -q main   # back at the published tip of origin/main
  run_survey "$root"
  if [[ $SURVEY_RC -eq 0 ]] && inspected && whole_tree && grep -q 'origin/main' <<<"$SURVEY_OUT"; then
    pass "stale origin/HEAD superset cannot mask the tip" "origin/main SHA match still fires"
  else
    fail "stale origin/HEAD superset cannot mask the tip" "$(survey_diag)"
  fi
}
survey_stale_origin_head

# origin/HEAD is what production actually resolves (whatever the remote calls
# its default). A repo whose default branch is neither main nor master only has
# origin/HEAD to offer — dropping it from the candidates must show up here.
survey_published_trunk() {
  local root; root="$(make_survey_lab trunk)"
  run_survey "$root"
  if [[ $SURVEY_RC -eq 0 ]] && inspected && whole_tree && grep -q 'published tip' <<<"$SURVEY_OUT"; then
    pass "trunk-default repo resolves via origin/HEAD" "published tip recognized"
  else
    fail "trunk-default repo resolves via origin/HEAD" "$(survey_diag)"
  fi
}
survey_published_trunk

# The failure path through the wrapper: a failing tool at the published tip
# must BLOCK, with the whole-tree blame line on stderr — the stream the agent
# is shown. Without this, a mutation that downgrades whole-tree failures to a
# warning passes every green-path check above.
survey_published_failure_blocks() {
  local root; root="$(make_survey_lab)"
  printf '#!/bin/bash\necho "swiftlint $*" >> "%s/INVOKED"\necho "lab lint violation"\nexit 1\n' "$root" >"$root/bin/swiftlint"
  run_survey "$root"
  if [[ $SURVEY_RC -eq 2 ]] && grep -q 'whole-tree survey' <<<"$SURVEY_ERR" \
      && grep -q 'lab lint violation' <<<"$SURVEY_ERR"; then
    pass "failing tool at published tip blocks with whole-tree blame" "exit 2, reason on stderr"
  else
    fail "failing tool at published tip blocks with whole-tree blame" "$(survey_diag)"
  fi
}
survey_published_failure_blocks

# -uall is load-bearing: a brand-new untracked module must not collapse to one
# "dir/" entry that matches no key (ROH-156 case 2, shipped in PR #135, pinned
# here since the survey labs now exist to pin it).
survey_untracked_module() {
  local root; root="$(make_survey_lab)"
  sgit -C "$root/work" checkout -q -b claude/newmod
  # A non-Swift commit moves HEAD off the published tip without supplying the
  # \.swift$ key — only the untracked module below can, so this red-flags a
  # survey that collapses the directory.
  printf 'docs\n' >>"$root/work/NOTES.md"
  sgit -C "$root/work" add -A && sgit -C "$root/work" commit -qm docs
  mkdir -p "$root/work/Sidetrack/Sources/NewModule"
  printf 'struct N {}\n' >"$root/work/Sidetrack/Sources/NewModule/N.swift"
  run_survey "$root"
  if [[ $SURVEY_RC -eq 0 ]] && inspected && ! whole_tree; then
    pass "untracked new module still inspects" "-uall expands the directory"
  else
    fail "untracked new module still inspects" "$(survey_diag)"
  fi
}
survey_untracked_module

# The handoff guard's time bound cannot be pinned behaviorally without a 120s
# hang in every suite run, so it is pinned statically, like the registration.
# The bound is the second argument of run() — every child goes through the same
# deadline-capped tmo inside run, so what this pins is that the call site
# declares a numeric bound at all.
check_handoff_bound() {
  if grep -qE 'run "task-gate handoff guard" [0-9]+ \. bash scripts/test-task-gate\.sh' .claude/agent-gate.sh; then
    pass "handoff guard child is time-bounded" "numeric bound present in agent-gate.sh"
  else
    fail "handoff guard child is time-bounded" "no numeric bound on the handoff guard run"
  fi
}
check_handoff_bound

echo "agent-gate.sh — the gate encloses its own deadline (ROH-159)"

# The hooks reference is explicit: a hook that reaches its timeout is CANCELED,
# its output is discarded, and it "renders no decision" — and only exit 2
# blocks. A gate that overruns the hook budget therefore lets the task through
# ungated. The gate must never rely on the harness to fail closed: it encloses
# every child under an internal budget and renders exit 2 ITSELF when the
# budget is exhausted. AURA_GATE_BUDGET is the test seam for that budget; the
# production default is pinned by check_budget_headroom below.
survey_deadline_blocks() {
  local root; root="$(make_survey_lab)"
  # A swift that hangs far past any bound the 2s budget can grant. If the
  # deadline logic is absent, this either passes after 30s (no truncation kills
  # it early enough to matter) or hangs to the child's own 600s bound — both
  # read as "no internal verdict", which is exactly the regression.
  # The hanging child IGNORES the signals a naive bound relies on: a bare
  # `perl alarm; exec` delivers SIGALRM to a child that can trap it away, and
  # `timeout` without -k sends only SIGTERM. A bound that a child can opt out
  # of is not a bound — the stub opting out is what pins the enforcement.
  printf '#!/bin/bash\ntrap "" ALRM TERM\necho "swift $*" >> "%s/INVOKED"; sleep 30; exit 0\n' "$root" >"$root/bin/swift"
  chmod +x "$root/bin/swift"
  # The handoff stub records BEFORE hanging: children past the deadline must be
  # SKIPPED, not started — a mutant that keeps blocking but still launches them
  # is only distinguishable through the invocation record and the clock.
  printf '#!/bin/bash\necho "handoff-suite" >> "%s/INVOKED"; sleep 30; exit 0\n' "$root" >"$root/work/scripts/test-task-gate.sh"
  rm -f "$root/INVOKED"
  # The wall-clock bound is load-bearing, not decoration: without the per-child
  # bound capping, the hanging child runs its full 30s, later children still
  # get deadline-skipped, and exit 2 + a deadline message both appear — the
  # only observable difference between "encloses its children" and "waits them
  # out" is elapsed time.
  local t0=$SECONDS elapsed
  SURVEY_OUT="$( cd "$root/work" && env HOME="$SURVEY_HOME" PATH="$root/bin:$PATH" AURA_GATE_BUDGET=2 \
    bash ./.claude/hooks/aura-task-gate.sh </dev/null 2>"$root/ERR" )"; SURVEY_RC=$?
  elapsed=$(( SECONDS - t0 ))
  SURVEY_ERR="$(cat "$root/ERR" 2>/dev/null || true)"
  SURVEY_INVOKED="$(cat "$root/INVOKED" 2>/dev/null || true)"
  if [[ $SURVEY_RC -eq 2 ]] && grep -qi 'deadline' <<<"$SURVEY_ERR" && (( elapsed <= 15 )) \
      && ! grep -q '^handoff-suite' <<<"$SURVEY_INVOKED"; then
    pass "exhausted budget blocks with its own verdict" "exit 2 in ${elapsed}s, post-deadline children skipped"
  else
    fail "exhausted budget blocks with its own verdict" "elapsed ${elapsed}s; $(survey_diag)"
  fi
}
survey_deadline_blocks

# A gate child that legitimately overruns its budget is one thing; a child a
# refactor quietly moved OUTSIDE run() is the regression that reopens every
# hole at once — no bound, no deadline check, and the $() pipe capture hazard
# at the wrapper. This check is a TEXTUAL LINT over the realistic spellings
# (swiftlint/swift/bash scripts/...), not a structural guarantee: a bypass
# spelled `sh`, `python3`, or through a variable-held path is invisible to it.
# It exists to kill the copy-paste regression class, which is the one that
# actually survived review round 1.
check_children_enclosed() {
  local stray
  stray="$(grep -nE 'swiftlint lint|swift test|bash scripts/' .claude/agent-gate.sh \
    | grep -vE '^[0-9]+:[[:space:]]*#' | grep -vE 'run "' || true)"
  if [[ -z "$stray" ]]; then
    pass "every gate child goes through run()" "no invocation bypasses the deadline"
  else
    fail "every gate child goes through run()" "bypasses run(): $stray"
  fi
}
check_children_enclosed

# Guard scripts are enforcement too: a change to scripts/check-*.sh must run
# the guards, or a rewrite that makes one vacuous ships unexercised and the
# guard goes permanently green and permanently blind (the ROH-157 shape one
# layer down — this gap shipped in the ROH-159 round-1 commit itself, whose
# file set matched no key at all).
survey_guard_script_change_runs_guards() {
  local root; root="$(make_survey_lab)"
  sgit -C "$root/work" checkout -q -b claude/guardfix
  printf '# tweak\n' >>"$root/work/scripts/check-terrain-style.sh"
  sgit -C "$root/work" add -A && sgit -C "$root/work" commit -qm guardfix
  run_survey "$root"
  if [[ $SURVEY_RC -eq 0 ]] && grep -q '^guard check-terrain-style' <<<"$SURVEY_INVOKED" \
      && grep -q '^guard check-explore-rename' <<<"$SURVEY_INVOKED" \
      && ! grep -q '^swift test' <<<"$SURVEY_INVOKED"; then
    pass "guard-script change runs the guards" "guards ran without a Swift key"
  else
    fail "guard-script change runs the guards" "$(survey_diag)"
  fi
}
survey_guard_script_change_runs_guards

# The escape hatch must never be a SILENT disable: an exported
# AURA_SKIP_AGENT_GATE from a stale profile or CI step turns the gate off for
# every run, and without an announcement that state is indistinguishable from
# inspected-and-passed (the gate's own ROH-156 standard).
survey_skip_env_announces() {
  local root; root="$(make_survey_lab)"
  rm -f "$root/INVOKED"
  SURVEY_OUT="$( cd "$root/work" && env HOME="$SURVEY_HOME" PATH="$root/bin:$PATH" AURA_SKIP_AGENT_GATE=1 \
    bash ./.claude/hooks/aura-task-gate.sh </dev/null 2>"$root/ERR" )"; SURVEY_RC=$?
  SURVEY_ERR="$(cat "$root/ERR" 2>/dev/null || true)"
  SURVEY_INVOKED="$(cat "$root/INVOKED" 2>/dev/null || true)"
  if [[ $SURVEY_RC -eq 0 && -z "$SURVEY_INVOKED" ]] && grep -q 'AURA_SKIP_AGENT_GATE' <<<"$SURVEY_OUT"; then
    pass "escape hatch announces itself" "skip recorded through the wrapper"
  else
    fail "escape hatch announces itself" "$(survey_diag)"
  fi
}
survey_skip_env_announces

# AURA_GATE_BUDGET=0 (or octal-looking input) must fall back to the default,
# not survive validation and deadline-skip every child on arrival.
survey_budget_zero_falls_back() {
  local root; root="$(make_survey_lab)"
  # Restore an instant swift stub for this scenario — the default one hangs.
  printf '#!/bin/bash\necho "swift $*" >> "%s/INVOKED"; exit 0\n' "$root" >"$root/bin/swift"
  chmod +x "$root/bin/swift"
  rm -f "$root/INVOKED"
  SURVEY_OUT="$( cd "$root/work" && env HOME="$SURVEY_HOME" PATH="$root/bin:$PATH" AURA_GATE_BUDGET=0 \
    bash ./.claude/hooks/aura-task-gate.sh </dev/null 2>"$root/ERR" )"; SURVEY_RC=$?
  SURVEY_ERR="$(cat "$root/ERR" 2>/dev/null || true)"
  SURVEY_INVOKED="$(cat "$root/INVOKED" 2>/dev/null || true)"
  if [[ $SURVEY_RC -eq 0 ]] && inspected; then
    pass "budget of 0 falls back to the default" "children ran normally"
  else
    fail "budget of 0 falls back to the default" "$(survey_diag)"
  fi
}
survey_budget_zero_falls_back

# The arithmetic that makes the internal deadline sufficient: the gate's
# default budget must sit meaningfully under the hook timeout in
# .claude/settings.json, or the harness cancels the hook before the gate can
# render its exit-2 verdict and the deadline logic above protects nothing.
check_budget_headroom() {
  local hook_timeout budget
  hook_timeout="$(python3 - <<'EOF' 2>/dev/null
import json
cfg = json.load(open(".claude/settings.json"))
for m in cfg.get("hooks", {}).get("TaskCompleted", []):
    for h in m.get("hooks", []):
        if "aura-task-gate.sh" in h.get("command", ""):
            print(h.get("timeout", ""))
            raise SystemExit
EOF
)"
  budget="$(grep -oE 'AURA_GATE_BUDGET:-[0-9]+' .claude/agent-gate.sh | grep -oE '[0-9]+' | head -1)"
  if [[ -z "$hook_timeout" || -z "$budget" ]]; then
    fail "gate budget sits under the hook timeout" "could not parse (timeout=$hook_timeout, budget=$budget)"
  elif (( budget + 60 <= hook_timeout )); then
    pass "gate budget sits under the hook timeout" "budget ${budget}s + 60s margin <= hook ${hook_timeout}s"
  else
    fail "gate budget sits under the hook timeout" "budget ${budget}s leaves <60s margin under hook ${hook_timeout}s (the gate's comment claims 60)"
  fi
}
check_budget_headroom

echo
if [[ $failures -eq 0 ]]; then echo "PASS"; exit 0; fi
echo "FAIL: $failures scenario(s)"
echo
echo "Failures in the 'gate always runs' / 'hook protocol' sections: the wrapper at"
echo ".claude/hooks/aura-task-gate.sh must run .claude/agent-gate.sh unconditionally"
echo "inside this repo — no stand-aside, no silent exit. Someone likely reintroduced"
echo "one, or broke the TaskCompleted registration in .claude/settings.json. See"
echo "ROH-157 and the wrapper's header."
echo
echo "Failures in the 'survey must not skip published work' section: the gate's"
echo "change survey or its published-tip fallback regressed, or the wrapper stopped"
echo "forwarding the gate's announcements on success. See ROH-156 and the survey"
echo "comments in .claude/agent-gate.sh."
exit 1
