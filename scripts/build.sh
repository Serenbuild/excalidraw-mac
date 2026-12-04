#!/bin/bash
# Builds dist/Excalidraw.app (universal: Apple Silicon + Intel) plus a .dmg
# and a .zip ready to share.
#
#   scripts/build.sh                 # release build
#   VERSION=1.2.0 scripts/build.sh   # set the version shown in About
#   EXCALIDRAW_REPO=/path/to/excalidraw scripts/build.sh
#   ARCHS=arm64 scripts/build.sh     # faster, Apple Silicon only
#   CONFIG=debug scripts/build.sh    # debug build (Web Inspector enabled)
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
EXCALIDRAW_REPO="$(cd "${EXCALIDRAW_REPO:-$ROOT/../excalidraw}" && pwd)"
VERSION="${VERSION:-1.0.0}"
ARCHS="${ARCHS:-arm64 x86_64}"
CONFIG="${CONFIG:-release}"
APP_NAME="Excalidraw"
DIST="$ROOT/dist"
[[ "$CONFIG" == "debug" ]] && DIST="$ROOT/dist/debug"
APP="$DIST/$APP_NAME.app"

export PATH="$HOME/.local/node-v24.19.0/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"

step() { printf "\n\033[1;34m==> %s\033[0m\n" "$*"; }
fail() { printf "\033[1;31merror:\033[0m %s\n" "$*" >&2; exit 1; }

command -v node >/dev/null || fail "node not found"
command -v swift >/dev/null || fail "swift not found (install Xcode Command Line Tools)"
[[ -f "$EXCALIDRAW_REPO/packages/excalidraw/index.tsx" ]] || fail "excalidraw repo not found at $EXCALIDRAW_REPO"
if [[ ! -d "$EXCALIDRAW_REPO/node_modules" ]]; then
  step "Installing excalidraw dependencies"
  (cd "$EXCALIDRAW_REPO" && yarn install --frozen-lockfile)
fi

EXCALIDRAW_REV="$(git -C "$EXCALIDRAW_REPO" rev-parse --short HEAD 2>/dev/null || echo unknown)"
BUILD_NUMBER="$(date +%Y%m%d%H%M)"

# ---------------------------------------------------------------- web editor
step "Building web editor from $EXCALIDRAW_REPO ($EXCALIDRAW_REV)"
cd "$ROOT/web"
ln -sfn "$EXCALIDRAW_REPO" excalidraw-src
ln -sfn excalidraw-src/node_modules node_modules
node node_modules/typescript/bin/tsc -p tsconfig.json --noEmit
node node_modules/vite/bin/vite.js build --logLevel error

# ---------------------------------------------------------------- native shell
step "Building native shell ($CONFIG: $ARCHS)"
cd "$ROOT/mac"
BINARIES=()
for arch in $ARCHS; do
  triple="$arch-apple-macosx12.0"
  swift build -c "$CONFIG" --triple "$triple" >/dev/null
  BINARIES+=("$(swift build -c "$CONFIG" --triple "$triple" --show-bin-path)/ExcalidrawMac")
done

# ---------------------------------------------------------------- app bundle
step "Assembling $APP"
rm -rf "$APP"
mkdir -p "$DIST"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
lipo -create "${BINARIES[@]}" -output "$APP/Contents/MacOS/$APP_NAME"
sed -e "s/__VERSION__/$VERSION/" \
    -e "s/__BUILD__/$BUILD_NUMBER/" \
    -e "s/__EXCALIDRAW_REV__/Editor build $EXCALIDRAW_REV./" \
    "$ROOT/mac/Resources/Info.plist" > "$APP/Contents/Info.plist"
if [[ "$CONFIG" == "debug" ]]; then
  # Its own identity, so it never takes over .excalidraw files, settings or
  # the MCP launcher's lookup of the installed app.
  plutil -replace CFBundleIdentifier -string "local.excalidraw-mac.debug" "$APP/Contents/Info.plist"
  plutil -replace CFBundleName -string "$APP_NAME Debug" "$APP/Contents/Info.plist"
  plutil -replace CFBundleDisplayName -string "$APP_NAME Debug" "$APP/Contents/Info.plist"
fi
plutil -lint "$APP/Contents/Info.plist" >/dev/null
printf "APPL????" > "$APP/Contents/PkgInfo"
cp "$ROOT/mac/Resources/AppIcon.icns" "$APP/Contents/Resources/"
cp -R "$ROOT/web/dist" "$APP/Contents/Resources/web"
# Localized system UI (save panels, "Edited", alerts) in Chinese too.
for lang in en zh-Hans zh-Hant; do
  mkdir -p "$APP/Contents/Resources/$lang.lproj"
  printf '/* localized */\n' > "$APP/Contents/Resources/$lang.lproj/InfoPlist.strings"
done

# Ad-hoc signature (no Apple Developer account). Required on Apple Silicon.
codesign --force --deep --options runtime --sign - "$APP"
codesign --verify --strict "$APP"

# ---------------------------------------------------------------- packages
if [[ "$CONFIG" == "release" ]]; then
  step "Packaging"
  ZIP="$DIST/$APP_NAME-$VERSION.zip"
  DMG="$DIST/$APP_NAME-$VERSION.dmg"
  rm -f "$ZIP" "$DMG"
  ditto -c -k --keepParent "$APP" "$ZIP"

  STAGE="$(mktemp -d)"
  cp -R "$APP" "$STAGE/"
  ln -s /Applications "$STAGE/Applications"
  cp "$ROOT/docs/安装说明.txt" "$STAGE/安装说明（第一次打开前请看）.txt"
  hdiutil create -quiet -volname "$APP_NAME" -srcfolder "$STAGE" -fs HFS+ -format UDZO "$DMG"
  rm -rf "$STAGE"
  echo "  $DMG ($(du -h "$DMG" | cut -f1))"
  echo "  $ZIP ($(du -h "$ZIP" | cut -f1))"
fi

# Build outputs are not installed apps: keep them out of Launchpad and away
# from "Open With" for .excalidraw files.
"$ROOT/scripts/unregister.sh" "$APP"

echo "  $APP ($(du -sh "$APP" | cut -f1), $(lipo -archs "$APP/Contents/MacOS/$APP_NAME"))"
