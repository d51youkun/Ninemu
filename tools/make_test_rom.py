#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Ninemu 自作テストROM（GB/DMG）生成。

任天堂の素材・コードは一切含まない自前コード。
画面全体を濃い色で塗り、音声チャンネル1を鳴らして無限ループするだけ。
CIのヘッドレス実行で「映像フレームが出る・単色でない・音声が出る」を
確認するためのもの。

使い方: make_test_rom.py <出力.gb>
"""
import sys

rom = bytearray(0x8000)  # 32KB

# エントリポイント 0x100: nop; jp 0x150
rom[0x100:0x104] = bytes([0x00, 0xC3, 0x50, 0x01])
# ロゴ領域 0x104-0x133 はゼロのまま（ブートROMなしで起動するコア向け。
# 実機ブートROMのロゴ照合は通らないが、素材を複製しないため意図的に空）

title = b"NINEMU TEST"
rom[0x134:0x134 + len(title)] = title
rom[0x143] = 0x00   # CGB非対応（DMG）
rom[0x147] = 0x00   # カートリッジタイプ: ROMのみ
rom[0x148] = 0x00   # ROMサイズ 32KB
rom[0x149] = 0x00   # RAMなし

code = bytes([
    0xF3,                    # di
    0x31, 0xFE, 0xFF,        # ld sp,$FFFE
    # LCDオフ
    0x3E, 0x00,              # ld a,$00
    0xE0, 0x40,              # ldh ($40),a   ; LCDC
    # タイル0を全ピクセル色3で埋める（16バイト $FF）
    0x3E, 0xFF,              # ld a,$FF
    0x21, 0x00, 0x80,        # ld hl,$8000
    0x06, 0x10,              # ld b,$10
    0x22,                    # loop: ld (hl+),a
    0x05,                    # dec b
    0x20, 0xFC,              # jr nz,loop
    # タイルマップ $9800 全面をタイル0に（32x32=1024バイト）
    0x3E, 0x00,              # ld a,$00
    0x21, 0x00, 0x98,        # ld hl,$9800
    0x01, 0x00, 0x04,        # ld bc,$0400
    0x22,                    # loop2: ld (hl+),a
    0x0B,                    # dec bc
    0x78,                    # ld a,b
    0xB1,                    # or c
    0x28, 0x03,              # jr z,done
    0xAF,                    # xor a（タイル番号0に戻す）
    0x18, 0xF7,              # jr loop2
    # パレット: 色3=明るいグレー（非ゼロ画素で検証）
    0x3E, 0x40,              # ld a,$E4
    0xE0, 0x47,              # ldh ($47),a   ; BGP
    # 音声: NR52=ON, NR50/NR51, CH1を鳴らす
    0x3E, 0x80, 0xE0, 0x26,  # NR52
    0x3E, 0x77, 0xE0, 0x24,  # NR50
    0x3E, 0x11, 0xE0, 0x25,  # NR51
    0x3E, 0x00, 0xE0, 0x10,  # NR10
    0x3E, 0x80, 0xE0, 0x11,  # NR11 duty50%
    0x3E, 0xF0, 0xE0, 0x12,  # NR12 音量15
    0x3E, 0x00, 0xE0, 0x13,  # NR13
    0x3E, 0x87, 0xE0, 0x14,  # NR14 trigger
    # LCDオン（BG有効、タイルデータ$8000、タイルマップ$9800）
    0x3E, 0x91,              # ld a,$91
    0xE0, 0x40,              # ldh ($40),a
    0x18, 0xFE,              # jr $（無限ループ）
])
rom[0x150:0x150 + len(code)] = code

# ヘッダチェックサム 0x14D
chk = 0
for i in range(0x134, 0x14D):
    chk = (chk - rom[i] - 1) & 0xFF
rom[0x14D] = chk
# グローバルチェックサム 0x14E-0x14F
total = (sum(rom) - rom[0x14E] - rom[0x14F]) & 0xFFFF
rom[0x14E] = (total >> 8) & 0xFF
rom[0x14F] = total & 0xFF

out = sys.argv[1] if len(sys.argv) > 1 else "ninemu-test.gb"
with open(out, "wb") as f:
    f.write(rom)
print(f"wrote {out} ({len(rom)} bytes)")
