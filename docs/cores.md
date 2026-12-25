# Ninemu コア候補表

調査日: 2026-12-25。GitHub API（license / pushed_at）と公式ドキュメント・README・ソース実ファイルで確認。「未確認」は実機実測や本文精査がまだのもの。

## 採用候補

| 機種 | 採用候補 | ライセンス | 最終更新 | JIT要否 | 統合方法 |
|---|---|---|---|---|---|
| FC | libretro/libretro-fceumm（精度優先は libretro/nestopia） | GPL-2.0 | 2026-12-25 | 不要 | libretroコアを個別framework同梱 |
| SFC | libretro/bsnes（Snes9xは非商用限定ライセンスでGPL非互換のため避ける） | GPL-3.0-or-later | 2026-09-04（上流2026-12-09） | 不要 | libretroコア |
| GB/GBC | libretro/gambatte-libretro | GPL-2.0 | 2026-12-18 | 不要 | libretroコア |
| GBA | mgba-emu/mgba（libretro版 libretro/mgba） | MPL-2.0 | 2026-12-25 | 不要 | libretroコア／ネイティブライブラリ |
| N64 | libretro/mupen64plus-libretro-nx | GPL-2.0 | 2026-11-24 | 任意（dynarecで高解像度・安定。なしでもM5で相当数実用見込み・未実測） | libretroコア |
| DS | melonds-emu/melonDS 上流をネイティブ統合（libretro版は旧系統） | GPL-3.0 | 2026-12-10 | 任意（インタプリタでも実用見込み） | ネイティブライブラリ（CMake、サブモジュール） |
| 3DS | azahar-emu/azahar（Citra後継）。iOS層は Folium / Bifold / Neroli 等のforkを参考に自前 | GPL-3.0 | 2026-12-24 | 任意（FastInterpでJITなしフルスピード公式発表。M5未実測） | ネイティブC++ライブラリ＋iOSパッチ層 |
| GC/Wii | Provenance-Emu/iCube（Dolphin fork、Metal、iOS 17+） | GPLv2+（集約GPLv3互換） | 2026-12-25 | 不要で起動可（Cached Interpreter既定）。重いWiiはJIT必須級 | PVlibDolphin.xcframework 方式でコア埋め込み（pin更新運用） |
| VB | libretro/beetle-vb-libretro | GPL-2.0 | 2026-12-03 | 不要 | libretroコア |
| Wii U | 77emul/77U-BETA のCemuコア部分（対抗: MuffinEMU/Muffin-EMU）。詳細は docs/wiiu.md | MPL-2.0（同梱AGPLスクリプトは取り込まない） | 2026-11-23（MuffinEMU 2026-12-24） | 実質必須級（なしは低速インタプリタ） | PVlibCemu.xcframework方式で別framework同梱（後段フェーズ） |

補足:
- 本家 dolphin-emu/dolphin に iOS 公式ビルドは無い。iOS層・Metal・TXM対応は iCube 経由が前提。
- Delta（AGPL-3.0）/ Manic EMU（AGPL-3.0）のコード流用は全体を AGPL 化するため、参考に読むだけにする。
- Provenance 本体はコアの XCFramework 化・JIT 要否分類など運用知見の参考になる。
- iOS では署名されていない dylib を後から読み込めないため、全コアはアプリバンドルに同梱して一緒に署名する。静的リンク全部入りは `retro_*` シンボル衝突のため、コアごとに framework 分離する。

## セーブ形式

| 機種 | 形式 | インポート時の注意 |
|---|---|---|
| FC/SFC/GB/GBC/VB | .srm（生SRAM） | 他エミュの .sav と中身は概ね互換・リネーム可。GB RTCは .rtc 併記 |
| GBA | .sav / .srm | 生セーブ、リネーム互換 |
| N64 | libretro版は結合 .srm（296,960バイト固定） | .eep/.sra/.fla/.mpk 分離形式からの変換が必要 |
| DS | .sav / .dsv（libretro版 .srm と中身同一） | DSiWare は .public.sav 等 |
| 3DS | sdmc/NAND ディレクトリ構造（タイトルID配下 savedata） | フォルダ単位コピー |
| GC | .gci（フォルダ方式、リージョン一致必須）/ .raw（カードイメージ） | Dolphin 形式 |
| Wii | .bin（SD経由）/ NANDツリー | BootMii nand.bin 全体取り込みも可 |
| Wii U | mlc01/usr/save/<タイトルID>/ フォルダ構造 | Cemu形式。wuaは鍵不要、wud/wuxは自分のkeys.txt必須（任意配置UIのみ） |

ステートセーブは全機種ともコア・バージョン依存で互換を約束しない（自アプリ内形式として扱う）。

BIOS/key は同梱しない。GC IPL・Wii NAND/keys は任意（無くても起動可）。DS DSiモードや 3DS 暗号化形式など、必要な場合のみ「任意ファイル配置 UI」で受け付ける。

## ライセンス方針

- Ninemu 本体は最初から **GPL-3.0-or-later** で公開する。GPL コアを取り込んで配布する時点で対応ソース提供義務が発生し、dylib 分離でも同一アプリ配布では全体が GPL 条件を満たす必要があるのが一般的解釈のため。
- Snes9x（非商用限定）は混ぜない。AGPL コード（Delta/Manic/StikDebug）は写さない。
- mGBA（MPL-2.0）はファイル単位コピーレフトで扱いやすい。
- 未確認: GPL-2.0 表記コア各々の「or-later」可否。本文精査のうえ、GPL-3.0 コアとの同一バイナリ可否を最終判断する。
- StikJIT（MPL-2.0）同梱 JS の権利表示は組み込み時に実ファイルで確認する。

## Wii U（後段フェーズ・調査中）

