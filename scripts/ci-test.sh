#!/usr/bin/env bash
# The CI test pipeline. ci.yml and release.yml run exactly these steps, so any CI failure reproduces locally with
# one command.
#
#   scripts/ci-test.sh [all|preflight|fixtures|core|core-strict|app|build]...    (default: all, in that order)
#
# Steps:
#   preflight  print the toolchain and assert the EXPECT_* values that are set (CI pins them; unset = print only)
#   fixtures   generate the fixture library unless a complete one exists (needs ffmpeg)
#   core       PlayerCore package tests with SMP_CI=1 (real-time/output-device tests off), pinned package versions
#   core-strict  the same with a one-thread cooperative pool (LIBDISPATCH_COOPERATIVE_POOL_STRICT=1): catches code
#              or tests that block a concurrency thread. Both run under a hang guard: no output for CORE_STALL_SECONDS
#              (default 180) samples the test processes into RESULTS_DIR/<name>-hang.txt and fails the step.
#   app        app unit tests (SimpleMusicPlayerTests, hosted: launches the app, so it needs a GUI session)
#   build      ad-hoc signed Release build + unsigned DMG through scripts/build-release.sh
# UI steps (not part of `all`; they drive the GUI, so run them only on a machine nobody is using):
#   audio      report the default output device; in CI (CI=true) install BlackHole 2ch if there is none
#   ui-preflight  Automation Mode (enabled without authentication in CI) and the display resolution
#   ui         Debug build-for-testing, then SmokeTests + StabilityTests
#   ui-tour    QATourTests; screenshots in /tmp/smp-shots
# Network step (not part of `all`; never gates a build or release):
#   live       YouTube downloads through the real downloader service and network (two songs; LiveDownloadTests)
#
# Environment:
#   RESULTS_DIR        logs, xcresult bundles and xUnit files, default build/ci-results (CI uploads it on failure)
#   DERIVED            derived data for app/build, default build/ci/DerivedData
#   SWIFT_SCRATCH_PATH swift test --scratch-path (default: the package's .build)
#   SWIFTPM_DISABLE_SANDBOX=1   pass --disable-sandbox to swift (needed inside another sandbox)
#   JOBS               parallel jobs, default 8
#   EXPECT_XCODE_VERSION (e.g. 26.6), EXPECT_XCODE_BUILD (17F113), EXPECT_MACOS_MAJOR (26),
#   EXPECT_XCODEGEN_VERSION (2.49.0), MIN_FREE_GB (15)
#   SMP_CI_PROVISION=0  never install anything or change system state (default: only when CI=true)
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

PROJECT=SimpleMusicPlayer.xcodeproj
SCHEME=SimpleMusicPlayer
FIXTURES="${SMP_FIXTURES:-/private/tmp/SimpleMusicPlayerFixtures}"
FIXTURE_AUDIO_COUNT=25 # Tests/PlayerCoreTests/Support/Fixtures.swift `audioFileCount`
RESULTS_DIR="${RESULTS_DIR:-$ROOT/build/ci-results}"
DERIVED="${DERIVED:-$ROOT/build/ci/DerivedData}"
JOBS="${JOBS:-8}"
mkdir -p "$RESULTS_DIR"
export SMP_CI=1

log() { printf '\n==> %s\n' "$*"; }
die() { printf 'error: %s\n' "$*" >&2; exit 1; }
# retry <attempts> <command…>: for network steps; waits 5, 10, 20… seconds between attempts.
retry() {
  local attempts="$1" delay=5 n=1; shift
  until "$@"; do
    (( n >= attempts )) && return 1
    echo "attempt $n/$attempts failed: $*; retrying in ${delay}s" >&2
    sleep "$delay"; n=$((n + 1)); delay=$((delay * 2))
  done
}
# summary <markdown line>: appends to the GitHub job summary when there is one.
summary() { [[ -n "${GITHUB_STEP_SUMMARY:-}" ]] && printf '%s\n' "$*" >> "$GITHUB_STEP_SUMMARY" || true; }

