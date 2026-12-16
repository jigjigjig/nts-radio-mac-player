# NTS Radio Player

A tiny always-on player for [NTS Radio](https://www.nts.live/). It hangs from the top of your Mac's screen as a small black pill, wrapped around the notch. Hover it to pick NTS 1 or NTS 2 and press play.

<p align="center">
  <img src="Assets/demo.gif" width="800" alt="The black pill around the MacBook notch shows the picture of the show on now and opens on hover. Hovering 2 shows what NTS 2 is playing. Clicking it tunes in, and NTS 2's picture flickers on. Hovering 1 shows what NTS 1 is playing.">
</p>

<p align="center">
  <a href="https://github.com/jigjigjig/nts-radio-mac-player/releases/latest/download/NTS-Radio-Player.dmg">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="Assets/download-dark.svg">
      <img alt="Download for macOS" src="Assets/download-light.svg" width="252" height="56">
    </picture>
  </a>
</p>

<p align="center"><sub>Free · macOS 14 or later · Apple silicon and Intel</sub></p>

## Install

1. **[Download NTS Radio Player for macOS](https://github.com/jigjigjig/nts-radio-mac-player/releases/latest/download/NTS-Radio-Player.dmg)** and open `NTS-Radio-Player.dmg`.
2. **Drag to Applications.** Drag **NTS Radio Player** onto the **Applications** folder next to it.
3. **Open it.** Double-click **NTS Radio Player** in your Applications folder. macOS will say it can't verify the app. That's expected: click **Done**.
4. **Allow it, once.** Open **System Settings → Privacy & Security** and scroll down to *"NTS Radio Player" was blocked*. Click **Open Anyway**, confirm with your password or Touch ID, then click **Open Anyway** again.

That's it. A small black pill now sits at the top centre of your screen. There's no Dock icon and no window: the pill is the whole app.

Step 4 is there because the app isn't notarized by Apple, which needs a paid developer account. You only do it once.

<details>
<summary>Prefer Terminal? Skip step 4</summary>

After step 2, run this, then open the app as usual:

```bash
xattr -dr com.apple.quarantine "/Applications/NTS Radio Player.app"
```

It clears the "downloaded from the internet" flag, so macOS stops asking.
</details>

## Use it

- **Hover** the pill to open it. Click **1** or **2** to tune in, and the orange button to play or pause.
- **Hover a station** you're not on to see what it's playing before you switch.
- **Click the picture** of the show on now to open it on nts.live.
- **Media keys** and Control Center work too. Next and previous swap between NTS 1 and NTS 2.
- **Right-click** the pill for **Art Style**, to change how the show's picture looks, **Open at Login**, so it's always there, or **Quit**.

## Troubleshooting

- **I can't find the pill.** It sits at the top centre of your main display, around the notch. On a Mac without a notch, it sits in the middle of the menu bar.
- **There's no Open Anyway button.** It only shows for about an hour after macOS blocks the app. Open the app again, then go back to Privacy & Security.
- **I quit it and want it back.** Open **NTS Radio Player** from Applications or Spotlight.

## Uninstall

Right-click the pill and choose **Quit NTS Radio Player**, then drag **NTS Radio Player** from Applications to the Trash.

## About NTS

NTS is an independent online radio station. You can learn more at [nts.live](https://www.nts.live/).

This project is unofficial and is not affiliated with, endorsed by, or connected to NTS. NTS names, streams, and related branding belong to their respective owners.

## For Developers

A single native macOS app: SwiftUI inside a borderless, non-activating `NSPanel` that sits above the menu bar on every Space. No signing team needed.

- `PillPanel.swift`: the panel, pointer tracking, hover open/close, right-click menu
- `PillLayout.swift`: pill size and position for notched and plain screens
- `PillView.swift`: the pill UI and its morph animation
- `ShowArtView.swift` / `ShowArt.swift`: the show's picture in the left ear, its transitions, toning and image cache
- `RadioPlayerService.swift` / `AVPlayerEngine.swift`: playback and live show titles
- `MediaControls.swift`: media keys and Now Playing

Run it from Xcode, or build and test from the command line:

```bash
xcodebuild -project NTSRadioPlayer.xcodeproj -scheme NTSRadioPlayer test
```

Debug builds accept `-PillAlwaysExpanded YES` to keep the pill open while you work on the design.

### Package a GitHub Release

With Xcode and [uv](https://docs.astral.sh/uv/) installed (`brew install uv`; it runs `dmgbuild` to lay out the disk image window):

```bash
./scripts/package-release.sh 1.0.1
# creates dist/NTS-Radio-Player.dmg

./scripts/package-release.sh 1.0.1 --publish
# builds the disk image and creates the GitHub release (needs `gh` auth)
```

The disk image keeps the same name in every release, so the download button always points at the newest one. Its window art lives in `Assets/dmg`; after changing `scripts/dmg/render-background.swift`, redraw it with `swift scripts/dmg/render-background.swift Assets/dmg`.
