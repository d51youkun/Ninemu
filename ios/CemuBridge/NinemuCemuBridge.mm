// SPDX-License-Identifier: GPL-3.0-or-later
// Ninemu自前ブリッジ: HeavyCore C ABI -> 77U CemuBridge_* (MPL-2.0) 変換層。
// AGPLのStikJITスクリプト/ヘルパーは含まない。JITはNinemu側判定
// (jit_available) を受け取り、無効時はインタプリタ経路へ落とす。
#import <Foundation/Foundation.h>
#import <QuartzCore/CAMetalLayer.h>
#include <cstdint>
#include <cstring>
#include <cmath>
#include <string>
#include "CemuBridge.h"

namespace {
struct NinemuCemu {
    std::string error;
    uint64_t buttons = 0;
    float lx = 0, ly = 0, rx = 0, ry = 0;
    bool started = false;
    bool jit = false;
    int layout = 0; // 0 TV+GamePad 1 TV 2 GamePad 3 入れ替え 4 PiP
};
bool g_initialized = false;

void pushInput(NinemuCemu* c) {
    CemuBridge_UpdateTouchInput(c->buttons, c->lx, c->ly, c->rx, c->ry);
}
// EmuButton.allCases順: up down left right a b x y l r zl zr start select cUp...
// -> 77U TouchButtonビット (AppleGCController既定配置)
int bitIndex(int button) {
    switch (button) {
        case 0: return 11;  // up
        case 1: return 12;  // down
        case 2: return 13;  // left
        case 3: return 14;  // right
        case 4: return 1;   // a
        case 5: return 0;   // b
        case 6: return 3;   // x
        case 7: return 2;   // y
        case 8: return 9;   // l
        case 9: return 10;  // r
        case 10: return 32; // zl
        case 11: return 33; // zr
        case 12: return 6;  // start = +
        case 13: return 4;  // select = -
        default: return -1;
    }
}
bool hasSuffixCI(const std::string& s, const char* suffix) {
    size_t n = strlen(suffix);
    if (s.size() < n) return false;
    return strcasecmp(s.c_str() + s.size() - n, suffix) == 0;
}
} // namespace

