# Releasing

Releases are signed with Developer ID, notarized and built on a maintainer's Mac. CI has no signing keys.

## One-time setup

1. A **Developer ID Application** certificate (team `W6GD3S4634`) in the login keychain.
2. Notarization credentials stored in the keychain, using an app-specific password from account.apple.com:

   ```bash
   xcrun notarytool store-credentials cshot-notary --apple-id <apple-id> --team-id W6GD3S4634
   ```

## Each release

1. Bump `MARKETING_VERSION` (and `CURRENT_PROJECT_VERSION`) in `project.yml`, then merge to `main`.
2. `scripts/release.sh` builds a universal app, checks the signature, notarizes and staples the app and the DMG, and writes `build/release/CShot-<version>.dmg` and `.zip`.
   Use `--no-notarize` for a quick local signing check.
3. Tag `v<version>`, push the tag, and attach all four files (versioned and unversioned DMG/zip) to the GitHub release.
   The unversioned `CShot.dmg` keeps `https://github.com/crusell/cshot/releases/latest/download/CShot.dmg` pointing at the newest release.
