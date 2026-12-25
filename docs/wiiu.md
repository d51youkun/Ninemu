# Wii U 対応 調査と統合計画

調査日: 2026-12-25。洋平指示「WiiUも入れて作って」で対象範囲は FC〜WiiU。
Wii U は後段フェーズ（軽い機種→N64/DS→GC/Wii→3DS の後）。**現時点で Ninemu で Wii U ゲームは動かない。**
GitHub API・各リポ README/BUILD.md で裏取りした事実と、推測・未確認を分けて書く。

## 候補比較（事実）

| 候補 | 実体 | ライセンス | 対象OS | JIT | 最終push | 備考 |
|---|---|---|---|---|---|---|
| 77emul/77U-BETA | Cemu fork、Metal描画、C++主体（Swift/ObjC++のiOS層） | 本体 MPL-2.0。ただし同梱StikJITスクリプトは AGPL-3.0 で、バイナリ配布は全体 AGPL-3.0 とREADME明記 | iOS/iPadOS **26+**（deployment target 26.0） | 既定インタプリタ、JITはペアリングファイル＋LocalDevVPN（内蔵StikJIT方式） | 2026-11-23、v0.1.0-beta.3（IPA約30MB） | RAM 8GB推奨。TV/GamePadレイアウト、外部表示、グラフィックパック、Pretendo対応を主張 |
| Amar-D3V/EspressU-Emu | Cemu＋Metal、内蔵JIT、フレーム生成 | MPL-2.0 | iOS/iPadOS **17.4+** | 内蔵JIT（ペアリングファイル＋LocalDevVPN）。JITなしは「much slower interpreter」 | 2026-12-12 | メモリ上限引き上げ必須（無いと大半のゲームがOOM）。wua/wux/wud/rpx＋展開フォルダ、更新/DLC取込 |
| MuffinEMU/Muffin-EMU | Cemu系コア＋SwiftUI、Metal、実測GamePad画面 | MPL-2.0 | iOS 15+表記（要精査） | 「JIT where iOS allows it」 | 2026-12-24（候補中最活発） | SideStore/AltStore/LiveContainer向けソース配布、nightlyあり |
| MeloCafe | 上記Muffin系の源流とされるCemuコア | MPL-2.0（fork確認） | — | — | 本家リポは検索で特定できず（forkのみ確認） | 単体採用は情報不足 |
| cemu-project/Cemu（上流） | デスクトップ版本体 | MPL-2.0 | iOS公式ビルドなし | PPC→x86_64/ARM64 recompiler | 活発 | iOS層・Metalは上記forkの仕事 |

共通点: 全候補 Cemu 系・MPL-2.0・Metal。ゲーム形式は wua（鍵不要）/ wud・wux（自分の keys.txt 必須）/ rpx・展開フォルダ。ファームウェア・鍵・ゲームは同梱なし。

## 採用判断

**第一候補: 77U-BETA の Cemu コア部分（AGPLスクリプトを除く）**。理由: iOS 26 ターゲットで M5/iPadOS 27 世代に合い、TV+GamePad・グラフィックパック・Pretendo まで実装主張があり、BUILD.md が具体的（CMake＋vcpkg＋Xcode 26、idevice連携まで手順化）。
**対抗: MuffinEMU**（更新が最も新しい）。統合着手時に両者のコア分離のしやすさ（アプリ層とコア層の境界）を実コードで比較して最終決定する。
EspressU は 17.4+ 対応が強みだが、Ninemu は M5/iOS 26+ 前提なので優先度は下げる。ただし内蔵JIT・メモリ上限まわりの知見は参考にする。

### ライセンス（重要）

- Cemu 本体 MPL-2.0 はファイル単位コピーレフト。Ninemu 本体 GPL-3.0-or-later との組み合わせは、MPL-2.0 の GPL 互換条項（Secondary License）により一般に可能。ただし改変した MPL ファイルのソース公開義務は残る。
- **77U 同梱の StikJIT スクリプト（AGPL-3.0）は取り込まない。** 取り込むと Ninemu 全体が AGPL 化する（Delta/Manic と同じ線引き）。JIT は Ninemu 既存の JIT 層（StikDebug連携／内蔵JIT）で賄う。
- idevice（MIT/Apache系、要実ファイル確認）等の依存は組み込み時に個別確認。