swiftpm_flags=()
[[ "${SWIFTPM_DISABLE_SANDBOX:-0}" == 1 ]] && swiftpm_flags+=(--disable-sandbox)
[[ -n "${SWIFT_SCRATCH_PATH:-}" ]] && swiftpm_flags+=(--scratch-path "$SWIFT_SCRATCH_PATH")

# MARK: Steps

step_preflight() {
  log "Preflight"
  local xcode_version xcode_build sdk macos xcodegen_version free_gb failures=()
  xcode_version="$(xcodebuild -version | awk '/^Xcode/ { print $2 }')"
  xcode_build="$(xcodebuild -version | awk '/^Build version/ { print $3 }')"
  sdk="$(xcrun --sdk macosx --show-sdk-version)"
  macos="$(sw_vers -productVersion)"
  xcodegen_version="$(xcodegen --version 2>/dev/null | awk '{ print $2 }')"
  free_gb="$(df -g "$ROOT" | awk 'NR == 2 { print $4 }')"
  cat <<EOF
macOS        $macos ($(sw_vers -buildVersion), $(uname -m))
Xcode        $xcode_version ($xcode_build) at $(xcode-select -p 2>/dev/null || true) DEVELOPER_DIR=${DEVELOPER_DIR:-}
macOS SDK    $sdk
Swift        $(swift --version 2>&1 | head -1)
xcodegen     ${xcodegen_version:-missing}
ffmpeg       $(ffmpeg -version 2>/dev/null | head -1 | awk '{ print $3 }' || true)
free disk    ${free_gb} GB
EOF
  summary "**Toolchain:** macOS $macos · Xcode $xcode_version ($xcode_build) · SDK $sdk · xcodegen ${xcodegen_version:-missing}"
  [[ -z "${EXPECT_XCODE_VERSION:-}" || "$xcode_version" == "$EXPECT_XCODE_VERSION" ]] \
    || failures+=("Xcode is $xcode_version, expected $EXPECT_XCODE_VERSION")
  [[ -z "${EXPECT_XCODE_BUILD:-}" || "$xcode_build" == "$EXPECT_XCODE_BUILD" ]] \
    || failures+=("Xcode build is $xcode_build, expected $EXPECT_XCODE_BUILD")
  [[ -z "${EXPECT_MACOS_MAJOR:-}" || "${macos%%.*}" == "$EXPECT_MACOS_MAJOR" ]] \
    || failures+=("macOS is $macos, expected $EXPECT_MACOS_MAJOR.x")
  [[ -z "${EXPECT_XCODEGEN_VERSION:-}" || "$xcodegen_version" == "$EXPECT_XCODEGEN_VERSION" ]] \
    || failures+=("xcodegen is ${xcodegen_version:-missing}, expected $EXPECT_XCODEGEN_VERSION")
  [[ -z "${MIN_FREE_GB:-}" || "$free_gb" -ge "$MIN_FREE_GB" ]] \
    || failures+=("only ${free_gb} GB free, need $MIN_FREE_GB GB")
  if (( ${#failures[@]} > 0 )); then
    printf 'preflight: %s\n' "${failures[@]}" >&2
    summary "**Preflight failed:** ${failures[*]}"
    exit 1
  fi
}

step_fixtures() {
  log "Fixture library"
  local count=0
  # Hidden folders (e.g. .rowstates, the row-state tests' own files) don't count: the scanner skips them too, and
  # counting them made every cache hit "regenerate", which needs ffmpeg the cached runs don't install.
  [[ -d "$FIXTURES" ]] && count="$(find "$FIXTURES" -type f \( -name '*.mp3' -o -name '*.m4a' -o -name '*.flac' -o -name '*.wav' \) \
    -not -path '*/Perf/*' -not -path '*/.*' | wc -l | tr -d ' ')"
  if [[ "$count" == "$FIXTURE_AUDIO_COUNT" ]]; then
    echo "Using the existing fixtures at $FIXTURES ($count audio files)"
  else
    echo "Found $count of $FIXTURE_AUDIO_COUNT audio files; regenerating"
    scripts/make-fixtures.sh "$FIXTURES"
  fi
}

# MARK: Hang guard

# descendants <pid>: every process below <pid>, depth first.
descendants() {
  local child
  for child in $(pgrep -P "$1" 2>/dev/null || true); do echo "$child"; descendants "$child"; done
}

# watched <log> <stall-seconds> <command…>: runs the command with its output in <log>, echoing it as it grows.
# A run that produces no output for <stall-seconds> counts as hung: every process of the run is sampled (`sample`,
# all threads) into <log minus .log>-hang.txt, the run is killed and this returns 124. So a hang fails within minutes,
# with the blocking stacks in the results artifact, instead of running into the step timeout with nothing to show.
watched() {
  local log="$1" stall="$2"; shift 2
  : > "$log"
  "$@" >> "$log" 2>&1 &
  local pid=$! shown=0 size=0 quiet=0 hang p
  while kill -0 "$pid" 2>/dev/null; do
    sleep 5
    size="$(wc -c < "$log" | tr -d ' ')"
    if (( size > shown )); then
      tail -c "+$((shown + 1))" "$log" | head -c "$((size - shown))"
      shown="$size"; quiet=0
    else
      quiet=$((quiet + 5))
    fi
    if (( quiet >= stall )); then
      hang="${log%.log}-hang.txt"
      echo
      echo "::error::No test output for ${stall}s: sampling every process of the run into $(basename "$hang"), then stopping it"
      for p in $(descendants "$pid"); do
        { echo "=== $(ps -o pid=,command= -p "$p" 2>/dev/null || true)"; sample "$p" 2 2>&1 || true; echo; } >> "$hang"
      done
      # Where the test code is (the full samples are in the results artifact).
      grep -E '^===|PlayerCoreTests|PlayerCore[.]' "$hang" | head -60 || true
      # shellcheck disable=SC2046 # one pid per word
      kill -TERM $(descendants "$pid") 2>/dev/null || true
      sleep 3
      # shellcheck disable=SC2046 # one pid per word
      kill -KILL $(descendants "$pid") "$pid" 2>/dev/null || true
      wait "$pid" 2>/dev/null || true
      return 124
    fi
  done
  size="$(wc -c < "$log" | tr -d ' ')"
  if (( size > shown )); then tail -c "+$((shown + 1))" "$log"; fi
  wait "$pid"
}

# run_core_tests <xunit name>: the PlayerCore suite with pinned packages. NSUnbufferedIO makes the test process write
# each line as it happens; through a pipe its output is otherwise block-buffered, and a hang then hid the last
# 4–16 KB of output, including which tests were still running (CI run 51955970457).
run_core_tests() {
  cd Packages/PlayerCore
  retry 3 swift package ${swiftpm_flags[@]+"${swiftpm_flags[@]}"} --force-resolved-versions resolve
  NSUnbufferedIO=YES swift test ${swiftpm_flags[@]+"${swiftpm_flags[@]}"} --force-resolved-versions -j "$JOBS" \
    --xunit-output "$RESULTS_DIR/$1.xml"
}

# core_tests <title> <log name>: runs the suite under the hang guard and reports the result.
core_tests() {
  local title="$1" name="$2" status=0
  local log_file="$RESULTS_DIR/$name.log"
  log "$title"
  watched "$log_file" "${CORE_STALL_SECONDS:-180}" run_core_tests "$name" || status=$?
  if (( status != 0 )); then
    summary "### ❌ $title failed$( (( status == 124 )) && echo ': hung (stacks in the results artifact)')"
    summary '```'
    summary "$(grep -E '✘|error:|fatal error|Fatal error|No test output' "$log_file" | head -40)"
    summary '```'
    return "$status"
  fi
  summary "✅ $title: $(grep -Eo 'Test run with [0-9]+ tests?[^.]*passed[^.]*' "$log_file" | tail -1)"
}

step_core() {
  core_tests "PlayerCore tests (SMP_CI=1)" core-tests
}

# Blocking calls that can starve Swift's cooperative thread pool. Each use must give its reason in a `blocking-ok:`
# comment on the same line, e.g. that it runs on a GCD thread. AVAssetReader's copyNextSampleBuffer(), called from async
# tests, deadlocked the 3-core CI runners: on macOS 26.7 and 27 AVFoundation needs a cooperative thread to produce the
# sample it waits for (CI run 51959968727; mbp2's macOS 26.0 doesn't, so no local run could catch it).
check_blocking_calls() {
  local hits
  hits="$(git grep -nE 'copyNextSampleBuffer|waitUntilExit|DispatchSemaphore|DispatchGroup|\.wait\(\)|Thread\.sleep|usleep\(|DispatchQueue\.main\.sync' \
    -- 'Packages/PlayerCore/*.swift' 'App/*.swift' 'AppTests/*.swift' | grep -vE ':[0-9]+:[[:space:]]*//|blocking-ok:' || true)"
  if [[ -n "$hits" ]]; then
    printf '%s\n' "$hits"
    die "blocking calls without a 'blocking-ok:' reason: on a Swift-concurrency thread they can starve or deadlock the cooperative pool"
  fi
  echo "No unexplained blocking calls."
}

# The same suite with one cooperative thread. Anything that blocks a Swift-concurrency thread (a spin, a semaphore, a
# synchronous wait) then deadlocks on every machine, not just on small CI runners whose pool has 3 threads (b2d0315).
step_core_strict() {
  log "Blocking calls on concurrency threads"
  check_blocking_calls
  (
    export LIBDISPATCH_COOPERATIVE_POOL_STRICT=1
    core_tests "PlayerCore tests, one-thread pool (hang guard)" core-tests-strict
  )
}

generate_project() {
  xcodegen generate -q
  # The project is generated; seed its Package.resolved from the package's committed one.
  mkdir -p "$PROJECT/project.xcworkspace/xcshareddata/swiftpm"
  cp Packages/PlayerCore/Package.resolved "$PROJECT/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"
  retry 3 xcodebuild -resolvePackageDependencies -project "$PROJECT" -scheme "$SCHEME" \
    -derivedDataPath "$DERIVED" -onlyUsePackageVersionsFromResolvedFile
}

# summary_xcresult <bundle> <title> <exit status>: pass/fail counts and failing tests for the job summary.
summary_xcresult() {
  local result
  result="$(xcrun xcresulttool get test-results summary --path "$1" --compact 2>/dev/null || true)"
  if [[ -z "$result" ]]; then
    summary "$2: exit $3 (no result bundle)"
    return 0
  fi
  summary "$(python3 - "$result" "$2" <<'PY' || echo "$2: exit $3"
import json, sys
r = json.loads(sys.argv[1])
mark = "✅" if r.get("result") == "Passed" else "❌"
print("%s %s: %s passed, %s failed, %s skipped"
      % (mark, sys.argv[2], r.get("passedTests", 0), r.get("failedTests", 0), r.get("skippedTests", 0)))
for f in r.get("testFailures", [])[:20]:
    name = f.get("testIdentifierString") or f.get("testName")
    print("- `%s`: %s" % (name, f.get("failureText", "")[:300]))
PY
)"
}

step_app() {
  log "App unit tests (hosted)"
  generate_project
  local bundle="$RESULTS_DIR/app-tests.xcresult" status=0
  rm -rf "$bundle"
  xcodebuild test -project "$PROJECT" -scheme "$SCHEME" -destination 'platform=macOS' \
    -derivedDataPath "$DERIVED" -jobs "$JOBS" -resultBundlePath "$bundle" \
    -onlyUsePackageVersionsFromResolvedFile -disableAutomaticPackageResolution \
    -only-testing:SimpleMusicPlayerTests CODE_SIGN_IDENTITY=- 2>&1 | tee "$RESULTS_DIR/app-tests.log" || status=$?
  summary_xcresult "$bundle" "App unit tests" "$status"
  return "$status"
}

step_build() {
  log "Release build (ad-hoc) and DMG"
  VERSION=0.0.0 BUILD_NUMBER="${BUILD_NUMBER:-0}" SIGNING_IDENTITY=- DERIVED="$DERIVED" \
    OUTPUT_DIR="$ROOT/build/ci-release" JOBS="$JOBS" scripts/build-release.sh 2>&1 | tee "$RESULTS_DIR/release-build.log"
  summary "✅ Release build (ad-hoc) and DMG"
}

# MARK: UI steps

# Pinned BlackHole 2ch (virtual audio output) for runners without an audio device; the checksum is the one
# Homebrew's blackhole-2ch cask pins for this version.
BLACKHOLE_VERSION=0.7.1
BLACKHOLE_SHA256=57b540f27a3e29c37e310e01bee0fdfab76733087e47f997ef9dccf851400dcf

# Installs or changes system state only on CI machines (GitHub sets CI=true), never on a developer's Mac.
may_provision() { [[ "${CI:-}" == true && "${SMP_CI_PROVISION:-1}" != 0 ]]; }

# audio_devices [list|check|set-default <name>]: CoreAudio output devices via a small Swift tool (built once).
# `check` succeeds when the default output device exists and has output channels.
AUDIO_TOOL="$ROOT/build/ci/audio-devices"
audio_devices() {
  if [[ ! -x "$AUDIO_TOOL" || "$0" -nt "$AUDIO_TOOL" ]]; then
    mkdir -p "$(dirname "$AUDIO_TOOL")"
    cat > "$AUDIO_TOOL.swift" <<'SWIFT'
import CoreAudio
import Foundation

let system = AudioObjectID(kAudioObjectSystemObject)
func address(_ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
}
func devices() -> [AudioDeviceID] {
    var addr = address(kAudioHardwarePropertyDevices)
    var size: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(system, &addr, 0, nil, &size) == noErr else { return [] }
    var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
    guard AudioObjectGetPropertyData(system, &addr, 0, nil, &size, &ids) == noErr else { return [] }
    return ids
}
func name(_ id: AudioDeviceID) -> String {
    var addr = address(kAudioObjectPropertyName)
    var value: Unmanaged<CFString>?
    var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
    guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &value) == noErr, let value else { return "?" }
    return value.takeRetainedValue() as String
}
func outputChannels(_ id: AudioDeviceID) -> Int {
    var addr = address(kAudioDevicePropertyStreamConfiguration, kAudioObjectPropertyScopeOutput)
    var size: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(id, &addr, 0, nil, &size) == noErr, size > 0 else { return 0 }
    let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
    defer { raw.deallocate() }
    guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, raw) == noErr else { return 0 }
    let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
    return list.reduce(0) { $0 + Int($1.mNumberChannels) }
}
func defaultOutput() -> AudioDeviceID? {
    var addr = address(kAudioHardwarePropertyDefaultOutputDevice)
    var id = AudioDeviceID(0)
    var size = UInt32(MemoryLayout<AudioDeviceID>.size)
    guard AudioObjectGetPropertyData(system, &addr, 0, nil, &size, &id) == noErr, id != kAudioObjectUnknown else { return nil }
    return id
}

let args = Array(CommandLine.arguments.dropFirst())
switch args.first ?? "list" {
case "set-default":
    let wanted = args.count > 1 ? args[1] : ""
    guard var id = devices().first(where: { name($0).hasPrefix(wanted) && outputChannels($0) > 0 }) else {
        print("no output device named \(wanted)*"); exit(1)
    }
    var addr = address(kAudioHardwarePropertyDefaultOutputDevice)
    let status = AudioObjectSetPropertyData(system, &addr, 0, nil, UInt32(MemoryLayout<AudioDeviceID>.size), &id)
    print("set default output to \(name(id)): status \(status)")
    exit(status == noErr ? 0 : 1)
case "check":
    guard let id = defaultOutput(), outputChannels(id) > 0 else { print("default output: none"); exit(1) }
    print("default output: \(name(id)) (\(outputChannels(id)) channels)")
default:
    for id in devices() { print("device \(id): \(name(id)), \(outputChannels(id)) output channels") }
    if let id = defaultOutput() { print("default output: \(name(id)) (\(outputChannels(id)) channels)") } else { print("default output: none") }
}
SWIFT
    xcrun swiftc -O -o "$AUDIO_TOOL" "$AUDIO_TOOL.swift" >/dev/null
  fi
  "$AUDIO_TOOL" "$@"
}

