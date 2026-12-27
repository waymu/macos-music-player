#!/usr/bin/env bash
# Builds, signs, verifies and packages a Release build of Simple Music Player.
# release.yml (CI) and the local release checks both run this script, so a CI failure reproduces with one command.
#
#   VERSION=1.0.0 BUILD_NUMBER=7 SIGNING_IDENTITY=<SHA-1> [KEYCHAIN=<path>] scripts/build-release.sh
#   VERSION=1.0.0 SIGNING_P12=~/.smp-signing/codesign.p12 SIGNING_P12_PASSWORD_FILE=~/.smp-signing/p12-password.txt \
#     SIGNING_IDENTITY=<SHA-1> scripts/build-release.sh          # imports the .p12 into a temporary keychain
#   VERSION=0.0.0 SIGNING_IDENTITY=- scripts/build-release.sh     # ad-hoc signed (CI smoke build; not for release)
#
# Inputs (environment):
#   VERSION            required, X.Y.Z (CFBundleShortVersionString)
#   BUILD_NUMBER       CFBundleVersion, default 1
#   SIGNING_IDENTITY   SHA-1 fingerprint (preferred) or common name of the code-signing certificate, or "-" for ad-hoc
#   KEYCHAIN           keychain that holds the identity (unlocked, in the user search list: codesign ignores
#                      identities in keychains outside the search list even with --keychain)
#   SIGNING_P12 + SIGNING_P12_PASSWORD or SIGNING_P12_PASSWORD_FILE
#                      instead of KEYCHAIN: import the identity into a temporary keychain that is removed on exit
#   DERIVED            derived data path, default build/release/DerivedData
#   OUTPUT_DIR         where the app, DMG and checksum go, default build/release
#   JOBS               xcodebuild -jobs, default 8
#   SKIP_DMG=1         stop after verifying the app
#
# Outputs (OUTPUT_DIR): the app, Simple-Music-Player-<version>.dmg + .sha256, and
# Simple-Music-Player-<version>.dSYM.zip (debug symbols for symbolicating crash reports; never inside the app).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

PROJECT=SimpleMusicPlayer.xcodeproj
SCHEME=SimpleMusicPlayer
APP_NAME="Simple Music Player"
VERSION="${VERSION:-}"
BUILD_NUMBER="${BUILD_NUMBER:-1}"
SIGNING_IDENTITY="${SIGNING_IDENTITY:-}"
KEYCHAIN="${KEYCHAIN:-}"
DERIVED="${DERIVED:-$ROOT/build/release/DerivedData}"
OUTPUT_DIR="${OUTPUT_DIR:-$ROOT/build/release}"
JOBS="${JOBS:-8}"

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

