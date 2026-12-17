# Signing and Releasing Zonogy

`scripts/release.sh` builds `Zonogy.app` and enables the hardened runtime when signing it with Developer ID. It submits the app to Apple for notarization, attaches the ticket, and checks that Gatekeeper accepts it.

| Command | Result |
| --- | --- |
| `./scripts/release.sh` | Signed and notarized app in the project folder |
| `./scripts/release.sh --install` | Also installs the app in `/Applications` |
| `./scripts/release.sh --package` | Also creates the DMG and update feed in `dist/` |
| `./scripts/release.sh --package --install` | Packages the release, then installs the app |

Only `--package` requires release notes or changes `dist/`. Installation replaces the entire bundle without quitting or launching Zonogy. Publishing to GitHub is a separate step.

For local development, `./scripts/build.sh` replaces the project's `Zonogy.app` with an ad hoc signed build.

## One-Time Prerequisites

- Xcode 27.3 or later. Both local and release builds use it to compile the Liquid Glass app icon, and need its macOS 27.3 SDK for the Accessibility permission check.
- A "Developer ID Application" certificate installed in the login keychain.
- Notarization credentials stored under a keychain profile (default name `zonogy-notary`) via `xcrun notarytool store-credentials`.
- Sparkle's EdDSA update-signing key in the login keychain. Running `.build/artifacts/sparkle/Sparkle/bin/generate_keys` (present after any `swift build`) creates it and prints the public key, which goes in `SUPublicEDKey` in `Resources/Info.plist`. Back up the private key with `generate_keys -x <file>`; installed copies accept only updates signed with it.
- The GitHub CLI (`gh`) authenticated, for publishing the release.

`scripts/release.sh` requires a clean working tree even with `--install`, so the signed app matches its recorded commit. To sign uncommitted changes, set `ZONOGY_ALLOW_DIRTY=1`. Builds with uncommitted changes show a `+` after the commit hash.

The script checks that `SUPublicEDKey` matches the update-signing key so the app can verify future updates. You can override the signing identity with `ZONOGY_SIGN_IDENTITY`, the notarization profile with `ZONOGY_NOTARY_PROFILE`, and the version used in filenames with `ZONOGY_VERSION`.

## Publishing a GitHub Release

Start from the current `main`. Installed copies discover the release through the [software update check](SPECIFICATION.md#software-updates).

1. **Bump the version.** Set `CFBundleShortVersionString` in `Resources/Info.plist` (for example `1.1`). This value determines the artifact filenames and the version the app reports.

   The update check orders releases by build number. Each time `scripts/build.sh` assembles the app, it records the git commit count in `CFBundleVersion` and saves the short commit hash alongside it. Leave the source plist's `CFBundleVersion` placeholder alone. Each release must come from a later commit than the last, and `main`'s history must never be rewritten to fewer commits.

   For a beta, give the version a pre-release suffix like `1.0-beta.1` (then `1.0-beta.2`, and so on). Zonogy shows the version verbatim, so the beta marker appears in the menu bar, Preferences, and the update alert.

2. **Write the release notes.** Save them in Markdown as `dist/Zonogy-<version>.md`. They appear in the update alert and on the GitHub release page.

3. **Commit and push.** Commit before building so the stamped build number and git hash match the released code.

4. **Package the release.** Run `./scripts/release.sh --package`. It packages the verified app in a signed and notarized `dist/Zonogy-<version>.dmg` and writes `dist/appcast.xml`, the update feed containing the release notes and the DMG's EdDSA signature. macOS may ask for access to the signing key.

5. **Publish the GitHub release.** `release.sh` prints this command with the built commit filled in:

   ```sh
   gh release create v1.1 dist/Zonogy-1.1.dmg dist/appcast.xml --target <built commit> --title "Zonogy 1.1" --notes-file dist/Zonogy-1.1.md
   ```

   `--target` pins the release tag to the exact commit the DMG was built from, and fails if that commit was never pushed. (Without it, GitHub creates a missing tag from the remote default branch, which can point at different code than the packaged commit.) The tag is the version with a leading `v`, and the appcast's download link points at the DMG under that tag. For a beta the tag carries the suffix too (e.g. tag `v1.0-beta.1`, title "Zonogy 1.0 beta 1").

   Every release needs its `appcast.xml`: running copies read the feed from the latest release (`releases/latest/download/appcast.xml`), so a release without it breaks the update check until the next one.

   **Betas.** During the initial beta phase, publish each beta as an ordinary release so testers' update checks offer the next one; build numbers make each beta supersede the last, and the final `v1.0` supersede them all. Mark a release **draft or prerelease** only to hide it from the update check entirely — for example, once a stable release exists and you don't want its users pulled onto a new beta. (People who manually install a hidden beta then aren't offered further betas until a normal release appears.)

6. **Verify.** From an older installed build, choose "Check for Updates..." in the Zonogy menu bar menu, confirm the new version is offered with its notes, install it, and confirm Zonogy relaunches as the new version. Running apps with automatic checking enabled see the alert within a day.

## Download Counts

Each release asset's download count is available from the GitHub API:

```sh
gh api repos/david-soloveichik/Zonogy/releases \
  --jq '.[] | .tag_name, (.assets[] | "  \(.name): \(.download_count)")'
```