step_audio() {
  log "Audio output device"
  audio_devices list || true
  if audio_devices check >/dev/null 2>&1; then
    summary "Audio: $(audio_devices check)"
    return 0
  fi
  if ! may_provision; then
    echo "No default output device. Playback-dependent UI assertions will be skipped (SMP_NO_AUDIO_DEVICE=1)."
    summary "Audio: no output device (not provisioning outside CI)"
    return 0
  fi
  log "Installing BlackHole 2ch $BLACKHOLE_VERSION"
  local pkg="${RUNNER_TEMP:-${TMPDIR:-/tmp}}/BlackHole2ch-$BLACKHOLE_VERSION.pkg"
  retry 3 curl -fsSL --retry 3 --retry-delay 5 -o "$pkg" "https://existential.audio/downloads/BlackHole2ch-$BLACKHOLE_VERSION.pkg"
  echo "$BLACKHOLE_SHA256  $pkg" | shasum -a 256 -c -
  sudo installer -pkg "$pkg" -target /
  # coreaudiod loads new HAL plug-ins when it starts; launchd restarts it right away.
  sudo killall coreaudiod || true
  local waited=0
  until grep -q 'BlackHole' <<<"$(audio_devices list 2>/dev/null)"; do
    (( waited >= 30 )) && break
    sleep 2; waited=$((waited + 2))
  done
  audio_devices check >/dev/null 2>&1 || audio_devices set-default BlackHole || true
  audio_devices list || true
  if audio_devices check; then
    summary "Audio: installed BlackHole 2ch $BLACKHOLE_VERSION; $(audio_devices check)"
  else
    echo "::warning::No audio output device even after installing BlackHole; playback-dependent UI assertions will be skipped."
    summary "Audio: ⚠️ no output device after installing BlackHole"
  fi
}

