# CShot

**A tiny, native screenshot and screen recorder for macOS.**
Capture an area, a window or the whole screen, record video, and keep everything at hand in a floating drawer — in a ~600 KB app with zero dependencies.

![macOS 26+](https://img.shields.io/badge/macOS-26%2B-black) ![Swift 6](https://img.shields.io/badge/Swift-6-orange) ![License: MIT](https://img.shields.io/badge/license-MIT-blue)

---

## Why CShot

- **Native and fast.** Swift 6, SwiftUI + AppKit, ScreenCaptureKit. No Electron, no web views, no frameworks to download.
- **Thin.** One menu-bar app, ~850 lines of Swift, ~600 KB on disk. Nothing runs in the background except a hotkey listener.
- **Private by default.** Sandboxed, hardened runtime, no network code at all. Captures stay on your Mac.
- **Built for macOS 26.** Liquid Glass UI, the latest ScreenCaptureKit APIs, HEVC recording, Retina-correct PNGs.

## Features

| | |
|---|---|
| **Capture Area** | Drag to select. Crosshair guides and a live size readout. Click without dragging to grab the whole display. |
| **Capture Window** | Hover to highlight, click to capture. Includes the window's shadow on a transparent background. Press <kbd>Space</kbd> in area mode to switch. |
| **Capture Fullscreen** | Captures the display under the mouse pointer at native resolution. |
| **Record Screen** | Records an area or a full display to HEVC `.mov` at 60 fps, with optional system audio and microphone. A red dashed frame marks the region; it isn't recorded. |
| **Drawer** | Every capture lands in a floating Liquid Glass drawer. Drag a thumbnail into any app, or hover to copy, reveal in Finder or trash it. Double-click to open. The drawer remembers your captures between launches. |
| **Clipboard** | Screenshots are copied automatically, ready to paste. |
| **Launch at Login** | One toggle in the menu. |

CShot's own windows (the overlay, drawer, menu and recording frame) are never captured.

## Keyboard shortcuts

Global hotkeys work from any app. They use <kbd>⌥⇧⌘</kbd> so they don't collide with the built-in macOS shortcuts.

| Action | Shortcut |
|---|---|
| Capture Fullscreen | <kbd>⌥⇧⌘3</kbd> |
| Capture Area | <kbd>⌥⇧⌘4</kbd> |
| Capture Window | <kbd>⌥⇧⌘5</kbd> |
| Record Screen / Stop | <kbd>⌥⇧⌘6</kbd> |
| Show / Hide Drawer | <kbd>⌥⇧⌘D</kbd> |

While selecting: <kbd>Space</kbd> toggles area / window mode, <kbd>Esc</kbd> cancels.

## Install

There's no signed release yet; build it from source (below). Notarized Developer ID builds will be published under [Releases](https://github.com/crusell/cshot/releases).

On first capture macOS asks for **Screen & System Audio Recording** permission. Allow CShot in *System Settings › Privacy & Security*, then capture again. The microphone is only requested if you turn on *Record Microphone*.

## Build from source

Requirements: macOS 26, Xcode 26 or later, [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

```bash
git clone https://github.com/crusell/cshot.git && cd cshot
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
| Screenshots (`.png`) and recordings (`.mov`) | `~/Pictures/CShot/` |
| Drawer state | `~/Library/Containers/com.cshot.app/Data/Library/Application Support/drawer.json` |
| Settings | `defaults read com.cshot.app` |

Removing a capture from the drawer keeps the file. *Move to Trash* moves it to the Trash.

## Documentation

- [Architecture](docs/ARCHITECTURE.md): how the pieces fit together.
- [Security & privacy](docs/SECURITY.md): sandbox, entitlements, permissions.
- [Roadmap](docs/ROADMAP.md): what's next, including Cloudflare sharing.
- [CI](docs/CI.md): self-hosted runner setup and safety.

## License

[MIT](LICENSE) © 2026 Cristoffer Crusell
