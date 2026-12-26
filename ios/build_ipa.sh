#!/bin/bash
# Build an unsigned Ninemu IPA (signed at install time).
# Requires an Xcode with the iOS 26 SDK for Liquid Glass (glassEffect);
# the app itself targets iOS 17.0+ and falls back to materials below iOS 26.
set -euo pipefail
cd "$(dirname "$0")"

APP_NAME="Ninemu"
BUILD_DIR="${1:-build}"
APP_DIR="$BUILD_DIR/Payload/$APP_NAME.app"
rm -rf "$BUILD_DIR"
mkdir -p "$APP_DIR"

SDK_PATH="$(xcrun --sdk iphoneos --show-sdk-path)"
echo "SDK: $SDK_PATH"
xcrun swiftc -O \
  -sdk "$SDK_PATH" \
  -target arm64-apple-ios17.0 \
  -parse-as-library \
  -framework SwiftUI -framework UIKit -framework Foundation \
  -framework GameController -framework Metal -framework MetalKit \
  -framework AVFoundation \
  -framework UniformTypeIdentifiers -framework PhotosUI \
  Ninemu/*.swift \
  -o "$APP_DIR/$APP_NAME"

# libretroコア（Gambatte: GB/GBC）をframeworkとして同梱する。
# コアはdlopenで読み込むため本体とは静的リンクしない。
mkdir -p "$APP_DIR/Frameworks"
bash Cores/build_gambatte.sh ios "$APP_DIR/Frameworks/GambatteCore.framework"
# FC / SFC / VB（libretro、pinコミットはdocs/cores.md参照）
bash Cores/build_libretro_core.sh \
  https://github.com/libretro/libretro-fceumm.git \
  ea78c5461c516fd35a4e107175b8028faf48663d \
  FCEUmmCore fceumm_libretro_ios.dylib Copying \
  "$APP_DIR/Frameworks/FCEUmmCore.framework"
MAKEFILE=Makefile bash Cores/build_libretro_core.sh \
  https://github.com/libretro/bsnes.git \
  63ee22f7af8f5d1ada295c2c98fd7bf261fa62a7 \
  BsnesCore bsnes_libretro_ios.dylib LICENSE.txt \
  "$APP_DIR/Frameworks/BsnesCore.framework" \
  EXTRA_GCC_FLAGS=-Wno-invalid-specialization
MAKEFILE=Makefile bash Cores/build_libretro_core.sh \
  https://github.com/libretro/beetle-vb-libretro.git \
  3d8052cfee21bf3987545edc684c37f150155d4f \
  BeetleVBCore mednafen_vb_libretro_ios.dylib COPYING \
  "$APP_DIR/Frameworks/BeetleVBCore.framework"
# GBA（mGBA、CMakeビルド）
bash Cores/build_mgba.sh "$APP_DIR/Frameworks/MgbaCore.framework"
# N64 / DS（libretro）
MAKEFILE=Makefile bash Cores/build_libretro_core.sh \
  https://github.com/libretro/mupen64plus-libretro-nx.git \
  8623e490a8773fcb6c10f424cebbdb0ac44e88ea \
  Mupen64PlusCore mupen64plus_next_libretro_ios.dylib LICENSE \
  "$APP_DIR/Frameworks/Mupen64PlusCore.framework" \
  HAVE_PARALLEL_RSP=0 HAVE_PARALLEL_RDP=0 LLE=0 SYSTEM_ZLIB=1
MAKEFILE=Makefile bash Cores/build_libretro_core.sh \
  https://github.com/libretro/melonDS.git \
  e67278ed388452bce6d41b54180d26065fd65e21 \
  MelonDSCore melonds_libretro_ios.dylib LICENSE \
  "$APP_DIR/Frameworks/MelonDSCore.framework"
# 3DS（Azahar libretro、公式Release資産をSHA固定で同梱）
bash Cores/build_azahar.sh "$APP_DIR/Frameworks/AzaharCore.framework"
# GC/Wii（iCube/Dolphin、PVlibDolphin同梱＋実行ブリッジ＋Data/Sys配置）
bash Cores/build_dolphin.sh "$APP_DIR/Frameworks/DolphinCore.framework"
bash Cores/build_dolphin_bridge.sh \
  "$APP_DIR/Frameworks/DolphinBridge.framework" \
  "$APP_DIR/Frameworks/DolphinCore.framework" \
  "$APP_DIR/Sys"

# Wii U（77U Cemu、AGPLスクリプト除外、iOS26+のみdlopen）
bash Cores/build_cemu.sh "$APP_DIR/Frameworks/CemuCore.framework"

cp Info.plist "$APP_DIR/Info.plist"
sips -z 120 120 icon.png --out "$APP_DIR/AppIcon60x60@2x.png" >/dev/null
sips -z 180 180 icon.png --out "$APP_DIR/AppIcon60x60@3x.png" >/dev/null
sips -z 152 152 icon.png --out "$APP_DIR/AppIcon76x76@2x.png" >/dev/null
sips -z 167 167 icon.png --out "$APP_DIR/AppIcon83.5x83.5@2x.png" >/dev/null
cp icon.png "$APP_DIR/AppIcon1024.png"

chmod +x "$APP_DIR/$APP_NAME"
IPA="$BUILD_DIR/$APP_NAME.ipa"
(cd "$BUILD_DIR" && zip -qr "$APP_NAME.ipa" Payload)
echo "IPA: $IPA"
ls -l "$IPA"
shasum -a 256 "$IPA"
