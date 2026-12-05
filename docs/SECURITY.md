# Security & privacy

CleanerShot handles everything on your screen, so it's built to need as little trust as possible.

## Guarantees

- **Network only for updates and sharing you start.** Sparkle checks `appcast.xml` on GitHub Releases and downloads updates (`network.client` entitlement). A capture is uploaded only when you click *Copy Link*, and only to the Worker in your own Cloudflare account. Updates are verified with an EdDSA signature and Apple's notarization before installing; automatic checks can be turned off in Settings.
- **App Sandbox.** CleanerShot can only touch its own container, `~/Pictures` (default save folder) and a folder you explicitly choose in Settings.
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
| `com.apple.security.network.client` | Update checks and sharing you start |
| `temporary-exception.mach-lookup.global-name` (`com.cshot.app-spks`, `-spki`) | Sparkle's installer services |
| `temporary-exception.shared-preference.read-only` (`com.apple.symbolichotkeys`) | Read-only: see whether macOS's own ⇧⌘3/4/5 screenshot shortcuts are still on |

## macOS permissions (TCC)

| Permission | When it's asked |
|---|---|
| Screen & System Audio Recording | First capture or recording |
| Microphone | First recording with *Record Microphone* turned on |
| Camera | First recording with *Show Webcam* turned on |

CleanerShot doesn't need Accessibility or Input Monitoring. Global hotkeys use `RegisterEventHotKey`, which only receives the specific key combinations CleanerShot registers, not your keystrokes. Click highlighting only observes mouse-button presses (position), and only while a recording with that option is running.

## Distribution

Public releases will be signed with a Developer ID certificate and notarized by Apple. Verify a download with:

```bash
codesign -dv --verbose=2 /Applications/CShot.app && spctl -a -vv /Applications/CShot.app
```

## Reporting a vulnerability

Please open a private security advisory on [GitHub](https://github.com/crusell/cleanershot/security/advisories/new) rather than a public issue.

## Sharing

Sharing is **opt-in** and runs entirely in your own Cloudflare account (see [SHARING.md](SHARING.md)).

- The Cloudflare API token you paste during setup is held in memory only and discarded after deployment.
- CleanerShot stores the Worker address in preferences and a random 256-bit upload secret in the Keychain (`ThisDeviceOnly`). The Worker compares it in constant time.
- Links use random IDs and `noindex`. The viewer page sends a strict Content-Security-Policy, `nosniff` and `no-referrer`.
- Uploads only happen when you click *Copy Link*; *Delete Shared Link* removes the file, and expired links are refused and then purged daily.
