#!/usr/bin/env bash
# Packages a built app into a compressed DMG (the app plus an /Applications link), signs it and writes its SHA-256.
# build-release.sh calls this; it also runs on its own:
#
#   VERSION=1.0.0 SIGNING_IDENTITY=<SHA-1> KEYCHAIN=<path> scripts/make-dmg.sh "build/release/Simple Music Player.app"
#
# Inputs (environment): VERSION (required), SIGNING_IDENTITY ("-" or empty: the DMG is left unsigned),
# KEYCHAIN (needed with a real identity), OUTPUT_DIR (default: the app's folder).
# Output: <OUTPUT_DIR>/Simple-Music-Player-<version>.dmg and …dmg.sha256 (`shasum -a 256 -c` format).
set -euo pipefail

APP="${1:?usage: make-dmg.sh <path to .app>}"
APP="$(cd "$(dirname "$APP")" && pwd)/$(basename "$APP")"
VERSION="${VERSION:-}"
SIGNING_IDENTITY="${SIGNING_IDENTITY:-}"
KEYCHAIN="${KEYCHAIN:-}"
OUTPUT_DIR="${OUTPUT_DIR:-$(dirname "$APP")}"
VOLUME_NAME="Simple Music Player $VERSION"
DMG_NAME="Simple-Music-Player-$VERSION.dmg"

log() { printf '\n==> %s\n' "$*"; }
die() { printf 'error: %s\n' "$*" >&2; exit 1; }
# hdiutil sometimes fails with "Resource busy" on hosted Macs: retry with a short pause.
retry() {
  local attempts="$1" n=1; shift
  until "$@"; do
    (( n >= attempts )) && return 1
    echo "attempt $n/$attempts failed: $*; retrying in 5s" >&2
    sleep 5; n=$((n + 1))
  done
}

[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "VERSION must look like 1.2.3 (got '${VERSION}')"
[[ -d "$APP" ]] || die "no app at $APP"
mkdir -p "$OUTPUT_DIR"
OUTPUT_DIR="$(cd "$OUTPUT_DIR" && pwd)"
DMG="$OUTPUT_DIR/$DMG_NAME"

WORK="$(cd "$(mktemp -d "${TMPDIR:-/tmp}/smp-dmg.XXXXXX")" && pwd -P)" # physical path, as `mount` prints it
MOUNT=""
cleanup() {
  if [[ -n "$MOUNT" ]] && grep -q " on $MOUNT " <<<"$(mount)"; then
    hdiutil detach "$MOUNT" -quiet || hdiutil detach "$MOUNT" -force -quiet || true
  fi
  rm -rf "$WORK"
}
trap cleanup EXIT

log "Staging $DMG_NAME"
STAGE="$WORK/stage"
mkdir -p "$STAGE"
ditto "$APP" "$STAGE/$(basename "$APP")"
ln -s /Applications "$STAGE/Applications"

log "Creating the disk image"
rm -f "$DMG" "$DMG.sha256"
retry 4 hdiutil create -volname "$VOLUME_NAME" -srcfolder "$STAGE" -fs HFS+ -format UDZO -imagekey zlib-level=9 \
  -ov "$WORK/out.dmg"
mv "$WORK/out.dmg" "$DMG"

if [[ -n "$SIGNING_IDENTITY" && "$SIGNING_IDENTITY" != "-" ]]; then
  [[ -n "$KEYCHAIN" ]] || die "KEYCHAIN is required to sign the DMG"
  log "Signing the disk image"
  codesign --force --sign "$SIGNING_IDENTITY" --keychain "$KEYCHAIN" --timestamp=none "$DMG"
  codesign --verify --strict --verbose=2 "$DMG"
fi

log "Verifying the disk image"
retry 3 hdiutil verify -quiet "$DMG"
MOUNT="$WORK/mount"
mkdir -p "$MOUNT"
retry 4 hdiutil attach "$DMG" -nobrowse -readonly -noautoopen -mountpoint "$MOUNT" -quiet
[[ -L "$MOUNT/Applications" ]] || die "the DMG has no Applications link"
codesign --verify --deep --strict --verbose=2 "$MOUNT/$(basename "$APP")"
# Detach by mount point; a busy volume gets a few retries, then a forced detach of its device.
if ! retry 4 hdiutil detach "$MOUNT" -quiet; then
  device="$(mount | awk -v m="$MOUNT" '$3 == m { print $1 }')"
  [[ -n "$device" ]] && hdiutil detach "$device" -force -quiet
fi
MOUNT=""

(cd "$OUTPUT_DIR" && shasum -a 256 "$DMG_NAME" > "$DMG_NAME.sha256")
log "Done"
echo "DMG:    $DMG ($(du -h "$DMG" | cut -f1 | tr -d ' '))"
echo "SHA256: $(cut -d' ' -f1 "$DMG.sha256")"
