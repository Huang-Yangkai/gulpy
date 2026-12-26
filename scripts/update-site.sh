#!/bin/zsh
# Puts the current version into the download page, after scripts/make-dmg.sh:
#   scripts/make-dmg.sh && scripts/update-site.sh
# The version, the size and the SHA-256 in 官网/index.html are changed, and the DMG is put beside it
# (it is not kept in git). What is left is to deploy 官网/.
set -euo pipefail

PROJECT_DIR="${0:A:h:h}"
PAGE="$PROJECT_DIR/官网/index.html"
VERSION="$(plutil -extract CFBundleShortVersionString raw "$PROJECT_DIR/Support/Info.plist")"
DMG="$PROJECT_DIR/dist/Gulpy-$VERSION.dmg"

if [[ ! -f "$DMG" ]]; then
  echo "找不到 $DMG。请先运行 scripts/make-dmg.sh。" >&2
  exit 1
fi

VERSION="$VERSION" SHA="$(shasum -a 256 "$DMG" | cut -d' ' -f1)" BYTES="$(stat -f %z "$DMG")" \
python3 - "$PAGE" <<'PY'
import os, re, sys
path = sys.argv[1]
page = open(path, encoding="utf-8").read()
new, sha, size = os.environ["VERSION"], os.environ["SHA"], f'{int(os.environ["BYTES"]) / 1e6:.1f} MB'

def found(pattern, what):
    match = re.search(pattern, page)
    if not match: sys.exit(f"页面里找不到{what}，请检查 {path}")
    return match.group(1)

old = found(r'"softwareVersion": "([^"]+)"', "版本号")
old_size = found(r'"fileSize": "([^"]+)"', "安装包大小")
old_sha = found(r'<code id="sha">([0-9a-f]{64})</code>', "校验值")
# Not where it is only part of a longer number.
page, versions = re.subn(rf"(?<![\d.]){re.escape(old)}(?!\.?\d)", new, page)
page = page.replace(old_size, size).replace(old_sha, sha)
open(path, "w", encoding="utf-8").write(page)
print(f"版本 {old} → {new}（{versions} 处），大小 {old_size} → {size}\n校验值 {sha}")
PY

cp "$DMG" "$PROJECT_DIR/官网/"
echo "安装包已放到 官网/Gulpy-$VERSION.dmg，可以部署了。"
