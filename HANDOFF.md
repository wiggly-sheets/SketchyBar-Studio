# Handoff: adversarial review-fix loop on SketchyBarStudio

This repo went through a long automated quality engagement. This document
describes the process so it can be picked up later, and records exactly where
it stopped. It is written for the next agent (or the user) reading cold.

## The process

1. **Review** - each round launches two independent reviewer subagents on the
   committed range `ce12248..HEAD` (ce12248 is v1.1.0, the baseline):
   - one reviews **correctness** (real defects, races, edge cases, regressions),
   - one reviews **structure** (god objects, duplication, layering, dead code,
     file size, incomplete canonical-helper adoption).
   Reviewers are read-only, do not build or test, report only findings they are
   at least 80% confident about, and use BLOCKER/MAJOR/MINOR severities with
   `file:line` evidence. They are told to judge the current code, not restate
   older verdicts.
2. **Fix wave** - findings are split across several general subagents, each
   owning a **disjoint file set** (one file has exactly one owner per wave, so
   concurrent edits never collide). Agents may run `swiftc -parse`, but never
   `swift build`/`swift test` while a wave is in flight (SwiftPM's build
   directory is shared). Every agent preserves behavior unless a finding is
   itself a behavior bug, and must report widenings, skipped items and risks.
3. **Integrate** - the main agent runs `swift build --build-tests` and
   `make test`, fixes the fallout, verifies `./script/build_and_run.sh --package`
   when packaging changed, then commits in batches grouped by concern with
   conventional commit messages. Nothing is pushed unless the user asks.
4. **Repeat** - a fresh reviewer pair runs on the new HEAD. The completion bar
   is **two consecutive rounds where BOTH reviewers return CLEAN**; any
   NOT CLEAN from either angle resets the streak. Round 18 was the last.

## Conventions and constraints

- One file, one owner per wave; no concurrent edits to the same file.
- Behavior-preserving refactors are preferred; every semantic change must be
  justified and covered by a test where practical.
- Testing decisions follow `~/.config/opencode/testing.md` (meaningful
  behavioral coverage, no redundant or speculative tests).
- Subagent model preference stated by the user: `opencode-go/muse-ember-1.1-free#max`
  (earlier waves used `subq-savant-1.4-free#max`).
- The main session's shell pty is intermittently stuck
  (`opencode-pty request timed out`). File tools keep working; shell work can
  be retried or delegated to a subagent, whose shell usually works.
- When DNS fails in the agent shell (`Could not resolve host`), retry the
  identical command in a detached tmux session and read its output file
  (see the global AGENTS.md).
- `memory_publish` is blocked while github.com does not resolve; staged
  memory proposals have no PR yet. Retry when the network works.
- The user's own uncommitted deletions (e.g. `.codex/environments/environment.toml`,
  later committed by the user as `81574d4`) are never restored.

## State at handoff

- Repo: `/Users/Zeb/Developer/SketchyBarStudio`, branch `master`, nothing pushed.
- **Loop complete.** Rounds 24 and 25 both returned CLEAN from both reviewers
  (streak 2), so the completion bar is met. The round-18 wave (`689349f`,
  `3b694af`, `39535cc`), the mac-design audit batches, the light/dark
  appearance feature, and rounds 19-25 fix waves are all committed; `HEAD`
  at completion is `fd7e651` plus this note. Full suite: 944 executed,
  4 skipped, 0 failures.
- Round-18 verdicts: **both NOT CLEAN** - structural still saw SketchyBarStore
  as a god object (forwarding surface, remaining concerns) and correctness
  found draft-identity and rollback-swallowing bugs. The fix wave addressed
  them; the structural BLOCKER about the store's forwarding API and remaining
  files (`+ItemCreation` forwarder, published config/selection state) and the
  RollbackReport placement are still open by design.
- Last full suite on the round-18 tree: **944 executed, 5 skipped, 2 failures
  (0 unexpected)** - both assertions inside
  `FileSafetyTests.testSetActiveSurfacesAFailedRollback` (see below).
- Clean streak: **2** (rounds 24 and 25, both angles). Loop complete; any
  future change should restart the loop from round 26.

## The failing test (first thing to finish)

`Tests/SketchyBarStudioTests/FileSafetyTests.swift:303`
`testSetActiveSurfacesAFailedRollback`:

1. `:320` `XCTAssertEqual(reference.matches.count, 2)` got `1` -
   `ConfigActivationService.reference(for:rootURL:)` found only one activation
   reference for the fixture, which intends two (a commented
   `-- require("items.battery")` in `init.lua` plus
   `source "$CONFIG_DIR/items/battery.lua"` in `sketchybarrc`). Decide whether
   the fixture is wrong (a commented require may legitimately not count) or
   reference matching loses a pattern.
2. `:331` expected `ActivationUpdateError.rollbackIncomplete`, got the raw
   `NSCocoaErrorDomain Code=516` ("file exists") for `backups/.sketchybar-studio`.
   The test deliberately places a regular file there to force the backup of the
   second entrypoint to fail, so the 516 is intended - but it escapes unwrapped
   instead of being folded into `rollbackIncomplete` by `setActive`. Check
   whether the failure happens before any change is recorded (then the test
   premise needs the first entrypoint to have a recorded change first).

**Resolved** (fix agent, round 18): the fixture was wrong, not the
production code. LuaSourceDetection.isLua reads require( only in code regions,
so an init.lua holding just the commented require was never classified Lua.
The test now gives init.lua an active require("bar") line. The filtered test
passes; rerun the full suite before the next review round.

## How to resume

1. Resolve the failing test above; run it filtered, then the full suite.
2. `./script/build_and_run.sh --package` if packaging files changed.
3. Commit the round-18 work in batches.
4. Launch the round-19 reviewer pair (correctness + structural) on
   `ce12248..HEAD` and keep looping until two consecutive all-CLEAN rounds.
   Reuse the briefs in this conversation's log: read-only, >=80% confidence,
   severity + file:line, judge current code.