対象範囲はファミコン〜Wii U。ただし Wii U は後段フェーズで、現時点では対応済みではない。コア候補は 77emul/77U-BETA を筆頭に、MeloCafe・EspressU・MuffinEMU 等の Cemu 系（MPL-2.0、Metal）。同じ JIT 層に Cemu 系コアを接続する形を想定し、ライセンス・iOS層・メモリ要件（iPad Pro M5 512GB は RAM 12GB）・JIT要否を調査してから統合判断する。

調査結果・候補比較・統合計画は docs/wiiu.md（2026-12-25）。第一候補は77U-BETAのCemuコア部分（AGPLスクリプト除外）、対抗MuffinEMU。JIT実質必須級、M5 12GBでもメモリ上限とJITが律速で実機未確認。

## 最初のコア選定（0.3.0、2026-12-25）: Gambatte（GB/GBC）

GB/GBC（gambatte-libretro）とGBA（mGBA）を実コードで比較し、**Gambatteを先に接続**した。

| 観点 | gambatte-libretro | mGBA |
|---|---|---|
| ライセンス | GPL-2.0（COPYING・ソースヘッダで確認。「or later」表記なし＝GPL-2.0-onlyと読める） | MPL-2.0（ファイル単位コピーレフトで扱いやすい） |
| iOS arm64ビルド | `Makefile.libretro` に `platform=ios-arm64` ターゲットが実在し、1コマンドでdylibが作れる | libretro版はCMake（`BUILD_LIBRETRO`）でiOS用ツールチェイン指定が必要。公式iOSポートは無く、依存（libpng等）の切り分けも要る |
| サイズ | ソース約7MB、コア単体で完結 | ソース約97MB（Qt/SDL等含む） |
| アダプタ再利用 | libretro API。同じアダプタをFC/SFC/VB/N64等へそのまま使える | libretro版なら同じく再利用可。ネイティブAPIはGBA専用 |
| テスト容易性 | 自作テストROMが小さく書け、ヘッドレス検証しやすい | 同様に可能だが、まずビルド経路の確立が先 |

判断: ライセンス面はmGBAが有利だが、最初の1本は「framework同梱＋dlopen＋libretroアダプタ」という土台そのものの確立が目的で、ビルドが確実なGambatteが適する。mGBAは次のGBA接続で扱う（CMake iOSビルドの検証から）。

ライセンス上の扱い:
- Gambatteは静的リンクせず、独立framework（`GambatteCore.framework`）として同梱しdlopenで読む。framework内にGPL-2.0全文（COPYING）を同梱。
- コアのソースは上流 https://github.com/libretro/gambatte-libretro のpinコミット `5ab5012179b54dd2f8c142f324d3e714c98cecac` で特定できる（`ios/Cores/build_gambatte.sh`）。
- GPL-2.0-onlyコアとGPL-3.0-or-later本体の同一アプリ配布可否は未確定の論点として残る（上記「未確認」参照）。framework分離はその緩和策であり、最終判断は本文精査後に行う。

## 0.3.0で接続した範囲（Gambatte）

- `ios/Ninemu/LibretroCore.swift`: libretro共通アダプタ。dlopen/dlsym、環境コールバック（ピクセル形式・システム/セーブディレクトリ・言語等）、映像RGB565/XRGB8888/0RGB1555→RGBA変換、音声（AVAudioEngine）、入力（RetroPad写像＋ビットマスク）、SRAM/RTC読み書き（.srm/.rtc）、ステート（serialize/unserialize）、チート（retro_cheat_set）、倍速（フレーム複数実行、倍速時は音声破棄）。
- `ios/Ninemu/EmulatorView.swift`: Metalテクスチャ表示（ニアレスト）、Joy-Con実入力（キーマッピング適用）＋タッチボタン合算、一時停止・倍速・ステート・リセット。
- 未接続（グレーアウト/理由明記）: 巻き戻し（ステート履歴方式で後段）、コアオプションUI（既定値で動作）、リンクプレイ、RetroAchievements、フレーム補間。
- 制約: libretroコールバックがコンテキストを持たないため同時実行コアは1つまで。
- 検証: CIでmacOS向けコアをビルドし、自作テストROM（`tools/make_test_rom.py`、任天堂素材なし）を `tools/libretro_harness.c` で300フレーム実行。160x144映像・音声サンプル・serializeサイズを assert する。実機（iPad）での起動・表示・入力・音声は未確認。

## 0.4.0で追加（FC/SFC/VB、2026-12-25調査）

- FC: libretro-fceumm `ea78c5461c516fd35a4e107175b8028faf48663d`。`make -f Makefile.libretro platform=ios-arm64` → `fceumm_libretro_ios.dylib`。GPL-2.0-or-later（ヘッダ確認）。FDSはBIOS `disksys.rom` が必要（任意配置、Documents/System）。FDSのSAVE_RAMはディスクイメージ全体のため、セーブファイル拡張子を `.fds` に分離した。
- SFC: libretro/bsnes `63ee22f7af8f5d1ada295c2c98fd7bf261fa62a7`。ルートMakefile `make platform=ios-arm64` → `bsnes_libretro_ios.dylib`。**GPL-3.0-only**。セーブRAMはメモリ経由で返さず、コアがsaveディレクトリの `<ROM名>.srm` を直接読み書きする（インポートはロード前に配置する形で対応）。
- VB: beetle-vb-libretro `3d8052cfee21bf3987545edc684c37f150155d4f`。`make platform=ios-arm64` → `mednafen_vb_libretro_ios.dylib`。GPL-2.0-or-later。
- GBA: mGBAはMakefile.libretroが無くCMake（BUILD_LIBRETRO=ON、LIBMGBA_ONLY=ON）のiOSビルド検証が前提。次の段階で扱う。
