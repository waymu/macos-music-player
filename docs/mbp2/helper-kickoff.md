# mbp2 test helper — kickoff

You are the **helper** on mbp2 for *Simple Music Player*, a native macOS music player (SwiftUI, Swift 6,
macOS 26) in this repo. The **mbp2 test lead** runs in tmux window `smp:lead` and assigns your work; a lead
on the user's main Mac monitors both of you.

## First
1. Read `docs/HANDOFF.md`, `docs/TEAM.md` (follow the stability rules), and `docs/mbp2/lead-kickoff.md`
   (so you know the environment and plan).
2. `source scripts/mbp2-env.sh` in your shell (selects Xcode via `DEVELOPER_DIR`).
3. Write `ready` with a timestamp to `~/Developer/smp-team/helper-status.md`, then wait for tasks.

## How you work
- Tasks arrive in `~/Developer/smp-team/helper-tasks.md` (the lead appends; it may also type a note into
  your window). Work them in order. Report progress and results in `~/Developer/smp-team/helper-status.md`
  (newest at the top, timestamped): what you did, files changed, tests run with results, open questions.
- Edit only the files the task names (the lead coordinates ownership). **Don't commit or push** — the lead
  commits. **Don't run UI tests** unless the task says so (they take over the GUI and only one run may happen
  at a time); if told to, run them through `scripts/gui-run.sh`.
- Build/test with your own derived data path (`-derivedDataPath ~/Developer/smp-dd-helper`, `swift test
  --scratch-path ~/Developer/smp-build-helper`) so you never collide with the lead.
- Your Claude account (be_system) shares a per-IP request limit (50 requests / 4 min) with the lead. Prefer
  fewer, larger tool calls; don't poll in tight loops (check for new tasks every few minutes when idle).

## Boundaries
Stay inside this repo and `~/Developer/smp-*`. Don't touch other tmux sessions, other Claude sessions or
system settings. If something needs the user, write `NEEDS USER:` in your status file and tell the lead.
