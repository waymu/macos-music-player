# Releasing

A release is a `vX.Y.Z` tag plus a GitHub release with three assets: `AB-Loop-Player-X.Y.Z.dmg` (signed with
the project's self-signed certificate), its `.dmg.sha256`, and `….dSYM.zip` for symbolicating crash reports. There are
two ways to make one:

- **CI** (the default): pushing the tag runs `release.yml`, which tests, builds, signs and publishes.
- **mbp2** (when GitHub's macOS runners have no capacity): build and publish from mbp2 by hand, with the same script
  and the same release text.

| File | What it does |
|---|---|
| `.github/workflows/ci.yml` | Push to `main`, PRs, Mondays 05:23 UTC, manual. The blocking `test` job (`macos-26`, Xcode 26.6) runs the `ci-test.sh` steps: preflight, fixtures, core, core-strict, an audio-device report, app, build. The scheduled and manual runs add a non-blocking Xcode 27 job (`xcode-27`). The non-blocking `ui` job runs on push to `main` and manual runs only ([UI tests in CI](#ui-tests-in-ci)). |
| `.github/workflows/release.yml` | `v*` tags, or a manual run with `dry_run`. Validate → the CI tests as a gate → build, sign, DMG → GitHub release. |
| `.github/dependabot.yml` | One grouped PR a week (Mondays) that bumps the pinned actions. |
| `scripts/ci-test.sh` | The CI steps, so any CI failure reproduces locally with one command. Its header lists the steps and variables. |
| `scripts/build-release.sh` | xcodegen → signed Release build → checks (version, bundle id, sandbox, hardened runtime, no `get-task-allow` or temporary exceptions, no debug dylib, the dSYM matches the binary) → the DMG (`make-dmg.sh`) and the dSYM zip. |
| `scripts/make-dmg.sh` | The DMG with the app and an `/Applications` link, and its `.sha256`. Signs and verifies it when there's a real identity. |

## Before either path

- The release notes are in `docs/release-notes/<version>.md`: user-facing and short. They go at the top of the
  release text.
- The commit passed the gate (`docs/v2-tests.md`) and CI's tests. If CI's runners are short, the VM (Xcode 26.5)
  must have built and tested it: mbp2's Xcode 27.4 accepts code that 26.x rejects.
- **First launch over the previous release**, in a clean VM: install the previous release, use it (a folder,
  loops, a speed), then install the new one over it. It opens where you were, with nothing lost, and
  `codesign -d -r- "/Applications/AB Loop Player.app"` shows the same certificate leaf for both.

## Path 1: CI

1. **Tag and push.** The version comes from the tag; there's nothing to edit in the project.
   ```sh
   git tag -a v2.1.0 -m "AB Loop Player 2.1.0"
   git push origin main v2.1.0
   ```
2. **Watch it:** Actions › Release, or `gh run list --workflow release.yml --limit 3`. It re-runs the CI tests on the
   tag, then publishes **AB Loop Player 2.1.0**. The text is the version's release notes, then an Install
   section (the Terminal `curl` install, then the browser download with the Open Anyway steps and the checksum),
   then GitHub's generated notes. `CFBundleVersion` is the
   workflow's run number.
3. **Verify** as in [Checking a release](#checking-a-release).

Re-running is safe: if the release exists, the run replaces its assets (`gh release upload --clobber`), not its
text. Two release runs never overlap (the `release` concurrency group queues the second). To redo a bad release,
delete the GitHub release and the tag, fix, then tag again.

**Release candidates:** a `vX.Y.Z-rc.N` tag publishes a pre-release through the same pipeline, with a "Release
candidate" line above the notes. The app inside is version `X.Y.Z`; the DMG and `.sha256` are named after the tag.
GitHub doesn't mark pre-releases as Latest.

**Dry run** (after pipeline changes): Actions › Release › Run workflow, or
`gh workflow run release.yml -f tag=v2.1.0 -f dry_run=true`. It builds the selected branch (the tag needn't exist),
runs the whole pipeline with the real certificate, and publishes nothing. Every release run, dry or not, keeps the
DMG, `.sha256` and dSYM as a workflow artifact for 14 days.

## Path 2: build and publish on mbp2

For when the release run can't get a runner. The result is the same as CI's, except that it's built with mbp2's
Xcode (27.4).

1. **Tag and push** as in path 1. That starts a release run: note its run number (it's the build number), then cancel
   it before it publishes:
   ```sh
   gh run list --workflow release.yml --limit 1 --json databaseId,number
   gh run cancel <databaseId>
   gh release view v2.1.0          # "release not found"
   ```
2. **Build the tag** in a clean checkout (`git checkout --detach v2.1.0`, `git status --short` empty), with the
   identity in `~/.smp-signing/` and fresh output folders (`scripts/mbp2-env.sh` exports a shared `DERIVED`):
   ```sh
   VERSION=2.1.0 BUILD_NUMBER=<run number> \
   SIGNING_IDENTITY="$(cat ~/.smp-signing/identity-sha1.txt)" \
   SIGNING_P12=~/.smp-signing/codesign.p12 SIGNING_P12_PASSWORD_FILE=~/.smp-signing/p12-password.txt \
   OUTPUT_DIR=/tmp/smp-v2.1.0-release DERIVED=/tmp/smp-v2.1.0-release-dd \
   scripts/build-release.sh
   ```
   Afterwards `security list-keychains -d user` lists only the login keychain (the script removes its temporary one).
3. **Check it** as in [Checking a release](#checking-a-release), on the files in `OUTPUT_DIR`.
4. **Write the release text** the way `release.yml`'s "Publish the GitHub release" step does: the release notes,
   then its Install section with the DMG's name and sha256 filled in. Save it as `/tmp/smp-v2.1.0-notes.md`.
5. **Publish,** never over an existing release:
   ```sh
   cd /tmp/smp-v2.1.0-release
   gh release view v2.1.0 --repo waymu/macos-music-player >/dev/null 2>&1 && echo "exists: stop" || \
   gh release create v2.1.0 AB-Loop-Player-2.1.0.dmg AB-Loop-Player-2.1.0.dmg.sha256 \
     AB-Loop-Player-2.1.0.dSYM.zip --repo waymu/macos-music-player --verify-tag --latest \
     --title "AB Loop Player 2.1.0" --notes-file /tmp/smp-v2.1.0-notes.md --generate-notes
   ```
   If an upload fails with HTTP 408 (it did for 2.1.0 and 2.1.1), make the release a draft without assets
   (`gh release create … --draft`), upload each asset with `gh release upload … --clobber` until all three are there
   at their local sizes, then publish it: `gh release edit v2.1.0 --draft=false --latest`.
6. **Check the published release:** `gh api repos/waymu/macos-music-player/releases/latest` names the tag; download
   the DMG and `.sha256` again (`gh release download v2.1.0 --pattern 'AB-Loop-Player-2.1.0.dmg*'`), then
   `shasum -a 256 -c` and `cmp` them against the local files.
7. **Check the Terminal install** (README › Install; decision 38): run the release text's `curl` commands in an empty
   folder, then `xattr -l AB-Loop-Player-2.1.0.dmg` and, after copying the app out of the DMG,
   `xattr -l "AB Loop Player.app"`: neither lists `com.apple.quarantine`.

## Checking a release

```sh
shasum -a 256 -c AB-Loop-Player-2.1.0.dmg.sha256
hdiutil verify AB-Loop-Player-2.1.0.dmg
codesign --verify --strict --verbose=2 AB-Loop-Player-2.1.0.dmg
```

Then mount it (`hdiutil attach -nobrowse -readonly`) and check the app:
- `codesign --verify --deep --strict` passes, and the leaf certificate's SHA-1 is the one below
  (`codesign -d --extract-certificates`, then `shasum -a 1 codesign0`);
- the version and build (`CFBundleShortVersionString`, `CFBundleVersion`) and the bundle id `io.github.waymu.abloopplayer`;
- `lipo -archs` shows `x86_64 arm64`;
- the entitlements (`codesign -d --entitlements - --xml`) are exactly app-sandbox, files.bookmarks.app-scope,
  files.user-selected.read-write and network.client.

## Local builds

- `scripts/build-release.sh` with `SIGNING_IDENTITY=-` makes an ad-hoc build and an unsigned DMG in `build/release/`
  (that's CI's `build` step). Ad-hoc builds change identity every time, so macOS treats each one as a new app.
- `scripts/ci-test.sh <step>` reproduces a CI failure. `app` launches the app (the unit tests are hosted): count it
  as a GUI launch on a shared Mac.
- In a sandboxed agent shell, `ci-test.sh`'s core steps need `SWIFTPM_DISABLE_SANDBOX=1`.

## Signing certificate

| | |
|---|---|
| Common name | `AB Loop Player Self-Signed` |
| SHA-1 | `F967D90BC5340DC6329FD10ECEB76398695B525F` |
| Valid | 2026-12-28 to 2036-12-25 (10 years) |
| Key | RSA 3072, SHA-256 signature |
| Extensions | `keyUsage = critical, digitalSignature`, `extendedKeyUsage = critical, codeSigning`, `basicConstraints = critical, CA:false`, `subjectKeyIdentifier = hash` |
| Designated requirement of signed builds | `identifier "io.github.waymu.abloopplayer" and certificate leaf = H"f967d90bc5340dc6329fd10eceb76398695b525f"` |

The 2.0 identity (`Simple Music Player Self-Signed`, SHA-1 `CD8EE0C8…F48B`) is archived on mbp2, for a possible 2.0.x
patch; 2.1 and later are signed with the one above only.

Every release is signed by this certificate, so the designated requirement stays the same and macOS treats an update
as the same app: the sandbox container, settings and folder bookmarks carry over.

The private key, certificate and `.p12` live on mbp2 in `~/.smp-signing/` (mode 700) and are never committed. Keep an
offline backup of that folder; losing it means [rotating](#rotating-the-certificate).

| File | Contents |
|---|---|
| `codesign.key`, `codesign.crt`, `openssl.cnf` | The key, the certificate, and the config they were made from |
| `codesign.p12` / `codesign.p12.base64` | The identity for import (the base64 is the secret's value) |
| `p12-password.txt` | The `.p12` password |
| `identity-sha1.txt` | The SHA-1 above (public) |

### What codesign needs (verified on macOS 26.0.2, Xcode 27.4, 2026-12-26)

1. **No trust settings.** `security find-identity -p codesigning` shows the identity as `CSSMERR_TP_NOT_TRUSTED`
   with 0 valid identities; that's expected for a self-signed certificate, and `codesign` and `xcodebuild` still sign
   with it. Don't add trust to the login keychain or the admin trust domain.
2. **The keychain must be in the user search list,** or codesign says "no identity found". `build-release.sh`
   prepends its temporary keychain and restores the list on exit.
3. **Refer to the identity by SHA-1,** which can't match another certificate.
4. **`CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO`,** or Xcode treats a non-Apple identity as development signing and adds
   `get-task-allow` even in Release. `build-release.sh` fails if that entitlement or a temporary exception appears.
5. **`--timestamp=none`:** Apple's timestamp service is only for Apple-issued certificates.
6. **The import** uses `security import … -A -T /usr/bin/codesign`, then
   `security set-key-partition-list -S apple-tool:,apple:,codesign: -s`. Without them codesign can stop at a keychain
   prompt or fail with `errSecInternalComponent`.
7. **The `.p12` uses 3DES/SHA-1 PBE and a SHA-1 MAC,** which `security import` accepts on every macOS.

Gatekeeper still rejects the app (`spctl`: "rejected") because it isn't notarized. Users approve it once with **Open
Anyway** (README › Install).

### Rotating the certificate

Rotate before 2036-12-25, or at once if the key leaks.

1. On mbp2, move the old `~/.smp-signing/` aside (keep it), then make a new identity:
   ```sh
   umask 077; mkdir -p ~/.smp-signing && cd ~/.smp-signing
   cp <old>/openssl.cnf .        # CN, key usage and EKU as in the table above
   openssl req -x509 -newkey rsa:3072 -sha256 -days 3650 -nodes -keyout codesign.key -out codesign.crt -config openssl.cnf
   openssl rand -base64 33 | tr -d '\n' > p12-password.txt
   openssl pkcs12 -export -inkey codesign.key -in codesign.crt -name "AB Loop Player Self-Signed" \
     -certpbe PBE-SHA1-3DES -keypbe PBE-SHA1-3DES -macalg sha1 -passout file:p12-password.txt -out codesign.p12
   base64 -i codesign.p12 | tr -d '\n' > codesign.p12.base64
   openssl x509 -in codesign.crt -outform der | shasum -a 1 | cut -d' ' -f1 | tr a-f A-F | tr -d '\n' > identity-sha1.txt
   ```
   Take the SHA-1 from the DER as above (or `security find-identity`): with OpenSSL 4.1, `x509 -fingerprint` combined
   with `-ext` printed a wrong value.
2. Update the three [secrets](#secrets), and the SHA-1 here and in the README.
3. Do a dry run, then release.
4. Say in the release notes that the signing identity changed: macOS may ask again for access to the app's data, and
   users may need to add their folders again.

## Secrets

In **Settings › Secrets and variables › Actions** of `waymu/macos-music-player`, from `~/.smp-signing/` on mbp2.
Never print them; pipe them in:

```sh
cd ~/.smp-signing
gh secret set SIGNING_CERT_P12_BASE64 --repo waymu/macos-music-player < codesign.p12.base64
gh secret set SIGNING_CERT_PASSWORD   --repo waymu/macos-music-player < p12-password.txt
gh secret set SIGNING_IDENTITY        --repo waymu/macos-music-player < identity-sha1.txt
gh secret list --repo waymu/macos-music-player
```

There's no keychain-password secret: `build-release.sh` makes its temporary keychain with a random password each
run. Pull requests from forks never see the secrets; the workflows don't use `pull_request_target`.

## Pinned toolchain

| What | Pin | Where |
|---|---|---|
| Runners | `macos-26` (blocking), `xcode-27` (non-blocking), `ubuntu-24.04` (release validation) | workflows |
| Xcode | `/Applications/Xcode_26.6.app`, build `17F113` (macOS SDK 26.5). Preflight asserts the version, build, macOS major version, xcodegen version and ≥ 15 GB free disk | `XCODE_APP` and `EXPECT_*` in `ci.yml` (the `test` and `ui` jobs) and `release.yml` |
| xcodegen | 2.49.0 release zip, SHA-256 `ae5598b33a19ad1e23e775d6648f97375c3529c970905f489358a21055b65e53` | workflow `env` |
| Actions | commit SHAs (checkout v7.0.1, cache v6.1.0, upload-artifact v7.0.2), bumped by Dependabot | workflows |
| Swift packages | none: PlayerCore is local and has no dependencies | `Package.swift` |
| ffmpeg | Homebrew, only on a fixture-cache miss (the key is the hash of `make-fixtures.sh`) | `ci.yml` |

When the weekly run shows the image changed, check `images/macos/macos-26-arm64-Readme.md` in
`actions/runner-images`; if Xcode 26.6 is gone or changed, update `XCODE_APP` and the `EXPECT_*` values in both
workflows.

With `SMP_CI` set (`ci-test.sh` sets it), the real-time engine and output-device tests are skipped; the
offline-rendering engine tests always run. The opt-in perf tests (`SMP_PERF=1`) time the folder scan (1,000 and
10,000 files); the cold-launch UI test needs `TEST_RUNNER_SMP_PERF=1`.

## UI tests in CI

mbp2's screen locks under an MDM policy, so CI's UI runs use GitHub-hosted runners, which never lock. On mbp2, UI
runs go through `scripts/gui-run.sh` (or the VMs).

- **The `ui` job** runs on push to `main` and manual runs, never on PRs, the weekly run or release gates
  (`release.yml` passes `ui: false`). Steps: preflight, fixtures, then `ci-test.sh audio ui-preflight ui` (a Debug
  `build-for-testing`, whose entitlements can read the fixtures, then `test-without-building`). On failure it
  uploads the `.xcresult` and logs as `ui-results-…`.
- **Non-blocking** (`continue-on-error: true`). Promote it after 3 green runs in a row on the same commit (Actions ›
  CI › Re-run): delete `continue-on-error` from the job and say so in the commit message.
- **Audio:** `ci-test.sh audio` reports the default output device. On a CI machine (`CI=true`) without one, it
  installs **BlackHole 2ch 0.7.1** (`https://existential.audio/downloads/BlackHole2ch-0.7.1.pkg`, SHA-256
  `57b540f27a3e29c37e310e01bee0fdfab76733087e47f997ef9dccf851400dcf`, the one Homebrew's `blackhole-2ch` cask pins),
  restarts `coreaudiod` and makes it the default output. Without any device the app still runs (starting the engine
  fails with a normal error), but the UI suite's playback assertions fail.
- **Automation Mode:** `ui-preflight` enables it without authentication on CI machines and fails clearly if
  authentication is still required. It also prints the display resolution; the tests don't assume a screen size.
- **Locally:** `scripts/ci-test.sh audio ui-preflight ui` never installs anything or changes system settings outside
  CI (`SMP_CI_PROVISION=0` makes sure). It needs Automation Mode and an unlocked screen, and takes over the keyboard
  and mouse.

## Troubleshooting

| Symptom | Cause / fix |
|---|---|
| Preflight: "Xcode is X, expected 26.6" or "Xcode_26.6.app is not on this runner image" | The runner image changed: see [Pinned toolchain](#pinned-toolchain). |
| `shasum: WARNING: 1 computed checksum did NOT match` (xcodegen) | A corrupted download or a changed asset. Re-run; if it persists, check the 2.49.0 release assets before changing the hash. |
| "Missing repository secrets: …" | Set them ([Secrets](#secrets)). |
| "Release tags look like v1.2.3 or v1.2.3-rc.1" / "Tag … doesn't exist on GitHub" | Use `vX.Y.Z` (or `vX.Y.Z-rc.N`), and push the tag before a non-dry run. |
| "identity '…' not found in …" / "no identity found" | `SIGNING_IDENTITY` doesn't match the `.p12`, or the keychain isn't in the search list (What codesign needs, 2). |
| `errSecInternalComponent` / codesign hangs | The keychain is locked or the partition list wasn't set (What codesign needs, 6). |
| "Release entitlements contain get-task-allow …" | `CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO` is missing, or Release picked up the Debug entitlements. |
| "The dSYM doesn't match the app binary" | The build and its dSYM came from different builds; build again from a clean `DERIVED`. |
| `hdiutil: … Resource busy` | Retried automatically (4 attempts, then a forced detach). If it keeps failing, re-run the job. |
| A core step fails with "No test output for …s" | The hang guard: the stacks are in `<name>-hang.txt` in the `ci-results-…` artifact. |
| App unit tests fail only in CI | The `ci-results-…` artifact has `app-tests.xcresult` and the logs; the job summary lists the failing tests. |
| Users see "“AB Loop Player” Not Opened" | Expected for an unnotarized app: Done, then Open Anyway, or `xattr` (README › Install). While the warning is on screen, opening the app again does nothing. |
| UI job: "Automation Mode requires authentication" | The image changed how Automation Mode is set up; read the `automationmodetool` output in the log. |
| UI job: the BlackHole download fails or its checksum doesn't match | Compare with Homebrew's `blackhole-2ch` cask and update `BLACKHOLE_VERSION` / `BLACKHOLE_SHA256` in `scripts/ci-test.sh`. |