step_ui_preflight() {
  log "UI preflight"
  if may_provision; then
    sudo automationmodetool enable-automationmode-without-authentication || true
  fi
  local status
  status="$(automationmodetool 2>&1 || true)"
  echo "$status"
  if grep -qi 'requires user authentication' <<<"$status" && ! grep -qi 'does not require' <<<"$status"; then
    summary "**UI preflight failed:** Automation Mode requires authentication"
    die "Automation Mode requires authentication. Run: sudo automationmodetool enable-automationmode-without-authentication"
  fi
  system_profiler SPDisplaysDataType 2>/dev/null | grep -E 'Resolution|Display Type|Main Display|UI Looks like' || true
  summary "Display: $(system_profiler SPDisplaysDataType 2>/dev/null | awk -F': ' '/Resolution/ { print $2; exit }')"
}

ui_build() {
  generate_project
  # Debug: its entitlements let the app read the fixture library in /private/tmp.
  xcodebuild build-for-testing -project "$PROJECT" -scheme "$SCHEME" -configuration Debug -destination 'platform=macOS' \
    -derivedDataPath "$DERIVED" -jobs "$JOBS" -onlyUsePackageVersionsFromResolvedFile -disableAutomaticPackageResolution \
    CODE_SIGN_IDENTITY=- 2>&1 | tee "$RESULTS_DIR/ui-build.log"
}

