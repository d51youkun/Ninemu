// SPDX-License-Identifier: GPL-2.0-or-later
// Ninemu Dolphin実行ブリッジ。
// iCube (Provenance-Emu/iCube, GPL-2.0-or-later) の
// EmulationCoordinator / DolphinCoreService が行う最小ブート経路を、
// Ninemuの薄いC ABI (ninemu_heavy_*) 向けに移植したもの。
// 対応ソース: iCube pin 214704ea48b16dc9f1ff74b0b19f03f08f7aae7a
// (PVlibDolphin dolphin-core-214704ea48 と同一コミットの内部ヘッダで
//  コンパイルし、DolphinCore.frameworkへリンクする)。
// ROM/BIOS/keyは含めない。Data/Sysはアプリバンドル内 Sys/ を参照する。

#import <Foundation/Foundation.h>
#import <QuartzCore/QuartzCore.h>
#import <UIKit/UIKit.h>
#import <Metal/Metal.h>
#include <atomic>
#include <chrono>
#include <cmath>
#include <cstring>
#include <string>
#include <thread>

#include "Common/Config/Config.h"
#include "Common/FileUtil.h"
#include "Common/IniFile.h"
#include "Common/MemoryUtil.h"
#include "Common/WindowSystemInfo.h"
#include "Core/Boot/Boot.h"
#include "Core/BootManager.h"
#include "Core/Config/GraphicsSettings.h"
#include "Core/Config/MainSettings.h"
#include "Core/Config/WiimoteSettings.h"
#include "Core/Core.h"
#include "Core/HW/GCPad.h"
#include "Core/HW/Wiimote.h"
#include "Core/PowerPC/PowerPC.h"
#include "Core/System.h"
#include "InputCommon/ControllerEmu/ControllerEmu.h"
#include "InputCommon/ControllerInterface/ControllerInterface.h"
#include "InputCommon/ControllerInterface/iOS/ButtonType.h"
#include "InputCommon/ControllerInterface/iOS/StateManager.h"
#include "InputCommon/InputConfig.h"
#include "UICommon/UICommon.h"
#include "VideoCommon/VideoConfig.h"

