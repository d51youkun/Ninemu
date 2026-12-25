#!/bin/bash
# GC/Wiiコア iCube（Dolphin fork）公式pin済みPVlibDolphin.xcframeworkを
# 取得し、iOSスライスをDolphinCore.frameworkとして同梱する。
# 上流: Provenance-Emu/iCube、core pin dolphin-core-214704ea48
# （source 214704ea48b16dc9f1ff74b0b19f03f08f7aae7a、GPL-2.0-or-later）。
# 使い方: build_dolphin.sh <出力frameworkパス>
set -euo pipefail

OUTPUT="${1:?output framework path}"
case "$OUTPUT" in /*) ;; *) OUTPUT="$PWD/$OUTPUT" ;; esac

TAG="dolphin-core-214704ea48"
ZIP="PVlibDolphin.xcframework.zip"
URL="https://github.com/Provenance-Emu/iCube/releases/download/${TAG}/${ZIP}"
SHA256="887ef4ee4d97507b1039e24d070be01f25ced31148d8d56d2e08d48f0fdf15a1"

WORK="$HOME/.cache/ninemu/ninemu-dolphin-$TAG"
mkdir -p "$WORK"
if [ ! -f "$WORK/$ZIP" ]; then
  curl -fL --retry 3 -o "$WORK/$ZIP" "$URL"
fi
echo "$SHA256  $WORK/$ZIP" | shasum -a 256 -c -
rm -rf "$WORK/unzip" && mkdir -p "$WORK/unzip"
ditto -x -k "$WORK/$ZIP" "$WORK/unzip"
find "$WORK/unzip" -maxdepth 4 -name '*.framework' -type d

FW="$(find "$WORK/unzip" -type d -name 'PVlibDolphin-ios.framework' | head -1)"
test -n "$FW" && test -d "$FW"
BIN="$FW/PVlibDolphin-ios"
test -f "$BIN"

rm -rf "$OUTPUT"
mkdir -p "$OUTPUT"
cp "$BIN" "$OUTPUT/DolphinCore"
install_name_tool -id "@rpath/DolphinCore.framework/DolphinCore" "$OUTPUT/DolphinCore" || true
curl -fsL --retry 3 -o "$OUTPUT/LICENSE.txt" \
  "https://raw.githubusercontent.com/Provenance-Emu/iCube/214704ea48b16dc9f1ff74b0b19f03f08f7aae7a/COPYING" || true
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
nm -gU "$OUTPUT/DolphinCore" > /tmp/dolphin-symbols.txt
grep -q "__ZN4Core8GetStateERNS_6SystemE" /tmp/dolphin-symbols.txt && echo "Core::GetState symbol OK"
