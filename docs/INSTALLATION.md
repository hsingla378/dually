# Installation

## Requirements

- macOS 14.2 (Sonoma) or later. Process taps first appeared in 14.2. So far Dually has been tested on
  macOS 26.6.2 only; see [KNOWN_LIMITATIONS.md](KNOWN_LIMITATIONS.md).
- An Apple silicon or Intel Mac. The release build is universal.
- About 10 MB of disk space (universal build).

No administrator password, driver or system extension is needed.

## Install a release

Releases are published on [GitHub Releases](https://github.com/hsingla378/dually/releases) as
`Dually-<version>.dmg` and `Dually-<version>.zip`, with a `SHA256SUMS` file.

> **Releases aren't signed with a Developer ID or notarized yet.** They are ad-hoc signed, so the
> first time you open Dually, macOS blocks it until you allow that one app (step 4). This is
> expected for now; it will go away once the project has an Apple Developer ID.

1. Download `Dually-<version>.dmg` from the Releases page.
2. Optionally, check it against `SHA256SUMS` from the same release:
   ```bash
   shasum -a 256 -c SHA256SUMS --ignore-missing
   ```
3. Open the DMG and drag **Dually** onto **Applications**.
4. Open Dually from Applications. macOS says it can't check Dually for malicious software: click
   **Done**, then open System Settings → Privacy & Security, scroll to Security and click
   **Open Anyway** next to the message about Dually, and confirm. You only do this once.
5. A slider icon appears in the menu bar and the welcome window opens. In the welcome window, click **Ask macOS Now** and allow **System Audio Recording**. Dually can't
   change other apps' sound without it. See [PERMISSIONS.md](PERMISSIONS.md).

A Homebrew cask is prepared in `packaging/homebrew/dually.rb`. It isn't in Homebrew yet: it will be
submitted once releases are signed and notarized, which Homebrew requires for new casks.

## Build from source

You need Apple's Command Line Tools (Xcode works too):

```bash
xcode-select --install
```

Then:

```bash
git clone https://github.com/hsingla378/dually.git
cd dually
scripts/test.sh                       # optional: runs the unit tests
scripts/build-app.sh                  # release build for this Mac → .build/app/Dually.app
cp -R .build/app/Dually.app /Applications/
open /Applications/Dually.app
```

Build options:

| Command | Result |
|---|---|
| `scripts/build-app.sh` | Release build for this Mac's architecture |
| `scripts/build-app.sh --universal` | Apple silicon + Intel in one app |
| `scripts/build-app.sh --debug` | Debug build (faster to compile; adds `--render-ui`) |
| `scripts/package.sh` | After a build: `dist/Dually-<version>.zip`, `.dmg` and `SHA256SUMS` |

A build made this way is **ad-hoc signed**, not signed with a Developer ID, and not notarized.
That's fine on the Mac that built it. Its signature is tied to the bundle identifier, so the audio
permission survives rebuilds.

### Opening a build on another Mac

If you copy a self-built app (or the ZIP or DMG from `scripts/package.sh`) to another Mac,
Gatekeeper will block it, because it isn't notarized. To open **that one app**:

1. Try to open Dually once, and dismiss the warning.
2. Open System Settings → Privacy & Security, scroll to Security, and click **Open Anyway** next to
   the message about Dually. Confirm with your password or Touch ID.

On older macOS versions, Control-click Dually in Finder, choose **Open**, then **Open** again.

Don't turn off Gatekeeper for the whole system (`spctl --master-disable`) to run Dually. It isn't
needed, and it removes a protection for every other app.

## Moving from Mezzo

Dually was called Mezzo during development. If you used a Mezzo build:

1. Quit Mezzo. If both run at once, they both try to change the same apps' sound; Dually warns
   you if Mezzo is still running.
2. Install and open Dually. On first launch it copies `settings.json` from
   `~/Library/Application Support/Mezzo/` to `~/Library/Application Support/Dually/`, if Dually has
   no settings yet. The Mezzo folder is left exactly as it was. Exported EQ preset files from Mezzo
   import as before.
3. Allow System Audio Recording again, and turn **Open at login** on again if you used it. macOS
   treats Dually as a new app ([why](PERMISSIONS.md#after-the-rename-from-mezzo)).
4. Move Mezzo to the Trash. When you're happy with Dually, you can remove the old data:
   ```bash
   rm -rf ~/Library/Application\ Support/Mezzo
   defaults delete org.mezzo.Mezzo 2>/dev/null
   ```
   and remove Mezzo from System Settings → Privacy & Security → Screen & System Audio Recording.

`dually://` links replace `mezzo://` ones: update any shortcuts or scripts that used the old scheme.

## Start at login

Settings → General → **Open at login**. Dually registers itself as a login item with macOS. You can
also see and remove it in System Settings → General → Login Items & Extensions. Move Dually to
Applications before turning this on, so the login item points at the copy you keep.

## Update

Dually doesn't update itself and has no network code. To update, quit Dually, replace the app in
Applications with the new version, and open it. Settings are kept, and newer versions read older
settings files.

## Uninstall

### The easy way

1. Settings → General → **Remove Data and Quit…**, then confirm. This:
   - releases every app and gives back the microphone if Dually muted it;
   - removes the login item;
   - deletes `~/Library/Application Support/Dually/` (settings, profiles, presets, backups);
   - deletes Dually's preferences (`io.github.hsingla378.dually`: menu bar icon position, window frame);
   - quits.
2. Drag **Dually** from Applications to the Trash.
3. Optional: remove Dually from System Settings → Privacy & Security → Screen & System Audio
   Recording (select it, click −).

Dually installs nothing else: no drivers, audio devices, helper tools or launch agents. Its audio
devices are private and exist only while it runs.

### By hand

If you already deleted the app, quit it first if it is running, then:

```bash
rm -rf ~/Library/Application\ Support/Dually
defaults delete io.github.hsingla378.dually 2>/dev/null
```

Then remove it from Login Items and from Screen & System Audio Recording in System Settings, if it
is listed there.

### Homebrew (once the cask is in Homebrew)

```bash
brew uninstall --cask dually          # removes the app, quits it, removes the login item
brew uninstall --zap --cask dually    # also removes the settings folder and preferences
```
