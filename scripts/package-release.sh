#!/usr/bin/env bash
# Build the downloadable disk image for GitHub Releases (ad-hoc signed, not notarized).
# Usage:
#   ./scripts/package-release.sh              # build dist/NTS-Radio-Player.dmg
#   ./scripts/package-release.sh 1.0.1        # set the version explicitly
#   ./scripts/package-release.sh --publish    # build + create the GitHub release
#   ./scripts/package-release.sh 1.0.1 --publish
#
# The asset name never changes, so the README's download button
# (releases/latest/download/NTS-Radio-Player.dmg) always gets the newest build.

set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
XB="$DEVELOPER_DIR/usr/bin/xcodebuild"

if [[ ! -x "$XB" ]]; then
  echo "error: Xcode not found at $DEVELOPER_DIR" >&2
  echo "Install Xcode or set DEVELOPER_DIR." >&2
  exit 1
fi

PUBLISH=0
VERSION=""
for arg in "$@"; do
  case "$arg" in
    --publish) PUBLISH=1 ;;
    -h|--help)
      sed -n '2,10p' "$0"
      exit 0
      ;;
    *)
      if [[ -n "$VERSION" ]]; then
        echo "error: unexpected argument: $arg" >&2
        exit 1
      fi
      VERSION="$arg"
      ;;
  esac
done

if [[ -z "$VERSION" ]]; then
  VERSION="$(
    "$XB" -project NTSRadioPlayer.xcodeproj -scheme NTSRadioPlayer -showBuildSettings 2>/dev/null \
      | awk -F' = ' '/MARKETING_VERSION/ { print $2; exit }'
  )"
  VERSION="${VERSION:-1.0.0}"
fi

# Normalize: accept 1.0 or v1.0.0
VERSION="${VERSION#v}"
TAG="v${VERSION}"
APP_NAME="NTS Radio Player"
DMG_NAME="NTS-Radio-Player.dmg"
DERIVED="$ROOT/build/DerivedData"
DIST="$ROOT/dist"
STAGE="$DIST/stage"
DMG="$DIST/$DMG_NAME"
APP_SRC="$DERIVED/Build/Products/Release/NTSRadioPlayer.app"
APP_DST="$STAGE/$APP_NAME.app"

echo "==> Building universal Release ${TAG}"
rm -rf "$DERIVED"
"$XB" \
  -project NTSRadioPlayer.xcodeproj \
  -scheme NTSRadioPlayer \
  -configuration Release \
  -derivedDataPath "$DERIVED" \
  -destination 'generic/platform=macOS' \
  ONLY_ACTIVE_ARCH=NO \
  ARCHS='arm64 x86_64' \
  MARKETING_VERSION="$VERSION" \
  build

if [[ ! -d "$APP_SRC" ]]; then
  echo "error: expected app missing: $APP_SRC" >&2
  exit 1
fi

echo "==> Staging and ad-hoc signing for distribution"
rm -rf "$STAGE" "$DMG"
mkdir -p "$STAGE"

# Friendlier Finder name; the bundle id stays com.fede.NTSRadioPlayer
ditto "$APP_SRC" "$APP_DST"

HOST_ENTS="$(mktemp -t nts-host-ents).plist"
cleanup() { rm -f "$HOST_ENTS"; }
trap cleanup EXIT

codesign -d --entitlements :- "$APP_DST" 2>/dev/null | plutil -convert xml1 -o "$HOST_ENTS" -
/usr/libexec/PlistBuddy -c "Delete :com.apple.security.get-task-allow" "$HOST_ENTS" 2>/dev/null || true

codesign --force --sign - --entitlements "$HOST_ENTS" --timestamp=none "$APP_DST"
codesign --verify --deep "$APP_DST"

# The disk image opens to the app next to an Applications shortcut, so
# installing is one drag.
ln -s /Applications "$STAGE/Applications"

cat > "$STAGE/If macOS blocks it.txt" <<'EOF'
NTS Radio Player isn't notarized by Apple, so the first time you open it
macOS says it can't verify the app. That's expected. To allow it, once:

1. Click Done on that message.
2. Open System Settings > Privacy & Security.
3. Scroll down to "NTS Radio Player was blocked" and click Open Anyway.
4. Confirm with your password or Touch ID, then click Open Anyway again.

Open Anyway only shows for about an hour after you try to open the app.
If it isn't there, open the app again, then go back to Privacy & Security.

It worked when a small black pill appears at the top centre of your screen.
There's no Dock icon or window: hover the pill to play, right-click it to quit.
EOF

echo "==> Creating $DMG"
hdiutil create \
  -volname "$APP_NAME" \
  -srcfolder "$STAGE" \
  -fs HFS+ \
  -format UDZO \
  -ov \
  "$DMG" >/dev/null

# Drop quarantine on the local artifact so you can smoke-test it
xattr -c "$DMG" 2>/dev/null || true

echo
echo "Done: $DMG"
lipo -info "$APP_DST/Contents/MacOS/NTSRadioPlayer" || true
ls -lh "$DMG"

if [[ "$PUBLISH" -eq 1 ]]; then
  if ! command -v gh >/dev/null 2>&1; then
    echo "error: gh CLI required for --publish" >&2
    exit 1
  fi
  echo "==> Publishing GitHub release ${TAG}"
  NOTES="$(mktemp -t nts-release-notes)"
  cat > "$NOTES" <<EOF
A tiny always-on player for NTS 1 and NTS 2 that hangs from the top of your screen.

### Install
1. Download **${DMG_NAME}** below and open it.
2. Drag **NTS Radio Player** onto **Applications**.
3. Open NTS Radio Player from Applications. macOS says it can't verify the app: click **Done**.
4. Go to **System Settings → Privacy & Security**, scroll down and click **Open Anyway**. Confirm, then click **Open Anyway** again.

A small black pill appears at the top centre of your screen. Hover it to play. You only allow it once.

This build isn't notarized by Apple, which is why step 4 is needed.

### Requirements
- macOS 14 or later
- Apple silicon or Intel

Unofficial fan project, not affiliated with NTS.
EOF
  if gh release view "$TAG" >/dev/null 2>&1; then
    gh release upload "$TAG" "$DMG" --clobber
    echo "Uploaded asset to existing release ${TAG}"
  else
    gh release create "$TAG" "$DMG" \
      --title "NTS Radio Player ${VERSION}" \
      --notes-file "$NOTES"
  fi
  rm -f "$NOTES"
  echo "Release URL:"
  gh release view "$TAG" --json url -q .url
fi
