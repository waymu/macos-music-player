#!/bin/bash
# The release gate's live YouTube check on a Release build (v1.1.0 gate step 4). ReleaseYouTubeLiveTests drives the
# app: first-use setup, a YouTube Music song, a music video and a short link, tags in Get Info (and an edit), an
# unavailable video, a private one (if SMP_LIVE_PRIVATE_URL is set), and cancelling a song of an album while it
# downloads. This script moves the downloader components aside so first-use setup runs, checks that no yt-dlp or
# QuickJS process is left after the app quits (and reports when the idle service exits), and puts the components back.
#
#   scripts/release-youtube-check.sh "/path/to/Simple Music Player.app" [derived data with the UI tests built]
#
# Needs the desktop (it opens windows; take the GUI lock first) and the network. Build the UI tests beforehand:
# xcodebuild build-for-testing … -derivedDataPath <derived data>. The app runs with an in-memory database, ephemeral
# defaults and a library folder in its own temporary folder, so the user's library isn't touched.
set -euo pipefail

die() { echo "release-youtube-check: $*" >&2; exit 64; }
app="${1:-}"
derived="${2:-$HOME/Developer/smp-dd-release-yt}"
[ -d "$app/Contents/MacOS" ] || die "not an app bundle: $app"
[ -d "$derived/Build/Products" ] || die "no UI test build in $derived (run build-for-testing first)"
cd "$(dirname "$0")/.."

support="$HOME/Library/Application Support/dev.simplemusicplayer.mac.downloader"
backup="$support.before-check-$(date +%Y%m%d-%H%M%S)"
log="${TMPDIR:-/tmp}/release-youtube-check-$$.log"
if [ -e "$support" ]; then
  mv "$support" "$backup"
  echo "Moved the downloader components aside: $backup"
fi
restore() {
  if [ -e "$backup" ]; then
    rm -rf "$support"
    mv "$backup" "$support"
    echo "Put the downloader components back"
  fi
}
trap restore EXIT

status=0
TEST_RUNNER_SMP_RELEASE_APP="$app" TEST_RUNNER_SMP_LIVE_YOUTUBE=1 TEST_RUNNER_SMP_LIVE_PRIVATE_URL="${SMP_LIVE_PRIVATE_URL:-}" \
  xcodebuild test-without-building -project SimpleMusicPlayer.xcodeproj -scheme SimpleMusicPlayer \
  -destination platform=macOS,arch=arm64 -derivedDataPath "$derived" \
  -only-testing:SimpleMusicPlayerUITests/ReleaseYouTubeLiveTests > "$log" 2>&1 || status=$?
grep -E "GATE-YT|Test Case .*(passed|failed|skipped)|error: -\[|XCTAssert" "$log" | sed -E 's/^.*GATE-YT /  /' || true

# No yt-dlp or QuickJS process may outlive the app (the service ends them when the app's connection closes).
sleep 3
if pgrep -fl 'yt-dlp|qjs'; then
  echo "FAIL: yt-dlp or QuickJS processes are still running"
  status=1
else
  echo "No yt-dlp or QuickJS processes left"
fi
# The XPC service itself is launchd's: report how long it stays around (it has no tool processes left either way).
for second in $(seq 1 30); do
  pgrep -f 'SimpleMusicPlayerDownloader.xpc' > /dev/null || break
  sleep 1
done
if pgrep -fl 'SimpleMusicPlayerDownloader.xpc'; then
  echo "Note: the downloader service is still idle 33 s after the app quit (launchd stops it; no child processes)"
else
  echo "The downloader service exited ($((second + 3)) s after the app quit)"
fi
echo "Full log: $log"
exit "$status"
