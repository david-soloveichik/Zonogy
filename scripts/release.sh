#!/bin/bash

# Build, sign, and notarize Zonogy.app. Optionally package or install it.
#
# Prerequisites:
#   - Developer ID Application certificate installed in login keychain.
#   - Notarization credentials stored under a keychain profile (default: zonogy-notary)
#     via `xcrun notarytool store-credentials`.
#   - Sparkle's EdDSA update-signing key in the login keychain (one-time `generate_keys`).
#   - For --package, release notes in Markdown at dist/Zonogy-<version>.md.
#
# Environment overrides:
#   ZONOGY_SIGN_IDENTITY  - Developer ID Application signing identity
#   ZONOGY_NOTARY_PROFILE - notarytool keychain profile name (default: zonogy-notary)
#   ZONOGY_VERSION        - version string used in artifact filenames (default: CFBundleShortVersionString)
#   ZONOGY_ALLOW_DIRTY=1  - allow signing with uncommitted changes

set -euo pipefail

usage() {
  cat <<'EOF'
Usage: ./scripts/release.sh [--install] [--package]

Build, sign with Developer ID, notarize, and verify the project's Zonogy.app.
Signing requires a clean working tree by default.

  --install   Install the verified app in /Applications without launching it.
  --package   Create the signed and notarized DMG and Sparkle update feed in dist/.
  -h, --help  Show this help.
EOF
}

INSTALL=0
PACKAGE=0
for arg in "$@"; do
  case "$arg" in
    --install) INSTALL=1 ;;
    --package) PACKAGE=1 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown option: $arg" >&2; usage >&2; exit 2 ;;
  esac
done

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"
APP_NAME="Zonogy"
APP_BUNDLE="$PROJECT_DIR/$APP_NAME.app"
ENTITLEMENTS="$PROJECT_DIR/Resources/Zonogy.entitlements"
HELPER_ENTITLEMENTS="$PROJECT_DIR/Resources/InstantMinimize.entitlements"
INFO_PLIST="$PROJECT_DIR/Resources/Info.plist"

SIGN_IDENTITY="${ZONOGY_SIGN_IDENTITY:-Developer ID Application: David Soloveichik (KPESSM9SZU)}"
NOTARY_PROFILE="${ZONOGY_NOTARY_PROFILE:-zonogy-notary}"
VERSION="${ZONOGY_VERSION:-$(plutil -extract CFBundleShortVersionString raw "$INFO_PLIST")}"

SPARKLE_BIN="$PROJECT_DIR/.build/artifacts/sparkle/Sparkle/bin"

step() { printf '\n==> %s\n' "$1"; }

# Submit an artifact for notarization. On failure, automatically fetches and prints
# the detailed log for the rejected submission so the user does not have to dig
# through `notarytool history` manually.
notarize() {
  local artifact="$1"
  local submit_log="$WORK_DIR/notary-submit.log"
  set +e
  xcrun notarytool submit "$artifact" \
    --keychain-profile "$NOTARY_PROFILE" \
    --wait 2>&1 | tee "$submit_log"
  local rc=${PIPESTATUS[0]}
  set -e
  if [[ $rc -ne 0 ]]; then
    local sid
    sid="$(awk '/^[[:space:]]*id:/ {print $2; exit}' "$submit_log")"
    if [[ -n "$sid" ]]; then
      printf '\nNotarization failed. Detailed log for submission %s:\n' "$sid"
      xcrun notarytool log "$sid" --keychain-profile "$NOTARY_PROFILE" || true
    fi
    return "$rc"
  fi
}