namespace {

struct Bridge {
  int console_id = 2;  // 1=GC, 2=Wii
  std::string last_error;
  CAMetalLayer* layer = nil;
  std::atomic<bool> booted{false};
};

std::atomic<bool> g_initialized{false};
std::atomic<int> g_efb_scale{2};
std::atomic<int> g_wii_extension{2}; // 2=クラシック固定
std::atomic<int> g_mmu{0};
std::atomic<int> g_msaa{0};
std::mutex g_init_mutex;

bool IsWii(const Bridge* b) { return b->console_id == 2; }
int TouchId(const Bridge* b, int player) {
  // iOS Touchscreenデバイス: GC=0..3, Wii=4..7
  return (IsWii(b) ? 4 : 0) + player;
}

void SetError(Bridge* b, const std::string& msg) {
  b->last_error = msg;
  NSLog(@"[NinemuDolphin] %@", [NSString stringWithUTF8String:msg.c_str()]);
}

// Data/Sys 配置: アプリバンドル内 Sys/ をそのまま使う。
// DolphinのFile::GetSysDirectory()はバンドル内 "Sys" を探す想定だが、
// 見つからない場合はD_SYS_IDXへ明示設定する。
void ConfigureSysDirectory() {
  NSString* bundle = [[NSBundle mainBundle] bundlePath];
  NSString* sys = [bundle stringByAppendingPathComponent:@"Sys"];
  if ([[NSFileManager defaultManager] fileExistsAtPath:sys]) {
    // AppleではGetSysDirectory()がバンドル内Sysを指す (SetSysDirectoryはAndroid専用)
    NSLog(@"[NinemuDolphin] Sys bundle=%@ core=%s", sys,
          File::GetSysDirectory().c_str());
  } else {
    NSLog(@"[NinemuDolphin] Sys folder missing in bundle");
  }
}

bool EnsureInitialized(Bridge* b, const std::string& user_dir) {
  std::lock_guard<std::mutex> lock(g_init_mutex);
  if (g_initialized.load()) return true;
  Core::DeclareAsHostThread();
  ConfigureSysDirectory();
  // Userディレクトリ: Documents/DolphinUser (セーブ/NAND/Configの根)。
  // インポート済みセーブはSwift側がここ配下へ配置する。
  UICommon::SetUserDirectory(user_dir);
  UICommon::CreateDirectories();
  UICommon::Init();
  WindowSystemInfo wsi;
  wsi.type = WindowSystemType::iOS;
  UICommon::InitControllers(wsi);
  // 既定: Metal + Cached Interpreter (JITなしでも起動する)。
  Config::SetBase(Config::MAIN_GFX_BACKEND, std::string("Metal"));
  Config::SetBase(Config::MAIN_CPU_CORE, PowerPC::CPUCore::CachedInterpreter);
  // panic警告で止まらない（警告はログのみ、続行）
  Config::SetBase(Config::MAIN_USE_PANIC_HANDLERS, false);
  Config::SetBase(Config::MAIN_MMU, g_mmu.load() != 0);
  Config::SetBase(Config::GFX_EFB_SCALE, g_efb_scale.load());
  Config::SetBase(Config::GFX_MSAA, g_msaa.load());
  Config::SetBase(Config::GFX_ASYNC_PRESENT, true);
  g_initialized.store(true);
  (void)b;
  return true;
}

bool FindTouchscreenQualifier(int controller_id,
                              ciface::Core::DeviceQualifier* out) {
  for (const auto& dev : g_controller_interface.GetAllDevices()) {
    if (dev && dev->GetSource() == "iOS" &&
        dev->GetName() == std::string("Touchscreen") &&
        dev->GetId() == controller_id) {
      out->FromDevice(dev.get());
      return true;
    }
  }
  return false;
}

// Touchscreenプロファイル (Sys/Profiles/{GCPad,Wiimote}/Touchscreen.ini) を
// 読み、Touchscreenデバイスへ束縛する。iCube BindTouchscreenの最小移植。
void BindTouchscreen(InputConfig* config, int index, int touch_id) {
  if (!config) return;
  auto* controller = config->GetController(index);
  if (!controller) return;
  ciface::Core::DeviceQualifier dq;
  if (!FindTouchscreenQualifier(touch_id, &dq)) return;
  // Sys側Touchscreen.iniにはIR/Hide束縛が無く、ポインタ非表示が効かない。
  // ユーザープロファイルにSys内容+IR/Hide(Button 118)を置いて補う。
  if (touch_id >= 4) {
    std::string user_dir = config->GetUserProfileDirectoryPath();
    std::string sys_dir = config->GetSysProfileDirectoryPath();
    auto join = [](const std::string& d) {
      return d + (d.empty() || d.back() == '/' ? "" : "/") + "Touchscreen.ini";
    };
    std::string user_path = join(user_dir);
    std::string sys_path = join(sys_dir);
    NSString* user_ns = [NSString stringWithUTF8String:user_path.c_str()];
    NSString* sys_ns = [NSString stringWithUTF8String:sys_path.c_str()];
    NSFileManager* fm = [NSFileManager defaultManager];
    NSString* content = [NSString stringWithContentsOfFile:user_ns
                                                  encoding:NSUTF8StringEncoding
                                                     error:nil];
    if (!content || ![content containsString:@"IR/Hide"]
        || ![content containsString:@"Extension = Classic"]) {
      NSString* base = content ?: [NSString stringWithContentsOfFile:sys_ns
                                                            encoding:NSUTF8StringEncoding
                                                               error:nil];
      if (base) {
        [fm createDirectoryAtPath:[user_ns stringByDeletingLastPathComponent]
            withIntermediateDirectories:YES attributes:nil error:nil];
        // Joy-Conペア=クラシックコントローラ固定。Extension行を置換/追加。
        NSMutableString* m = [base mutableCopy];
        NSRegularExpression* re = [NSRegularExpression
            regularExpressionWithPattern:@"(?m)^Extension\\s*=.*$"
                                 options:0 error:nil];
        [re replaceMatchesInString:m options:0
                             range:NSMakeRange(0, m.length)
                      withTemplate:@"Extension = Classic"];
        if (![m containsString:@"Extension = Classic"]) {
            [m appendString:@"\nExtension = Classic\n"];
        }
        if (![m containsString:@"IR/Hide"]) {
            [m appendString:@"\nIR/Hide = `Button 118`\n"];
        }
        NSString* patched = m;
        [patched writeToFile:user_ns atomically:YES
                    encoding:NSUTF8StringEncoding error:nil];
      }
    }
  }
  for (const std::string& dir : {config->GetUserProfileDirectoryPath(),
                                 config->GetSysProfileDirectoryPath()}) {
    std::string path = dir + (dir.empty() || dir.back() == '/' ? "" : "/") +
                       "Touchscreen.ini";
    Common::IniFile ini;
    if (File::Exists(path) && ini.Load(path)) {
      controller->LoadConfig(ini.GetOrCreateSection("Profile"));
      break;
    }
  }
  controller->SetDefaultDevice(dq);
  controller->UpdateReferences(g_controller_interface);
  config->SaveConfig();
}

void PrepareControllers(Bridge* b) {
  if (IsWii(b)) {
    Config::SetBaseOrCurrent(Config::GetInfoForWiimoteSource(0),
                             WiimoteSource::Emulated);
    BindTouchscreen(Wiimote::GetConfig(), 0, 4);
    // ポインタはデフォルト非表示
    ciface::iOS::StateManager::GetInstance()->SetButtonPressed(
        4, ciface::iOS::WIIMOTE_IR_HIDE, true);
  } else {
    BindTouchscreen(Pad::GetConfig(), 0, 0);
  }
}

// JIT/TXM: iCube EmulationCoordinatorの判定を最小化したもの。
// - JIT認可なし: CachedInterpreter + NEON頂点ローダー (JITページ実行なし)
// - iOS26 TXM + デバッガ接続中: LuckTXM brkハンドシェイクを試し、
//   失敗したらインタプリタへ落とす
// - それ以外でJIT認可あり: LuckNoTXM / Legacy + JITコア
void ConfigureCPU(Bridge* b, bool jit_available) {
  Config::SetBaseOrCurrent(Config::GFX_EFB_SCALE, g_efb_scale.load());
  Config::SetBaseOrCurrent(Config::GFX_MSAA, g_msaa.load());
  Config::SetBaseOrCurrent(Config::MAIN_MMU, g_mmu.load() != 0);
  bool txm_fallback = false;
  bool use_jit_core = false;
  if (jit_available) {
#if defined(__IPHONE_OS_VERSION_MAX_ALLOWED) && __IPHONE_OS_VERSION_MAX_ALLOWED >= 260000
    if (@available(iOS 26, *)) {
      // CS_DEBUGGED (jit_available) のときは領域確保を試す。
      // IsTXMJITAvailable_LuckTXM() は「領域確保済みか」であり、
      // 確保前にこれで分岐すると永遠に確保されずbrkハンドシェイク
      // (universal PrepareRegion/Detach) が発行されないのが旧バグ。
      // AllocateExecutableMemoryRegion内にはSIGTRAPネットがあり、
      // ブローカー不在でもインタプリタへ安全に落ちる。
      Common::SetJitType(Common::JitType::LuckTXM);
      Common::AllocateExecutableMemoryRegion();
      use_jit_core = Common::IsTXMAvailable();
      txm_fallback = !use_jit_core;
      if (!use_jit_core) Common::SetJitType(Common::JitType::LuckNoTXM);
    } else
#endif
    {
      Common::SetJitType(Common::JitType::Legacy);
      Common::AllocateExecutableMemoryRegion();
      use_jit_core = true;
    }
  }
  if (use_jit_core) {
    Config::SetCurrent(Config::MAIN_CPU_CORE, PowerPC::CPUCore::JIT64);
    Config::SetBase(Config::GFX_VERTEX_LOADER_TYPE, VertexLoaderType::Native);
  } else {
    Config::SetCurrent(Config::MAIN_CPU_CORE,
                       PowerPC::CPUCore::CachedInterpreter);
    Config::SetBase(Config::GFX_VERTEX_LOADER_TYPE, VertexLoaderType::NEON);
  }
  NSLog(@"[NinemuDolphin] jit=%d txm_fallback=%d core=%s", (int)jit_available,
        (int)txm_fallback, use_jit_core ? "JIT64" : "CachedInterpreter");
  (void)b;
}

bool WaitUninitialized(double timeout_sec) {
  auto& system = Core::System::GetInstance();
  auto deadline = std::chrono::steady_clock::now() +
                  std::chrono::milliseconds((int)(timeout_sec * 1000));
  while (!Core::IsUninitialized(system)) {
    if (std::chrono::steady_clock::now() > deadline) return false;
    std::this_thread::sleep_for(std::chrono::milliseconds(50));
  }
  return true;
}

}  // namespace

