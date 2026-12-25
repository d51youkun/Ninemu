#!/bin/bash
# Dolphin実行ブリッジ (DolphinBridge.framework) をビルドする。
# iCube pin 214704ea48 の内部ヘッダに対して NinemuDolphinBridge.mm を
# コンパイルし、同梱済み DolphinCore.framework (PVlibDolphin) へリンクする。
# あわせて Data/Sys を <出力先>/../Sys ではなく引数2の場所へ配置する。
# 使い方: build_dolphin_bridge.sh <出力frameworkパス> <DolphinCore.frameworkパス> [Sys出力先]
set -euo pipefail

OUTPUT="${1:?output framework path}"
CORE_FW="${2:?DolphinCore.framework path}"
SYS_OUT="${3:-}"
case "$OUTPUT" in /*) ;; *) OUTPUT="$PWD/$OUTPUT" ;; esac
case "$CORE_FW" in /*) ;; *) CORE_FW="$PWD/$CORE_FW" ;; esac
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
BRIDGE_SRC="$SCRIPT_DIR/../DolphinBridge/NinemuDolphinBridge.mm"

PIN="214704ea48b16dc9f1ff74b0b19f03f08f7aae7a"
SRC="$HOME/.cache/ninemu/ninemu-icube-$PIN"
if [ ! -d "$SRC/.git" ]; then
  rm -rf "$SRC"
  git clone -q --filter=blob:none --sparse \
    https://github.com/Provenance-Emu/iCube.git "$SRC"
  git -C "$SRC" checkout -q "$PIN"
  git -C "$SRC" sparse-checkout set Source/Core Externals/fmt Data/Sys
  git -C "$SRC" submodule update -q --init --depth 1 Externals/fmt/fmt
fi

if [ ! -f "$SRC/Externals/fmt/fmt/include/fmt/format.h" ]; then
  git -C "$SRC" submodule update -q --init --depth 1 Externals/fmt/fmt
fi
SDK_PATH="$(xcrun --sdk iphoneos --show-sdk-path)"
mkdir -p "$(dirname "$OUTPUT")"
rm -rf "$OUTPUT" && mkdir -p "$OUTPUT"

LOG="/tmp/ninemu-dolphin-bridge.log"
if ! xcrun clang++ -std=c++23 -O2 -fobjc-arc \
      -target arm64-apple-ios17.0 -isysroot "$SDK_PATH" \
      -DIPHONEOS -D_M_ARM_64=1 -DNDEBUG \
      -I"$SRC/Source/Core" \
      -I"$SRC/Externals/fmt/fmt/include" \
      -F"$(dirname "$CORE_FW")" \
      -dynamiclib \
      -install_name "@rpath/DolphinBridge.framework/DolphinBridge" \
      -Wl,-rpath,@executable_path/Frameworks \
      "$BRIDGE_SRC" \
      -framework DolphinCore \
      -framework Foundation -framework UIKit -framework QuartzCore \
      -framework Metal -framework CoreHaptics \
      -o "$OUTPUT/DolphinBridge" >"$LOG" 2>&1; then
  echo "::error::DolphinBridge build failed"
  grep -m5 -B2 -A6 "error:" "$LOG" | sed "s/^/::error::/"
  tail -n 40 "$LOG"
  exit 1
fi

cp "$SRC/COPYING" "$OUTPUT/LICENSE.txt" 2>/dev/null || \
  curl -fsSL --retry 3 -o "$OUTPUT/LICENSE.txt" \
    "https://raw.githubusercontent.com/Provenance-Emu/iCube/$PIN/COPYING" || true
cat > "$OUTPUT/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleDevelopmentRegion</key>
	<string>en</string>
	<key>CFBundleExecutable</key>
	<string>DolphinBridge</string>
	<key>CFBundleIdentifier</key>
	<string>com.d51youkun.ninemu.dolphinbridge</string>
	<key>CFBundleInfoDictionaryVersion</key>
	<string>6.0</string>
	<key>CFBundleName</key>
	<string>DolphinBridge</string>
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

# Data/Sys 配置 (ROM/BIOS/keyは含まない。dsp_rom.bin等はDolphin同梱の
# 再配布可能データで、任天堂BIOSではない)
if [ -n "$SYS_OUT" ]; then
  case "$SYS_OUT" in /*) ;; *) SYS_OUT="$PWD/$SYS_OUT" ;; esac
  rm -rf "$SYS_OUT"
  mkdir -p "$(dirname "$SYS_OUT")"
  cp -R "$SRC/Data/Sys" "$SYS_OUT"
  echo "Sys: $SYS_OUT ($(du -sh "$SYS_OUT" | cut -f1))"
fi

echo "framework: $OUTPUT"
file "$OUTPUT/DolphinBridge"
ls -l "$OUTPUT/DolphinBridge"
nm -gU "$OUTPUT/DolphinBridge" > /tmp/dolphin-bridge-symbols.txt
grep -q " _ninemu_heavy_load$" /tmp/dolphin-bridge-symbols.txt && \
  echo "ninemu_heavy_load symbol OK"
otool -L "$OUTPUT/DolphinBridge"
