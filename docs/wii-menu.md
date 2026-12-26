# Wiiメニュー / Mii / Joy-Con 2

## Wiiメニュー（同梱しない・自分で置く方式）
Wiiメニュー自体は任天堂のシステムソフトウェアのためIPAに同梱・再配布しない。
自分のWiiメニューのWADを「ゲーム」フォルダに置くとWiiタイトルとして
ライブラリに表示され起動できる。

- Dolphinのユーザーデータ（NAND含む）は `Documents/DolphinUser` を
  全Wii/GCゲームで共有する（ゲーム別フォルダ `セーブ/<ゲーム名>/DolphinUser`
  は共有実体へのリンク）。似顔絵チャンネルで作ったMiiは共有NANDに入り、
  MKWiiDX等のゲーム側からも見える形。
- 未配置時はWiiメニュー/Miiは使えない。WADの入手方法は扱わない。

## Joy-Con 2（次版課題）
Joy-Con 2はiOS標準GameControllerに出ず任天堂独自BLEプロトコルのため、
CoreBluetoothでスキャン→接続→入力レポート解析の自前実装が必要。
先行例（nxnative）は起動ごとにシンクロボタン長押しで接続する方式。
通常Joy-Conのクラシックコントローラ認識を優先し、Joy-Con 2は次版で扱う。

## 共有Mii
- 正は共有NANDの `DolphinUser/Wii/shared2/menu/FaceLib/RFL_DB.dat`。
  全Wiiゲームが同じDolphinUserを見るため、似顔絵チャンネルで作ったMiiは
  全部のゲームで使い回せる。
- ゲーム別セーブ（`セーブ/<ゲーム名>/` 配下）に `RFL_DB.dat` が見つかったら
  Wiiゲーム起動時に共有側へ取り込む。共有側に既にある場合は上書きせず、
  取り込み元を `DolphinUser/MiiImport/<ゲーム名>/` に保管する（消さない）。
- WiiU/3DSのMiiは形式・保存場所が別（WiiUはmlc01内、3DSはextdata内）で
  WiiのRFL_DBとは互換でないため、相互変換は未対応。各自の共有置き場
  （mlc01 / 3DSセーブ）内での共有のみ。

## Wiiセーブ実ファイルの置き方（MKWii実例）
`rksys.dat` / `banner.bin` / `wc24dl.vff` / `wc24scr.vff` を
「セーブ/<ゲーム名>/」に置いてゲームを起動すると、共有NANDの
`DolphinUser/Wii/title/00010000/<タイトルID下位>/data/` へ自動配置され
そのまま読める（タイトルIDはディスクIDから自動判定。既存は .bak 退避）。
rksys.dat内のMiiはMKWii内で使える。共有Mii（RFL_DB.dat）への抽出変換は
形式解析が必要なため未対応で、他ゲーム共有は似顔絵チャンネル側の
RFL_DB.dat経由になる。
