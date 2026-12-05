# Security & privacy

CShot handles everything on your screen, so it's built to need as little trust as possible.

## Guarantees

- **Network only for updates.** The only network traffic is Sparkle checking `appcast.xml` on GitHub Releases and downloading updates (`network.client` entitlement). Captures are never uploaded. Updates are verified with an EdDSA signature and Apple's notarization before installing; automatic checks can be turned off in Settings.
- **App Sandbox.** CShot can only touch its own container, `~/Pictures` (default save folder) and a folder you explicitly choose in Settings.
- **Hardened Runtime.** No JIT, no unsigned code loading, no DYLD injection. Release builds don't carry `get-task-allow`, so other processes can't attach a debugger.
- **No third-party code.** Only Apple frameworks: AppKit, SwiftUI, ScreenCaptureKit, AVFoundation/AVKit, Vision (on-device OCR), Core Image, ImageIO, Carbon (hotkeys), ServiceManagement (launch at login).
- **On-device only.** Text recognition runs locally with Vision; nothing is uploaded.
- **No telemetry, no analytics, no accounts.**

## Entitlements

| Entitlement | Why |
|---|---|
| `com.apple.security.app-sandbox` | Run sandboxed |
| `com.apple.security.assets.pictures.read-write` | Save captures to `~/Pictures/CShot` |
| `com.apple.security.device.audio-input` | Record the microphone, only when *Record Microphone* is on |
| `com.apple.security.device.camera` | Webcam overlay, only when *Show Webcam* is on |
| `com.apple.security.files.user-selected.read-write` | Save to a folder you pick in Settings |
| `com.apple.security.files.bookmarks.app-scope` | Remember that folder across launches |

## macOS permissions (TCC)

| Permission | When it's asked |
|---|---|
| Screen & System Audio Recording | First capture or recording |
| Microphone | First recording with *Record Microphone* turned on |
| Camera | First recording with *Show Webcam* turned on |

CShot doesn't need Accessibility or Input Monitoring. Global hotkeys use `RegisterEventHotKey`, which only receives the specific key combinations CShot registers, not your keystrokes. Click highlighting only observes mouse-button presses (position), and only while a recording with that option is running.

## Distribution

Public releases will be signed with a Developer ID certificate and notarized by Apple. Verify a download with:

```bash
codesign -dv --verbose=2 /Applications/CShot.app && spctl -a -vv /Applications/CShot.app
```

## Reporting a vulnerability

Please open a private security advisory on [GitHub](https://github.com/crusell/cshot/security/advisories/new) rather than a public issue.

## Future: sharing

The planned Cloudflare sharing feature will be **opt-in** and will add the `network.client` entitlement. Uploads will only happen when you explicitly share a capture. This page will be updated when that ships.
