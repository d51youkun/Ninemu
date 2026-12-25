#!/bin/bash
# Wii Uコア 77U-BETA（Cemu fork、MPL-2.0）をframework化してビルドする。
# 洋平確定「Wiiuは77u」。AGPL部分は取り込まない:
#  - dependencies/StikJIT（universal.js/legacy.js含む）を削除
#  - JITヘルパー拡張・SharedRAM appex・Swift UIを外し、ObjC++ブリッジ＋
#    CemuコアだけをSHAREDライブラリ化（CemuBridge_* C APIが境界）
#  - universal.js書き出しコードとAGPLライセンス資源を除去
# JITはNinemu自前層（StikDebug/AppNext）で賄う。deployment targetは26.0
# （上流がMetal 4前提でFORCE）。本体iOS17+のまま、26未満ではdlopenしない。
# 使い方: build_cemu.sh <出力frameworkパス>
set -euo pipefail

OUTPUT="${1:?output framework path}"
case "$OUTPUT" in /*) ;; *) OUTPUT="$PWD/$OUTPUT" ;; esac

PIN="5b73aa67691796074bcc2a029c44b0e07b78da4d"
SRC="$HOME/.cache/ninemu/ninemu-77u-$PIN"
BUILD="$SRC/build-ios"

if [ ! -d "$SRC/.git" ]; then
  rm -rf "$SRC"
  git clone -q https://github.com/77emul/77U-BETA.git "$SRC"
  git -C "$SRC" checkout -q "$PIN"
  # --- AGPL切り分け＋framework化パッチ（対応ソースはpin＋このパッチ） ---
  rm -rf "$SRC/dependencies/StikJIT"
  rm -f "$SRC/LICENSE-AGPL-3.0.txt" \
        "$SRC/platform/ipados/Resources/Licenses/StikDebug-AGPL-3.0.txt" \
        "$SRC/platform/ipados/Resources/Licenses/77U-OpenSource.txt"
  python3 - "$SRC" <<'PYEOF'
import pathlib, re, sys
src = pathlib.Path(sys.argv[1])
p = src / "platform/ipados/CMakeLists.txt"
s = p.read_text()
# アプリ実行ファイル -> 共有ライブラリ（Swift UI除外）
s = s.replace("add_executable(CemuIOS MACOSX_BUNDLE\n    ${CEMUIOS_SWIFT_SOURCES}",
              "add_library(CemuIOS SHARED")
# JITヘルパー / SharedRAM appex を外す
s = s.replace("add_subdirectory(JIT)\nadd_subdirectory(Memory)",
              "# Ninemu: AGPL StikJIT helper and SharedRAM appex excluded")
s = re.sub(r"set_target_properties\(CemuJITHelper CemuSharedRAMHelper PROPERTIES.*?\)\n",
           "", s, flags=re.S)
# PrepareCodeSigning POST_BUILD（universal.jsコピー含む）を外す
s = re.sub(r"add_custom_command\(TARGET CemuIOS POST_BUILD.*?VERBATIM\n\)\n",
           "", s, flags=re.S)
p.write_text(s)

# universal.js書き出しブロックを除去
p = src / "platform/ipados/Bridge/CemuBridge.mm"
s = p.read_text()
s = re.sub(r"\t\t\t// Export universal\.js.*?@autoreleasepool \{.*?\n\t\t\t\}\n",
           "", s, flags=re.S)
p.write_text(s)
assert "universal.js" not in p.read_text(), "universal.js reference remains"

p = src / "platform/ipados/Bridge/DocumentsLayout.h"
if p.exists():
    s = p.read_text()
    s = "\n".join(l for l in s.splitlines() if "universal.js" not in l) + "\n"
    p.write_text(s)
print("77U patch applied")
PYEOF
  (cd "$SRC" && ./fetch-dependencies.sh)
fi

# SharedRAM appex除外で欠落する2シンボルの自前スタブ（毎回冪等に適用）。
# TryMapがfalseを返すとMMU側は通常のAllocateMemoryへfallbackする。
# 共有RAM最適化は使わない（メモリ上限対策は後段）。
python3 - "$SRC" <<'PYEOF2'
import pathlib, sys
src = pathlib.Path(sys.argv[1])
stub = src / "platform/ipados/Bridge/NinemuSharedRAMStub.cpp"
stub.write_text(
    "// Ninemu自前スタブ: SharedRAM appexなし構成用。\n"
    "#include <cstddef>\n"
    'extern "C" bool CemuSharedRAM_TryMap(void*, std::size_t) { return false; }\n'
    'extern "C" void CemuSharedRAM_DidUnmap(void*) {}\n')
cm = src / "platform/ipados/CMakeLists.txt"
s = cm.read_text()
if "NinemuSharedRAMStub.cpp" not in s:
    s = s.replace("    Bridge/CemuBridge.mm\n",
                  "    Bridge/CemuBridge.mm\n    Bridge/NinemuSharedRAMStub.cpp\n", 1)
    cm.write_text(s)
print("sharedram stub applied")
PYEOF2

# Ninemu自前ブリッジ (HeavyCore C ABI) を毎回注入（キャッシュ再利用でも冪等）
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
cp "$SCRIPT_DIR/../CemuBridge/NinemuCemuBridge.mm" "$SRC/platform/ipados/Bridge/NinemuCemuBridge.mm"
python3 - "$SRC" <<'PYEOF3'
import pathlib, sys
src = pathlib.Path(sys.argv[1])
cm = src / "platform/ipados/CMakeLists.txt"
s = cm.read_text()
if "NinemuCemuBridge.mm" not in s:
    assert "    Bridge/CemuBridge.mm\n" in s
    s = s.replace("    Bridge/CemuBridge.mm\n",
                  "    Bridge/CemuBridge.mm\n    Bridge/NinemuCemuBridge.mm\n", 1)
    cm.write_text(s)
print("ninemu cemu bridge injected")
PYEOF3

LOG="/tmp/ninemu-cemu-build.log"
if true; then
  if ! cmake -S "$SRC" -B "$BUILD" -G Xcode \
      -DCMAKE_SYSTEM_NAME=iOS \
      -DCMAKE_OSX_SYSROOT=iphoneos \
      -DCMAKE_OSX_ARCHITECTURES=arm64 \
      -DCMAKE_OSX_DEPLOYMENT_TARGET=26.0 \
      -DCMAKE_TOOLCHAIN_FILE="$SRC/dependencies/vcpkg/scripts/buildsystems/vcpkg.cmake" \
      -DVCPKG_TARGET_TRIPLET=arm64-ios-cemu \
      -DVCPKG_OVERLAY_TRIPLETS="$SRC/cmake/triplets" \
      "-DVCPKG_OVERLAY_PORTS=$SRC/dependencies/vcpkg_overlay_ports_mac;$SRC/dependencies/vcpkg_overlay_ports" \
      -DCEMUIOS_BUILD_NUMBER=1056 >"$LOG" 2>&1; then
    echo "::error::CemuCore configure failed"
    grep -m1 -B8 -A8 -i "error" "$LOG" | sed "s/^/::error::/" ; tail -n 40 "$LOG"
    exit 1
  fi
fi

if ! xcodebuild -project "$BUILD/Cemu.xcodeproj" -target CemuIOS \
      -configuration Release -sdk iphoneos \
      CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" \
      build >>"$LOG" 2>&1; then
  echo "::error::CemuCore build failed"
  grep -m1 -B8 -A8 "error:" "$LOG" | sed "s/^/::error::/" ; tail -n 40 "$LOG"
  exit 1
fi

BIN="$(find "$BUILD" \( -name 'libCemuIOS.dylib' -o -name 'CemuIOS' \) -type f | head -1)"
test -n "$BIN" && test -f "$BIN"
if find "$BUILD" -name 'universal.js' -o -name 'legacy.js' | grep -q .; then
  echo "::error::AGPL StikJIT script found in build output"
  exit 1
fi

rm -rf "$OUTPUT"
mkdir -p "$OUTPUT"
cp "$BIN" "$OUTPUT/CemuCore"
install_name_tool -id "@rpath/CemuCore.framework/CemuCore" "$OUTPUT/CemuCore" || true
cp "$SRC/LICENSE.txt" "$OUTPUT/LICENSE.txt"
cat > "$OUTPUT/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleDevelopmentRegion</key>
	<string>en</string>
	<key>CFBundleExecutable</key>
	<string>CemuCore</string>
	<key>CFBundleIdentifier</key>
	<string>com.d51youkun.ninemu.cemucore</string>
	<key>CFBundleInfoDictionaryVersion</key>
	<string>6.0</string>
	<key>CFBundleName</key>
	<string>CemuCore</string>
	<key>CFBundlePackageType</key>
	<string>FMWK</string>
	<key>CFBundleShortVersionString</key>
	<string>0.1.0</string>
	<key>CFBundleVersion</key>
	<string>1056</string>
	<key>MinimumOSVersion</key>
	<string>26.0</string>
</dict>
</plist>
PLIST
echo "framework: $OUTPUT"
file "$OUTPUT/CemuCore"
ls -l "$OUTPUT/CemuCore"
nm -gU "$OUTPUT/CemuCore" > /tmp/cemu-symbols.txt
grep -q " _ninemu_heavy_load$" /tmp/cemu-symbols.txt && echo "ninemu_heavy_load symbol OK"
grep -q " _ninemu_heavy_set_gamepad_layer$" /tmp/cemu-symbols.txt && echo "gamepad layer symbol OK"
