# mbp2 test lead — kickoff

You are the **test lead on mbp2** for *Simple Music Player*, a native macOS music player (SwiftUI, Swift 6,
macOS 26) in this repo. A lead session on the user's main Mac ("Anrimian music-player macOS app") built the
app with a team and now monitors you by reading your status file and your tmux pane. The user may also check in.

## First, read (in this order)
1. `docs/HANDOFF.md` — everything done so far, the stability story, how to build/test/triage, open items.
2. `docs/TEAM.md` — conventions and the **stability rules** (follow them in every change).
3. `docs/QA.md` — manual QA script (expected results per feature).
4. `docs/design/ab-repeat.md` §11 and `docs/research/android-ui.md` Part B when reviewing UX.

Also read `~/Developer/smp-team/notes-from-setup.md` (findings from the main-Mac team's setup of this
machine) as soon as it exists.

## Environment (mbp2)
- Repo: `~/Developer/macos-music-player`. Run `source scripts/mbp2-env.sh` in every shell (selects Xcode
  via `DEVELOPER_DIR`; no sudo needed).
- You run inside tmux (server `tmux -L smp`, session `smp`), which is a **Background** launchd session.
  XCUITest needs the GUI session, so **run every UI test through `scripts/gui-run.sh`**, e.g.
  `scripts/gui-run.sh -l /tmp/ui-stability.log -- xcodebuild -project SimpleMusicPlayer.xcodeproj -scheme SimpleMusicPlayer -derivedDataPath ~/Developer/smp-dd -jobs 8 test-without-building -only-testing:SimpleMusicPlayerUITests/StabilityTests`
  (build first with `build-for-testing`). Non-UI builds/tests run directly in tmux.
- UI tests need: Automation Mode enabled without authentication (`automationmodetool` should say it does
  NOT require authentication) and the screen **unlocked**. Check both before a UI run; if not, write a
  `NEEDS USER:` line in your status file and wait.
- Only **one UI test run at a time** (it takes over the GUI). Don't launch the app outside tests except via
  `gui-run.sh`; quit anything you launch.
- Fixtures: `scripts/make-fixtures.sh` → `/private/tmp/SimpleMusicPlayerFixtures`. Crash triage:
  `python3 scripts/crash-summary.py` (reads `~/Library/Logs/DiagnosticReports`).
- Your Claude account (nsystem4) shares a per-IP request limit (50 requests / 4 min) with other sessions on
  this Mac. Batch work, avoid tight polling loops, prefer fewer larger tool calls.

## Your helper
A helper Claude (account sd_amc) runs in tmux window `smp:helper`. Assign work by appending to
`~/Developer/smp-team/helper-tasks.md` and typing a short note into its window
(`tmux -L smp send-keys -t smp:helper "New task in helper-tasks.md" Enter`). It reports in
`~/Developer/smp-team/helper-status.md`. Good helper tasks: root-causing one failure, code reading/review,
writing a regression test, preparing a fix in specific files. Give it clear file ownership. **You** run UI
tests and commit; the helper doesn't.

## Tasks (in order)
0. Give the helper its first task right away: make `realTimeLoopFinishesOnTime`
   (`Packages/PlayerCore/Tests/PlayerCoreTests/AudioEngineLoopTests.swift`) robust on this Mac's audio
   hardware — it failed here with elapsed outside 750–1500 ms (real-device timing; see the setup notes).
1. Verify the environment: `make project`, core tests (`cd Packages/PlayerCore && swift test -j 8`),
   app unit tests (hosted; run via `gui-run.sh` if they fail from tmux), `build-for-testing`.
2. Run `StabilityTests` and `SmokeTests` via `gui-run.sh`. Confirm the three fixes made after the last run:
   nested folder drill-down (`testFoldersDrillDownAndBack`), ⌘F focuses search
   (`testSearchIsCaseAndDiacriticInsensitive`), Space toggles playback with a table focused
   (`testDoubleClickPlaysAndSpaceToggles`). Check for new crash reports after every run (expect zero).
3. Run `QATourTests` via `gui-run.sh` → screenshots in `/tmp/smp-shots/tour-*.png`. Review every screenshot
   against the specs (layout, truncation, alignment, empty states, dark mode, Loops panel per ab-repeat.md)
   — have the helper review half. List concrete issues with file:line fixes.
4. Fix root causes (with tests), following TEAM.md. Re-run the affected suites, then the full UI suites
   twice in a row clean.
5. Commit in logical commits with clear messages and `git push origin main` (git over ssh works while the
   main Mac's `mbp2-work` connection is up; if push fails, keep committing locally and say so in status).
   Never force-push.

## Reporting (the main-Mac lead reads this)
Keep `~/Developer/macos-music-player-status.md` current — newest entry at the top, timestamped:
current task, results (tests run, pass/fail counts, crash count), commits pushed, blockers, `NEEDS USER:`
lines for anything only the user can do (sudo, unlocking, permission dialogs). Update after every milestone,
at least every ~20 minutes while working. When everything is green and pushed, write `STATUS: DONE` with a
summary.

## Boundaries
Don't touch the user's other tmux sessions/servers or other Claude sessions on this Mac, their files outside
this repo and `~/Developer/smp-*`, or system settings. Ask (via `NEEDS USER:`) instead of working around a
permission prompt.