extern "C" {

void* ninemu_heavy_create(int console_id) {
  auto* b = new Bridge();
  b->console_id = console_id;
  return b;
}

// layer: CAMetalLayer* (Swift側UIViewのbacking layer)。0なら映像なし。
int ninemu_heavy_load(void* core, const char* rom_path, const char* save_dir,
                      int jit_available, void* metal_layer, float width,
                      float height, float scale) {
  auto* b = static_cast<Bridge*>(core);
  if (!b || !rom_path) return 1;
  @autoreleasepool {
    NSString* docs = NSSearchPathForDirectoriesInDomains(
        NSDocumentDirectory, NSUserDomainMask, YES)[0];
    std::string user_dir =
        std::string([[docs stringByAppendingPathComponent:@"DolphinUser"]
                        UTF8String]);
    if (!EnsureInitialized(b, user_dir)) {
      SetError(b, "Dolphin初期化に失敗");
      return 2;
    }
    if (!WaitUninitialized(5.0)) {
      SetError(b, "前回のエミュレーションが終了していません");
      return 3;
    }
    b->layer = (__bridge CAMetalLayer*)metal_layer;
    if (b->layer) {
      b->layer.device = MTLCreateSystemDefaultDevice();
      b->layer.pixelFormat = MTLPixelFormatBGRA8Unorm;
      b->layer.framebufferOnly = YES;
      if (width > 0 && height > 0)
        b->layer.drawableSize = CGSizeMake(width, height);
    }
    ConfigureCPU(b, jit_available != 0);
    PrepareControllers(b);

    auto boot = BootParameters::GenerateFromFile(
        std::vector<std::string>{rom_path}, BootSessionData());
    if (!boot) {
      SetError(b, std::string("ブートパラメータ生成に失敗: ") + rom_path);
      return 4;
    }
    WindowSystemInfo wsi;
    wsi.type = WindowSystemType::iOS;
    wsi.render_surface = (__bridge void*)b->layer;
    wsi.render_surface_scale = scale > 0 ? scale : 1.0f;

    __block bool accepted = false;
    auto& system = Core::System::GetInstance();
    if ([NSThread isMainThread]) {
      accepted = BootManager::BootCore(system, std::move(boot), wsi);
    } else {
      // Renderer初期化がCAMetalLayerを触るためメインでBootCoreする。
      auto* boot_ptr = new std::unique_ptr<BootParameters>(std::move(boot));
      dispatch_sync(dispatch_get_main_queue(), ^{
        accepted = BootManager::BootCore(system, std::move(*boot_ptr), wsi);
        delete boot_ptr;
      });
    }
    if (!accepted) {
      SetError(b, "BootCoreが失敗しました (形式/ファイルを確認)");
      return 5;
    }
    b->booted.store(true);
    NSLog(@"[NinemuDolphin] boot accepted: %s", rom_path);
    (void)save_dir;
    return 0;
  }
}

const char* ninemu_heavy_last_error(void* core) {
  auto* b = static_cast<Bridge*>(core);
  return b ? b->last_error.c_str() : "no core";
}

int ninemu_heavy_is_running(void* core) {
  (void)core;
  return Core::IsRunningOrStarting(Core::System::GetInstance()) ? 1 : 0;
}

void ninemu_heavy_pause(void* core, int paused) {
  (void)core;
  auto& system = Core::System::GetInstance();
  if (Core::IsRunning(system))
    Core::SetState(system, paused ? Core::State::Paused : Core::State::Running);
}

void ninemu_heavy_set_layer_size(void* core, float width, float height) {
  auto* b = static_cast<Bridge*>(core);
  if (!b || !b->layer || width <= 0 || height <= 0) return;
  dispatch_async(dispatch_get_main_queue(), ^{
    b->layer.drawableSize = CGSizeMake(width, height);
  });
}

// button index = EmuButton.allCases順:
// up0 down1 left2 right3 a4 b5 x6 y7 l8 r9 zl10 zr11 start12 select13
// cUp14 cDown15 cLeft16 cRight17
void ninemu_heavy_set_button(void* core, int player, int button, int pressed) {
  auto* b = static_cast<Bridge*>(core);
  if (!b) return;
  using namespace ciface::iOS;
  auto* sm = StateManager::GetInstance();
  int id = TouchId(b, player);
  bool p = pressed != 0;
  if (IsWii(b)) {
    // Joy-Con = クラシックコントローラ 1対1。リモコン側にも併送し、
    // クラコン非対応ゲームでもA/B/十字/＋－が効くようにする。
    switch (button) {
      case 0: sm->SetButtonPressed(id, CLASSIC_DPAD_UP, p);
              sm->SetButtonPressed(id, WIIMOTE_UP, p); break;
      case 1: sm->SetButtonPressed(id, CLASSIC_DPAD_DOWN, p);
              sm->SetButtonPressed(id, WIIMOTE_DOWN, p); break;
      case 2: sm->SetButtonPressed(id, CLASSIC_DPAD_LEFT, p);
              sm->SetButtonPressed(id, WIIMOTE_LEFT, p); break;
      case 3: sm->SetButtonPressed(id, CLASSIC_DPAD_RIGHT, p);
              sm->SetButtonPressed(id, WIIMOTE_RIGHT, p); break;
      case 4: sm->SetButtonPressed(id, CLASSIC_BUTTON_A, p);
              sm->SetButtonPressed(id, WIIMOTE_BUTTON_A, p); break;
      case 5: sm->SetButtonPressed(id, CLASSIC_BUTTON_B, p);
              sm->SetButtonPressed(id, WIIMOTE_BUTTON_B, p); break;
      case 6: sm->SetButtonPressed(id, CLASSIC_BUTTON_X, p);
              sm->SetButtonPressed(id, WIIMOTE_BUTTON_1, p); break;
      case 7: sm->SetButtonPressed(id, CLASSIC_BUTTON_Y, p);
              sm->SetButtonPressed(id, WIIMOTE_BUTTON_2, p); break;
      case 8: sm->SetAxisValue(id, CLASSIC_TRIGGER_L, p ? 1.0f : 0.0f); break;
      case 9: sm->SetAxisValue(id, CLASSIC_TRIGGER_R, p ? 1.0f : 0.0f); break;
      case 10: sm->SetButtonPressed(id, CLASSIC_BUTTON_ZL, p); break;
      case 11: sm->SetButtonPressed(id, CLASSIC_BUTTON_ZR, p); break;
      case 12: sm->SetButtonPressed(id, CLASSIC_BUTTON_PLUS, p);
               sm->SetButtonPressed(id, WIIMOTE_BUTTON_PLUS, p); break;
      case 13: sm->SetButtonPressed(id, CLASSIC_BUTTON_MINUS, p);
               sm->SetButtonPressed(id, WIIMOTE_BUTTON_MINUS, p); break;
      default: break;
    }
  } else {
    switch (button) {
      case 0: sm->SetButtonPressed(id, BUTTON_UP, p); break;
      case 1: sm->SetButtonPressed(id, BUTTON_DOWN, p); break;
      case 2: sm->SetButtonPressed(id, BUTTON_LEFT, p); break;
      case 3: sm->SetButtonPressed(id, BUTTON_RIGHT, p); break;
      case 4: sm->SetButtonPressed(id, BUTTON_A, p); break;
      case 5: sm->SetButtonPressed(id, BUTTON_B, p); break;
      case 6: sm->SetButtonPressed(id, BUTTON_X, p); break;
      case 7: sm->SetButtonPressed(id, BUTTON_Y, p); break;
      case 8: sm->SetAxisValue(id, TRIGGER_L, p ? 1.0f : 0.0f); break;
      case 9: sm->SetAxisValue(id, TRIGGER_R, p ? 1.0f : 0.0f); break;
      case 11: sm->SetButtonPressed(id, BUTTON_Z, p); break;
      case 12: sm->SetButtonPressed(id, BUTTON_START, p); break;
      case 14: sm->SetAxisValue(id, STICK_C_UP, p ? 1.0f : 0.0f); break;
      case 15: sm->SetAxisValue(id, STICK_C_DOWN, p ? 1.0f : 0.0f); break;
      case 16: sm->SetAxisValue(id, STICK_C_LEFT, p ? 1.0f : 0.0f); break;
      case 17: sm->SetAxisValue(id, STICK_C_RIGHT, p ? 1.0f : 0.0f); break;
      default: break;
    }
  }
}

static void SetStickAxes(int id, ciface::iOS::ButtonType left,
                         ciface::iOS::ButtonType right,
                         ciface::iOS::ButtonType up,
                         ciface::iOS::ButtonType down, float x, float y) {
  auto* sm = ciface::iOS::StateManager::GetInstance();
  // LEFT/UP軸はTouchscreenデバイス側で符号反転 (m_neg=-1) されるため、
  // StateManagerには負の値を書く。正の大きさを書くと反転後に負値となり
  // 式評価で0にクランプされ、左・上方向が丸ごと消える (実機で確認)。
  sm->SetAxisValue(id, left, x < 0 ? x : 0.0f);
  sm->SetAxisValue(id, right, x > 0 ? x : 0.0f);
  sm->SetAxisValue(id, up, y > 0 ? -y : 0.0f);
  sm->SetAxisValue(id, down, y < 0 ? -y : 0.0f);
}

void ninemu_heavy_set_stick(void* core, int player, float x, float y) {
  auto* b = static_cast<Bridge*>(core);
  if (!b) return;
  using namespace ciface::iOS;
  if (IsWii(b))
    SetStickAxes(TouchId(b, player), CLASSIC_STICK_LEFT_LEFT,
                 CLASSIC_STICK_LEFT_RIGHT, CLASSIC_STICK_LEFT_UP,
                 CLASSIC_STICK_LEFT_DOWN, x, y);
  else
    SetStickAxes(TouchId(b, player), STICK_MAIN_LEFT, STICK_MAIN_RIGHT,
                 STICK_MAIN_UP, STICK_MAIN_DOWN, x, y);
}

void ninemu_heavy_set_stick2(void* core, int player, float x, float y) {
  auto* b = static_cast<Bridge*>(core);
  if (!b) return;
  using namespace ciface::iOS;
  if (IsWii(b))
    SetStickAxes(TouchId(b, player), CLASSIC_STICK_RIGHT_LEFT,
                 CLASSIC_STICK_RIGHT_RIGHT, CLASSIC_STICK_RIGHT_UP,
                 CLASSIC_STICK_RIGHT_DOWN, x, y);
  else
    SetStickAxes(TouchId(b, player), STICK_C_LEFT, STICK_C_RIGHT, STICK_C_UP,
                 STICK_C_DOWN, x, y);
}

// ポインター=タッチ。x,yは画面相対0..1 (上端y=0)。pressed=表示ON/OFF。
// IR_LEFT/IR_UPはTouchscreenデバイスで符号反転されるため負値を書く。
// 正の大きさだと反転後に0クランプされ上・左へ行けない (0.11.1実機バグ)。
void ninemu_heavy_pointer(void* core, float x, float y, int pressed) {
  auto* b = static_cast<Bridge*>(core);
  if (!b || !IsWii(b)) return;
  using namespace ciface::iOS;
  auto* sm = StateManager::GetInstance();
  int id = TouchId(b, 0);
  if (pressed == 0) {
    // 非表示: 軸を戻してIR_HIDEを立てる
    sm->SetAxisValue(id, WIIMOTE_IR_LEFT, 0.0f);
    sm->SetAxisValue(id, WIIMOTE_IR_RIGHT, 0.0f);
    sm->SetAxisValue(id, WIIMOTE_IR_UP, 0.0f);
    sm->SetAxisValue(id, WIIMOTE_IR_DOWN, 0.0f);
    sm->SetButtonPressed(id, WIIMOTE_IR_HIDE, true);
    return;
  }
  float cx = x < 0 ? 0 : (x > 1 ? 1 : x);
  float cy = y < 0 ? 0 : (y > 1 ? 1 : y);
  float dx = (cx - 0.5f) * 2.0f;
  float dy = (0.5f - cy) * 2.0f;
  sm->SetAxisValue(id, WIIMOTE_IR_LEFT, dx < 0 ? dx : 0.0f);
  sm->SetAxisValue(id, WIIMOTE_IR_RIGHT, dx > 0 ? dx : 0.0f);
  sm->SetAxisValue(id, WIIMOTE_IR_UP, dy > 0 ? -dy : 0.0f);
  sm->SetAxisValue(id, WIIMOTE_IR_DOWN, dy < 0 ? -dy : 0.0f);
  sm->SetButtonPressed(id, WIIMOTE_IR_HIDE, false);
}

void ninemu_heavy_set_touch(void* core, float x, float y, int pressed) {
  ninemu_heavy_pointer(core, x, y, pressed);
}

// 振る (Joy-Con ZR既定)。direction 0=縦 1=横 2=突き。
void ninemu_heavy_shake(void* core, int direction, float strength_g,
                        int active) {
  auto* b = static_cast<Bridge*>(core);
  if (!b || !IsWii(b)) return;
  using namespace ciface::iOS;
  auto* sm = StateManager::GetInstance();
  int id = TouchId(b, 0);
  bool on = active != 0;
  sm->SetButtonPressed(id, WIIMOTE_SHAKE_X, on && direction == 1);
  sm->SetButtonPressed(id, WIIMOTE_SHAKE_Y, on && direction == 2);
  sm->SetButtonPressed(id, WIIMOTE_SHAKE_Z, on && direction == 0);
  (void)strength_g;
}

// アップスケーリング: scale 1..4 (4=4K目標でEFB 6倍)。起動前に呼ばれる。
void ninemu_heavy_set_graphics(void* core, int scale, int msaa) {
  (void)core;
  static const int kEfb[] = {1, 2, 3, 6};
  int s = scale < 1 ? 1 : (scale > 4 ? 4 : scale);
  g_efb_scale.store(kEfb[s - 1]);
  g_msaa.store(msaa);
  // 起動前（Config未初期化）にSetBaseOrCurrentするとレイヤー未生成で
  // nullptr参照になり即クラッシュする (0.11.3実機)。値は保持のみとし、
  // EnsureInitialized/ConfigureCPUで適用する。
  if (g_initialized.load()) {
    Config::SetBaseOrCurrent(Config::GFX_EFB_SCALE, g_efb_scale.load());
    Config::SetBaseOrCurrent(Config::GFX_MSAA, msaa);
  }
  NSLog(@"[NinemuDolphin] upscale=%dx efb=%d msaa=%d", s, g_efb_scale.load(), msaa);
}

void ninemu_heavy_set_extension(void* core, int kind) {
  (void)core;
  g_wii_extension.store(kind);
}
void ninemu_heavy_set_mmu(void* core, int enabled) {
  (void)core;
  g_mmu.store(enabled);
  if (g_initialized.load())
    Config::SetBaseOrCurrent(Config::MAIN_MMU, enabled != 0);
}
void ninemu_heavy_destroy(void* core) {
  auto* b = static_cast<Bridge*>(core);
  if (!b) return;
  auto& system = Core::System::GetInstance();
  if (!Core::IsUninitialized(system)) {
    Core::Stop(system);
    WaitUninitialized(5.0);
  }
  ciface::iOS::StateManager::GetInstance()->ClearController(TouchId(b, 0));
  delete b;
}

}  // extern "C"
