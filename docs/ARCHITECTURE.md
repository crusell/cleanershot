# Architecture

CleanerShot is a menu-bar-only app (`LSUIElement`). It has no main window, no Dock icon and no background processes other than itself.

```
CShot/
├── App/
│   ├── CShotApp.swift          MenuBarExtra, menu, Settings window scene
│   ├── AppModel.swift          All actions: capture, OCR, scrolling, timer, recording, drawer
│   ├── Settings.swift          Preferences + shortcuts (UserDefaults, security-scoped save folder)
│   ├── SettingsView.swift      Settings UI and shortcut recorder
│   └── HotKeys.swift           Global hotkeys (Carbon RegisterEventHotKey)
├── Capture/
│   ├── Capture.swift           Still capture (SCScreenshotManager), filters, Library (files, PNG, clipboard)
│   ├── SelectionOverlay.swift  Area/window picker overlay
│   ├── Recorder.swift          Screen recording (SCStream + SCRecordingOutput)
│   ├── RecordingOverlays.swift Click highlighter and webcam bubble (included in recordings)
│   ├── PointerRecorder.swift   Notes mouse moves and clicks during a recording
│   ├── WebcamRecorder.swift    Webcam as its own file, for zoom recordings
│   ├── WebcamStyle.swift       Webcam shape, size, corner and behaviour
│   ├── PointerTrack.swift      That data, kept in an extended attribute of the .mov
│   ├── ScrollingCapture.swift  Frame loop + controls for scrolling capture
│   ├── Stitcher.swift          Scroll-offset detection and stitching (unit-tested)
│   └── Geometry.swift          Coordinate conversion (unit-tested)
├── Editor/
│   ├── Annotation.swift        Tools, annotation model, renderer
│   ├── EditorModel.swift       Editing state, undo/redo, crop, background, export
│   ├── EditorView.swift        Toolbar + canvas
│   ├── EditorWindow.swift      One window per file
│   ├── ZoomPlan.swift          Clicks -> smooth camera moves
│   ├── Clips.swift             Parts of a recording: cuts and camera layouts
│   ├── VideoEffects.swift      Cuts, zoom, background and webcam as an AVVideoComposition (preview and export)
│   ├── VideoCompositor.swift   Draws each frame
│   ├── VideoEffectsView.swift  Zoom, background and webcam options (Settings and editor)
│   └── VideoEditor.swift       Video editor: timeline, MOV/MP4/GIF export
├── Subtitles/
│   ├── Subtitles.swift         Cues: from words, through cuts, to and from .srt (unit-tested)
│   ├── SpeechAudio.swift       A recording's sound as a small file
│   ├── LocalTranscriber.swift  Apple's on-device speech models
│   ├── Eave.swift              Eave server client and login
│   ├── SubtitleDrawing.swift   Draws them into a frame
│   └── SubtitlesView.swift     Settings tab and editor popover
├── Tools/
│   ├── TextRecognizer.swift    Vision OCR
│   ├── HUD.swift               Toasts and countdown
│   └── PinWindow.swift         Pinned screenshots
└── Drawer/
    ├── DrawerStore.swift       Capture list, persisted as JSON
    ├── DrawerView.swift        SwiftUI cards, thumbnails
    └── DrawerPanel.swift       Floating non-activating NSPanel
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
3. **Capture.** `Capture` builds an `SCContentFilter` for the display that **excludes CleanerShot's own app**, so the overlay, drawer and menu never show up in a capture, with no timing tricks needed. `sourceRect` selects the area at native pixel scale in Display P3. Window captures use `desktopIndependentWindow` to include the shadow on a transparent background.
4. **Save.** PNGs are encoded off the main thread with ImageIO and tagged with Retina DPI (144 on 2× screens) so they open at their true point size. The file is copied to the pasteboard as both a file URL and PNG data.
5. **Record.** `Recorder` runs an `SCStream` with an `SCRecordingOutput` that writes HEVC `.mov` directly. There's no manual AVAssetWriter pipeline. Dimensions are rounded to even pixels for HEVC. The file is handed to the drawer when `recordingOutputDidFinishRecording` fires.
6. **Drawer.** `DrawerStore` is an `@Observable` list persisted to `drawer.json`. Files that have since been deleted are dropped on launch. `DrawerPanel` is a non-activating floating `NSPanel`, so it never steals focus. Thumbnails are downsampled with ImageIO / `AVAssetImageGenerator` off the main thread.

## Editor

Annotations are stored in **image pixel coordinates** and drawn by one renderer (`AnnotationRenderer`). The editor draws into a SwiftUI `Canvas` scaled to fit the window, and export renders the same drawing at 1:1 with `ImageRenderer`, so what you see is exactly what's saved. Pixelate draws a pre-pixelated copy of the image (Core Image `CIPixellate`) clipped to each region. Crop is destructive but undoable: undo snapshots include the base image.

## Scrolling capture

The selected area is captured about every 150 ms. Each frame is reduced to a narrow grayscale strip at full height, and `Stitcher.offset` finds how many rows the content moved by minimising the mean row difference over the overlap, with early exit. Frames that don't match confidently are skipped. `Stitcher.compose` then draws the first frame plus only the newly revealed rows of each later frame.

## Recording overlays

`Capture.filter` excludes all of CleanerShot's windows **except** those passed in `including`. The webcam bubble (except in zoom recordings, where it gets its own file) and click-ring window are on that list, so they're recorded while the menu, drawer and recording frame are not.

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
