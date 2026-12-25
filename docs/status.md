# Ninemu 機種別到達表

更新: 2026-12-25（0.6.0時点）。「CI成功」と「実機で動く」は別物。
実機確認はすべて洋平のiPad Pro M5 512GB待ち。

| 機種 | コア | 状態 | 備考 |
|---|---|---|---|
| FC | FCEUmm（libretro） | ビルドのみ（CI確認待ち） | 0.4.0でframework同梱。FDSはBIOS（disksys.rom）任意配置が必要、セーブは.fds分離 |
| SFC | bsnes（libretro） | ビルドのみ（CI確認待ち） | 0.4.0で同梱。セーブはコアがsaveディレクトリへ直接読み書き（.srm配置でインポート） |
| GB/GBC | Gambatte（libretro） | ビルド+ヘッドレス検証 | 0.3.0。CIで自作テストROM300フレーム実行（映像160x144・音声・ステート）。実機未確認 |
| GBA | mGBA | ビルドのみ（CI確認待ち） | 0.5.0でCMake iOSビルド同梱。AUTODETECT時はセーブ128KiB返却に注意 |
| N64 | Mupen64Plus-Next（libretro） | ビルドのみ（CI確認待ち） | 0.6.0で同梱。ios-arm64はGLES3/parallel-RDP構成のためHWレンダリング経路が要る可能性あり（現アダプタはソフトウェア映像のみ、angrylion設定で回避できるか実機要確認） |
| DS | melonDS（libretro版） | ビルドのみ（CI確認待ち） | 0.6.0で同梱。ソフトウェア描画既定、タッチはポインター転送対応済み。2画面レイアウトはコアオプション既定 |
| 3DS | Azahar | 未着手 | ネイティブ統合、調査中 |
| GC/Wii | iCube（Dolphin fork） | 未着手 | xcframework方式、調査中 |
| Wii U | 77U-BETA（Cemuコア、AGPLスクリプト除外） | 未着手 | 洋平確定。JIT自前層、docs/wiiu.md |
| VB | Beetle VB（libretro） | ビルドのみ（CI確認待ち） | 0.4.0で同梱 |

凡例: 動く（実機確認済み）/ ビルド+ヘッドレス検証 / ビルドのみ / 未着手+理由。
