# Third-party notices

Dually contains **no third-party code** and has **no package dependencies**. It links only Apple
system frameworks (AppKit, SwiftUI, Core Audio, Audio Toolbox, Carbon, ServiceManagement and the
Swift runtime), which ship with macOS.

## Algorithms and formats (no code copied)

- **Biquad filter designs** (bell, shelves, pass, notch) follow the formulas in Robert
  Bristow-Johnson's *Cookbook formulae for audio EQ biquad filter coefficients*, which are widely
  published for free use. Dually's implementation (`Sources/DuallyDSP/Biquad.swift`) is original.
- **Parametric EQ text import/export** reads and writes the plain-text filter format used by
  Equalizer APO and the AutoEQ project (`Preamp: … dB`, `Filter N: ON PK Fc … Hz Gain … dB Q …`).
  Only the file format is supported; no AutoEQ data or code is included.

## Undocumented system functions

Dually looks up two functions at runtime that macOS exports but does not declare in its public SDK
headers. Neither is third-party code, but they are listed here for transparency (see
`docs/KNOWN_LIMITATIONS.md`):

- `AudioDeviceDuck` (CoreAudio), used for anti-ducking.
- `responsibility_get_pid_responsible_for_pid` (libsystem), used to group helper processes under
  their app.

## Trademarks

Screenshots and documentation mention Apple apps (Music, Safari, FaceTime, Podcasts, TV) and
third-party apps (WhatsApp, Microsoft Teams, Zoom, Spotify) only to describe compatibility. These
names are trademarks of their owners. Dually is not affiliated with or endorsed by any of them.
