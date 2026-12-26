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
