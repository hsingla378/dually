# Release process

How a Mezzo release is versioned, built, signed, notarized and published, and what it needs that
doesn't exist yet.

## Current state

| Step | State |
|---|---|
| Reproducible build (`scripts/build-app.sh`) | ✅ Works with the Command Line Tools; universal (arm64 + x86_64) |
| Packages (`scripts/package.sh`): ZIP, DMG, SHA256SUMS | ✅ Works; the DMG verifies with `hdiutil verify` |
| CI (`.github/workflows/ci.yml`): test, universal build, package, upload artifacts | ✅ Written; **not run yet** (no repository on GitHub). Developed with Swift 6.3.2; the `macos-15` runner ships an older Xcode, so the first run may need `runs-on: macos-26` |
| Release workflow (`.github/workflows/release.yml`) | ✅ Written; **not run yet**; needs the secrets below |
| Developer ID signing | ❌ Needs an Apple Developer Program membership and a Developer ID Application certificate |
| Notarization | ❌ Needs the same, plus an app-specific password |
| Homebrew cask | Drafted (`packaging/homebrew/mezzo.rb`); usable after the first notarized release |
| Automatic updates | Not included in 0.1 (see [Updates](#updates)) |

Until signing is set up, the only builds are ad-hoc signed. They are not signed with a Developer
ID and not notarized, and nothing in the repository calls them that.

## Versioning

- The version lives in the `VERSION` file (`0.1.0`). `build-app.sh` writes it to
  `CFBundleShortVersionString`.
- The build number comes from `MEZZO_BUILD_NUMBER` (default 1; CI uses the run number). It goes to
  `CFBundleVersion`.
- Semantic versioning: a major version for setting changes that can't be migrated (none so far;
  `SettingsStore` migrates old files), a minor version for features, a patch version for fixes.
- Release tags are `v<version>`. The release workflow refuses a tag that doesn't match `VERSION`.
- `CHANGELOG.md` follows Keep a Changelog. The section `## [<version>]` becomes the release notes.

## Building a release by hand

```bash
# 1. Sign with Developer ID (hardened runtime, secure timestamp, entitlements)
export MEZZO_SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID1234)"
scripts/build-app.sh --universal

# 2. One-time: store notarization credentials in the keychain
xcrun notarytool store-credentials mezzo-notary --apple-id you@example.com --team-id TEAMID1234
#    (asks for an app-specific password from appleid.apple.com)

# 3. Notarize, staple, package, checksum
MEZZO_NOTARY_PROFILE=mezzo-notary scripts/package.sh

# 4. Check
spctl --assess --type execute --verbose=2 .build/app/Mezzo.app   # accepted, source=Notarized Developer ID
xcrun stapler validate dist/Mezzo-*.dmg
codesign -dvv --entitlements - .build/app/Mezzo.app              # runtime flag, one entitlement
```

What `package.sh` does:

1. Reads the signature. **It notarizes only if the app is signed with a Developer ID** and
   `MEZZO_NOTARY_PROFILE` is set. Otherwise it says "Not notarized" and makes packages for local use.
2. Notarizes the app (`notarytool submit --wait`) and staples the ticket.
3. Makes the ZIP with `ditto`, which keeps signatures and extended attributes.
4. Makes a compressed DMG with the app and an Applications link. It signs, notarizes and staples
   the DMG too.
5. Writes `dist/SHA256SUMS` for both.

## The GitHub release workflow

`.github/workflows/release.yml` runs on a `v*` tag, or by hand:

1. Stops at once if the signing secrets are missing, so an unsigned build is never released.
2. Checks that `VERSION` matches the tag.
3. Runs the unit tests.
4. Imports the certificate into a temporary keychain, which is deleted at the end even if a step
   fails.
5. Builds universal, signs, notarizes and packages (the steps above), then checks with `spctl` and
   `stapler`.
6. Creates a **draft** GitHub release with the DMG, ZIP and SHA256SUMS. The notes come from the
   CHANGELOG section.

A maintainer reviews the draft and publishes it by hand. Nothing is published automatically.

Repository secrets it needs:

| Secret | What |
|---|---|
| `MACOS_CERTIFICATE` | The Developer ID Application certificate and key, exported as `.p12`, base64-encoded (`base64 -i cert.p12 \| pbcopy`) |
| `MACOS_CERTIFICATE_PASSWORD` | The `.p12` export password |
| `MEZZO_SIGN_IDENTITY` | e.g. `Developer ID Application: Your Name (TEAMID1234)` |
| `APPLE_ID` | The Apple ID used for notarization |
| `APPLE_TEAM_ID` | The 10-character team ID |
| `APPLE_APP_PASSWORD` | An app-specific password for that Apple ID |

Third-party actions are pinned to full commit hashes (`actions/checkout` v7.0.1,
`actions/upload-artifact` v7.0.2). Update them on purpose, never with a floating tag.

## Release checklist

1. All unit tests pass (`scripts/test.sh`).
2. The lab checks pass on a loopback device: `engine-check` (onset, antiduck), `perf`, `soak`.
3. The manual scenarios in [TESTING.md](TESTING.md) are re-run for anything that changed, and
   [FEATURES.md](FEATURES.md) is updated with the results.
4. `VERSION` is bumped, and `CHANGELOG.md` has a `## [x.y.z] - YYYY-MM-DD` section.
5. Commit, tag `vX.Y.Z`, push the tag.
6. Review the draft release: download the DMG on a second Mac, open it with Gatekeeper on, run
   through onboarding.
7. Publish the draft.
8. Homebrew (optional): update `version` and `sha256` in the cask from `SHA256SUMS`, run
   `brew audit --new --cask`, and submit or push to a tap.

## Updates

The brief asked to look into secure automatic updates, for example with Sparkle. The decision for
0.1: **no updater.**

- Mezzo has no network code today. An updater would be the only part that talks to the internet,
  and the only part that downloads code. Leaving it out keeps the privacy claim simple and
  checkable.
- Sparkle 2 (MIT licence) is the right tool when updates are added, configured like this:
  - an **EdDSA-signed appcast** (`SUPublicEDKey` in Info.plist), so an update is installed only if
    its archive's signature matches the key in the running app;
  - updates served over HTTPS from GitHub Releases;
  - Sparkle also checks that the new app's code signature matches the running app's Developer ID
    (Apple code-signing validation), so a compromised download host can't ship a different
    publisher's code;
  - checks off by default, with "Check automatically" offered on first launch, and a manual
    "Check for Updates…" item;
  - no unsigned or ad-hoc builds offered through the appcast.
- It needs a Developer ID first. Sparkle's code-signing checks are only meaningful for a
  Developer-ID-signed app.

Until then, updates are manual (see [INSTALLATION.md](INSTALLATION.md#update)). Homebrew users get
them with `brew upgrade`.

## Mac App Store

Not planned. The App Store requires the sandbox, and Mezzo uses two functions that aren't in the
public SDK (see [SECURITY.md](SECURITY.md#undocumented-functions)). App Review rejects both.