# ui_run <name> <-only-testing:…>…: test-without-building with a result bundle and a job-summary line.
ui_run() {
  local name="$1" status=0; shift
  local bundle="$RESULTS_DIR/$name.xcresult"
  rm -rf "$bundle"
  # TEST_RUNNER_-prefixed variables reach the UI test process (prefix stripped).
  if ! audio_devices check >/dev/null 2>&1; then export TEST_RUNNER_SMP_NO_AUDIO_DEVICE=1; fi
  xcodebuild test-without-building -project "$PROJECT" -scheme "$SCHEME" -configuration Debug -destination 'platform=macOS' \
    -derivedDataPath "$DERIVED" -resultBundlePath "$bundle" "$@" 2>&1 | tee "$RESULTS_DIR/$name.log" || status=$?
  summary_xcresult "$bundle" "$name" "$status"
  return "$status"
}

step_ui() {
  log "UI tests: SmokeTests + StabilityTests + DownloadTests"
  ui_build
  ui_run ui-tests -only-testing:SimpleMusicPlayerUITests/SmokeTests -only-testing:SimpleMusicPlayerUITests/StabilityTests \
    -only-testing:SimpleMusicPlayerUITests/DownloadTests
}

# MARK: Live step

# Real network: datacenter IPs often get YouTube's bot check, so this is informational only.
step_live() {
  log "Live YouTube downloads (real network; informational)"
  generate_project
  local bundle="$RESULTS_DIR/live.xcresult" status=0
  rm -rf "$bundle"
  TEST_RUNNER_SMP_LIVE=1 TEST_RUNNER_SMP_LIVE_QUICK=1 \
  xcodebuild test -project "$PROJECT" -scheme "$SCHEME" -destination 'platform=macOS' \
    -derivedDataPath "$DERIVED" -jobs "$JOBS" -resultBundlePath "$bundle" \
    -onlyUsePackageVersionsFromResolvedFile -disableAutomaticPackageResolution \
    -only-testing:SimpleMusicPlayerTests/LiveDownloadTests CODE_SIGN_IDENTITY=- 2>&1 | tee "$RESULTS_DIR/live.log" || status=$?
  summary_xcresult "$bundle" "Live YouTube downloads" "$status"
  return "$status"
}

