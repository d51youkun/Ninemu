# Ninemu 機種別到達表

更新: 2026-12-25（0.8.1時点）。「CI成功」と「実機で動く」は別物。
実機確認はすべて洋平のiPad Pro M5 512GB待ち。

| 機種 | コア | 状態 | 備考 |
|---|---|---|---|
| FC | FCEUmm（libretro） | ビルドのみ（CI成功 run 51794915209） | 0.4.0でframework同梱。FDSはBIOS（disksys.rom）任意配置が必要、セーブは.fds分離 |
| SFC | bsnes（libretro） | ビルドのみ（CI成功 run 51794915209） | 0.4.0で同梱。セーブはコアがsaveディレクトリへ直接読み書き（.srm配置でインポート） |
| GB/GBC | Gambatte（libretro） | ビルド+ヘッドレス検証 | 0.3.0。CIで自作テストROM300フレーム実行（映像160x144・音声・ステート）。実機未確認 |
| GBA | mGBA | ビルドのみ（CI成功 run 51794915209） | 0.5.0でCMake iOSビルド同梱。AUTODETECT時はセーブ128KiB返却に注意 |
| N64 | Mupen64Plus-Next（libretro） | ビルドのみ（CI成功 run 51794915209） | 0.6.0で同梱。ParaLLEl系は無効化し、angrylion（ソフトウェア描画）+HLE RSP+cached_interpreterを既定コアオプションに設定。同梱zlibは新SDKで壊れるためシステムzlib使用。実機要確認 |
| DS | melonDS（libretro版） | ビルドのみ（CI成功 run 51794915209） | 0.6.0で同梱。旧libretro版（melonDS 0.9.3ベース）。ソフトウェア描画既定、タッチはポインター転送対応済み。後継melonDS DS（JesseTG）への移行が次課題（FetchContentのSHA固定が必要） |
| 3DS | Azahar（libretro版2127.1.1） | ビルドのみ（CI成功 run 51796327668、約15分） | 公式libretroフロントエンドをkeyblob OFFでソースビルドしframework同梱。ソフトウェア描画+FastInterp既定（HWレンダリング/Vulkan受け口は未実装）。復号済み形式のみ。実機未確認 |
| GC/Wii | iCube（Dolphin fork、pin a7f3729b） | ビルドのみ（CI成功 run 51808182225、約16分） | 公式pin済みPVlibDolphin.xcframework（dolphin-core-214704ea48、SHA検証）のiOSスライス（26MB）をDolphinCore.framework同梱。実行ブリッジ未接続のため起動不可、UIは準備中表示。次手: iCube Common/Emulation（EmulationCoordinator等、GPL-2.0-or-later）を移植しDolphin内部ヘッダに対してブリッジをコンパイル、Data/Sys配置、CAMetalLayer提示、Cached Interpreter既定+TXM JIT接続。WBFSはWiiとして登録・進捗表示付き取り込み対応済み（0.8.1）。振る=ZR・ポインター=タッチ入力層は準備済み。実機未確認 |
| Wii U | 77U-BETA（Cemuコア、AGPLスクリプト除外） | 未着手（ビルドスクリプト準備済み） | ios/Cores/build_cemu.shにAGPL切り分け（StikJIT削除・JIT appex/Swift UI除外・SHARED化）パッチ実装済み、CI未実行。vcpkg初回40〜90分見込みのため専用ジョブで回す。docs/wiiu.md参照 |
| VB | Beetle VB（libretro） | ビルドのみ（CI成功 run 51794915209） | 0.4.0で同梱 |

凡例: 動く（実機確認済み）/ ビルド+ヘッドレス検証 / ビルドのみ / 未着手+理由。
