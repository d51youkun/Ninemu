#!/bin/bash
# 3DSコア Azahar（libretro版）をソースからiOS arm64ビルドしframework化する。
# 上流: azahar-emu/azahar 2127.1.1（GPL-3.0）。
# 公式Release資産はENABLE_BUILTIN_KEYBLOB既定ONでAESキーblobを含むため使わず、
# keyblob OFFで自前ビルドする（鍵・BIOS・ROMは同梱しない）。
# 使い方: build_azahar.sh <出力frameworkパス>
set -euo pipefail

OUTPUT="${1:?output framework path}"
case "$OUTPUT" in /*) ;; *) OUTPUT="$PWD/$OUTPUT" ;; esac

VERSION="2127.1.1"
SRC="$HOME/.cache/ninemu/ninemu-azahar-src-$VERSION"
BUILD="$HOME/.cache/ninemu/ninemu-azahar-build-$VERSION"

if [ ! -d "$SRC/.git" ]; then
  rm -rf "$SRC"
  git clone -q --depth 1 --branch "$VERSION" \
    https://github.com/azahar-emu/azahar.git "$SRC"
  git -C "$SRC" submodule update -q --init --recursive --depth 1 --jobs 8
  git -C "$SRC" rev-parse HEAD > "$SRC/GIT-COMMIT"
  echo "$VERSION" > "$SRC/GIT-TAG"
fi

if [ ! -f "$BUILD/build.ninja" ]; then
  cmake -S "$SRC" -B "$BUILD" -G Ninja \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_SYSTEM_NAME=iOS -DIOS=ON \
    -DCMAKE_OSX_ARCHITECTURES=arm64 \
    -DCMAKE_OSX_DEPLOYMENT_TARGET=17.0 \
    -DCMAKE_OSX_SYSROOT=iphoneos \
    -DENABLE_LIBRETRO=ON \
    -DENABLE_QT=OFF -DENABLE_SDL2=OFF -DENABLE_ROOM=OFF \
    -DENABLE_TESTS=OFF \
    -DENABLE_OPENGL=OFF -DENABLE_VULKAN=ON \
    -DENABLE_BUILTIN_KEYBLOB=OFF \
    -DENABLE_LTO=OFF -DENABLE_OPT=OFF \
    -DCITRA_USE_PRECOMPILED_HEADERS=OFF \
    -DCITRA_WARNINGS_AS_ERRORS=OFF \
    -DCMAKE_POSITION_INDEPENDENT_CODE=ON \
    "-DCMAKE_C_FLAGS=-DIOS -fno-common" \
    "-DCMAKE_CXX_FLAGS=-DIOS -fno-common"
fi

LOG="/tmp/ninemu-azahar-build.log"
if ! cmake --build "$BUILD" --target azahar_libretro \
      -j"$(sysctl -n hw.ncpu)" >"$LOG" 2>&1; then
  echo "::error::AzaharCore build failed"
  grep -m1 -B8 -A8 "error:" "$LOG" | sed "s/^/::error::/" ; tail -n 30 "$LOG"
  exit 1
fi
DYLIB="$(find "$BUILD" -name 'azahar_libretro.dylib' | head -1)"
test -n "$DYLIB" && test -f "$DYLIB"

rm -rf "$OUTPUT"
mkdir -p "$OUTPUT"
cp "$DYLIB" "$OUTPUT/AzaharCore"
install_name_tool -id "@rpath/AzaharCore.framework/AzaharCore" "$OUTPUT/AzaharCore"
cp "$SRC/LICENSE.txt" "$OUTPUT/LICENSE.txt"
cat > "$OUTPUT/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleDevelopmentRegion</key>
	<string>en</string>
	<key>CFBundleExecutable</key>
	<string>AzaharCore</string>
	<key>CFBundleIdentifier</key>
	<string>com.d51youkun.ninemu.azaharcore</string>
	<key>CFBundleInfoDictionaryVersion</key>
	<string>6.0</string>
	<key>CFBundleName</key>
	<string>AzaharCore</string>
	<key>CFBundlePackageType</key>
	<string>FMWK</string>
	<key>CFBundleShortVersionString</key>
	<string>2127.1.1</string>
	<key>CFBundleVersion</key>
	<string>1</string>
	<key>MinimumOSVersion</key>
	<string>17.0</string>
</dict>
</plist>
PLIST
echo "framework: $OUTPUT"
file "$OUTPUT/AzaharCore"
ls -l "$OUTPUT/AzaharCore"
