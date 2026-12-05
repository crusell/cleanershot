# Security & privacy

CShot handles everything on your screen, so it's built to need as little trust as possible.

## Guarantees

- **No network access.** The app contains no networking code and has no `network.client` entitlement. The sandbox would block outgoing connections anyway.
- **App Sandbox.** CShot can only touch its own container and `~/Pictures` (where captures are saved).
- **Hardened Runtime.** No JIT, no unsigned code loading, no DYLD injection. Release builds don't carry `get-task-allow`, so other processes can't attach a debugger.
- **No third-party code.** Only Apple frameworks: AppKit, SwiftUI, ScreenCaptureKit, AVFoundation, ImageIO, Carbon (hotkeys), ServiceManagement (launch at login).
- **No telemetry, no analytics, no accounts.**

## Entitlements

| Entitlement | Why |
|---|---|
| `com.apple.security.app-sandbox` | Run sandboxed |
| `com.apple.security.assets.pictures.read-write` | Save captures to `~/Pictures/CShot` |
| `com.apple.security.device.audio-input` | Record the microphone, only when *Record Microphone* is on |

## macOS permissions (TCC)

| Permission | When it's asked |
|---|---|
| Screen & System Audio Recording | First capture or recording |
| Microphone | First recording with *Record Microphone* turned on |

CShot doesn't need Accessibility or Input Monitoring. Global hotkeys use `RegisterEventHotKey`, which only receives the specific key combinations CShot registers, not your keystrokes.

## Distribution

Public releases will be signed with a Developer ID certificate and notarized by Apple. Verify a download with:

```bash
codesign -dv --verbose=2 /Applications/CShot.app && spctl -a -vv /Applications/CShot.app
```

## Reporting a vulnerability

Please open a private security advisory on [GitHub](https://github.com/crusell/cshot/security/advisories/new) rather than a public issue.

## Future: sharing

The planned Cloudflare sharing feature will be **opt-in** and will add the `network.client` entitlement. Uploads will only happen when you explicitly share a capture. This page will be updated when that ships.
