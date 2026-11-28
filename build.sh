#!/bin/zsh
# Builds dist/Rampart.app (ad-hoc signed, for local use).
# UNIVERSAL=1 ./build.sh for an arm64 + x86_64 binary.
set -euo pipefail

ROOT="${0:A:h}"
cd "$ROOT"
LABEL="ch.flo.rempart.daemon"
ARCH_FLAGS=()
[[ "${UNIVERSAL:-0}" == "1" ]] && ARCH_FLAGS=(--arch arm64 --arch x86_64)

swift build -c release "${ARCH_FLAGS[@]}"
BIN="$(swift build -c release "${ARCH_FLAGS[@]}" --show-bin-path)"

BUILD_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/rempart.XXXXXX")"
trap 'rm -rf "$BUILD_ROOT"' EXIT
APP="$BUILD_ROOT/Rampart.app"
CONTENTS="$APP/Contents"
mkdir -p "$CONTENTS/MacOS" "$CONTENTS/Helpers" "$CONTENTS/Resources"

cp "$BIN/Rampart" "$CONTENTS/MacOS/Rampart"
cp "$BIN/rempartd" "$CONTENTS/Helpers/$LABEL"
cp Resources/Info.plist "$CONTENTS/Info.plist"
cp Resources/$LABEL.plist Resources/install-helper.sh Resources/uninstall-helper.sh Resources/AppIcon.icns "$CONTENTS/Resources/"
for lproj in Resources/*.lproj; do
  ditto "$lproj" "$CONTENTS/Resources/${lproj:t}"
  plutil -lint "$CONTENTS/Resources/${lproj:t}/Localizable.strings" >/dev/null
done

plutil -lint "$CONTENTS/Info.plist" "$CONTENTS/Resources/$LABEL.plist" >/dev/null
/usr/bin/xattr -cr "$APP"
codesign --force --sign - --options runtime --timestamp=none --identifier "$LABEL" "$CONTENTS/Helpers/$LABEL"
codesign --force --sign - --options runtime --timestamp=none "$APP"
codesign --verify --deep --strict "$APP"

rm -rf dist/Rampart.app
mkdir -p dist
ditto --norsrc "$APP" dist/Rampart.app
echo "$ROOT/dist/Rampart.app"
