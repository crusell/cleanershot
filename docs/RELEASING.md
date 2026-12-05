# Releasing

Releases are signed with Developer ID, notarized and built on a maintainer's Mac. CI has no signing keys.

## One-time setup

0. The Sparkle update key (EdDSA) in the login keychain, account `cshot`. Its public half is `SUPublicEDKey` in `project.yml`. Back it up with `build/SourcePackages/artifacts/sparkle/Sparkle/bin/generate_keys --account cshot -x ~/Documents/cshot-sparkle.key` (outside the repo, never commit it) and keep the file somewhere safe, such as a password manager; without it no installed copy can be updated.

1. A **Developer ID Application** certificate (team `W6GD3S4634`) in the login keychain.
2. Notarization credentials stored in the keychain, using an app-specific password from account.apple.com:

   ```bash
   xcrun notarytool store-credentials cshot-notary --apple-id <apple-id> --team-id W6GD3S4634
   ```

## Each release

1. Bump `MARKETING_VERSION` **and** `CURRENT_PROJECT_VERSION` in `project.yml` (Sparkle compares the build number, so it must always go up), then merge to `main`.
2. `scripts/release.sh` builds a universal app, checks the signature, notarizes and staples the app and the DMG, and writes `build/release/CleanerShot-<version>.dmg` and `.zip`.
   Use `--no-notarize` for a quick local signing check.
3. Tag `v<version>`, push the tag, and attach all five files (versioned and unversioned DMG/zip, plus `appcast.xml`) to the GitHub release, marked latest.
   The unversioned `CleanerShot.dmg` keeps `https://github.com/crusell/cleanershot/releases/latest/download/CleanerShot.dmg` pointing at the newest release.

## Updates

Installed apps check `https://github.com/crusell/cleanershot/releases/latest/download/appcast.xml`. Sparkle verifies the EdDSA signature on the zip before installing.
