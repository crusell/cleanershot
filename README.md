<p align="center"><img src="design/icon/preview.png" width="160" alt="CleanerShot icon"></p>

# CleanerShot

**A tiny, native screenshot and screen recorder for macOS.**
Capture an area, a window or the whole screen, record video, and keep everything at hand in a floating drawer — in a tiny app whose only dependency is Sparkle, for updates.

![macOS 26+](https://img.shields.io/badge/macOS-26%2B-black) ![Swift 6](https://img.shields.io/badge/Swift-6-orange) ![License: MIT](https://img.shields.io/badge/license-MIT-blue)

**[⬇ Download CleanerShot for macOS](https://github.com/crusell/cleanershot/releases/latest/download/CleanerShot.dmg)** · [Website](https://cleanerapps.dev/shot/) · notarized, universal, macOS 26+ · [Install notes](#install)

☕ [Buy me a coffee](https://buymeacoffee.com/crusell)

---

## Why CleanerShot

- **Native and fast.** Swift 6, SwiftUI + AppKit, ScreenCaptureKit. No Electron, no web views, no frameworks to download.
- **Thin.** One menu-bar app, ~2,650 lines of Swift, under 2 MB on disk. Nothing runs in the background except a hotkey listener.
- **Private by default.** Sandboxed, hardened runtime. Captures stay on your Mac unless you share one, and then they go only to your own Cloudflare account.
- **Built for macOS 26.** Liquid Glass UI, the latest ScreenCaptureKit APIs, HEVC recording, Retina-correct PNGs.

## Features

### Capture
| | |
|---|---|
| **Area** | Drag to select. Crosshair guides and a live size readout. Click without dragging to grab the whole display. The screen stands still while you select, so menus and tooltips under the mouse stay open. |
| **Window** | Hover to highlight, click to capture, with the window's shadow on a transparent background. Press <kbd>Space</kbd> to switch between area and window. |
| **Fullscreen** | The display under the mouse pointer, at native resolution. |
| **Previous area** | Re-captures the last area in one keystroke. |
| **Scrolling capture** | Select an area, scroll, and CleanerShot stitches the frames into one tall image. |
| **Self-timer** | Select an area, then capture after 3, 5 or 10 seconds. |
| **Capture text (OCR)** | Select an area and its text is recognized on-device with Vision and copied to the clipboard. |
| **Hide desktop icons** | Optional: keep desktop clutter out of your screenshots. |

### Record
| | |
|---|---|
| **Screen recording** | An area or a full display to HEVC `.mov` at 60 fps, with optional system audio and microphone. The elapsed time shows in the menu bar. |
| **Webcam** | A circle, square or wide camera picture in the corner you choose, from the camera you prefer. With zoom, it stays put, shrinks or hides while the screen zooms. |
| **Camera layouts** | In a zoom recording, show each part as camera overlay, fullscreen camera, split screen or screen only. |
| **Click highlights** | A ring appears at every click in the recording. |
| **Countdown** | An optional 3-second countdown before recording starts. |
| **Record with Zoom & Focus** (Beta) | Zooms in smoothly where you work: it stays in while you click, type or scroll in one place, pans to the next spot if it's near, and zooms out when you pause or move away. Amount, speed and timing are in Settings › Zoom. |
| **Zooms on the timeline** | Each zoom is a block under the clips: move it, change its length and amount, pin it to one spot, split it to change the amount partway, remove it or add your own. *Automatic Zooms* (in the Zoom lane's ⋯ menu) brings the app's own back. |
| **Annotations** | Add text callouts, arrows, boxes, numbered steps, a spotlight or a blur over anything private. Each is a block on the timeline: move it, change how long it shows, split or remove it. Drag, reshape and resize it on the paused preview; double-click to change its text, colour and size. They fade in and out, stay on what they point at when the picture zooms or is cropped, and show in MOV, MP4 and GIF. |
| **Pointer** | In a zoom recording the editor draws the mouse pointer itself: smooth, sharp at any zoom, at the size you choose, and hidden while it rests if you like. |
| **Crop** | Crop a recording to any shape, or to 16:9, 1:1 or 9:16. The original stays whole; exports contain only what's inside. |
| **Move the webcam** | Drag the webcam in the editor's preview, also partly or entirely off the screen picture: the background grows to hold it. |
| **Background** | Put a recording on a gradient or your own picture, with padding, rounded corners and a shadow. |
| **Subtitles** | Turn speech into subtitles, correct them, and show them in the video or save an `.srt`. Transcribed on your Mac with Apple's speech models, or by your own Eave server. |
| **Cut & export** | Split a recording, delete the parts you don't want, and export it as MOV, MP4 (HEVC) or an animated GIF. Choose how large exports get: up to 4K, 1080p, or 1080p at 30 fps. |

### Edit & share
| | |
|---|---|
| **Annotation editor** | Arrows, rectangles, ellipses, lines, pen, text, highlighter, pixelate (blur), numbered steps and crop. Includes colours, stroke sizes, select/move, delete, and undo/redo. |
| **Background tool** | Put a screenshot on a gradient with padding, rounded corners and a shadow, ready to share. |
| **Pin to screen** | Float a screenshot above all windows. Drag to move, resize from the edges, scroll to fade, double-click to close. |
| **Drawer** | Every capture lands in a floating Liquid Glass drawer. Drag it into any app; annotate, pin, copy, reveal or trash it; double-click to edit. The drawer remembers your captures between launches, and can hide itself a few seconds after a capture. |
| **Share links** | *Copy Link* uploads a capture to **your own Cloudflare account** and copies a link on **your own domain**, with a clean viewer page, optional expiry and delete. A guide sets up the Worker and R2 bucket for you. See [Sharing](docs/SHARING.md). |
| **Clipboard** | Screenshots are copied automatically (optional). |

### Settings
Save folder, after-capture behaviour (copy / show drawer / open editor), camera shutter sound, self-timer length, recording overlays and audio, **customizable global shortcuts** (or take over the Mac's own ⇧⌘3, ⇧⌘4 and ⇧⌘5), sharing (setup and link expiry), automatic updates, and launch at login.

CleanerShot's own UI (overlay, drawer, menu, toasts) is never captured. The webcam bubble and click rings are captured on purpose.

## Keyboard shortcuts

Global hotkeys work from any app and can be changed in **Settings › Shortcuts**. By default they use <kbd>⌥⇧⌘</kbd> so they don't collide with the built-in macOS shortcuts.

| Action | Default |
|---|---|
| Capture Fullscreen | <kbd>⌥⇧⌘3</kbd> |
| Capture Area | <kbd>⌥⇧⌘4</kbd> |
| Capture Window | <kbd>⌥⇧⌘5</kbd> |
| Record Screen / Stop | <kbd>⌥⇧⌘6</kbd> |
| Record with Zoom & Focus / Stop | <kbd>⌥⇧⌘7</kbd> |
| Capture Previous Area | <kbd>⌥⇧⌘R</kbd> |
| Scrolling Capture | <kbd>⌥⇧⌘S</kbd> |
| Capture Text | <kbd>⌥⇧⌘T</kbd> |
| Show / Hide Drawer | <kbd>⌥⇧⌘D</kbd> |
| Self-Timer | none (set your own) |

While selecting: <kbd>Space</kbd> toggles area / window, <kbd>Esc</kbd> cancels. In the editor: <kbd>⌘Z</kbd> / <kbd>⇧⌘Z</kbd> undo / redo, <kbd>⌘S</kbd> save, <kbd>⌘C</kbd> copy, <kbd>⌫</kbd> delete the selection, <kbd>↩</kbd> apply the crop.

## Install

**[Download CleanerShot for macOS](https://github.com/crusell/cleanershot/releases/latest/download/CleanerShot.dmg)** (notarized, universal, macOS 26+). Open the DMG and drag CleanerShot to Applications. All versions are under [Releases](https://github.com/crusell/cleanershot/releases).

On first launch a **welcome guide** walks you through permissions with live status. Click *Grant Access* for **Screen & System Audio Recording**, turn CleanerShot on in System Settings, then click *Relaunch CleanerShot*. The guide reopens at launch until that permission is on, and is always available from the menu (*Welcome Guide…*). The microphone and camera are only requested when you turn on *Record Microphone* or *Show Webcam*.

## Build from source

Requirements: macOS 26, Xcode 26 or later, [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

```bash
git clone https://github.com/crusell/cleanershot.git && cd cshot
```

```bash
scripts/build.sh run
```

| Command | Does |
|---|---|
| `scripts/build.sh` | Generate the Xcode project and build Release |
| `scripts/build.sh run` | Build, quit any running copy and launch |
| `scripts/build.sh test` | Run the unit tests |

The Xcode project is generated from [`project.yml`](project.yml) and isn't checked in. Run `xcodegen generate` and open `CShot.xcodeproj` if you prefer Xcode. To sign with your own team, change `DEVELOPMENT_TEAM` in `project.yml`.

## Where files go

| What | Where |
|---|---|
| Screenshots (`.png`), recordings (`.mov`), exports (`.mp4`, `.gif`) | `~/Pictures/CShot/` (changeable in Settings) |
| Drawer state | `~/Library/Containers/com.cshot.app/Data/Library/Application Support/drawer.json` |
| Settings | `defaults read com.cshot.app` |

Removing a capture from the drawer keeps the file. *Move to Trash* moves it to the Trash.

## Documentation

- [Architecture](docs/ARCHITECTURE.md): how the pieces fit together.
- [Security & privacy](docs/SECURITY.md): sandbox, entitlements, permissions.
- [Sharing](docs/SHARING.md): share links via your own Cloudflare Worker and R2.
- [Roadmap](docs/ROADMAP.md): what's next.
- [CI](docs/CI.md): self-hosted runner setup and safety.

## License

[MIT](LICENSE) © 2026 Cristoffer Crusell
