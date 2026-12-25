# Ninemu 機種別到達表

更新: 2026-12-26（0.11.0時点）。「CI成功」と「実機で動く」は別物。
実機確認はすべて洋平のiPad Pro M5 512GB待ち。

| 機種 | コア | 状態 | 備考 |
|---|---|---|---|
| FC | FCEUmm（libretro） | ビルドのみ（CI成功 run 51794915209） | 0.4.0でframework同梱。FDSはBIOS（disksys.rom）任意配置が必要、セーブは.fds分離 |
| SFC | bsnes（libretro） | ビルドのみ（CI成功 run 51794915209） | 0.4.0で同梱。セーブはコアがsaveディレクトリへ直接読み書き（.srm配置でインポート） |
| GB/GBC | Gambatte（libretro） | ビルド+ヘッドレス検証 | 0.3.0。CIで自作テストROM300フレーム実行（映像160x144・音声・ステート）。実機未確認 |
| GBA | mGBA | ビルドのみ（CI成功 run 51794915209） | 0.5.0でCMake iOSビルド同梱。AUTODETECT時はセーブ128KiB返却に注意 |
| N64 | Mupen64Plus-Next（libretro） | ビルドのみ（CI成功 run 51794915209） | 0.6.0で同梱。ParaLLEl系は無効化し、angrylion（ソフトウェア描画）+HLE RSP+cached_interpreterを既定コアオプションに設定。同梱zlibは新SDKで壊れるためシステムzlib使用。実機要確認 |
| DS | melonDS（libretro版） | ビルドのみ（CI成功 run 51794915209） | 0.6.0で同梱。旧libretro版（melonDS 0.9.3ベース）。ソフトウェア描画既定、タッチはポインター転送対応済み。後継melonDS DS（JesseTG）への移行が次課題（FetchContentのSHA固定が必要） |
| 3DS | Azahar（libretro版2127.1.1） | 0.10.0公開済み（本体CI run 51840165401、タグCI run 51841278116、IPA 26,192,935バイト） | 実行ブリッジ接続: 公式オプション準拠でSoftware描画既定・CPU JIT無効（FastInterp経路）・2画面Default Top-Bottom・タッチ=ポインター転送・Cスティック=右スティック・need_fullpath/大容量ROMはパス渡し・復号済み形式のみ（CIA不可、失敗時理由表示）。HWレンダリング/Vulkan受け口は未実装。実機未確認 |
| GC/Wii | iCube（Dolphin fork、pin 214704ea48） | 0.9.0公開済み（ブリッジCI run 51832831389、本体CI run 51835426283、タグCI run 51837832763、IPA 26,190,229バイト） | DolphinBridge.framework（iCube EmulationCoordinator/DolphinCoreServiceの最小ブート経路移植、GPL-2.0-or-later）をpin内部ヘッダでコンパイルしDolphinCoreへリンク成功。Data/Sysをバンドル内Sys/へ配置、CAMetalLayer提示、Cached Interpreter既定+NEON頂点ローダー、JIT認可時はJIT64（TXM未認可ではbrkを踏まずインタプリタfallback）、WBFSはBootParameters::GenerateFromFile経路、Joy-Con/振るZR/ポインター=タッチはTouchscreenデバイス（GC id0/Wii id4）+Touchscreen.iniプロファイル経由。実機未確認（起動・映像・音声・入力・速度）。次手: 本体IPA CI成功後に公開し実機確認、TXMハンドシェイクはStikDebug接続確実化が課題 |
| Wii U | 77U-BETA（Cemuコア、AGPLスクリプト除外） | 0.11.0公開済み（本体CI run 51852054916、タグCI run 51855723388、IPA 33,777,923バイト、CemuCore 23,114,376バイト同梱・AGPLスクリプト不在をCI検証） | iOS 26+のみdlopen（26未満は理由表示）、TV大+GamePad小・切替（TVのみ/GamePadのみ/入れ替え/PiP）、タッチ=GamePad、Joy-Con=Wii U Proコン相当（TouchInputビット変換）、振るZR=GamePadモーション合成、セーブはDocuments/mlc01→Saves/wiiU/mlc01リンクでCemu形式フォルダ取込、JIT判定接続（無効時はインタプリタ）、失敗時理由表示。実機未確認。docs/wiiu.md参照 |
| VB | Beetle VB（libretro） | ビルドのみ（CI成功 run 51794915209） | 0.4.0で同梱 |

凡例: 動く（実機確認済み）/ ビルド+ヘッドレス検証 / ビルドのみ / 未着手+理由。
