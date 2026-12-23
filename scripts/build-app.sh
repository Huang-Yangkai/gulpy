#!/bin/zsh
# Builds dist/Gulpy.app from the current sources, so the pet can be launched on its own:
#   scripts/build-app.sh && open dist/Gulpy.app
# The app is called Gulpy. The code, the bundle identifier and the folder it keeps its data in still go
# by its first name, DesktopPet: with a new identifier or folder it would forget its settings.
# The layout follows OceanPet's packaging script (MIT); see THIRD_PARTY_NOTICES.md.
set -euo pipefail

PROJECT_DIR="${0:A:h:h}"
# scripts/make-dmg.sh has it built somewhere else, and for both kinds of Mac.
APP_DIR="${GULPY_APP_DIR:-$PROJECT_DIR/dist/Gulpy.app}"
BUILD_OPTIONS=(-c release ${=GULPY_BUILD_OPTIONS:-})
CONTENTS_DIR="$APP_DIR/Contents"

if pgrep -f "$APP_DIR/Contents/MacOS/Gulpy" >/dev/null; then
  echo "Gulpy.app 正在运行。请先从菜单退出它，再重新打包。" >&2
  exit 1
fi

cd "$PROJECT_DIR"
swift build "${BUILD_OPTIONS[@]}"
BUILD_DIR="$(swift build "${BUILD_OPTIONS[@]}" --show-bin-path)"

if [[ -d "$APP_DIR" ]]; then
  rm -rf "$APP_DIR"
fi
mkdir -p "$CONTENTS_DIR/MacOS" "$CONTENTS_DIR/Resources"
cp "$BUILD_DIR/DesktopPet" "$CONTENTS_DIR/MacOS/Gulpy"

# Character packs ship inside the SwiftPM resource bundle; the app looks for it in Contents/Resources.
RESOURCE_BUNDLE="$BUILD_DIR/DesktopPet_DesktopPet.bundle"
if [[ ! -d "$RESOURCE_BUNDLE" ]]; then
  echo "找不到资源包：$RESOURCE_BUNDLE" >&2
  exit 1
fi
cp -R "$RESOURCE_BUNDLE" "$CONTENTS_DIR/Resources/"

# The app icon, named by CFBundleIconFile in Info.plist.
cp "$PROJECT_DIR/Support/AppIcon.icns" "$CONTENTS_DIR/Resources/AppIcon.icns"

cp "$PROJECT_DIR/THIRD_PARTY_NOTICES.md" "$CONTENTS_DIR/Resources/"
cp "$PROJECT_DIR/Support/Info.plist" "$CONTENTS_DIR/Info.plist"
# Ad-hoc signature: enough to run locally. Distributing needs a real Developer ID signature.
codesign --force --deep --sign - "$APP_DIR"

echo "$APP_DIR"
