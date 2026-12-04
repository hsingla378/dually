# Troubleshooting

**First aid:** press **⌃⌥⌘R** (emergency reset). Every app is released at once and processing
pauses. Turn processing back on with the switch at the top of the panel.

**Find out what happened:** Settings → Diagnostics shows the permission state, apps Dually
couldn't process (with the reason), and the last 100 engine events. **Copy Report** puts all of it
on the clipboard as text. Include it when you report a problem. It contains app and device names,
and no audio.

## An app is silent

1. Press ⌃⌥⌘R. If the app comes back, Dually's processing of it was the cause. Settings →
   Diagnostics → Events usually says why (for example "audio stopped flowing").
2. Check the app's row isn't muted and its volume isn't at 0 %. Click › → Reset to clear its
   settings.
3. If the app is routed to a specific device (› → Output), check that device is connected. If none
   in its list is connected, the app follows its own choice.
4. Quit Dually. If the app is still silent, Dually isn't involved: macOS releases every tap when
   Dually quits.

## Dually doesn't change an app's volume

- **The panel says "Waiting for audio access".** Allow Dually in System Settings → Privacy &
  Security → Screen & System Audio Recording → **System Audio Recording Only**, then quit and reopen
  Dually. The banner's **Open System Settings** button opens the right page.
- **The app isn't listed.** Apps appear while they play sound. "Show apps that played recently"
  (Settings → General) keeps them listed for a while afterwards.
- **The app is in a call.** Apps using the microphone count as call participants. Only their own
  row's settings apply, and anti-ducking leaves them alone. The panel's call line shows who is in
  the call.
- **The app plays to an aggregate or multi-output device.** Dually can't nest aggregates. Diagnostics
  → Skipped apps lists it. Choose a real device in the app, or route the app with Dually's
  "Several devices" instead of a Multi-Output Device.
- **Processing is paused** (the menu bar icon is dimmed). Turn it on in the panel. If Dually started
  in **safe mode** (a notice says so), it had two unclean exits in a row. Your settings are
  unchanged; turn processing on when you are ready.

## Music still gets quieter during calls

- Check Settings → Calls → Anti-ducking is **During calls** or **Always**, not **Off**.
- Check "Other audio during calls" is at 100 %, and the app's row doesn't say "Lower to …".
- **A dip of about a second at the start of a call is expected** in During calls mode: macOS
  reports the microphone use a little after the call starts. Use **Always** to avoid it, at the cost
  of processing every playing app all the time.
- If the panel shows **Anti-ducking unavailable**, this version of macOS no longer provides the
  function Dually uses. Per-app levels still work. Please report your macOS version.
- Browser calls: the browser itself is the call participant, so its other tabs aren't protected
  from ducking. Play music in a different app.

## The other person in a call hears my music

That's echo from your speakers into your microphone. When macOS ducks, music is quieter, so less of
it leaks. Use headphones, or set "Other audio during calls" lower (for example 30 %).

## Bluetooth headphones sound bad

They are in **call mode** (HFP: mono, low sample rate). This happens whenever any app uses the
headphones' own microphone.

- The panel shows "… is in call mode" with a **Use** button for the Mac's microphone. Click it,
  then rejoin the call if the call app doesn't switch over by itself.
- Settings → Calls → "Use the Mac's microphone when headphones connect" makes Dually switch the input
  to the built-in microphone when the headphones connect.
- In the call app's audio settings, choose "MacBook Microphone" (or "System default") as the
  microphone.

Dually itself never opens the headphones' microphone.

## Crackles, dropouts or distortion

- Check whether it happens with Dually paused. If not, note which apps were processed and on which
  output, and send the Diagnostics report.
- Boosts above 100 % go through a limiter. Very large boosts on loud material sound compressed;
  lower the boost or the app's own volume.
- Anti-ducking **Always** can cause about two seconds of dropouts while a call app sets up its
  audio (seen on a virtual device). If you hear that, use During calls.
- Another tap-based audio app (SoundSource, FineTune and similar) processing the same app at the
  same time can interfere. Use one of them per app.

## Sound plays on the wrong device

- An app set to **Follow app** goes wherever the app sends it. Check the app's own output setting.
- **System output** follows the macOS output. **Preferred device** uses the first connected device
  in its list.
- Settings → Devices → "Switch output automatically" changes the system output when devices connect
  and disconnect, following your priority list. Turn it off if you prefer to choose by hand.

## After sleep, sound is missing or unprocessed

Dually releases everything before sleep and rebuilds about 1.5 s after wake, once devices are back.
If an app stays unprocessed, press ⌃⌥⌘R, then turn processing back on. Please send the Diagnostics
report.

## The microphone stays muted

Mute Mic changes the input device's mute switch, or its input volume if it has no mute switch.
Dually restores it when you unmute or quit. If Dually was force-quit or crashed while the microphone
was muted:

- reopen Dually and use **Mute Mic** to unmute; or
- in System Settings → Sound → Input, raise the input volume (if it is at zero).

## "Link blocked" when a shortcut unmutes the microphone

`dually://unmute-mic`, and `dually://toggle-mic` while the microphone is muted, are blocked by
default, because any app or web page can open a link ([why](SECURITY.md#the-dually-url-scheme)).
If your own shortcuts need to unmute, turn on **Allow links to unmute the microphone** in
Settings → Shortcuts. Muting from a link always works.

## "Mezzo is still running"

Mezzo is Dually's earlier name. Quit Mezzo and move it to the Trash, so the two apps don't both try
to change the same apps' sound. See [Moving from Mezzo](INSTALLATION.md#moving-from-mezzo).

## A keyboard shortcut doesn't work

- Another app may own the same shortcut. Dually shows a warning when it can't register one.
- Shortcuts don't work while a shortcut field in Settings is recording.
- Dually's shortcuts need no Accessibility permission. If one still doesn't fire, choose a different
  combination.

## "Dually can't be opened" or "is damaged"

A self-built or copied build isn't notarized. Allow that one app: System Settings → Privacy &
Security → **Open Anyway**. See [INSTALLATION.md](INSTALLATION.md#opening-a-build-on-another-mac).
Don't turn Gatekeeper off globally.

## Reset everything

- **Settings only:** Settings → General → Reset All Settings. A copy of the old file is saved
  first (`settings.backup-<date>.json`).
- **Start completely fresh:** Settings → General → Remove Data and Quit…, then reopen Dually.
- **Dually won't open its UI:** start it with Shift held, or run
  `open -a Dually --args --safe-mode`. Processing starts paused so you can change settings.

## Reporting a problem

Include:

- macOS version, Mac model, Dually version (Settings → About);
- the output device and how it's connected (built-in, USB, Bluetooth, HDMI);
- the Diagnostics report (Copy Report);
- what you expected, and what happened.

Security issues: see [SECURITY.md](../SECURITY.md). Report those privately.
