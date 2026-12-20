#!/bin/zsh
# Builds dist/DesktopPet.app from the current sources, so the pet can be launched on its own:
#   scripts/build-app.sh && open dist/DesktopPet.app
# The layout follows OceanPet's packaging script (MIT); see THIRD_PARTY_NOTICES.md.
set -euo pipefail

PROJECT_DIR="${0:A:h:h}"
BUILD_DIR="$PROJECT_DIR/.build/release"
APP_DIR="$PROJECT_DIR/dist/DesktopPet.app"
CONTENTS_DIR="$APP_DIR/Contents"

if pgrep -f "$APP_DIR/Contents/MacOS/DesktopPet" >/dev/null; then
  echo "DesktopPet.app 正在运行。请先从菜单退出它，再重新打包。" >&2
  exit 1
fi

cd "$PROJECT_DIR"
swift build -c release

if [[ -d "$APP_DIR" ]]; then
  rm -rf "$APP_DIR"
fi
mkdir -p "$CONTENTS_DIR/MacOS" "$CONTENTS_DIR/Resources"
cp "$BUILD_DIR/DesktopPet" "$CONTENTS_DIR/MacOS/DesktopPet"

# Character packs ship inside the SwiftPM resource bundle; the app looks for it in Contents/Resources.
RESOURCE_BUNDLE="$BUILD_DIR/DesktopPet_DesktopPet.bundle"
if [[ ! -d "$RESOURCE_BUNDLE" ]]; then
  echo "找不到资源包：$RESOURCE_BUNDLE" >&2
  exit 1
fi
cp -R "$RESOURCE_BUNDLE" "$CONTENTS_DIR/Resources/"

# The app icon, named by CFBundleIconFile in Info.plist.
cp "$PROJECT_DIR/Support/AppIcon.icns" "$CONTENTS_DIR/Resources/AppIcon.icns"

cp "$PROJECT_DIR/Support/Info.plist" "$CONTENTS_DIR/Info.plist"
# Ad-hoc signature: enough to run locally. Distributing needs a real Developer ID signature.
codesign --force --deep --sign - "$APP_DIR"

echo "$APP_DIR"