# export_tour_shots <bundle> <dir>: the tour's screenshot attachments as <dir>/tour-NN-name.png. They come from the
# result bundle because the UI test runner may be sandboxed and unable to write outside its container.
export_tour_shots() {
  local bundle="$1" dir="$2" work
  work="$(mktemp -d "${TMPDIR:-/tmp}/smp-attachments.XXXXXX")"
  mkdir -p "$dir"
  if xcrun xcresulttool export attachments --path "$bundle" --output-path "$work" >/dev/null 2>&1; then
    python3 -I - "$work" "$dir" <<'PY'
import json, re, shutil, sys
work, out = sys.argv[1], sys.argv[2]
for test in json.load(open(f"{work}/manifest.json")):
    for item in test.get("attachments", []):
        name = item.get("suggestedHumanReadableName", "")
        if name.startswith("tour-"):
            base = re.sub(r"_\d+_[0-9A-Fa-f-]{36}(\.\w+)?$", "", name).removesuffix(".png")
            shutil.copy(f"{work}/{item['exportedFileName']}", f"{out}/{base}.png")
PY
  else
    echo "warning: couldn't export attachments from $bundle" >&2
  fi
  rm -rf "$work"
}

step_ui_tour() {
  log "UI: QA tour screenshots"
  rm -rf /tmp/smp-shots
  ui_build
  local status=0
  ui_run qa-tour -only-testing:SimpleMusicPlayerUITests/QATourTests || status=$?
  export_tour_shots "$RESULTS_DIR/qa-tour.xcresult" /tmp/smp-shots
  echo "Screenshots: $(find /tmp/smp-shots -name '*.png' 2>/dev/null | wc -l | tr -d ' ') in /tmp/smp-shots"
  summary "QA tour: $(find /tmp/smp-shots -name '*.png' 2>/dev/null | wc -l | tr -d ' ') screenshots"
  return "$status"
}

steps=("$@")
(( ${#steps[@]} > 0 )) || steps=(all)
for step in "${steps[@]}"; do
  case "$step" in
    all) step_preflight; step_fixtures; step_core; step_core_strict; step_app; step_build ;;
    preflight|fixtures|core|app|build|audio|ui|live) "step_$step" ;;
    core-strict) step_core_strict ;;
    ui-preflight) step_ui_preflight ;;
    ui-tour) step_ui_tour ;;
    *) die "unknown step '$step' (all, preflight, fixtures, core, core-strict, app, build, audio, ui-preflight, ui, ui-tour, live)" ;;
  esac
done
