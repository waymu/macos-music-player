# Build/test environment for mbp2 (macOS 26.0.2, arm64, 12 cores, 48 GB).
# Source it from the repo root: `source scripts/mbp2-env.sh` (tmux sessions, scripts/gui-run.sh).
#
# Xcode-Bell is Xcode 27.4 (Swift 6.5) with the macOS 26.0 SDK, matching the OS; Xcode-Poppy is the same
# Xcode with the 28.0 SDK. Selected per shell via DEVELOPER_DIR, so no `sudo xcode-select`.
export DEVELOPER_DIR=/Applications/Xcode-Bell.app/Contents/Developer

# Homebrew (xcodegen, ffmpeg, tmux) isn't on the PATH of non-login ssh shells.
case ":$PATH:" in
  *:/opt/homebrew/bin:*) ;;
  *) export PATH="/opt/homebrew/bin:/opt/homebrew/sbin:$PATH" ;;
esac

# Makefile overrides (`DERIVED ?=`, `JOBS ?=`): private derived data and more parallelism on this machine.
export DERIVED="$HOME/Developer/smp-dd"
export JOBS=8

# One GUI/XCUITest run at a time across every session on this Mac (scripts/gui-run.sh); the file names the owner.
export SMP_UI_LOCK="$HOME/Developer/smp-team/UI-RUN-IN-PROGRESS"