# Verify a fresh copy on the destination volume, then swap entire bundles.
# On success the old app ends up in the staging directory for cleanup.
install_app() (
  local target="/Applications/$APP_NAME.app"
  local stage
  stage="$(mktemp -d "${target%/*}/.$APP_NAME.XXXXXXXX")"
  trap 'rm -rf "$stage"' EXIT
  local copy="$stage/$APP_NAME.app"
  ditto "$APP_BUNDLE" "$copy"
  codesign --verify --deep --strict "$copy"
  xcrun stapler validate "$copy"
  spctl -a -vv -t execute "$copy"

  # Decide whether to swap using the same destination we check.
  swift -e '
    import Foundation
    let source = CommandLine.arguments[1], target = CommandLine.arguments[2]
    var mode = RENAME_EXCL
    if let item = try? FileManager.default.attributesOfItem(atPath: target) {
        guard item[.type] as? FileAttributeType == .typeDirectory,
              let id = Bundle(path: source)?.bundleIdentifier,
              Bundle(path: target)?.bundleIdentifier == id else {
            fputs("Refusing to replace \(target). Expected a Zonogy app bundle.\n", stderr)
            exit(1)
        }
        mode = RENAME_SWAP
    }
    if renamex_np(source, target, UInt32(mode)) != 0 { perror(target); exit(1) }
  ' "$copy" "$target"
  echo "Installed $target"
)

step "Sanity checks"
# Defense in depth: refuse to release from an untrusted CI context (e.g., a
# pull_request event running fork-controlled code). The signing identity and
# notary credentials live in the local keychain; if a future CI workflow ever
# exposes them on PR events, an attacker's PR could get its modified app
# signed and notarized under this project's Developer ID without ever needing
# to exfiltrate the secrets themselves. Releases must come from a protected
# tag/branch after review. Set ZONOGY_RELEASE_OVERRIDE=1 to bypass intentionally.
if [[ "${CI:-}" == "true" \
   && ( "${GITHUB_EVENT_NAME:-}" == "pull_request" \
     || "${GITHUB_EVENT_NAME:-}" == "pull_request_target" ) \
   && "${ZONOGY_RELEASE_OVERRIDE:-}" != "1" ]]; then
  echo "Refusing to sign code from a CI pull request."
  echo "Run signing on a protected tag or branch after review."
  echo "Set ZONOGY_RELEASE_OVERRIDE=1 to bypass intentionally."
  exit 1
fi
# Keep signed builds reproducible from their stamped commit, even for --install.
if [[ "${ZONOGY_ALLOW_DIRTY:-}" != "1" ]]; then
  GIT_STATUS="$(git -C "$PROJECT_DIR" status --porcelain)" || {
    echo "Cannot verify the working tree. Refusing to sign."
    echo "Set ZONOGY_ALLOW_DIRTY=1 to bypass intentionally."
    exit 1
  }
  if [[ -n "$GIT_STATUS" ]]; then
    echo "Refusing to sign from a dirty working tree."
    echo "Commit or stash changes so the signed app matches its recorded commit."
    echo "Set ZONOGY_ALLOW_DIRTY=1 to bypass intentionally."
    exit 1
  fi
fi
if (( PACKAGE )); then
  DIST_DIR="$PROJECT_DIR/dist"
  DMG_NAME="$APP_NAME-$VERSION.dmg"
  NOTES_PATH="$DIST_DIR/$APP_NAME-$VERSION.md"
  [[ -f "$NOTES_PATH" ]] || {
    echo "Missing release notes: $NOTES_PATH"
    echo "Write them in Markdown for the update alert and the GitHub release."
    exit 1
  }
  # Pin the suggested GitHub release command to the commit being packaged.
  GIT_HEAD_SHA="$(git -C "$PROJECT_DIR" rev-parse HEAD 2>/dev/null || true)"
fi

security find-identity -v -p codesigning | grep -qF "$SIGN_IDENTITY" \
  || { echo "Signing identity not found: $SIGN_IDENTITY"; exit 1; }
NOTARY_CHECK_OUTPUT=""
if ! NOTARY_CHECK_OUTPUT="$(xcrun notarytool history --keychain-profile "$NOTARY_PROFILE" 2>&1)"; then
  echo "Notarization credential check failed for keychain profile '$NOTARY_PROFILE':" >&2
  printf '%s\n' "$NOTARY_CHECK_OUTPUT" >&2
  echo >&2
  echo "If the profile is missing, configure it with:" >&2
  echo "  xcrun notarytool store-credentials '$NOTARY_PROFILE'" >&2
  exit 1
fi
[[ -f "$ENTITLEMENTS" ]] || { echo "Missing entitlements file: $ENTITLEMENTS"; exit 1; }

# Scratch space for the notarization zip, submit log, and DMG staging;
# cleaned up on any exit.
WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT
APP_ZIP_PATH="$WORK_DIR/$APP_NAME-$VERSION.zip"

step "Building app bundle (release)"
ZONOGY_SKIP_BUILD_HINTS=1 "$SCRIPT_DIR/build.sh"

# A release whose public key doesn't match the update-signing key could never
# verify a later update, stranding its users. (The build fetches Sparkle's tools.)
SIGNING_PUBLIC_KEY="$("$SPARKLE_BIN/generate_keys" -p 2>/dev/null || true)"
if [[ -z "$SIGNING_PUBLIC_KEY" \
   || "$SIGNING_PUBLIC_KEY" != "$(plutil -extract SUPublicEDKey raw "$APP_BUNDLE/Contents/Info.plist")" ]]; then
  echo "SUPublicEDKey in Info.plist does not match the update-signing key in the login keychain."
  echo "Run $SPARKLE_BIN/generate_keys and put the public key it prints in Resources/Info.plist."
  exit 1
fi

step "Signing $APP_NAME.app with Developer ID + hardened runtime"
# Nested code is signed first, inside-out, so the bundle signature seals the
# final versions. Zonogy-helper and loader take Dock's task port, so they
# carry the hardened runtime's debugging-tool entitlement.
HELPERS_DIR="$APP_BUNDLE/Contents/Helpers/InstantMinimize"
codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" \
  --entitlements "$HELPER_ENTITLEMENTS" \
  "$HELPERS_DIR/Zonogy-helper" "$HELPERS_DIR/loader"
codesign --force --timestamp --sign "$SIGN_IDENTITY" \
  "$HELPERS_DIR/payload.dylib" "$HELPERS_DIR/lldb_inject.py"
# Sparkle ships ad-hoc signed: its helpers first, then the framework, without
# --deep (per Sparkle's signing guidance).
SPARKLE_FRAMEWORK="$APP_BUNDLE/Contents/Frameworks/Sparkle.framework"
codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" \
  "$SPARKLE_FRAMEWORK/Versions/B/Autoupdate" "$SPARKLE_FRAMEWORK/Versions/B/Updater.app"
codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$SPARKLE_FRAMEWORK"
codesign --force --options runtime --timestamp \
  --sign "$SIGN_IDENTITY" \
  --entitlements "$ENTITLEMENTS" \
  "$APP_BUNDLE"
codesign --verify --deep --strict --verbose=2 "$APP_BUNDLE"

step "Submitting app for notarization (waits for result)"
ditto -c -k --keepParent "$APP_BUNDLE" "$APP_ZIP_PATH"
notarize "$APP_ZIP_PATH"

step "Stapling notarization ticket onto app"
xcrun stapler staple "$APP_BUNDLE"
spctl -a -vv -t execute "$APP_BUNDLE"
echo "Signed and notarized $APP_BUNDLE"

if (( PACKAGE )); then
  step "Building DMG"
  # Keep the existing release intact until the new DMG and feed are ready.
  DMG_STAGE="$WORK_DIR/dmg"
  APPCAST_STAGE="$WORK_DIR/appcast"
  DMG_PATH="$APPCAST_STAGE/$DMG_NAME"
  mkdir "$DMG_STAGE" "$APPCAST_STAGE"
  cp -R "$APP_BUNDLE" "$DMG_STAGE/"
  ln -s /Applications "$DMG_STAGE/Applications"
  diskutil image create from --format UDZO --volumeName "$APP_NAME $VERSION" \
    "$DMG_STAGE" "$DMG_PATH"

  step "Signing DMG"
  codesign --force --sign "$SIGN_IDENTITY" --timestamp "$DMG_PATH"

  step "Submitting DMG for notarization (waits for result)"
  notarize "$DMG_PATH"

  step "Stapling notarization ticket onto DMG"
  xcrun stapler staple "$DMG_PATH"
  spctl -a -t open --context context:primary-signature -vv "$DMG_PATH"

  step "Generating appcast"
  # Sparkle signs the stapled DMG and embeds the notes. Staging just this
  # release keeps older versions out of the feed.
  cp "$NOTES_PATH" "$APPCAST_STAGE/"
  "$SPARKLE_BIN/generate_appcast" --embed-release-notes \
    --download-url-prefix "https://github.com/david-soloveichik/Zonogy/releases/download/v$VERSION/" \
    "$APPCAST_STAGE"
  cp "$DMG_PATH" "$APPCAST_STAGE/appcast.xml" "$DIST_DIR/"
fi

if (( INSTALL )); then
  step "Installing $APP_NAME.app in /Applications"
  install_app
fi

if (( PACKAGE )); then
  cat <<EOF

Release files:
  $DIST_DIR/$DMG_NAME
  $DIST_DIR/appcast.xml

Next step — publish the GitHub release for this exact commit (must be pushed):
  gh release create v$VERSION "$DIST_DIR/$DMG_NAME" "$DIST_DIR/appcast.xml" --target ${GIT_HEAD_SHA:-<commit>} --title "Zonogy $VERSION" --notes-file "$NOTES_PATH"
EOF
fi