[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "VERSION must look like 1.2.3 (got '${VERSION}')"
[[ "$BUILD_NUMBER" =~ ^[0-9]+$ ]] || die "BUILD_NUMBER must be a whole number (got '${BUILD_NUMBER}')"
[[ -n "$SIGNING_IDENTITY" ]] || die "SIGNING_IDENTITY is not set (SHA-1 of the signing certificate, or - for ad-hoc)"
command -v xcodegen >/dev/null || die "xcodegen is not installed"

# MARK: Temporary keychain (only when a .p12 is given)

TEMP_KEYCHAIN=""
ORIGINAL_KEYCHAINS=()

restore_keychains() {
  if [[ -n "$TEMP_KEYCHAIN" ]]; then
    if (( ${#ORIGINAL_KEYCHAINS[@]} > 0 )); then
      security list-keychains -d user -s "${ORIGINAL_KEYCHAINS[@]}" || true
    fi
    security delete-keychain "$TEMP_KEYCHAIN" 2>/dev/null || true
    rm -rf "$(dirname "$TEMP_KEYCHAIN")"
  fi
}
trap restore_keychains EXIT

if [[ -z "$KEYCHAIN" && -n "${SIGNING_P12:-}" ]]; then
  [[ -f "$SIGNING_P12" ]] || die "SIGNING_P12 not found: $SIGNING_P12"
  if [[ -z "${SIGNING_P12_PASSWORD:-}" && -n "${SIGNING_P12_PASSWORD_FILE:-}" ]]; then
    SIGNING_P12_PASSWORD="$(cat "$SIGNING_P12_PASSWORD_FILE")"
  fi
  [[ -n "${SIGNING_P12_PASSWORD:-}" ]] || die "set SIGNING_P12_PASSWORD or SIGNING_P12_PASSWORD_FILE"
  log "Importing the signing identity into a temporary keychain"
  while IFS= read -r line; do
    line="${line#"${line%%[![:space:]]*}"}"; line="${line#\"}"; line="${line%\"}"
    [[ -n "$line" ]] && ORIGINAL_KEYCHAINS+=("$line")
  done < <(security list-keychains -d user)
  keychain_dir="$(mktemp -d "${TMPDIR:-/tmp}/smp-keychain.XXXXXX")"
  TEMP_KEYCHAIN="$keychain_dir/signing.keychain-db"
  keychain_password="$(uuidgen)-$(uuidgen)"
  security create-keychain -p "$keychain_password" "$TEMP_KEYCHAIN"
  security set-keychain-settings -lut 21600 "$TEMP_KEYCHAIN"
  security unlock-keychain -p "$keychain_password" "$TEMP_KEYCHAIN"
  security import "$SIGNING_P12" -k "$TEMP_KEYCHAIN" -P "$SIGNING_P12_PASSWORD" -f pkcs12 -A -T /usr/bin/codesign >/dev/null
  security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$keychain_password" "$TEMP_KEYCHAIN" >/dev/null
  # Prepend; the original keychains stay searchable and are restored on exit.
  security list-keychains -d user -s "$TEMP_KEYCHAIN" "${ORIGINAL_KEYCHAINS[@]}"
  KEYCHAIN="$TEMP_KEYCHAIN"
fi

ADHOC=0
[[ "$SIGNING_IDENTITY" == "-" ]] && ADHOC=1
if (( ! ADHOC )); then
  [[ -n "$KEYCHAIN" ]] || die "set KEYCHAIN or SIGNING_P12 for a signed build"
  # Self-signed identities are untrusted, so look in all identities, not just the valid ones.
  grep -Fqi "$SIGNING_IDENTITY" <<<"$(security find-identity -p codesigning "$KEYCHAIN")" \
    || die "identity '$SIGNING_IDENTITY' not found in $KEYCHAIN"
fi

# MARK: Project and packages

log "Generating the Xcode project ($(xcodegen --version))"
xcodegen generate -q
# XcodeGen writes literal versions into the generated Info.plist; point them at the build settings so
# MARKETING_VERSION and CURRENT_PROJECT_VERSION below take effect (a no-op once project.yml sets them).
# shellcheck disable=SC2016 # literal build-setting references
/usr/libexec/PlistBuddy -c 'Set :CFBundleShortVersionString $(MARKETING_VERSION)' \
  -c 'Set :CFBundleVersion $(CURRENT_PROJECT_VERSION)' App/Info.plist
# The project is generated, so seed its Package.resolved from the package's committed one (GRDB is the only
# dependency) and refuse any other resolution.
resolved_dir="$PROJECT/project.xcworkspace/xcshareddata/swiftpm"
mkdir -p "$resolved_dir"
cp Packages/PlayerCore/Package.resolved "$resolved_dir/Package.resolved"

log "Resolving packages from Package.resolved"
retry 3 xcodebuild -resolvePackageDependencies -project "$PROJECT" -scheme "$SCHEME" \
  -derivedDataPath "$DERIVED" -onlyUsePackageVersionsFromResolvedFile

# MARK: Build

log "Building $APP_NAME $VERSION ($BUILD_NUMBER), Release"
# CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO: otherwise Xcode treats a non-Apple identity as development signing and
# adds com.apple.security.get-task-allow, even in Release.
sign_settings=(CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= "CODE_SIGN_IDENTITY=$SIGNING_IDENTITY" CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO)
if (( ! ADHOC )); then
  sign_settings+=("OTHER_CODE_SIGN_FLAGS=--timestamp=none --keychain $KEYCHAIN")
fi
xcodebuild build -project "$PROJECT" -scheme "$SCHEME" -configuration Release \
  -destination 'generic/platform=macOS' -derivedDataPath "$DERIVED" -jobs "$JOBS" \
  -onlyUsePackageVersionsFromResolvedFile -disableAutomaticPackageResolution \
  MARKETING_VERSION="$VERSION" CURRENT_PROJECT_VERSION="$BUILD_NUMBER" "${sign_settings[@]}"

BUILT_APP="$DERIVED/Build/Products/Release/$APP_NAME.app"
[[ -d "$BUILT_APP" ]] || die "build produced no app at $BUILT_APP"
mkdir -p "$OUTPUT_DIR"
APP="$OUTPUT_DIR/$APP_NAME.app"
rm -rf "$APP"
ditto "$BUILT_APP" "$APP"

# The app binary is stripped (project.yml); keep its debug symbols next to the DMG, checked to match it.
DSYM="$BUILT_APP.dSYM"
DSYM_ZIP="$OUTPUT_DIR/Simple-Music-Player-$VERSION.dSYM.zip"
[[ -d "$DSYM" ]] || die "no dSYM at $DSYM"
app_uuids="$(dwarfdump --uuid "$APP/Contents/MacOS/$APP_NAME" | awk '{ print $2 }' | sort)"
dsym_uuids="$(dwarfdump --uuid "$DSYM" | awk '{ print $2 }' | sort)"
[[ -n "$app_uuids" && "$app_uuids" == "$dsym_uuids" ]] || die "the dSYM doesn't match the app binary"
# The downloader service is fully stripped too; its dSYM goes into the same zip.
XPC_DSYM="$DERIVED/Build/Products/Release/SimpleMusicPlayerDownloader.xpc.dSYM"
[[ -d "$XPC_DSYM" ]] || die "no dSYM at $XPC_DSYM"
xpc_uuids="$(dwarfdump --uuid "$APP/Contents/XPCServices/SimpleMusicPlayerDownloader.xpc/Contents/MacOS/SimpleMusicPlayerDownloader" | awk '{ print $2 }' | sort)"
xpc_dsym_uuids="$(dwarfdump --uuid "$XPC_DSYM" | awk '{ print $2 }' | sort)"
[[ -n "$xpc_uuids" && "$xpc_uuids" == "$xpc_dsym_uuids" ]] || die "the downloader service's dSYM doesn't match its binary"
rm -f "$DSYM_ZIP"
DSYM_STAGE="$(mktemp -d)"
ditto "$DSYM" "$DSYM_STAGE/$(basename "$DSYM")"
ditto "$XPC_DSYM" "$DSYM_STAGE/$(basename "$XPC_DSYM")"
ditto -c -k "$DSYM_STAGE" "$DSYM_ZIP" # both dSYMs at the zip root, as the app one was before
rm -rf "$DSYM_STAGE"
echo "dSYM: $DSYM_ZIP (app + downloader service)"

# MARK: Verify

log "Verifying the signature"
codesign --verify --deep --strict --verbose=2 "$APP"
codesign -dvvv "$APP" 2>&1 | grep -vE '^(Hash|CDHash|CandidateCDHash)'
entitlements="$(codesign -d --entitlements - --xml "$APP" 2>/dev/null | plutil -convert xml1 -o - - 2>/dev/null || true)"
echo "Entitlements:"; echo "$entitlements"

details="$(codesign -dvvv "$APP" 2>&1)"
plist_value() { /usr/libexec/PlistBuddy -c "Print :$1" "$APP/Contents/Info.plist"; }
[[ "$(plist_value CFBundleShortVersionString)" == "$VERSION" ]] || die "CFBundleShortVersionString is not $VERSION"
[[ "$(plist_value CFBundleVersion)" == "$BUILD_NUMBER" ]] || die "CFBundleVersion is not $BUILD_NUMBER"
[[ "$(plist_value CFBundleIdentifier)" == "dev.simplemusicplayer.mac" ]] || die "unexpected bundle identifier"
grep -q '<key>com.apple.security.app-sandbox</key>' <<<"$entitlements" || die "the app is not sandboxed"
if grep -qE 'get-task-allow|temporary-exception' <<<"$entitlements"; then
  die "Release entitlements contain get-task-allow or a temporary exception"
fi
[[ ! -e "$APP/Contents/MacOS/$APP_NAME.debug.dylib" ]] || die "Release build contains the debug dylib"
lipo -info "$APP/Contents/MacOS/$APP_NAME"
if (( ADHOC )); then
  grep -q 'Signature=adhoc' <<<"$details" || die "expected an ad-hoc signature"
else
  grep -q 'Authority=' <<<"$details" || die "the app is not signed with a certificate"
  grep -Eq 'flags=0x[0-9a-f]*\(.*runtime' <<<"$details" || die "hardened runtime is not enabled"
fi

# The YouTube downloader service (docs/design/youtube-download.md §2): embedded, same signature, not sandboxed (it
# must run the tools it downloads), hardened, and no debugging or temporary-exception entitlements.
XPC="$APP/Contents/XPCServices/SimpleMusicPlayerDownloader.xpc"
[[ -d "$XPC" ]] || die "the downloader XPC service is missing"
codesign --verify --strict --verbose=2 "$XPC"
xpc_details="$(codesign -dvvv "$XPC" 2>&1)"
xpc_entitlements="$(codesign -d --entitlements - --xml "$XPC" 2>/dev/null | plutil -convert xml1 -o - - 2>/dev/null || true)"
[[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$XPC/Contents/Info.plist")" == "dev.simplemusicplayer.mac.downloader" ]] \
  || die "unexpected downloader bundle identifier"
if grep -qE 'app-sandbox|get-task-allow|temporary-exception' <<<"$xpc_entitlements"; then
  die "the downloader service has unexpected entitlements: $xpc_entitlements"
fi
if (( ! ADHOC )); then
  grep -Eq 'flags=0x[0-9a-f]*\(.*runtime' <<<"$xpc_details" || die "hardened runtime is not enabled on the downloader service"
  [[ "$(grep '^Authority=' <<<"$xpc_details" | head -1)" == "$(grep '^Authority=' <<<"$details" | head -1)" ]] \
    || die "the downloader service isn't signed with the app's certificate"
fi
echo "Sizes: app $(du -sk "$APP" | cut -f1) KB, downloader service $(du -sk "$XPC" | cut -f1) KB"

if [[ "${SKIP_DMG:-0}" == 1 ]]; then
  log "Done: $APP (SKIP_DMG=1)"
  exit 0
fi

# MARK: Package

VERSION="$VERSION" SIGNING_IDENTITY="$SIGNING_IDENTITY" KEYCHAIN="$KEYCHAIN" OUTPUT_DIR="$OUTPUT_DIR" \
  "$ROOT/scripts/make-dmg.sh" "$APP"
