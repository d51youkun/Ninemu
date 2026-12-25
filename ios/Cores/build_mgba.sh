#!/bin/bash
# mGBA (GBA/GB/GBC) libretroコアをCMakeでiOS arm64ビルドしてframework化する。
# 上流: https://github.com/libretro/mgba （MPL-2.0）
# Makefile.libretroは無く、CMakeのBUILD_LIBRETRO=ONが正式経路。
# 使い方: build_mgba.sh <出力frameworkパス>
set -euo pipefail

OUTPUT="${1:?usage: build_mgba.sh <output framework path>}"
case "$OUTPUT" in /*) ;; *) OUTPUT="$PWD/$OUTPUT" ;; esac
PIN="0756cfb071bf1031b60777cfa02efa360a015c32"
WORK="${TMPDIR:-/tmp}/ninemu-mgba-$PIN"
BUILD="$WORK/build-ios"

if [ ! -d "$WORK/.git" ]; then
  rm -rf "$WORK"
  git clone -q https://github.com/libretro/mgba.git "$WORK"
  git -C "$WORK" checkout -q "$PIN"
fi

LOG="/tmp/ninemu-mgba-build.log"
{
  cmake -S "$WORK" -B "$BUILD" \
    -DCMAKE_SYSTEM_NAME=iOS \
    -DCMAKE_OSX_ARCHITECTURES=arm64 \
    -DCMAKE_OSX_SYSROOT=iphoneos \
    -DCMAKE_OSX_DEPLOYMENT_TARGET=17.0 \
    -DCMAKE_BUILD_TYPE=Release \
    -DBUILD_LIBRETRO=ON \
    -DLIBMGBA_ONLY=ON \
    -DBUILD_QT=OFF -DBUILD_SDL=OFF -DBUILD_GL=OFF -DBUILD_GLES2=OFF \
    -DUSE_FFMPEG=OFF -DUSE_PNG=OFF -DUSE_SQLITE3=OFF -DUSE_ELF=OFF \
    -DUSE_LUA=OFF -DUSE_EDITLINE=OFF -DUSE_ZLIB=OFF \
    -DM_CORE_GB=ON -DM_CORE_GBA=ON
  cmake --build "$BUILD" --target mgba_libretro -j"$(sysctl -n hw.ncpu)"
} >"$LOG" 2>&1 || {
  echo "::error::mGBA build failed"
  grep -m5 -i "error" "$LOG" | sed "s/^/::error::/" ; tail -n 30 "$LOG"
  exit 1
}

DYLIB="$(find "$BUILD" -name 'mgba_libretro*.dylib' | head -1)"
test -n "$DYLIB"
rm -rf "$OUTPUT"
mkdir -p "$OUTPUT"
cp "$DYLIB" "$OUTPUT/MgbaCore"
install_name_tool -id "@rpath/MgbaCore.framework/MgbaCore" "$OUTPUT/MgbaCore"
cp "$WORK/LICENSE" "$OUTPUT/LICENSE.txt"
cat > "$OUTPUT/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleDevelopmentRegion</key>
	<string>en</string>
	<key>CFBundleExecutable</key>
	<string>MgbaCore</string>
	<key>CFBundleIdentifier</key>
	<string>com.d51youkun.ninemu.mgbacore</string>
	<key>CFBundleInfoDictionaryVersion</key>
	<string>6.0</string>
	<key>CFBundleName</key>
	<string>MgbaCore</string>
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
file "$OUTPUT/MgbaCore"
ls -l "$OUTPUT/MgbaCore"
