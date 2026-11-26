# NTS Radio Player for macOS

A tiny always-on player for NTS Radio. It hangs from the top of your screen as a small black pill, wrapped around the notch on MacBooks.

- At rest: a level meter and the station you're on.
- Hover: it opens to **1**, **2** and **play/pause**, plus what's on air. Hover a station to see what it's playing before you switch.
- Media keys and Control Center work too. Next/previous swaps between NTS 1 and NTS 2.
- Right-click the pill for **Open at Login** or **Quit**.

## Download (no Xcode needed)

Grab the latest build from **[Releases](https://github.com/jigjigjig/nts-radio-mac-player/releases)**.

1. Download `NTS-Radio-Player-*.zip` and unzip it
2. Drag **NTS Radio Player** into your **Applications** folder
3. Open it (see Gatekeeper note below)
4. Hover the pill at the top of your screen

### Gatekeeper note

This app is not notarized by Apple, so the first open may be blocked.

- Prefer: right-click **NTS Radio Player** → **Open** → **Open**
- Or: **System Settings → Privacy & Security** → **Open Anyway**

Requires **macOS 14** or later.

## About NTS

NTS is an independent online radio station. You can learn more at [nts.live](https://www.nts.live/).

This project is unofficial and is not affiliated with, endorsed by, or connected to NTS. NTS names, streams, and related branding belong to their respective owners.

## For Developers

A single native macOS app: SwiftUI inside a borderless, non-activating `NSPanel` that sits above the menu bar on every Space. No signing team needed.

- `PillPanel.swift`: the panel, pointer tracking, hover open/close, right-click menu
- `PillLayout.swift`: pill size and position for notched and plain screens
- `PillView.swift`: the pill UI and its morph animation
- `LevelMeter.swift`: the level meter, animated with Core Animation so it costs nothing per frame
- `RadioPlayerService.swift` / `AVPlayerEngine.swift`: playback and live show titles
- `MediaControls.swift`: media keys and Now Playing

Run it from Xcode, or build and test from the command line:

```bash
xcodebuild -project NTSRadioPlayer.xcodeproj -scheme NTSRadioPlayer test
```

Debug builds accept `-PillAlwaysExpanded YES` to keep the pill open while you work on the design.

### Package a GitHub Release

With Xcode installed:

```bash
./scripts/package-release.sh 1.0.0
# creates dist/NTS-Radio-Player-1.0.0.zip

./scripts/package-release.sh 1.0.0 --publish
# builds the zip and creates/uploads a GitHub release (needs `gh` auth)
```
