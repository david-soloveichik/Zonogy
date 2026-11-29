# Cutting a Zonogy Release

This is the release runbook: how to go from the current `main` to a published GitHub release that running copies of Zonogy discover through the software update check (see the Software Updates section of [SPECIFICATION.md](SPECIFICATION.md)).

## One-Time Prerequisites

- A "Developer ID Application" certificate installed in the login keychain.
- Notarization credentials stored under a keychain profile (default name `zonogy-notary`) via `xcrun notarytool store-credentials`.
- Sparkle's EdDSA update-signing key in the login keychain. Running `.build/artifacts/sparkle/Sparkle/bin/generate_keys` (present after any `swift build`) creates it and prints the public key, which goes in `SUPublicEDKey` in `Resources/Info.plist`. Back up the private key with `generate_keys -x <file>`; installed copies accept only updates signed with it.
- The GitHub CLI (`gh`) authenticated, for publishing the release.

`scripts/release.sh` honors these environment overrides: `ZONOGY_SIGN_IDENTITY` (codesign identity), `ZONOGY_NOTARY_PROFILE` (notarytool profile name), `ZONOGY_VERSION` (version used in artifact filenames; defaults to the Info.plist value), and `ZONOGY_ALLOW_DIRTY=1` (skip the clean-working-tree check).

## Steps

1. **Bump the version.** Set `CFBundleShortVersionString` in `Resources/Info.plist` (for example `1.1`). This one value drives the artifact filenames and the version the app reports. The update check instead orders releases by the build number in `CFBundleVersion`, which `scripts/build.sh` stamps at package time from the git commit count (along with the git hash). So each release must come from a later commit than the last, and `main`'s history must never be rewritten to fewer commits. The source plist's `CFBundleVersion` is just a numeric placeholder and needs no editing.

   For a beta, give the version a pre-release suffix like `1.0-beta.1` (then `1.0-beta.2`, and so on). Zonogy shows the version verbatim, so the beta marker appears in the menu bar, Preferences, and the update alert.

2. **Write the release notes.** Save them in Markdown as `dist/Zonogy-<version>.md`. They appear in the update alert and on the GitHub release page.

3. **Commit and push.** Commit before building so the stamped build number and git hash match the released code; `release.sh` refuses to run from a dirty working tree.

4. **Build, sign, notarize.** Run `./scripts/release.sh`. It builds the app bundle, signs it (and the embedded Sparkle framework) with the Developer ID and hardened runtime, notarizes and staples both the app and the DMG, and writes `dist/Zonogy-<version>.dmg`. It then writes `dist/appcast.xml`, the update feed listing this release with its notes and the DMG's EdDSA signature (macOS may ask to allow access to the signing key). It refuses a build whose `SUPublicEDKey` doesn't match the signing key, since its users could never verify a later update. (The zip submitted to the notary service is created in a temporary directory and cleaned up automatically.)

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
