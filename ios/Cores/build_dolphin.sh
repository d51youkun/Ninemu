#!/bin/bash
# GC/Wiiコア iCube（Dolphin fork）をPVlibDolphin frameworkとしてビルドする。
# 上流: Provenance-Emu/iCube pin a7f3729b（GPL-2.0-or-later）。
# 上流のBuildiOSXCFramework.py（既定OS64=iOS arm64のみ）を使う。
# 使い方: build_dolphin.sh <出力frameworkパス>
set -euo pipefail

OUTPUT="${1:?output framework path}"
case "$OUTPUT" in /*) ;; *) OUTPUT="$PWD/$OUTPUT" ;; esac

PIN="a7f3729b9b797cb4281ba4e3b15f0dd489690586"
SRC="${TMPDIR:-/tmp}/ninemu-icube-$PIN"

if [ ! -d "$SRC/.git" ]; then
  rm -rf "$SRC"
  git clone -q https://github.com/Provenance-Emu/iCube.git "$SRC"
  git -C "$SRC" checkout -q "$PIN"
  git -C "$SRC" submodule update -q --init --recursive --jobs 8
fi

LOG="/tmp/ninemu-dolphin-build.log"
if ! (cd "$SRC" && python3 BuildiOSXCFramework.py -p OS64) >"$LOG" 2>&1; then
  echo "::error::DolphinCore build failed"
  grep -m1 -B8 -A8 -i "error" "$LOG" | sed "s/^/::error::/" ; tail -n 40 "$LOG"
  exit 1
fi

FW="$(find "$SRC/build/xcframework" -maxdepth 2 -name 'PVlibDolphin*.framework' -type d | head -1)"
test -n "$FW" && test -d "$FW"
BIN="$(find "$FW" -maxdepth 3 -type f -name 'PVlibDolphin' | head -1)"
test -n "$BIN" && test -f "$BIN"

rm -rf "$OUTPUT"
mkdir -p "$OUTPUT"
cp "$BIN" "$OUTPUT/DolphinCore"
install_name_tool -id "@rpath/DolphinCore.framework/DolphinCore" "$OUTPUT/DolphinCore" || true
cp "$SRC/COPYING" "$OUTPUT/LICENSE.txt" 2>/dev/null || true
cat > "$OUTPUT/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleDevelopmentRegion</key>
	<string>en</string>
	<key>CFBundleExecutable</key>
	<string>DolphinCore</string>
	<key>CFBundleIdentifier</key>
	<string>com.d51youkun.ninemu.dolphincore</string>
	<key>CFBundleInfoDictionaryVersion</key>
	<string>6.0</string>
	<key>CFBundleName</key>
	<string>DolphinCore</string>
	<key>CFBundlePackageType</key>
	<string>FMWK</string>
	<key>CFBundleShortVersionString</key>
	<string>1.0</string>
	<key>CFBundleVersion</key>
	<string>1</string>
	<key>MinimumOSVersion</key>
	<string>17.0</string>
</dict>
</plist>
PLIST
echo "framework: $OUTPUT"
file "$OUTPUT/DolphinCore"
ls -l "$OUTPUT/DolphinCore"
