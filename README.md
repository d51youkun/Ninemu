# Ninemu

ファミリーコンピュータから Wii U までを、1つのアプリで動かす iPad 向けエミュレータです（iPad Pro M5 向け最適化）。

ソース: https://github.com/d51youkun/Ninemu

- 対応機種（予定）: ファミコン / スーパーファミコン / ゲームボーイ / ゲームボーイカラー / ゲームボーイアドバンス / NINTENDO 64 / ニンテンドーDS / ニンテンドー3DS / ゲームキューブ / Wii / Wii U（iOS 26以降のみ） / バーチャルボーイ
- ホーム画面は Wii U ホーム画面風（アイコングリッド＋下部メニューバー＋時計、青基調、Liquid Glass）。Wii風チャンネル / 3DS風 / DS風 / GC風テーマにも切り替えられます
- ゲーム1本ごとにアイコンが並び、タップで起動画面（はじめる）、長押しでセーブ取り込み・削除
- ROM とセーブデータの取り込みに対応（ファイルアプリからも配置可能）
- JIT: 内蔵JIT（準備中）/ StikDebug からの有効化 / AppNext の JIT 有効化に対応。JIT が無くても軽い機種はそのまま動きます
- 対象・最適化基準: **iPad Pro M5 512GB**（RAM 12GB、120Hz ProMotion、Metal）。画質・解像度・JIT等の既定値はこの端末で最大限速く動く前提で設定しています（内部解像度・アップスケーリング既定2倍＋適応解像度、120Hz表示既定ON）
- 操作: **Joy-Con L/R 前提**。分割接続に対応: (1) L+R両手持ち（R=リモコン側で振る=ZR。ヌンチャク等の拡張割り当ては後で決める）、(2) L単体・R単体を別プレイヤーにする横持ち分割（2P対戦）、(3) ペア合体の通常モード。Proコン・タッチは予備。キーマッピングで自由に割り当て可能（吹く・蓋の開閉なども）

ゲームファイルやセーブデータは含まれていません。自分で用意したファイルを取り込んで使ってください。

## 状態

0.11.0。FC〜DS・3DS（Azahar）・GC/Wii（iCube/Dolphin）・Wii U（77U Cemu、AGPLスクリプト除外、iOS 26以降のみdlopen、TV+GamePad 2画面）までコア同梱・実行ブリッジ接続済みです（GB/GBC以外は実機未確認、CIビルド成功と実機動作は別物）。段階計画は [docs/architecture.md](docs/architecture.md)、コア候補は [docs/cores.md](docs/cores.md) を参照してください。

## ビルド

GitHub Actions（macos-26、iOS 26 SDK）で未署名 IPA をビルドします。アプリ自体は iOS 17.0 以降で動作し、Liquid Glass は iOS 26 で有効になります。

```sh
bash ios/build_ipa.sh build
```

## ライセンス

Ninemu 本体は GPL-3.0-or-later です。組み込む各コアのライセンスは [docs/cores.md](docs/cores.md) にまとめ、実装時にアプリ内にも表記します。

Ninemu は任天堂株式会社とは関係ありません。商標・ロゴ・音源素材は使用していません（メニュー音は自作シンセ音で、自分の音源に差し替え可能です）。
