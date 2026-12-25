#!/bin/bash
# Gambatte (GB/GBC) libretroコアをビルドする。
#   build_gambatte.sh ios  <出力frameworkパス>   … iOS arm64 framework
#   build_gambatte.sh host <出力dylibパス>       … macOS arm64（CIヘッドレス検証用）
# 上流: https://github.com/libretro/gambatte-libretro （GPL-2.0）
# コミットをpinして再現可能にする。対応ソースは上流リポジトリの
# 同コミットで提供される（README/docsに明記）。
set -euo pipefail

MODE="${1:?usage: build_gambatte.sh ios|host <output>}"
OUTPUT="${2:?usage: build_gambatte.sh ios|host <output>}"
case "$OUTPUT" in /*) ;; *) OUTPUT="$PWD/$OUTPUT" ;; esac
PIN="5ab5012179b54dd2f8c142f324d3e714c98cecac"
# ios/hostでオブジェクトファイルが混ざらないようモード別に分ける
WORK="${TMPDIR:-/tmp}/ninemu-gambatte-$PIN-$MODE"

if [ ! -d "$WORK/.git" ]; then
  rm -rf "$WORK"
  git clone -q https://github.com/libretro/gambatte-libretro.git "$WORK"
  git -C "$WORK" checkout -q "$PIN"
fi
cd "$WORK"

case "$MODE" in
  ios)
    # Makefile.libretro の ios-arm64 ターゲット（-miphoneos-version-min=8.0
    # 指定だが、frameworkのMinimumOSVersionは17.0として扱う）
    make -f Makefile.libretro platform=ios-arm64 -j"$(sysctl -n hw.ncpu)" >/tmp/gambatte-ios-build.log 2>&1 || {
      grep -m5 "error:" /tmp/gambatte-ios-build.log | sed "s/^/::error::/"; exit 1; }
    rm -rf "$OUTPUT"
    mkdir -p "$OUTPUT"
    cp gambatte_libretro_ios.dylib "$OUTPUT/GambatteCore"
    install_name_tool -id "@rpath/GambatteCore.framework/GambatteCore" \
      "$OUTPUT/GambatteCore"
    cp COPYING "$OUTPUT/LICENSE-GPL-2.0.txt"
    cat > "$OUTPUT/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleDevelopmentRegion</key>
	<string>en</string>
	<key>CFBundleExecutable</key>
	<string>GambatteCore</string>
	<key>CFBundleIdentifier</key>
	<string>com.d51youkun.ninemu.gambattecore</string>
	<key>CFBundleInfoDictionaryVersion</key>
	<string>6.0</string>
	<key>CFBundleName</key>
	<string>GambatteCore</string>
	<key>CFBundlePackageType</key>
	<string>FMWK</string>
	<key>CFBundleShortVersionString</key>
	<string>0.5.0</string>
	<key>CFBundleVersion</key>
	<string>1</string>
	<key>MinimumOSVersion</key>
	<string>17.0</string>
</dict>
</plist>
PLIST
    echo "framework: $OUTPUT"
    file "$OUTPUT/GambatteCore"
    ls -l "$OUTPUT/GambatteCore"
    ;;
  host)
    make -f Makefile.libretro platform=osx arch=arm -j"$(sysctl -n hw.ncpu)" >/tmp/gambatte-host-build.log 2>&1 || {
      grep -m5 "error:" /tmp/gambatte-host-build.log | sed "s/^/::error::/"; exit 1; }
    mkdir -p "$(dirname "$OUTPUT")"
    cp gambatte_libretro.dylib "$OUTPUT"
    echo "host core: $OUTPUT"
    file "$OUTPUT"
    ;;
  *)
    echo "unknown mode: $MODE" >&2
    exit 2
    ;;
esac