## 統合方法

1. **コア分離**: Cemu コアを `PVlibCemu.xcframework` 相当の別 framework として同梱署名（iCube の PVlibDolphin 方式と同型）。静的リンク全部入りはシンボル衝突とビルド時間のため避ける。CI は macos ランナーで CMake＋vcpkg ビルド（初回は依存ビルドで長時間化する見込み。キャッシュ必須、大きい成果物は artifact に置かない）。
2. **EmulatorCore 接続**: 既存プロトコルに WiiU コアを登録。能力マトリクス（capabilities.md）で未対応機能はグレーアウト＋理由表示。
3. **GamePad 2画面**: iPad 1画面に TV（上・大）＋GamePad（下・小）の分割レイアウトを既定とし、切替（TVのみ／GamePadのみ／入れ替え／PiP）を用意。外部ディスプレイ/AirPlay 時は TV を外部、iPad 画面を GamePad 専用にする（77U の外部表示主張と同方向）。タッチは GamePad タッチとして送る。ポインター=タッチの既存方針と整合。
4. **Joy-Con 割り当て**: Wii U Proコントローラー相当を既定（左スティック/右スティック、A/B/X/Y、L/R/ZL/ZR、＋/−、十字キー）。GamePad 固有（ジャイロ、NFC、マイク、カメラ）は後段。振る動作は Wii リモコン互換タイトル向けに既存シェイク（ZR）を流用。分割接続時は L=1P/R=2P の Proコン相当として扱う。
5. **セーブインポート**: Cemu 形式 `mlc01/usr/save/<タイトルID>/` 配下（user/common）をフォルダ単位で取り込み・エクスポート。実機ダンプのセーブも同構造に変換して配置。ステートセーブ互換は約束しない（他機種と同じ）。
6. **鍵・ファイル**: keys.txt 等はユーザーが任意配置する UI で受け付けるのみ。同梱・入手方法の案内はしない。wua 形式は鍵不要で取り込み可。

## M5 512GB（RAM 12GB）での現実的な見込み（推測・未実測）

- 77U の推奨 RAM 8GB に対し M5 512GB は 12GB で条件は満たす。ただし iOS のアプリメモリ上限（entitlement なしでは数GB級）が律速で、EspressU が「メモリ上限引き上げ必須」と明記する通り、**署名方法・entitlement 次第で起動可否が変わる**。AppNext ゲスト時の上限は未確認。
- **JIT は実質必須級**。全候補が「JITなし=低速インタプリタ」と明記。インタプリタで実用になるのは軽いタイトル・2D中心と見るのが正直なところ。Ninemu の JIT 層（StikDebug／内蔵／AppNext）が Wii U コアの recompiler メモリ要求（TXM 認可サイズ）を満たせるかは統合時の実測事項。
- 解像度は 720p ネイティブ〜1080p が現実的上限の見込み。4K アップスケーリングは軽いタイトル限定。120fps はフレーム生成併用でも重いタイトルでは厳しい。
- 実機で動くとは主張しない。統合後、洋平の実機（JIT有効状態・メモリ上限）で測ってから対応表を確定する。

## 統合手順（後段フェーズ）

1. 77U と MuffinEMU のコア境界・ビルド再現性を実コードで比較し採用を確定（AGPL 部分の切り分け含む）。
2. コアを framework 化して CI でビルドが通る状態にする（ゲーム起動なしでよい）。
3. EmulatorCore 登録＋GamePad レイアウト＋Joy-Con Proコン割り当て＋セーブ取込。
4. JIT 層接続（TXM 認可・メモリ上限の実測）。
5. 実機確認（洋平）→ 能力マトリクス確定。

## 残課題・未確認

- 77U/MuffinEMU の実機性能・互換性（主張の裏取りは未了）。
- AGPL スクリプトを除いた場合の 77U コアのビルド可否。
- AppNext ゲストでのメモリ上限と JIT 伝達。
- Pretendo（オンライン代替）の Ninemu への組み込み可否・規約。
- グラフィックパック配布物のライセンス確認。
