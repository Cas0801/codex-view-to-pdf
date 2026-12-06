#!/bin/sh
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
output=${1:-"$root/ChatFrame.app"}
if [ -e "$output" ]; then
    printf 'App 已存在，请为新版指定其他输出路径：%s\n' "$output" >&2
    exit 1
fi
stage=$(mktemp -d "${TMPDIR:-/tmp}/chatframe-menu.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
app="$stage/ChatFrame.app"
mkdir -p "$app/Contents/MacOS"
cp "$root/app/Info.plist" "$app/Contents/Info.plist"
cat "$root/scripts/export.swift" "$root/app/MenuApp.swift" > "$stage/main.swift"
swiftc -D MENU_APP -O -module-cache-path "$stage/cache" "$stage/main.swift" -o "$app/Contents/MacOS/ChatFrame"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
mv "$app" "$output"
printf '%s\n' "$output"
