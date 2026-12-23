#!/bin/zsh
# Makes dist/Gulpy-<version>.dmg, to give to others: for Macs with Apple's chips and with Intel's.
#   scripts/make-dmg.sh
# The Gulpy in dist/ may go on running meanwhile. There is no Developer ID signature, so the first
# time it is opened macOS has to be told that it may; the note in the image says how.
set -euo pipefail

PROJECT_DIR="${0:A:h:h}"
VERSION="$(plutil -extract CFBundleShortVersionString raw "$PROJECT_DIR/Support/Info.plist")"
DMG="$PROJECT_DIR/dist/Gulpy-$VERSION.dmg"
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT

GULPY_APP_DIR="$STAGE/image/Gulpy.app" \
GULPY_BUILD_OPTIONS="--arch arm64 --arch x86_64 --scratch-path $PROJECT_DIR/.build/universal" \
  "$PROJECT_DIR/scripts/build-app.sh"

# Without the names of the folders it was built in.
strip -S -x "$STAGE/image/Gulpy.app/Contents/MacOS/Gulpy" 2>/dev/null
codesign --force --deep --sign - "$STAGE/image/Gulpy.app"
codesign --verify --deep --strict "$STAGE/image/Gulpy.app"

ln -s /Applications "$STAGE/image/Applications"
cat > "$STAGE/image/第一次打开请看.txt" <<'NOTE'
安装：把 Gulpy 拖到旁边的“Applications”（应用程序）文件夹里。

第一次打开时，macOS 会说无法验证这个软件，因为它没有经过苹果公证。这样放行：
1. 在“应用程序”里双击 Gulpy，看到提示后点“完成”（不要点“移到废纸篓”）。
2. 打开“系统设置”→“隐私与安全性”，往下翻，在提到 Gulpy 的那一行点“仍要打开”。
3. 再确认一次。以后就可以直接双击打开了。

需要 macOS 14 或更新的系统，Apple 芯片和 Intel 的 Mac 都可以用。
打开后没有 Dock 图标，设置和退出都在屏幕顶部菜单栏的小图标里，也可以右键点史莱姆。
NOTE

rm -f "$DMG"
mkdir -p "${DMG:h}"
hdiutil create -quiet -volname Gulpy -srcfolder "$STAGE/image" -format UDZO "$DMG"
hdiutil verify -quiet "$DMG"
echo "$DMG"
