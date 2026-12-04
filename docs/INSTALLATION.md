# Installation

## Requirements

- macOS 14.2 (Sonoma) or later. Process taps first appeared in 14.2. So far Mezzo has been tested on
  macOS 26.6.2 only; see [KNOWN_LIMITATIONS.md](KNOWN_LIMITATIONS.md).
- An Apple silicon or Intel Mac. The release build is universal.
- About 10 MB of disk space (universal build).

No administrator password, driver or system extension is needed.

## Install a release

> **There is no signed release yet.** Until there is one, build from source (below). This section
> describes how a signed, notarized release will install.

1. Download `Mezzo-<version>.dmg` from the project's Releases page.
2. Optionally, check it against `SHA256SUMS` from the same release:
   ```bash
   shasum -a 256 -c SHA256SUMS --ignore-missing
   ```
3. Open the DMG and drag **Mezzo** onto **Applications**.
4. Open Mezzo from Applications. A slider icon appears in the menu bar and the welcome window opens.
5. In the welcome window, click **Ask macOS Now** and allow **System Audio Recording**. Mezzo can't
   change other apps' sound without it. See [PERMISSIONS.md](PERMISSIONS.md).

A Homebrew cask is drafted in `packaging/homebrew/mezzo.rb`. It will be usable once a signed
release exists.

## Build from source

You need Apple's Command Line Tools (Xcode works too):

```bash
xcode-select --install
```

Then:

```bash
git clone <repository URL> mezzo
cd mezzo
scripts/test.sh                       # optional: runs the unit tests
scripts/build-app.sh                  # release build for this Mac → .build/app/Mezzo.app
cp -R .build/app/Mezzo.app /Applications/
open /Applications/Mezzo.app
```

Build options:

| Command | Result |
|---|---|
| `scripts/build-app.sh` | Release build for this Mac's architecture |
| `scripts/build-app.sh --universal` | Apple silicon + Intel in one app |
| `scripts/build-app.sh --debug` | Debug build (faster to compile; adds `--render-ui`) |
| `scripts/package.sh` | After a build: `dist/Mezzo-<version>.zip`, `.dmg` and `SHA256SUMS` |

A build made this way is **ad-hoc signed**, not signed with a Developer ID, and not notarized.
That's fine on the Mac that built it. Its signature is tied to the bundle identifier, so the audio
permission survives rebuilds.

### Opening a build on another Mac

If you copy a self-built app (or the ZIP or DMG from `scripts/package.sh`) to another Mac,
Gatekeeper will block it, because it isn't notarized. To open **that one app**:

1. Try to open Mezzo once, and dismiss the warning.
2. Open System Settings → Privacy & Security, scroll to Security, and click **Open Anyway** next to
   the message about Mezzo. Confirm with your password or Touch ID.

On older macOS versions, Control-click Mezzo in Finder, choose **Open**, then **Open** again.

Don't turn off Gatekeeper for the whole system (`spctl --master-disable`) to run Mezzo. It isn't
needed, and it removes a protection for every other app.

## Start at login

Settings → General → **Open at login**. Mezzo registers itself as a login item with macOS. You can
also see and remove it in System Settings → General → Login Items & Extensions. Move Mezzo to
Applications before turning this on, so the login item points at the copy you keep.

## Update

Mezzo doesn't update itself and has no network code. To update, quit Mezzo, replace the app in
Applications with the new version, and open it. Settings are kept, and newer versions read older
settings files.

## Uninstall

### The easy way

1. Settings → General → **Remove Data and Quit…**, then confirm. This:
   - releases every app and gives back the microphone if Mezzo muted it;
   - removes the login item;
   - deletes `~/Library/Application Support/Mezzo/` (settings, profiles, presets, backups);
   - deletes Mezzo's preferences (`org.mezzo.Mezzo`: menu bar icon position, window frame);
   - quits.
2. Drag **Mezzo** from Applications to the Trash.
3. Optional: remove Mezzo from System Settings → Privacy & Security → Screen & System Audio
   Recording (select it, click −).

Mezzo installs nothing else: no drivers, audio devices, helper tools or launch agents. Its audio
devices are private and exist only while it runs.

### By hand

If you already deleted the app, quit it first if it is running, then:

```bash
rm -rf ~/Library/Application\ Support/Mezzo
defaults delete org.mezzo.Mezzo 2>/dev/null
```

Then remove it from Login Items and from Screen & System Audio Recording in System Settings, if it
is listed there.

### Homebrew (once the cask is published)

```bash
brew uninstall --cask mezzo          # removes the app, quits it, removes the login item
brew uninstall --zap --cask mezzo    # also removes the settings folder and preferences
```