extern "C" {

void* ninemu_heavy_create(int console_id) {
    if (console_id != 3) return nullptr; // Wii Uのみ
    return new NinemuCemu();
}

int ninemu_heavy_load(void* core, const char* rom_path, const char* save_dir,
                      int jit_available, void* metal_layer,
                      float width, float height, float /*scale*/) {
    auto* c = static_cast<NinemuCemu*>(core);
    if (!c || !rom_path) return 1;
    @autoreleasepool {
        NSString* path = [NSString stringWithUTF8String:rom_path];
        BOOL isDir = NO;
        if (![[NSFileManager defaultManager] fileExistsAtPath:path isDirectory:&isDir]) {
            c->error = "ゲームファイルが見つかりません。取り込み直してください。";
            return 2;
        }
        std::string p(rom_path);
        bool okExt = isDir || hasSuffixCI(p, ".wua") || hasSuffixCI(p, ".wud") ||
                     hasSuffixCI(p, ".wux") || hasSuffixCI(p, ".rpx");
        if (!okExt) {
            c->error = "Wii U形式ではありません（.wua / .wud / .wux / .rpx / 展開フォルダ）。";
            return 3;
        }
        if (!metal_layer) {
            c->error = "表示レイヤーが未接続です。画面を開き直してください。";
            return 4;
        }
        if (!g_initialized) {
            if (!CemuBridge_Initialize()) {
                c->error = "Cemuコアの初期化に失敗しました。";
                return 5;
            }
            g_initialized = true;
        }
        // セーブ: CemuはDocuments/mlc01/usr/save/<titleID>/ を使う。
        // Ninemu側でSaves/wiiU/mlc01へのシンボリックリンクを用意済み。
        (void)save_dir;
        c->jit = jit_available != 0;
        if (c->jit) {
            CemuBridge_PrepareJITMemory();
            CemuBridge_SetCPUDiagnosticMode(0); // SinglecoreRecompiler
        } else {
            CemuBridge_SetCPUDiagnosticMode(1); // インタプリタ（JITなし）
        }
        CemuBridge_SetMetalLayer((__bridge CAMetalLayer*)metal_layer);
        if (width > 0 && height > 0) CemuBridge_UpdateDrawableSize(width, height);
        CemuBridge_SetTouchInputEnabled(true);
        CemuBridge_SetControllerMotionEnabled(true);
        CemuBridge_SetSecurityScopeStatus("Not Required");
        CemuTitleBootInfo info = CemuBridge_LaunchTitle(rom_path);
        if (!info.launchRequested) {
            c->error = info.errorMessage[0] ? info.errorMessage
                                            : "Wii Uタイトルの起動に失敗しました。";
            if (hasSuffixCI(p, ".wud") || hasSuffixCI(p, ".wux"))
                c->error += "（.wud/.wuxは自分のkeys.txt配置が必要です。.wuaは鍵不要）";
            return 6;
        }
        c->started = true;
        pushInput(c);
        return 0;
    }
}

const char* ninemu_heavy_last_error(void* core) {
    auto* c = static_cast<NinemuCemu*>(core);
    return c ? c->error.c_str() : "unknown";
}

void ninemu_heavy_set_gamepad_layer(void* core, void* layer, float w, float h) {
    (void)core;
    if (layer) {
        CemuBridge_SetDRCMetalLayer((__bridge CAMetalLayer*)layer);
        CemuBridge_UpdateDRCDrawableSize(w > 0 ? w : 854.0f, h > 0 ? h : 480.0f);
    } else {
        CemuBridge_ClearDRCMetalLayer();
    }
}
void ninemu_heavy_set_tv_layer(void* core, void* layer, float w, float h) {
    (void)core;
    if (layer) {
        CemuBridge_SetMetalLayer((__bridge CAMetalLayer*)layer);
        if (w > 0 && h > 0) CemuBridge_UpdateDrawableSize(w, h);
    }
}
void ninemu_heavy_set_layout(void* core, int layout) {
    auto* c = static_cast<NinemuCemu*>(core);
    if (c) c->layout = layout; // 表示配置はSwift側、ここでは保持のみ
}
void ninemu_heavy_pause(void* core, int paused) {
    (void)core;
    CemuBridge_SetAppSuspended(paused != 0);
    CemuBridge_SetAppAudioMuted(paused != 0);
}
int ninemu_heavy_is_running(void* core) {
    (void)core;
    return CemuBridge_IsTitleRunning() ? 1 : 0;
}
void ninemu_heavy_set_layer_size(void* core, float w, float h) {
    (void)core;
    if (w > 0 && h > 0) CemuBridge_UpdateDrawableSize(w, h);
}
void ninemu_heavy_set_button(void* core, int player, int button, int pressed) {
    auto* c = static_cast<NinemuCemu*>(core);
    if (!c || player != 0) return;
    int bit = bitIndex(button);
    if (bit < 0) return;
    if (pressed) c->buttons |= (1ULL << bit);
    else c->buttons &= ~(1ULL << bit);
    pushInput(c);
}
void ninemu_heavy_set_stick(void* core, int player, float x, float y) {
    auto* c = static_cast<NinemuCemu*>(core);
    if (!c || player != 0) return;
    c->lx = x; c->ly = y; pushInput(c);
}
void ninemu_heavy_set_stick2(void* core, int player, float x, float y) {
    auto* c = static_cast<NinemuCemu*>(core);
    if (!c || player != 0) return;
    c->rx = x; c->ry = y; pushInput(c);
}
void ninemu_heavy_set_touch(void* core, float x, float y, int pressed) {
    (void)core;
    // タッチ = GamePad (DRC) タッチ
    CemuBridge_UpdateDRCTouch(pressed != 0, x, y);
}
void ninemu_heavy_pointer(void* core, float x, float y, int pressed) {
    ninemu_heavy_set_touch(core, x, y, pressed);
}
void ninemu_heavy_shake(void* core, int direction, float strength_g, int active) {
    (void)core;
    // 振る(ZR) -> GamePadモーションへ合成。Swift側が60Hzで呼ぶ。
    static double phase = 0;
    if (!active) {
        CemuBridge_SetTouchMotionEnabled(false);
        return;
    }
    CemuBridge_SetTouchMotionEnabled(true);
    phase += 1.0 / 60.0;
    float wave = (float)std::sin(phase * 2 * M_PI * 6) * strength_g;
    float gx = direction == 1 ? wave * 4 : 0;
    float gy = direction == 0 ? wave * 4 : 0;
    float gz = direction == 2 ? wave * 4 : 0;
    float ax = direction == 1 ? wave : 0;
    float ay = direction == 0 ? wave : 0;
    float az = 1.0f + (direction == 2 ? wave : 0);
    CemuBridge_UpdateTouchMotion(1.0f / 60.0f, gx, gy, gz, ax, ay, az, false);
}
// アップスケーリング設定を受け取る。Cemu側の解像度はグラフィックパック
// 方式のため、ここでは保持のみ（描画レイヤーは画面解像度で提示）。
static int g_upscale = 2;
void ninemu_heavy_set_graphics(void* core, int scale, int msaa) {
    (void)core; (void)msaa;
    g_upscale = scale < 1 ? 1 : (scale > 4 ? 4 : scale);
    NSLog(@"[NinemuCemu] upscale=%dx", g_upscale);
}
void ninemu_heavy_destroy(void* core) {
    auto* c = static_cast<NinemuCemu*>(core);
    if (c && c->started) {
        CemuBridge_UpdateTouchInput(0, 0, 0, 0, 0);
        CemuBridge_UpdateDRCTouch(false, 0, 0);
        CemuBridge_StopTitle();
        CemuBridge_ClearDRCMetalLayer();
        CemuBridge_ClearMetalLayer();
    }
    delete c;
}
} // extern "C"
