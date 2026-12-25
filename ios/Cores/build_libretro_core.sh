#!/bin/bash
# libretroコア共通ビルド: 上流をpinコミットでcloneし、ios-arm64で
# ビルドしてframework化する。
# 使い方:
#   build_libretro_core.sh <repo-url> <pin> <framework名> <生成dylib名> \
#                          <ライセンスファイル名> <出力frameworkパス> [make追加引数...]
# 例:
#   build_libretro_core.sh https://github.com/libretro/gambatte-libretro.git \
#     <pin> GambatteCore gambatte_libretro_ios.dylib COPYING \
#     Payload/Ninemu.app/Frameworks/GambatteCore.framework
set -euo pipefail

REPO="${1:?repo url}"
PIN="${2:?pin commit}"
FRAMEWORK="${3:?framework name}"
DYLIB="${4:?dylib name}"
LICENSE_FILE="${5:?license file}"
OUTPUT="${6:?output framework path}"
case "$OUTPUT" in /*) ;; *) OUTPUT="$PWD/$OUTPUT" ;; esac
shift 6

WORK="${TMPDIR:-/tmp}/ninemu-core-$FRAMEWORK-$PIN"
if [ ! -d "$WORK/.git" ]; then
  rm -rf "$WORK"
  git clone -q "$REPO" "$WORK"
  git -C "$WORK" checkout -q "$PIN"
  # サブモジュールがあるコア（bsnes等）向け。無ければ何もしない
  git -C "$WORK" submodule update -q --init --recursive || true
fi
cd "$WORK"

# 上流パッチ（対応ソースはpinコミット＋このパッチで特定できる）
if [ "$FRAMEWORK" = "Mupen64PlusCore" ]; then
  # 同梱libpngがiOS SDKのTARGET_OS_MAC定義で旧Mac用<fp.h>を
  # includeしようとして失敗するため、その分岐を無効化する
  python3 - <<'PYEOF'
import pathlib
p = pathlib.Path("custom/dependencies/libpng/pngpriv.h")
s = p.read_text()
s = s.replace("defined(THINK_C) || defined(__SC__) || defined(TARGET_OS_MAC)",
              "defined(THINK_C) || defined(__SC__)")
p.write_text(s)
PYEOF
fi

LOG="/tmp/ninemu-$FRAMEWORK-build.log"
if ! make -f "${MAKEFILE:-Makefile.libretro}" platform=ios-arm64 \
      -j"$(sysctl -n hw.ncpu)" "$@" >"$LOG" 2>&1; then
  echo "::error::$FRAMEWORK build failed"
  grep -m1 -B8 -A8 "error:" "$LOG" | sed "s/^/::error::/" ; tail -n 30 "$LOG"
  exit 1
fi
test -f "$DYLIB"

rm -rf "$OUTPUT"
mkdir -p "$OUTPUT"
cp "$DYLIB" "$OUTPUT/$FRAMEWORK"
install_name_tool -id "@rpath/$FRAMEWORK.framework/$FRAMEWORK" \
  "$OUTPUT/$FRAMEWORK"
if [ -f "$LICENSE_FILE" ]; then
  cp "$LICENSE_FILE" "$OUTPUT/LICENSE.txt"
fi
cat > "$OUTPUT/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleDevelopmentRegion</key>
	<string>en</string>
	<key>CFBundleExecutable</key>
	<string>$FRAMEWORK</string>
	<key>CFBundleIdentifier</key>
	<string>com.d51youkun.ninemu.$(echo "$FRAMEWORK" | tr '[:upper:]' '[:lower:]')</string>
	<key>CFBundleInfoDictionaryVersion</key>
	<string>6.0</string>
	<key>CFBundleName</key>
	<string>$FRAMEWORK</string>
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
file "$OUTPUT/$FRAMEWORK"
ls -l "$OUTPUT/$FRAMEWORK"
