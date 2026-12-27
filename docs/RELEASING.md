# Releasing

Releases are built, signed and published by GitHub Actions when a `vX.Y.Z` tag is pushed. Each release is a DMG
signed with the project's self-signed certificate, plus its SHA-256. The workflows only call scripts in
`scripts/`, so every CI step can be run locally with the same command.

| File | What it does |
|---|---|
| `.github/workflows/ci.yml` | Push to `main`, PRs, Mondays 05:23 UTC, manual. Runs preflight, fixtures, PlayerCore tests, app unit tests, and an ad-hoc Release build + DMG. The blocking job is `macos-26` with Xcode 26.6. A non-blocking job runs on `xcode-27`. |
| `ci.yml` › `ui` (non-blocking) | Push to `main` and manual runs only. Runs SmokeTests + StabilityTests on `macos-26`; a manual run with **qa_tour** also runs QATourTests and uploads the screenshots. See [UI tests in CI](#ui-tests-in-ci). |
| `.github/workflows/release.yml` | `v*` tags, or a manual run with `dry_run`. Steps: validate → the CI tests as a gate → build, sign, DMG → GitHub release. |
| `.github/dependabot.yml` | Weekly PRs that bump the pinned actions. |
| `scripts/ci-test.sh` | The CI steps: `preflight`, `fixtures`, `core`, `app`, `build` (or `all`); UI steps `audio`, `ui-preflight`, `ui`, `ui-tour`. |
| `scripts/build-release.sh` | xcodegen → Release build → signing → checks (version, sandbox, hardened runtime, no `get-task-allow`; the embedded downloader service: same certificate, hardened, not sandboxed) → DMG. |
| `scripts/make-dmg.sh` | DMG with the app and an `/Applications` link. Signs and verifies it, and writes `….dmg.sha256`. |

## Cutting a release

1. **Check the prerequisites:**
   - CI is green on the commit you want to release.
   - The [secrets](#secrets) are set.
   - For a first release or after pipeline changes: a dry run has passed.
   - The release notes are in `docs/release-notes/<version>.md` (e.g. `1.1.0.md`), user-facing and short. Release
     candidates of that version use them too.
2. **Tag and push** (the version comes from the tag; there's nothing to edit in the project):
   ```sh
   git tag -a v1.0.0 -m "Simple Music Player 1.0.0"
   git push origin v1.0.0
   ```
3. **Watch the workflow.** Go to Actions › Release, or poll it without auth:
   `curl -s "https://api.github.com/repos/waymu/macos-music-player/actions/runs?per_page=5"`.
   - The workflow re-runs the CI tests on the tag first.
   - It then publishes **Simple Music Player 1.0.0**: the DMG, the `.sha256`, and the release text: the version's
     `docs/release-notes/<version>.md` (if there is one), the install notes (with the Open Anyway steps), then
     GitHub's generated notes.
   - `CFBundleVersion` is the workflow's run number.
4. **Verify the published release:**
   ```sh
   shasum -a 256 -c Simple-Music-Player-1.0.0.dmg.sha256
   codesign --verify --strict --verbose=2 Simple-Music-Player-1.0.0.dmg
   ```
   Then mount the DMG and run `codesign --verify --deep --strict` on the app.

Re-running a release workflow is safe. If the release already exists, the run replaces its assets
(`gh release upload --clobber`) instead of failing. Two release runs never overlap: the `release` concurrency
group queues the second one. To redo a bad release, delete the GitHub release and the tag, fix, then tag again.

### Release candidates

Tag `vX.Y.Z-rc.N` (for example `v1.0.0-rc.1`) to publish a **pre-release** through the same pipeline: same tests,
signing and DMG. The app inside reports version `X.Y.Z`; the build number (the workflow run number) tells candidates
apart, and the asset is named `Simple-Music-Player-X.Y.Z-rc.N.dmg`. GitHub doesn't mark pre-releases as "Latest", so
the final `vX.Y.Z` release still shows up as the current one.

### Dry run (rehearsal)

Actions › Release › **Run workflow**:
- **tag:** the version to stamp, for example `v1.0.0`;
- **dry run:** keep it checked.

Or, from the command line: `gh workflow run release.yml -f tag=v1.0.0 -f dry_run=true`.

A dry run builds the selected branch, so the tag doesn't need to exist yet. It runs the whole pipeline: tests,
build, signing with the real certificate, and the DMG. The DMG is uploaded as a workflow artifact (kept 14 days)
and nothing is published.

### Building a release locally

On mbp2, using the identity in `~/.smp-signing/`:

```sh
VERSION=1.0.0 BUILD_NUMBER=1 \
SIGNING_IDENTITY="$(cat ~/.smp-signing/identity-sha1.txt)" \
SIGNING_P12=~/.smp-signing/codesign.p12 SIGNING_P12_PASSWORD_FILE=~/.smp-signing/p12-password.txt \
scripts/build-release.sh        # or: make dist VERSION=1.0.0 …
```

- The app, DMG and checksum go to `build/release/`. Override with `OUTPUT_DIR` and `DERIVED`.
- With `SIGNING_IDENTITY=-` you get an ad-hoc build; that's what CI builds on every push.
- To reproduce a CI failure, run `scripts/ci-test.sh <step>`.
  - mbp2 has Xcode 27.4, while CI's blocking job uses 26.6.
  - Inside another sandbox (such as an agent shell), set `SWIFTPM_DISABLE_SANDBOX=1`.
- `app` launches the app (the unit tests are hosted). Count it as a GUI launch on a shared Mac.

### Upgrade check (before every release that changes the database or settings)

A user on the previous release installs the new one over it and keeps their library, playlists, loops and queue.
Check it in a **clean VM** (see `smp-team/vm/README.md`): the container must be new, and the app's signature must
match the previous release's. (The v1.1.0 check, with its evidence, is in `smp-team/gate/upgrade/`.)

1. **Install the previous release** from its published DMG; verify the sha256 first. The first launch adds
   `~/Music`, so copy the fixture library to `~/Music/Fixtures`.
2. **Seed a user's data through that version's own UI:**
   `TEST_RUNNER_SMP_UPGRADE_PHASE=seed xcodebuild test-without-building … -only-testing:SimpleMusicPlayerUITests/UpgradeTests/testSeed`.
   It makes playlists and loops, plays an album and quits. Build the test runner with
   `PRODUCT_BUNDLE_IDENTIFIER=dev.simplemusicplayer.upgradeharness`, so its Debug app can't stand in for the
   installed one.
3. **Install the new release over it**, then confirm `codesign -d -r-` shows the same certificate leaf for both
   versions.
4. **Run `…/UpgradeTests/testVerify` with `TEST_RUNNER_SMP_UPGRADE_PHASE=verify`**, then check the container's
   `Library.sqlite` with sqlite3:
   - every migration in `grdb_migrations`;
   - unchanged counts of tracks, playlists, entries, loops and queue items;
   - for the first multiple-queues release: one queue, "Play Queue", active.
5. **Check for crash reports and the log:** none in `~/Library/Logs/DiagnosticReports`, and "Applied migrations: …"
   in the log (in the VM's zsh, use `/usr/bin/log`).

## Signing certificate

| | |
|---|---|
| Common name | `Simple Music Player Self-Signed` |
| SHA-1 | `CD8EE0C8C50C5ACD2D68AC014229FFC5D944F48B` |
| Valid | 2026-12-26 to 2036-12-23 (10 years) |
| Key | RSA 3072, SHA-256 signature |
| Extensions | `keyUsage = critical, digitalSignature`, `extendedKeyUsage = critical, codeSigning`, `basicConstraints = critical, CA:false` |
| Designated requirement of signed builds | `identifier "dev.simplemusicplayer.mac" and certificate leaf = H"cd8ee0c8…f48b"` |

- The private key, certificate and `.p12` live on mbp2 in `~/.smp-signing/` (mode 700). They're never committed.
- Keep an offline backup of that folder. Losing it means [rotating](#rotating-the-certificate).

| File | Contents |
|---|---|
| `codesign.key`, `codesign.crt`, `openssl.cnf` | The key, the certificate, and the config they were made from |
| `codesign.p12` / `codesign.p12.base64` | The identity for import (the base64 is the secret's value) |
| `p12-password.txt` | The `.p12` password |
| `identity-sha1.txt` | The SHA-1 above (public) |

Because every release is signed by the same certificate, the designated requirement stays the same across
versions. macOS treats an update as the same app: the sandbox container, settings and security-scoped folder
bookmarks carry over. Ad-hoc builds don't have this, because their identity changes with every build.

### What codesign needs (verified on macOS 26.0.2, Xcode 27.4, 2026-12-26)

1. **No trust settings are needed.**
   - `security find-identity -p codesigning` lists the identity as `CSSMERR_TP_NOT_TRUSTED`, and the "valid
     identities" count is 0. That's expected for a self-signed certificate.
   - `codesign` and `xcodebuild` (`CODE_SIGN_IDENTITY=<SHA-1>`, `CODE_SIGN_STYLE=Manual`) still sign with it.
   - Don't add trust to the login keychain or the admin trust domain.
2. **The keychain must be in the user keychain search list.** With the temporary keychain outside the list, both
   `codesign --keychain <kc>` and plain `codesign` fail with "no identity found". `build-release.sh` prepends its
   temporary keychain to the list and restores the original list on exit.
3. **Refer to the identity by SHA-1.** The common name works too, but the hash can't match another certificate.
4. **`CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO`.** Without it, Xcode treats a non-Apple identity as development
   signing and adds `com.apple.security.get-task-allow` even in Release. `build-release.sh` fails if that
   entitlement or a temporary exception appears.
5. **`--timestamp=none`.** Apple's timestamp service is only for Apple-issued certificates.
6. **The keychain import** uses `security import … -A -T /usr/bin/codesign` and then
   `security set-key-partition-list -S apple-tool:,apple:,codesign: -s`. Without these, codesign can stop at a
   keychain access prompt or fail with `errSecInternalComponent`.
7. **The `.p12` uses 3DES/SHA-1 PBE and a SHA-1 MAC.** These are the classic algorithms that `security import`
   accepts on every macOS.

Gatekeeper still rejects the app (`spctl` says "rejected"), because it isn't notarized. Users approve it once with
**Open Anyway** (see the README).

### Rotating the certificate

Rotate before 2036-12-23, or right away if the key leaks.

1. On mbp2, move the old `~/.smp-signing/` aside (keep it), then recreate the folder and the identity:
   ```sh
   umask 077; mkdir -p ~/.smp-signing && cd ~/.smp-signing
   cp <old>/openssl.cnf .        # CN, key usage and EKU as in the table above
   openssl req -x509 -newkey rsa:3072 -sha256 -days 3650 -nodes -keyout codesign.key -out codesign.crt -config openssl.cnf
   openssl rand -base64 33 | tr -d '\n' > p12-password.txt
   openssl pkcs12 -export -inkey codesign.key -in codesign.crt -name "Simple Music Player Self-Signed" \
     -certpbe PBE-SHA1-3DES -keypbe PBE-SHA1-3DES -macalg sha1 -passout file:p12-password.txt -out codesign.p12
   base64 -i codesign.p12 | tr -d '\n' > codesign.p12.base64
   openssl x509 -in codesign.crt -outform der | shasum -a 1 | cut -d' ' -f1 | tr a-f A-F | tr -d '\n' > identity-sha1.txt
   ```
   Compute the SHA-1 from the DER, as above, or read it from `security find-identity`. With OpenSSL 4.1,
   `x509 -fingerprint` combined with `-ext` printed a wrong value.
2. Update the three [secrets](#secrets), then update the SHA-1 in this file and in the README.
3. Do a dry run, then release.
4. Say in the release notes that the signing identity changed. The designated requirement changes, so macOS may
   ask again for access to the app's data, and users may need to re-add their music folders.

## Secrets

These go in **Settings › Secrets and variables › Actions** of `waymu/macos-music-player`. The values come from
`~/.smp-signing/` on mbp2. Never print them; pipe them in.

| Secret | Value |
|---|---|
| `SIGNING_CERT_P12_BASE64` | contents of `codesign.p12.base64` |
| `SIGNING_CERT_PASSWORD` | contents of `p12-password.txt` |
| `SIGNING_IDENTITY` | contents of `identity-sha1.txt` (the SHA-1; not secret, but kept with the others) |

There's no keychain-password secret: `build-release.sh` creates its temporary keychain with a random password
for each run.

Use the GitHub CLI, logged in to github.com with admin rights on the repo:

```sh
cd ~/.smp-signing
gh secret set SIGNING_CERT_P12_BASE64 --repo waymu/macos-music-player < codesign.p12.base64
gh secret set SIGNING_CERT_PASSWORD   --repo waymu/macos-music-player < p12-password.txt
gh secret set SIGNING_IDENTITY        --repo waymu/macos-music-player < identity-sha1.txt
gh secret list --repo waymu/macos-music-player
```

Or use the web UI: **New repository secret**, then paste each file's contents.

Pull requests from forks never see these secrets. The workflows don't use `pull_request_target`.

## Pinned toolchain and dependencies

| What | Pin | Where |
|---|---|---|
| Runner | `macos-26` (blocking), `xcode-27` (non-blocking), `ubuntu-24.04` (release validation) | workflows |
| Xcode | `/Applications/Xcode_26.6.app`, build `17F113`, macOS SDK 26.5. Preflight asserts the version, build, macOS major version, xcodegen version and ≥ 15 GB free disk. | `ci.yml` matrix env, `release.yml` env |
| xcodegen | 2.49.0 release zip, SHA-256 `ae5598b33a19ad1e23e775d6648f97375c3529c970905f489358a21055b65e53` | workflow `env` |
| Actions | commit SHAs: checkout v7.0.1, cache v6.1.0, upload-artifact v7.0.2 (Dependabot bumps them) | workflows |
| Swift packages | `Packages/PlayerCore/Package.resolved`. The scripts copy it into the generated project and resolve with `-onlyUsePackageVersionsFromResolvedFile` / `--force-resolved-versions`. | scripts |
| ffmpeg | Homebrew, only on a fixture-cache miss. The cache key is the hash of `make-fixtures.sh`. | `ci.yml` |

When GitHub updates the image (the weekly run tells you):
1. Check `images/macos/macos-26-arm64-Readme.md` in `actions/runner-images`.
2. If Xcode 26.6 is gone or changed, update `XCODE_APP` and the `EXPECT_*` values in both workflows deliberately.

The real-time audio tests (`realTime*`, the soak, and the default-output-device monitor test) need an audio
device. They're skipped when `SMP_CI` is set (`ci-test.sh` sets it) or when there's no output device. The
offline-rendering engine tests always run. Run the real-time tests on a Mac:
`cd Packages/PlayerCore && swift test --filter 'realTime|reportsRouteChanges'`.

## UI tests in CI

mbp2's screen locks under an MDM policy (idle screen saver, and when Screen Sharing ends), so automated UI runs moved
to GitHub-hosted runners, which never lock. mbp2 still runs UI tests for quick reproduction while the user is
connected.

- **Job:** `ci.yml` › `ui`.
  - Triggers: push to `main` and manual runs. It doesn't run on PRs, the weekly run or release gates
    (`release.yml` passes `ui: false`).
  - Steps: preflight, fixtures, `ci-test.sh audio`, `ci-test.sh ui-preflight`, then `ci-test.sh ui`. That last step
    does a Debug `build-for-testing` (the Debug entitlements can read the fixture folder) and
    `test-without-building` for SmokeTests + StabilityTests.
  - On failure it uploads the `.xcresult` (with failure screenshots) and logs as `ui-results-…`.
- **Non-blocking for now.** The job has `continue-on-error: true`.
  - Promote it after **3 consecutive green runs on the same commit**: use Actions › CI › Re-run, and record each
    run in the status file.
  - To promote it, delete `continue-on-error: true` from the `ui` job and say so in the commit message.
- **QA tour:** Actions › CI › Run workflow with **qa_tour** checked (the default). This runs QATourTests and uploads
  `/tmp/smp-shots/*.png` as `qa-tour-screenshots-…` (14 days), for the screenshot UX review.
- **Audio device:** Space-toggles-playback needs a real output device. `ci-test.sh audio` reports the default
  output device.
  - If there's none on a CI machine (`CI=true`), it installs **BlackHole 2ch 0.7.1** from
    `https://existential.audio/downloads/BlackHole2ch-0.7.1.pkg`. The SHA-256
    `57b540f27a3e29c37e310e01bee0fdfab76733087e47f997ef9dccf851400dcf` is the one Homebrew's `blackhole-2ch`
    cask pins.
  - It then restarts `coreaudiod`, makes BlackHole the default output, and verifies it.
  - If there's still no device, the UI test process gets `SMP_NO_AUDIO_DEVICE=1` (via `TEST_RUNNER_…`). The
    playback-toggle assertion then skips with a reason instead of failing at random. Everything else still runs.
  - Without a device the app itself is fine: the engine graph builds, and `AVAudioEngine.start()` throws a normal
    error that playback reports. It doesn't raise an exception or hang.
- **Display:** `ui-preflight` prints the resolution. The stability tests don't hard-code a screen size. "Minimum"
  drags below the 900×560 minimum and AppKit clamps it. "Wide" moves the window to the top-left and drags past
  the screen edge. So they adapt to any screen larger than the minimum window.
- **Automation Mode:** `ui-preflight` runs `sudo automationmodetool enable-automationmode-without-authentication`
  on CI machines and fails clearly if authentication is still required.
- **Locally:** `scripts/ci-test.sh audio ui-preflight ui` (or `ui-tour`).
  - Outside CI it never installs anything or changes system settings; set `SMP_CI_PROVISION=0` to be sure.
  - It needs Automation Mode enabled and an unlocked screen, and it takes over the keyboard and mouse.
  - On mbp2, run it through `scripts/gui-run.sh`.

## Troubleshooting

| Symptom | Cause / fix |
|---|---|
| Preflight: "Xcode is X, expected 26.6" or "Xcode_26.6.app is not on this runner image" | The runner image changed. See "Pinned toolchain" above. |
| `shasum: WARNING: 1 computed checksum did NOT match` (xcodegen) | The download was corrupted or the asset changed upstream. Re-run; if it persists, check the 2.49.0 release assets before changing the hash. |
| "Missing repository secrets: …" | Set them (see [Secrets](#secrets)). |
| "Release tags look like v1.2.3 or v1.2.3-rc.1" / "Tag … doesn't exist on GitHub" | Use `vX.Y.Z` (or `vX.Y.Z-rc.N`) and push the tag before a non-dry run. |
| "identity '…' not found in …" / "no identity found" | `SIGNING_IDENTITY` doesn't match the `.p12`'s certificate, or the keychain isn't in the search list (see "What codesign needs"). |
| `errSecInternalComponent` / codesign hangs | The keychain is locked, or the partition list wasn't set (see item 6 above). |
| "Release entitlements contain get-task-allow …" | `CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO` is missing, or Release picked up the Debug entitlements. |
| `hdiutil: … Resource busy` | Retried automatically (4 attempts; then a forced detach). If it keeps failing, re-run the job. |
| App unit tests fail only in CI | Download the `ci-results-…` artifact: `app-tests.xcresult` (open it in Xcode) and the logs. The job summary lists the failing tests. |
| Users see "“Simple Music Player” Not Opened" / "Apple could not verify" | Expected for an unnotarized app. Click Done, then Open Anyway, or `xattr` (README › Install). With the warning still on screen, opening the app again does nothing (verified on mbp2). |
| UI job: "Automation Mode requires authentication" | The image changed how Automation Mode is set up. Check `automationmodetool` output in the log. |
| UI job: "No audio output device even after installing BlackHole" | Look at the `audio` step's device list. Playback assertions are skipped (`SMP_NO_AUDIO_DEVICE=1`) rather than failing. |
| UI job: the BlackHole download fails or the checksum doesn't match | existential.audio changed or blocked the URL. Compare with Homebrew's `blackhole-2ch` cask (version and `sha256`) and update `BLACKHOLE_VERSION`/`BLACKHOLE_SHA256` in `scripts/ci-test.sh`. |
