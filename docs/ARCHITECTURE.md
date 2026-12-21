# Architecture

CleanerShot is a menu-bar-only app (`LSUIElement`). It has no main window, no Dock icon and no background processes other than itself.

```
CShot/
├── App/
│   ├── CShotApp.swift          MenuBarExtra, menu, Settings window scene
│   ├── AppModel.swift          All actions: capture, OCR, scrolling, timer, recording, drawer
│   ├── Settings.swift          Preferences + shortcuts (UserDefaults, security-scoped save folder)
│   ├── SettingsView.swift      Settings UI (sidebar, floating window) and shortcut recorder
│   └── HotKeys.swift           Global hotkeys (Carbon RegisterEventHotKey)
├── Capture/
│   ├── Capture.swift           Still capture (SCScreenshotManager), filters, Library (files, PNG, clipboard)
│   ├── SelectionOverlay.swift  Area/window picker overlay
│   ├── Recorder.swift          Screen recording (SCStream + SCRecordingOutput)
│   ├── RecordingOverlays.swift Click highlighter and webcam bubble (included in recordings)
│   ├── PointerRecorder.swift   Notes mouse moves, clicks, pointer shapes and when keys and scrolling happen
│   ├── PlainScreen.swift       The screen once more without the pointer, for zoom recordings
│   ├── WebcamRecorder.swift    Webcam as its own file, for zoom recordings
│   ├── Sidecar.swift           Names and loads those two extra files
│   ├── Webcam.swift            Connected cameras and the preferred one (unit-tested)
│   ├── WebcamStyle.swift       Webcam shape, size, corner and behaviour
│   ├── PointerTrack.swift      That data, kept in an extended attribute of the .mov
│   ├── ScrollingCapture.swift  Frame loop + controls for scrolling capture
│   ├── Stitcher.swift          Scroll-offset detection and stitching (unit-tested)
│   └── Geometry.swift          Coordinate conversion (unit-tested)
├── Editor/
│   ├── Annotation.swift        Tools, annotation model, renderer
│   ├── EditorModel.swift       Editing state, undo/redo, crop, background, export
│   ├── EditorView.swift        Window toolbar (tools), canvas, floating style bar
│   ├── EditorWindow.swift      One window per file
│   ├── ZoomPlan.swift          Activity -> zooms -> smooth camera moves (unit-tested)
│   ├── ZoomLane.swift          Zooms on the timeline
│   ├── VideoAnnotation.swift   Callouts, arrows, boxes, steps, spotlight, blur: model, time editing, saving (unit-tested)
│   ├── AnnotationDrawing.swift Draws them onto each frame's screen picture
│   ├── AnnotationLane.swift    Annotations on the timeline, their header buttons and details form
│   ├── AnnotationHandles.swift Selecting, moving and resizing them on the preview
│   ├── CursorPath.swift        The mouse's path, smoothed for drawing the pointer (unit-tested)
│   ├── VideoCrop.swift         A recording's crop (unit-tested)
│   ├── VideoCropView.swift     Crop mode in the video editor
│   ├── VideoCanvas.swift       Where screen and webcam sit in the video, also when the webcam is moved (unit-tested)
│   ├── WebcamHandle.swift      Dragging the webcam on the preview
│   ├── Clips.swift             Parts of a recording: cuts and camera layouts
│   ├── VideoEffects.swift      Cuts, zoom, background and webcam as an AVVideoComposition (preview and export)
│   ├── VideoCompositor.swift   Draws each frame
│   ├── VideoEffectsView.swift  Zoom, background and webcam options (Settings and editor)
│   ├── VideoInspector.swift    The video editor's inspector: the open zoom or annotation, else zoom and look
│   └── VideoEditor.swift       Video editor: window toolbar, transport, timeline panel (ruler, lanes, playhead), MOV/MP4/GIF export
├── Subtitles/
│   ├── Subtitles.swift         Cues: from words, through cuts, to and from .srt (unit-tested)
│   ├── SpeechAudio.swift       A recording's sound as a small file
│   ├── LocalTranscriber.swift  Apple's on-device speech models
│   ├── Eave.swift              Eave server client and login
│   ├── EaveProgress.swift      Eave's time estimate -> status and progress (unit-tested)
│   ├── SubtitleDrawing.swift   Draws them into a frame
│   └── SubtitlesView.swift     Settings pane and editor popover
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
2. **Select.** `SelectionOverlay` puts a borderless window on every display. In area mode it tracks a drag; in window mode it hit-tests on-screen windows front to back (z-order from `CGWindowListCopyWindowInfo`, matched to `SCWindow`s by ID). It returns an area in Cocoa global coordinates plus its screen, or an `SCWindow`. Then it re-activates the app that was frontmost. For screenshots and text it shows `Capture.displays`, taken before the overlay takes the mouse and focus, and cuts the area out of that, so hover menus survive. Recording, scrolling and the self-timer select on the live screen, and windows are captured live.
3. **Capture.** `Capture` builds an `SCContentFilter` for the display that **excludes CleanerShot's own app**, so the overlay, drawer and menu never show up in a capture, with no timing tricks needed. `sourceRect` selects the area at native pixel scale in Display P3. Window captures use `desktopIndependentWindow` to include the shadow on a transparent background.
4. **Save.** PNGs are encoded off the main thread with ImageIO and tagged with Retina DPI (144 on 2× screens) so they open at their true point size. The file is copied to the pasteboard as both a file URL and PNG data.
5. **Record.** `Recorder` runs an `SCStream` with an `SCRecordingOutput` that writes HEVC `.mov` directly. There's no manual AVAssetWriter pipeline. Dimensions are rounded to even pixels for HEVC. The file is handed to the drawer when `recordingOutputDidFinishRecording` fires.
6. **Drawer.** `DrawerStore` is an `@Observable` list persisted to `drawer.json`. Files that have since been deleted are dropped on launch. `DrawerPanel` is a non-activating floating `NSPanel`, so it never steals focus. Thumbnails are downsampled with ImageIO / `AVAssetImageGenerator` off the main thread.

## Editor

Annotations are stored in **image pixel coordinates** and drawn by one renderer (`AnnotationRenderer`). The editor draws into a SwiftUI `Canvas` scaled to fit the window, and export renders the same drawing at 1:1 with `ImageRenderer`, so what you see is exactly what's saved. Pixelate draws a pre-pixelated copy of the image (Core Image `CIPixellate`) clipped to each region. Crop is destructive but undoable: undo snapshots include the base image.

Both editors put their SwiftUI `.toolbar` in the window's own toolbar (an `NSHostingController` as the content view controller bridges it). Text is measured with the font it's drawn in (`Annotation.bounds`), and the field for typing it is styled like the result.

## Scrolling capture

The selected area is captured about every 150 ms. Each frame is reduced to a narrow grayscale strip at full height, and `Stitcher.offset` finds how many rows the content moved by minimising the mean row difference over the overlap, with early exit. Frames that don't match confidently are skipped. `Stitcher.compose` then draws the first frame plus only the newly revealed rows of each later frame.

## Recording overlays

`Capture.filter` excludes all of CleanerShot's windows **except** those passed in `including`. The webcam bubble (except in zoom recordings, where it gets its own file) and click-ring window are on that list, so they're recorded while the menu, drawer and recording frame are not.

## Zoom recordings

A zoom recording is the `.mov` (pointer included, so it looks right in Finder, Copy and Share), plus what the editor needs: the pointer track and activity in extended attributes, the webcam as `… (webcam).mov`, and the screen without the pointer as `… (no pointer).mov`. If the pointerless file or the pointer shapes are missing (older recordings, a renamed file, a failed second stream), the editor uses the `.mov` as it is and draws no pointer.

Each frame goes: crop → annotations → pointer → zoom camera → background and canvas (`VideoCanvas`, which grows when the webcam is moved off the picture) → webcam → subtitles. `ZoomPlan.automatic` decides the zooms from the track, in edited time and within the crop; zooms changed on the timeline replace them (`com.cshot.zooms.v1`, in the original's time like clips). The camera is the same spring simulation either way.

## Annotations

Annotations (`com.cshot.annotations.v1`) are kept like zooms: times in the original's, cut parts handled by `Clips.edited`, and points in 0...1 of the whole screen picture, so a crop only changes which part is shown. They're drawn onto the screen picture before `FrameRenderer` places it on the canvas, with the same transform as the pointer, so they **move and zoom with the screen content**: an arrow keeps pointing at its button while the camera zooms in, and they're clipped to the screen's rounded frame. Sizes go by the whole screen's shorter side. Text, arrows, boxes and step markers are drawn once with Core Graphics, sharp enough for the closest zoom, and only placed per frame; blur and spotlight are Core Image filters on the frame itself. The editor's handles use `FrameRenderer.placement(of:at:webcam:)`, the transform the frame used, so they sit exactly on the picture at the playhead.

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
