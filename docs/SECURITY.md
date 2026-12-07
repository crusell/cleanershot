# Security & privacy

CleanerShot handles everything on your screen, so it's built to need as little trust as possible.

## Guarantees

- **Network only for updates, sharing and, if you choose it, Eave subtitles.** Sparkle checks `appcast.xml` on GitHub Releases and downloads updates (`network.client` entitlement). A capture is uploaded only when you click *Copy Link*, and only to the Worker in your own Cloudflare account. While the sharing setup or Settings › Sharing is open and your address isn't live yet, CleanerShot pings your Worker every 10 s and asks Cloudflare's public DNS (`cloudflare-dns.com`) whether the address exists; that query contains only your share hostname. Updates are verified with an EdDSA signature and Apple's notarization before installing; automatic checks can be turned off in Settings.
- **App Sandbox.** CleanerShot can only touch its own container, `~/Pictures` (default save folder `~/Pictures/CleanerShot`) and a folder you explicitly choose in Settings.
- **Hardened Runtime.** No JIT, no unsigned code loading, no DYLD injection. Release builds don't carry `get-task-allow`, so other processes can't attach a debugger.
- **One third-party library: [Sparkle](https://sparkle-project.org)** (pinned version) for updates. Everything else is Apple frameworks: AppKit, SwiftUI, ScreenCaptureKit, AVFoundation/AVKit, Vision (on-device OCR), Core Image, ImageIO, Carbon (hotkeys), ServiceManagement (launch at login).
- **On-device only.** Text recognition runs locally with Vision; nothing is uploaded.
- **No telemetry, no analytics, no accounts.**

## Entitlements

| Entitlement | Why |
|---|---|
| `com.apple.security.app-sandbox` | Run sandboxed |
| `com.apple.security.assets.pictures.read-write` | Save captures to `~/Pictures/CleanerShot` |
| `com.apple.security.device.audio-input` | Record the microphone, only when *Record Microphone* is on |
| `com.apple.security.device.camera` | Webcam overlay, only when *Show Webcam* is on |
| `com.apple.security.files.user-selected.read-write` | Save to a folder you pick in Settings |
| `com.apple.security.files.bookmarks.app-scope` | Remember that folder across launches |
| `com.apple.security.network.client` | Update checks, and sharing and Eave subtitles you start |
| `temporary-exception.mach-lookup.global-name` (`com.cshot.app-spks`, `-spki`) | Sparkle's installer services |
| `temporary-exception.shared-preference.read-only` (`com.apple.symbolichotkeys`) | Read-only: see whether macOS's own ⇧⌘3/4/5 screenshot shortcuts are still on |

## macOS permissions (TCC)

| Permission | When it's asked |
|---|---|
| Screen & System Audio Recording | First capture or recording |
| Microphone | First recording with *Record Microphone* turned on |
| Camera | First recording with *Show Webcam* turned on |

CleanerShot doesn't need Accessibility or Input Monitoring. Global hotkeys use `RegisterEventHotKey`, which only receives the specific key combinations CleanerShot registers, not your keystrokes. Click highlighting only observes mouse-button presses (position), and only while a recording with that option is running. *Record with Zoom & Focus* also notes mouse positions and clicks, what the pointer looks like, and the moments when a key was pressed or the view was scrolled: only the time (at most four a second, from `CGEventSource.secondsSinceLastEventType`), never which key. They are stored on your Mac in extended attributes of the recording (`com.cshot.pointer.v1`, `com.cshot.activity.v1`); exports and shared links don't contain them. It records the screen a second time without the pointer, as `… (no pointer).mov` next to the recording, so the editor can draw the pointer itself; that file is only used by the editor and goes to the Trash with the recording. Crop, the webcam's place and your own zooms are stored the same way (`com.cshot.crop.v1`, `com.cshot.webcam.v1`, `com.cshot.zooms.v1`). A cropped recording is always re-encoded on export, so what you cropped away is not in the exported file; it stays in the original. With the webcam on, it saves the camera picture as a separate `… (webcam).mov` next to the recording. Deleted parts stay in the original recording but are re-encoded out of exports.

## Distribution

Releases are signed with a Developer ID certificate and notarized by Apple. Verify a download with:

```bash
codesign -dv --verbose=2 /Applications/CleanerShot.app && spctl -a -vv /Applications/CleanerShot.app
```

## Reporting a vulnerability

Please open a private security advisory on [GitHub](https://github.com/crusell/cleanershot/security/advisories/new) rather than a public issue.

## Subtitles

- By default speech is transcribed on your Mac with Apple's speech models. macOS downloads a language from Apple the first time; no sound is sent anywhere.
- **Eave** is opt-in: you enter the server and key yourself, and they're kept in your login Keychain. *Create Subtitles* then sends the recording's sound (no picture, and silence where you deleted parts) over HTTPS to that server, and asks it to delete the job afterwards. Redirects are refused, so the key can't end up elsewhere.

## Sharing

Sharing is **opt-in** and runs entirely in your own Cloudflare account (see [SHARING.md](SHARING.md)).

- The Cloudflare API token you paste during setup is held in memory only and discarded after deployment.
- CleanerShot stores the Worker address in preferences and a random 256-bit upload secret in your login Keychain, readable only by CleanerShot. The Worker compares it in constant time.
- Links use random IDs and `noindex`. The viewer page and the files themselves send a strict Content-Security-Policy, `nosniff` and `no-referrer`; anything that isn't an image or video downloads instead of opening in the browser.
- Uploads only happen when you click *Copy Link*; *Delete Shared Link* removes the file, and expired links are refused and then purged daily.
