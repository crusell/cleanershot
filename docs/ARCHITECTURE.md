# Architecture

CShot is a menu-bar-only app (`LSUIElement`). It has no main window, no Dock icon and no background processes other than itself.

```
CShot/
├── App/
│   ├── CShotApp.swift        MenuBarExtra and menu
│   ├── AppModel.swift        Actions: capture, record, drawer, errors
│   └── HotKeys.swift         Global hotkeys (Carbon RegisterEventHotKey)
├── Capture/
│   ├── Capture.swift         Still capture (SCScreenshotManager) and Library (files, PNG, clipboard)
│   ├── SelectionOverlay.swift  Area/window picker overlay
│   ├── Recorder.swift        Screen recording (SCStream + SCRecordingOutput)
│   └── Geometry.swift        Coordinate conversion (unit-tested)
└── Drawer/
    ├── DrawerStore.swift     Capture list, persisted as JSON
    ├── DrawerView.swift      SwiftUI cards, thumbnails
    └── DrawerPanel.swift     Floating non-activating NSPanel
```

## Flow

```
hotkey / menu ─▶ AppModel ─▶ SelectionOverlay.pick() ─▶ Capture.area / .window ─▶ Library.writePNG
                                   │                                                   │
                                   └──────────▶ Recorder.start ──▶ .mov ───────────────┤
                                                                                       ▼
                                                                        DrawerStore.add ─▶ DrawerPanel
```

1. **Trigger.** A Carbon hotkey or menu item calls an `AppModel` action. Carbon hotkeys need no Accessibility permission and work inside the sandbox.
2. **Select.** `SelectionOverlay` puts a borderless window on every display. In area mode it tracks a drag; in window mode it hit-tests on-screen windows front to back (z-order from `CGWindowListCopyWindowInfo`, matched to `SCWindow`s by ID). It returns an area in Cocoa global coordinates plus its screen, or an `SCWindow`. Then it re-activates the app that was frontmost.
3. **Capture.** `Capture` builds an `SCContentFilter` for the display that **excludes CShot's own app**, so the overlay, drawer and menu never show up in a capture, with no timing tricks needed. `sourceRect` selects the area at native pixel scale in Display P3. Window captures use `desktopIndependentWindow` to include the shadow on a transparent background.
4. **Save.** PNGs are encoded off the main thread with ImageIO and tagged with Retina DPI (144 on 2× screens) so they open at their true point size. The file is copied to the pasteboard as both a file URL and PNG data.
5. **Record.** `Recorder` runs an `SCStream` with an `SCRecordingOutput` that writes HEVC `.mov` directly. There's no manual AVAssetWriter pipeline. Dimensions are rounded to even pixels for HEVC. The file is handed to the drawer when `recordingOutputDidFinishRecording` fires.
6. **Drawer.** `DrawerStore` is an `@Observable` list persisted to `drawer.json`. Files that have since been deleted are dropped on launch. `DrawerPanel` is a non-activating floating `NSPanel`, so it never steals focus. Thumbnails are downsampled with ImageIO / `AVAssetImageGenerator` off the main thread.

## Coordinate spaces

The bug-prone part of any capture tool. Three spaces are in play:

| Space | Origin | Used by |
|---|---|---|
| Cocoa global | bottom-left of the primary screen | `NSEvent.mouseLocation`, `NSScreen.frame`, overlay |
| CoreGraphics global | top-left of the primary screen | `SCWindow.frame`, `CGWindowList` |
| Display-local | top-left of one display, in points | `SCStreamConfiguration.sourceRect` |

All conversions live in `Geometry.swift` and are covered by `CShotTests/GeometryTests.swift`, including multi-display layouts.

## Concurrency

Swift 6 language mode with `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor`. Everything is main-actor by default. Exceptions are marked `nonisolated`: PNG encoding, thumbnail decoding, ScreenCaptureKit delegate callbacks (which hop back to the main actor), and the Carbon hotkey callback (which runs on the main thread and uses `MainActor.assumeIsolated`).

## Build system

`project.yml` (XcodeGen) is the single source of truth for targets, entitlements, Info.plist keys and signing. The generated `CShot.xcodeproj` is ignored by git.
