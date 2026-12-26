// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import UIKit
import AVFoundation

/// libretroコア共通アダプタ。
///
/// コアはアプリ内 `Frameworks/<名前>Core.framework` に同梱し、dlopen/dlsymで
/// 読み込む。静的リンクしない理由:
/// - 全libretroコアが同じ `retro_*` シンボルを持つため、複数コア同梱時に衝突する
/// - コアごとにframework分離しておくとライセンス境界も明確になる
///
/// 現在の接続先は Gambatte（GB/GBC、GPL-2.0）。FC/SFC/VB/N64等も同じ
/// アダプタで接続できる想定（docs/cores.md）。
///
/// 制約: libretroのコールバックはコンテキストを持たないため、同時に
/// 実行できるlibretroコアは1つまで（現在実行中のコアを静的に保持する）。
final class LibretroCore: NSObject, ObservableObject, EmulatorCore, Identifiable {
    var id: ObjectIdentifier { ObjectIdentifier(self) }
    let console: Console
    let coreName: String
    private(set) var coreVersion: String = ""
    let licenseName: String
    let usesJITWhenAvailable = false
    let supportedSpeeds: [Double] = [1, 2, 3, 4, 5]
    let supportsRewind = false

    var capabilities: CoreCapabilities {
        var c = CoreCapabilities()
        c.saveStates = true
        c.maxSpeed = 5
        c.rewind = false          // 巻き戻しは未接続（ステート履歴で後段実装）
        c.cheats = true
        c.upscaling = false       // 2D機種は整数スケーリング
        c.integerScaling = true
        c.frameRateUnlock = false // GB実機60Hz固定。120Hz表示は低遅延提示のみ
        return c
    }

    /// 最新フレーム（RGBA8888）。Metal表示とスクリーンショット用。
    @Published private(set) var frameRGBA: Data = Data()
    @Published private(set) var frameWidth: Int = 160
    @Published private(set) var frameHeight: Int = 144
    @Published private(set) var frameCounter: Int = 0
    @Published private(set) var isRunning = false
    @Published private(set) var lastError: String?

    private let frameworkName: String
    private var handle: UnsafeMutableRawPointer?
    private var api: LibretroAPI?
    private var romData: Data?
    private var isLoaded = false
    /// コア申告のfps（表示タイマー用）。
    private(set) var fps: Double = 59.73
    private var romURL: URL?
    private(set) var saveDataURL: URL?
    private var rtcDataURL: URL?
    private var pixelFormat: Int32 = 2 // RETRO_PIXEL_FORMAT_RGB565
    private var sampleRate: Double = 32768
    private var speed: Double = 1
    private var buttons: [Int: Set<EmuButton>] = [:]
    private var analogSticks: [Int: (x: Float, y: Float)] = [:]
    private var rightAnalogSticks: [Int: (x: Float, y: Float)] = [:]
    private var touchState: (x: Float, y: Float, pressed: Bool) = (0, 0, false)
    /// コアオプション（GET_VARIABLEで返す値）。機種ごとに既定を持つ。
    var coreOptions: [String: String] = [:]
    private var optionCStringStorage: [UnsafeMutablePointer<CChar>] = []
    private var systemDirectory: String = NSTemporaryDirectory()
    private var saveDirectory: String = NSTemporaryDirectory()

    private let audioEngine = AVAudioEngine()
    private let audioPlayer = AVAudioPlayerNode()
    private var audioConfigured = false
    private var queuedAudioBuffers = 0
    private let audioLock = NSLock()

    /// 現在実行中のコア（libretroコールバックの宛先）。
    private static weak var current: LibretroCore?

    init(console: Console, frameworkName: String, coreName: String,
         licenseName: String) {
        self.console = console
        self.frameworkName = frameworkName
        self.coreName = coreName
        self.licenseName = licenseName
        super.init()
    }

    static func gambatte(console: Console) -> LibretroCore {
        LibretroCore(console: console, frameworkName: "GambatteCore",
                     coreName: "Gambatte", licenseName: "GPL-2.0")
    }

    /// 機種→同梱libretroコアframeworkの対応表。
    /// frameworkが同梱されていない機種はnil（UIは準備中表示）。
    static func make(console: Console) -> LibretroCore? {
        switch console {
        case .gameBoy, .gameBoyColor:
            return gambatte(console: console)
        case .famicom:
            return LibretroCore(console: console, frameworkName: "FCEUmmCore",
                                coreName: "FCEUmm", licenseName: "GPL-2.0")
        case .superFamicom:
            return LibretroCore(console: console, frameworkName: "BsnesCore",
                                coreName: "bsnes", licenseName: "GPL-3.0-only")
        case .gameBoyAdvance:
            return LibretroCore(console: console, frameworkName: "MgbaCore",
                                coreName: "mGBA", licenseName: "MPL-2.0")
        case .virtualBoy:
            return LibretroCore(console: console, frameworkName: "BeetleVBCore",
                                coreName: "Beetle VB", licenseName: "GPL-2.0")
        case .nintendo64:
            let core = LibretroCore(console: console,
                                    frameworkName: "Mupen64PlusCore",
                                    coreName: "Mupen64Plus-Next",
                                    licenseName: "GPL-2.0")
            // JITなしでも動くようCached Interpreter系を既定にする
            // （オプション名はコア側定義。実機で要確認）
            core.coreOptions = [
                "mupen64plus-cpucore": "cached_interpreter",
                "mupen64plus-rdp-plugin": "angrylion",
                "mupen64plus-rsp-plugin": "hle",
            ]
            return core
        case .nintendoDS:
            return LibretroCore(console: console, frameworkName: "MelonDSCore",
                                coreName: "melonDS", licenseName: "GPL-3.0")
        case .nintendo3DS:
            let core = LibretroCore(console: console, frameworkName: "AzaharCore",
                                    coreName: "Azahar", licenseName: "GPL-3.0")
            // HWレンダリング（Vulkan/OpenGL）受け口が未実装のため
            // ソフトウェア描画を既定にする。CPUはFastInterp（JITなし想定）。
            // セーブはlibretro saveディレクトリ配下（sdmcツリー）に置く。
            // オプション名・値はAzahar libretro公式ドキュメント準拠
            // (docs.libretro.com/library/azahar)。HWレンダリング受け口が
            // 未実装のためSoftware描画、CPU JITは無効(インタプリタ/
            // FastInterp経路。JIT認可時の有効化は後段)、2画面は
            // Default Top-Bottom、タッチはポインター転送。
            core.coreOptions = [
                "citra_graphics_api": "Software",
                "citra_use_cpu_jit": "Disabled",
                "citra_use_hw_shader": "Disabled",
                "citra_use_shader_jit": "Disabled",
                "citra_resolution_factor": "2x (800x480)",
                "citra_layout_option": "Default Top-Bottom",
                "citra_swap_screen": "Top Screen",
                "citra_render_3d": "Off (2D)",
                "citra_use_libretro_save_path": "LibRetro Default",
                "citra_enable_touch_touchscreen": "Enabled",
                "citra_enable_mouse_touchscreen": "Enabled",
                "citra_analog_function": "C-Stick",
                "citra_language_value": "Japanese",
                "citra_is_new_3ds": "New 3DS",
                "citra_audio_emulation": "HLE (Fast)",
            ]
            return core
        default:
            return nil
        }
    }

    /// 同梱frameworkが実在するか（未同梱機種をUIで準備中にするため）。
    var isBundled: Bool {
        guard let frameworks = Bundle.main.privateFrameworksURL else { return false }
        let path = frameworks
            .appendingPathComponent("\(frameworkName).framework/\(frameworkName)")
            .path
        return FileManager.default.fileExists(atPath: path)
    }

    // MARK: - 読み込み

    enum CoreError: LocalizedError {
        case frameworkMissing(String)
        case dlopenFailed(String)
        case symbolMissing(String)
        case loadFailed
        case loadFailedDetailed(String)
        var errorDescription: String? {
            switch self {
            case .frameworkMissing(let n): return "コアframeworkが見つかりません: \(n)"
            case .dlopenFailed(let m): return "コアの読み込みに失敗: \(m)"
            case .symbolMissing(let s): return "コアにシンボルがありません: \(s)"
            case .loadFailed: return "ゲームの読み込みに失敗しました"
            case .loadFailedDetailed(let m): return m
            }
        }
    }

    private func openCore() throws {
        if api != nil { return }
        guard let frameworks = Bundle.main.privateFrameworksURL else {
            throw CoreError.frameworkMissing(frameworkName)
        }
        let path = frameworks
            .appendingPathComponent("\(frameworkName).framework/\(frameworkName)")
            .path
        guard FileManager.default.fileExists(atPath: path) else {
            throw CoreError.frameworkMissing(path)
        }
        guard let h = dlopen(path, RTLD_NOW | RTLD_LOCAL) else {
            throw CoreError.dlopenFailed(String(cString: dlerror()))
        }
        handle = h
        api = try LibretroAPI(handle: h)
    }

    func loadGame(at url: URL) throws {
        try openCore()
        guard let api else { throw CoreError.loadFailed }
        stop()

        let documents = FileManager.default
            .urls(for: .documentDirectory, in: .userDomainMask)[0]
        let base0 = url.deletingPathExtension().lastPathComponent
        let savesDir = documents
            .appendingPathComponent("セーブ/\(base0)", isDirectory: true)
        let legacySavesDir = documents
            .appendingPathComponent("Saves/\(console.folderName)", isDirectory: true)
        let systemDir = documents
            .appendingPathComponent("System", isDirectory: true)
        try? FileManager.default.createDirectory(at: savesDir,
                                                 withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: systemDir,
                                                 withIntermediateDirectories: true)
        saveDirectory = savesDir.path
        systemDirectory = systemDir.path
        let base = url.deletingPathExtension().lastPathComponent
        // FCEUmmのFDSはSAVE_RAMとしてディスクイメージ全体を返すため、
        // .srmと混ぜず拡張子を分ける（書き戻し=ディスク書き換え）
        let saveExt = url.pathExtension.lowercased() == "fds" ? "fds" : "srm"
        saveDataURL = savesDir.appendingPathComponent("\(base).\(saveExt)")
        rtcDataURL = savesDir.appendingPathComponent("\(base).rtc")
        // 旧配置のセーブがあれば壊さずコピー移行する
        for name in ["\(base).\(saveExt)", "\(base).rtc"] {
            let old = legacySavesDir.appendingPathComponent(name)
            let new = savesDir.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: old.path),
               !FileManager.default.fileExists(atPath: new.path) {
                try? FileManager.default.copyItem(at: old, to: new)
            }
        }

        romURL = url
        // アップスケーリングをコアオプションへ反映（3DS/N64）
        let gfxScale = GraphicsSettings.effectiveScale(
            forTitle: base, console: console, jitAvailable: JITProbe.probe())
        if console == .nintendo3DS {
            let factors = ["1x (Native 400x240)", "2x (800x480)",
                           "3x (1200x720)", "4x (1600x960)"]
            coreOptions["citra_resolution_factor"] = factors[min(max(gfxScale,1),4)-1]
        }
        if console == .nintendo64 {
            // angrylionはソフトウェア描画のため内部解像度は表示拡大側で効く。
            // 画面サイズ系オプションがあるコアではここで反映する。
            coreOptions["mupen64plus-43screensize"] =
                ["320x240", "640x480", "960x720", "1280x960"][min(max(gfxScale,1),4)-1]
        }

        Self.current = self
        api.setEnvironment(LibretroCallbacks.environment)
        var sysInfo = RetroSystemInfo()
        withUnsafeMutablePointer(to: &sysInfo) {
            api.getSystemInfo(UnsafeMutableRawPointer($0))
        }
        if let v = sysInfo.libraryVersion {
            coreVersion = String(cString: v)
        }
        api.setVideoRefresh(LibretroCallbacks.videoRefresh)
        api.setAudioSample(LibretroCallbacks.audioSample)
        api.setAudioSampleBatch(LibretroCallbacks.audioSampleBatch)
        api.setInputPoll(LibretroCallbacks.inputPoll)
        api.setInputState(LibretroCallbacks.inputState)
        api.initCore()

        // need_fullpath申告コア（Azahar等）や大容量ROMはメモリへ
        // 全読みせずパスだけ渡す。3DS ROMは最大4GB級で全読みは即死する。
        let fileSize = (try? FileManager.default
            .attributesOfItem(atPath: url.path)[.size] as? Int) ?? nil
        let passData = !sysInfo.needFullpath && (fileSize ?? 0) <= 256 * 1024 * 1024
        if passData { romData = try Data(contentsOf: url) } else { romData = nil }
        let loaded: Bool = url.path.withCString { pathPtr in
            if let romData {
                return romData.withUnsafeBytes { raw in
                    var info = RetroGameInfo(path: pathPtr,
                                             data: raw.baseAddress,
                                             size: romData.count, meta: nil)
                    return withUnsafePointer(to: &info) {
                        api.loadGame(UnsafeRawPointer($0))
                    }
                }
            }
            var info = RetroGameInfo(path: pathPtr, data: nil, size: 0, meta: nil)
            return withUnsafePointer(to: &info) {
                api.loadGame(UnsafeRawPointer($0))
            }
        }
        guard loaded else {
            throw CoreError.loadFailedDetailed(console == .nintendo3DS
                ? "3DSゲームの読み込みに失敗しました。復号済み形式（.3ds/.cci/.cxi等）か確認してください（暗号化ROM・CIAは読めません）"
                : "ゲームの読み込みに失敗しました")
        }
        isLoaded = true

        var av = RetroSystemAVInfo()
        withUnsafeMutablePointer(to: &av) {
            api.getSystemAVInfo(UnsafeMutableRawPointer($0))
        }
        if av.timing.sampleRate > 0 { sampleRate = av.timing.sampleRate }
        if av.timing.fps > 0 { fps = av.timing.fps }
        if av.geometry.baseWidth > 0 {
            frameWidth = Int(av.geometry.baseWidth)
            frameHeight = Int(av.geometry.baseHeight)
        }
        restoreMemory(id: 0, from: saveDataURL)  // RETRO_MEMORY_SAVE_RAM
        restoreMemory(id: 1, from: rtcDataURL)   // RETRO_MEMORY_RTC
    }

    private func restoreMemory(id: UInt32, from url: URL?) {
        guard let api, let url,
              let data = try? Data(contentsOf: url), !data.isEmpty,
              let ptr = api.getMemoryData(id) else { return }
        let size = api.getMemorySize(id)
        guard size > 0 else { return }
        data.withUnsafeBytes { raw in
            ptr.copyMemory(from: raw.baseAddress!, byteCount: min(size, data.count))
        }
    }

    /// バッテリーセーブ（SRAM/RTC）をファイルへ書き出す。
    func flushSaveData() {
        guard let api else { return }
        flushMemory(id: 0, to: saveDataURL)
        flushMemory(id: 1, to: rtcDataURL)
        _ = api
    }

    private func flushMemory(id: UInt32, to url: URL?) {
        guard let api, let url, let ptr = api.getMemoryData(id) else { return }
        let size = api.getMemorySize(id)
        guard size > 0 else { return }
        let data = Data(bytes: ptr, count: size)
        try? data.write(to: url, options: .atomic)
    }

    // MARK: - 実行制御

    func start() {
        guard api != nil else { return }
        Self.current = self
        isRunning = true
        startAudio()
    }

    func pause() {
        isRunning = false
        audioPlayer.pause()
        flushSaveData()
    }

    func resume() {
        guard api != nil else { return }
        Self.current = self
        isRunning = true
        startAudio()
    }

    func stop() {
        guard let api, isRunning || isLoaded else {
            isRunning = false
            return
        }
        flushSaveData()
        isRunning = false
        audioPlayer.stop()
        if isLoaded {
            api.unloadGame()
            api.deinitCore()
            romData = nil
            isLoaded = false
        }
        if Self.current === self { Self.current = nil }
    }

    func reset() { api?.reset() }

    /// 1フレーム（倍速分）実行する。表示側のタイマーから呼ばれる。
    func runFrame() {
        guard isRunning, let api else { return }
        let frames = max(1, Int(speed.rounded()))
        for _ in 0..<frames { api.run() }
    }

    func setSpeed(multiplier: Double) {
        speed = min(max(multiplier, 0.25), 5)
    }

    // MARK: - ステート・チート・その他

    func saveState(to url: URL) throws {
        guard let api else { throw CoreError.loadFailed }
        let size = api.serializeSize()
        guard size > 0 else { throw CoreError.loadFailed }
        var data = Data(count: size)
        let ok = data.withUnsafeMutableBytes { raw in
            api.serialize(raw.baseAddress!, size)
        }
        guard ok else { throw CoreError.loadFailed }
        try data.write(to: url, options: .atomic)
    }

    func loadState(from url: URL) throws {
        guard let api else { throw CoreError.loadFailed }
        let data = try Data(contentsOf: url)
        let ok = data.withUnsafeBytes { raw in
            api.unserialize(raw.baseAddress!, data.count)
        }
        guard ok else { throw CoreError.loadFailed }
    }

    func applyCheats(_ cheats: [CheatCode]) {
        guard let api else { return }
        api.cheatReset()
        for (index, cheat) in cheats.enumerated() {
            cheat.code.withCString { api.cheatSet(UInt32(index), true, $0) }
        }
    }

    func rewind(seconds: Double) {
        // 未接続: ステート履歴方式で後段実装（capabilities.rewind = false）
        _ = seconds
    }

    func screenshotPNG() -> Data? {
        guard frameWidth > 0, frameHeight > 0,
              frameRGBA.count >= frameWidth * frameHeight * 4 else { return nil }
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let provider = CGDataProvider(data: frameRGBA as CFData),
              let image = CGImage(width: frameWidth, height: frameHeight,
                                  bitsPerComponent: 8, bitsPerPixel: 32,
                                  bytesPerRow: frameWidth * 4,
                                  space: colorSpace,
                                  bitmapInfo: CGBitmapInfo(rawValue:
                                      CGImageAlphaInfo.premultipliedLast.rawValue),
                                  provider: provider, decode: nil,
                                  shouldInterpolate: false,
                                  intent: .defaultIntent) else { return nil }
        return UIImage(cgImage: image).pngData()
    }

    func setInternalResolution(scale: Int) { _ = scale } // 2D機種は対象外
    func swapDisc(to url: URL) throws { _ = url }        // GB/GBCは対象外
    func setGraphics(scale: Double, textureFilter: String,
                     anisotropic: Int, msaa: Int, adaptive: Bool) {
        _ = (scale, textureFilter, anisotropic, msaa, adaptive)
    }
    func setDisplay(refresh120: Bool, unlockFrameRate: Bool,
                    frameInterpolation: Bool) {
        _ = (refresh120, unlockFrameRate, frameInterpolation)
    }

    // MARK: - 入力

    func setButton(_ button: EmuButton, player: Int, pressed: Bool) {
        if pressed {
            buttons[player, default: []].insert(button)
        } else {
            buttons[player]?.remove(button)
        }
    }

    func setAnalogStick(player: Int, x: Float, y: Float) {
        analogSticks[player] = (x, y)
    }

    func setRightAnalogStick(player: Int, x: Float, y: Float) {
        rightAnalogSticks[player] = (x, y)
    }

    func setTouch(x: Float, y: Float, pressed: Bool) {
        touchState = (x, y, pressed)
    }

    /// libretro入力コールバックから呼ばれる。
    fileprivate func inputState(port: UInt32, device: UInt32,
                                index: UInt32, id: UInt32) -> Int16 {
        if device == 5 { // RETRO_DEVICE_ANALOG
            // index 0=左スティック / 1=右スティック（3DS Cスティック等）
            let stick = index == 1
                ? (rightAnalogSticks[Int(port)] ?? (0, 0))
                : (analogSticks[Int(port)] ?? (0, 0))
            let value = id == 0 ? stick.x : -stick.y
            return Int16(max(-1, min(1, value)) * 32767)
        }
        if device == 6 { // RETRO_DEVICE_POINTER
            switch id {
            case 0: return Int16(max(-1, min(1, touchState.x)) * 32767)
            case 1: return Int16(max(-1, min(1, touchState.y)) * 32767)
            case 2: return touchState.pressed ? 1 : 0
            default: return 0
            }
        }
        guard device == 1 /* RETRO_DEVICE_JOYPAD */ else { return 0 }
        let pressed = buttons[Int(port)] ?? []
        if id == 256 { // RETRO_DEVICE_ID_JOYPAD_MASK
            var mask: Int16 = 0
            for button in pressed {
                if let retroID = Self.retroJoypadID(for: button) {
                    mask |= Int16(1) << Int16(retroID)
                }
            }
            return mask
        }
        return pressed.contains { Self.retroJoypadID(for: $0) == id } ? 1 : 0
    }

    private static func retroJoypadID(for button: EmuButton) -> UInt32? {
        switch button {
        case .b: return 0
        case .y: return 1
        case .select: return 2
        case .start: return 3
        case .up: return 4
        case .down: return 5
        case .left: return 6
        case .right: return 7
        case .a: return 8
        case .x: return 9
        case .l: return 10
        case .r: return 11
        case .zl: return 12
        case .zr: return 13
        case .cUp, .cDown, .cLeft, .cRight: return nil
        }
    }

    // MARK: - コールバック受け口

    fileprivate func handleEnvironment(cmd: UInt32,
                                       data: UnsafeMutableRawPointer?) -> Bool {
        switch cmd {
        case 10: // SET_PIXEL_FORMAT
            if let data {
                pixelFormat = data.load(as: Int32.self)
            }
            return true
        case 9, 31: // GET_SYSTEM_DIRECTORY / GET_SAVE_DIRECTORY
            guard let data else { return false }
            let dir = cmd == 9 ? systemDirectory : saveDirectory
            // コアはポインタを保持するため、NSStringのUTF8バッファを渡す
            let ns = dir as NSString
            data.storeBytes(of: ns.utf8String, as: UnsafePointer<CChar>?.self)
            return true
        case 3: // GET_CAN_DUPE
            data?.storeBytes(of: true, as: Bool.self)
            return true
        case 15: // GET_VARIABLE
            guard let data else { return false }
            var variable = data.load(as: RetroVariable.self)
            guard let keyPtr = variable.key,
                  let value = coreOptions[String(cString: keyPtr)] else {
                variable.value = nil
                data.storeBytes(of: variable, as: RetroVariable.self)
                return false // 未指定はコア既定値
            }
            let cstr = strdup(value)!
            optionCStringStorage.append(cstr)
            variable.value = UnsafePointer(cstr)
            data.storeBytes(of: variable, as: RetroVariable.self)
            return true
        case 16, 35, 54, 55, 68, 69: // SET_VARIABLES / CONTROLLER_INFO / CORE_OPTIONS*
            return true
        case 24: // GET_INPUT_DEVICE_CAPABILITIES
            // JOYPAD(1) | ANALOG(5) | POINTER(6)
            data?.storeBytes(of: UInt64((1 << 1) | (1 << 5) | (1 << 6)),
                             as: UInt64.self)
            return true
        case 17: // GET_VARIABLE_UPDATE
            data?.storeBytes(of: false, as: Bool.self)
            return true
        case 39: // GET_LANGUAGE
            data?.storeBytes(of: UInt32(1), as: UInt32.self) // Japanese
            return true
        case 53: // GET_CORE_OPTIONS_VERSION: 旧形式でよい
            data?.storeBytes(of: UInt32(0), as: UInt32.self)
            return true
        case 60: // GET_MESSAGE_INTERFACE_VERSION
            data?.storeBytes(of: UInt32(0), as: UInt32.self)
            return true
        case 32: // SET_SYSTEM_AV_INFO
            if let data {
                let av = data.load(as: RetroSystemAVInfo.self)
                if av.timing.sampleRate > 0 { sampleRate = av.timing.sampleRate }
        if av.timing.fps > 0 { fps = av.timing.fps }
            }
            return true
        case 30: // GET_CORE_ASSETS_DIRECTORY
            guard let data else { return false }
            let ns = systemDirectory as NSString
            data.storeBytes(of: ns.utf8String, as: UnsafePointer<CChar>?.self)
            return true
        case 27: // GET_LOG_INTERFACE
            guard let data else { return false }
            data.storeBytes(of: LibretroCallbacks.logFn,
                            as: RetroLogFn.self)
            return true
        case 14, 44: // SET_HW_RENDER / GET_PREFERRED_HW_RENDER
            return false // HWレンダリング受け口未実装。Software描画で動かす
        case 18, 19, 20, 21, 22, 34, 37, 38, 41, 42, 43, 46, 47, 48, 49,
             50, 51, 52, 56, 57, 58, 59, 61, 62, 63, 64, 65, 66, 67, 70, 71:
            // フレーム時間/音声コールバック・ディスク制御・サブシステム等は
            // 未対応。falseでコア側が通常経路に落とす。
            return false
        default:
            return false
        }
    }

    fileprivate func handleVideo(data: UnsafeRawPointer?, width: UInt32,
                                 height: UInt32, pitch: Int) {
        guard let data, width > 0, height > 0 else { return }
        let w = Int(width), h = Int(height)
        var rgba = Data(count: w * h * 4)
        rgba.withUnsafeMutableBytes { dstRaw in
            let dst = dstRaw.bindMemory(to: UInt8.self)
            for y in 0..<h {
                let row = data.advanced(by: y * pitch)
                for x in 0..<w {
                    let o = (y * w + x) * 4
                    switch pixelFormat {
                    case 1: // XRGB8888
                        let px = row.load(fromByteOffset: x * 4, as: UInt32.self)
                        dst[o] = UInt8((px >> 16) & 0xFF)
                        dst[o + 1] = UInt8((px >> 8) & 0xFF)
                        dst[o + 2] = UInt8(px & 0xFF)
                    case 0: // 0RGB1555
                        let px = row.load(fromByteOffset: x * 2, as: UInt16.self)
                        dst[o] = UInt8(((px >> 10) & 0x1F) << 3)
                        dst[o + 1] = UInt8(((px >> 5) & 0x1F) << 3)
                        dst[o + 2] = UInt8((px & 0x1F) << 3)
                    default: // RGB565
                        let px = row.load(fromByteOffset: x * 2, as: UInt16.self)
                        dst[o] = UInt8(((px >> 11) & 0x1F) << 3)
                        dst[o + 1] = UInt8(((px >> 5) & 0x3F) << 2)
                        dst[o + 2] = UInt8((px & 0x1F) << 3)
                    }
                    dst[o + 3] = 0xFF
                }
            }
        }
        frameRGBA = rgba
        frameWidth = w
        frameHeight = h
        frameCounter += 1
    }

    fileprivate func handleAudioBatch(data: UnsafePointer<Int16>?,
                                      frames: Int) -> Int {
        guard let data, frames > 0, speed <= 1 else { return frames }
        enqueueAudio(data: data, frames: frames)
        return frames
    }

    fileprivate func handleAudioSample(left: Int16, right: Int16) {
        var pair: [Int16] = [left, right]
        pair.withUnsafeBufferPointer { buf in
            _ = handleAudioBatch(data: buf.baseAddress, frames: 1)
        }
    }

    // MARK: - 音声

    private func startAudio() {
        if !audioConfigured {
            guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate,
                                             channels: 2) else { return }
            audioEngine.attach(audioPlayer)
            audioEngine.connect(audioPlayer, to: audioEngine.mainMixerNode,
                                format: format)
            audioConfigured = true
        }
        try? AVAudioSession.sharedInstance()
            .setCategory(.playback, mode: .default)
        try? AVAudioSession.sharedInstance().setActive(true)
        if !audioEngine.isRunning { try? audioEngine.start() }
        if !audioPlayer.isPlaying { audioPlayer.play() }
    }

    private func enqueueAudio(data: UnsafePointer<Int16>, frames: Int) {
        guard audioConfigured else { return }
        audioLock.lock()
        let queued = queuedAudioBuffers
        audioLock.unlock()
        guard queued < 12 else { return } // 遅延が溜まったら捨てる
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate,
                                         channels: 2),
              let buffer = AVAudioPCMBuffer(pcmFormat: format,
                                            frameCapacity: AVAudioFrameCount(frames))
        else { return }
        buffer.frameLength = AVAudioFrameCount(frames)
        guard let channels = buffer.floatChannelData else { return }
        for i in 0..<frames {
            channels[0][i] = Float(data[i * 2]) / 32768.0
            channels[1][i] = Float(data[i * 2 + 1]) / 32768.0
        }
        audioLock.lock()
        queuedAudioBuffers += 1
        audioLock.unlock()
        audioPlayer.scheduleBuffer(buffer) { [weak self] in
            guard let self else { return }
            self.audioLock.lock()
            self.queuedAudioBuffers = max(0, self.queuedAudioBuffers - 1)
            self.audioLock.unlock()
        }
    }
}

// MARK: - libretro C API（公開仕様の型・定数のみを自前定義）

struct RetroGameInfo {
    var path: UnsafePointer<CChar>?
    var data: UnsafeRawPointer?
    var size: Int
    var meta: UnsafePointer<CChar>?
}

struct RetroSystemInfo {
    var libraryName: UnsafePointer<CChar>?
    var libraryVersion: UnsafePointer<CChar>?
    var validExtensions: UnsafePointer<CChar>?
    var needFullpath: Bool = false
    var blockExtract: Bool = false
}

struct RetroGameGeometry {
    var baseWidth: UInt32 = 0
    var baseHeight: UInt32 = 0
    var maxWidth: UInt32 = 0
    var maxHeight: UInt32 = 0
    var aspectRatio: Float = 0
}

struct RetroSystemTiming {
    var fps: Double = 0
    var sampleRate: Double = 0
}

struct RetroSystemAVInfo {
    var geometry = RetroGameGeometry()
    var timing = RetroSystemTiming()
}

struct RetroVariable {
    var key: UnsafePointer<CChar>?
    var value: UnsafePointer<CChar>?
}

typealias RetroEnvironmentFn = @convention(c) (UInt32, UnsafeMutableRawPointer?) -> Bool
typealias RetroVideoRefreshFn = @convention(c) (UnsafeRawPointer?, UInt32, UInt32, Int) -> Void
typealias RetroAudioSampleFn = @convention(c) (Int16, Int16) -> Void
typealias RetroAudioSampleBatchFn = @convention(c) (UnsafePointer<Int16>?, Int) -> Int
typealias RetroInputPollFn = @convention(c) () -> Void
typealias RetroLogFn = @convention(c) (UInt32, UnsafePointer<CChar>?) -> Void
typealias RetroInputStateFn = @convention(c) (UInt32, UInt32, UInt32, UInt32) -> Int16

private enum LibretroCallbacks {
    static let environment: RetroEnvironmentFn = { cmd, data in
        LibretroCore.currentCore?.handleEnvironment(cmd: cmd, data: data) ?? false
    }
    static let videoRefresh: RetroVideoRefreshFn = { data, width, height, pitch in
        LibretroCore.currentCore?.handleVideo(data: data, width: width,
                                              height: height, pitch: pitch)
    }
    static let audioSample: RetroAudioSampleFn = { left, right in
        LibretroCore.currentCore?.handleAudioSample(left: left, right: right)
    }
    static let audioSampleBatch: RetroAudioSampleBatchFn = { data, frames in
        LibretroCore.currentCore?.handleAudioBatch(data: data, frames: frames) ?? frames
    }
    static let inputPoll: RetroInputPollFn = {}
    static let logFn: RetroLogFn = { _, _ in } // コアログは捨てる（実機ログ共有は後段）
    static let inputState: RetroInputStateFn = { port, device, index, id in
        LibretroCore.currentCore?
            .inputState(port: port, device: device, index: index, id: id) ?? 0
    }
}

extension LibretroCore {
    fileprivate static var currentCore: LibretroCore? { current }
}

/// dlsymで解決した関数表。
private struct LibretroAPI {
    typealias SetEnvironment = @convention(c) (RetroEnvironmentFn) -> Void
    typealias SetVideoRefresh = @convention(c) (RetroVideoRefreshFn) -> Void
    typealias SetAudioSample = @convention(c) (RetroAudioSampleFn) -> Void
    typealias SetAudioSampleBatch = @convention(c) (RetroAudioSampleBatchFn) -> Void
    typealias SetInputPoll = @convention(c) (RetroInputPollFn) -> Void
    typealias SetInputState = @convention(c) (RetroInputStateFn) -> Void
    typealias VoidFn = @convention(c) () -> Void
    typealias GetSystemInfo = @convention(c) (UnsafeMutableRawPointer) -> Void
    typealias GetSystemAVInfo = @convention(c) (UnsafeMutableRawPointer) -> Void
    typealias LoadGame = @convention(c) (UnsafeRawPointer) -> Bool
    typealias SerializeSize = @convention(c) () -> Int
    typealias Serialize = @convention(c) (UnsafeMutableRawPointer, Int) -> Bool
    typealias Unserialize = @convention(c) (UnsafeRawPointer, Int) -> Bool
    typealias GetMemoryData = @convention(c) (UInt32) -> UnsafeMutableRawPointer?
    typealias GetMemorySize = @convention(c) (UInt32) -> Int
    typealias CheatReset = @convention(c) () -> Void
    typealias CheatSet = @convention(c) (UInt32, Bool, UnsafePointer<CChar>) -> Void

    let setEnvironment: SetEnvironment
    let setVideoRefresh: SetVideoRefresh
    let setAudioSample: SetAudioSample
    let setAudioSampleBatch: SetAudioSampleBatch
    let setInputPoll: SetInputPoll
    let setInputState: SetInputState
    let initCore: VoidFn
    let deinitCore: VoidFn
    let getSystemInfo: GetSystemInfo
    let getSystemAVInfo: GetSystemAVInfo
    let loadGame: LoadGame
    let unloadGame: VoidFn
    let run: VoidFn
    let reset: VoidFn
    let serializeSize: SerializeSize
    let serialize: Serialize
    let unserialize: Unserialize
    let getMemoryData: GetMemoryData
    let getMemorySize: GetMemorySize
    let cheatReset: CheatReset
    let cheatSet: CheatSet

    init(handle: UnsafeMutableRawPointer) throws {
        func sym<T>(_ name: String, as type: T.Type) throws -> T {
            guard let ptr = dlsym(handle, name) else {
                throw LibretroCore.CoreError.symbolMissing(name)
            }
            return unsafeBitCast(ptr, to: T.self)
        }
        setEnvironment = try sym("retro_set_environment", as: SetEnvironment.self)
        setVideoRefresh = try sym("retro_set_video_refresh", as: SetVideoRefresh.self)
        setAudioSample = try sym("retro_set_audio_sample", as: SetAudioSample.self)
        setAudioSampleBatch = try sym("retro_set_audio_sample_batch",
                                      as: SetAudioSampleBatch.self)
        setInputPoll = try sym("retro_set_input_poll", as: SetInputPoll.self)
        setInputState = try sym("retro_set_input_state", as: SetInputState.self)
        initCore = try sym("retro_init", as: VoidFn.self)
        deinitCore = try sym("retro_deinit", as: VoidFn.self)
        getSystemInfo = try sym("retro_get_system_info", as: GetSystemInfo.self)
        getSystemAVInfo = try sym("retro_get_system_av_info", as: GetSystemAVInfo.self)
        loadGame = try sym("retro_load_game", as: LoadGame.self)
        unloadGame = try sym("retro_unload_game", as: VoidFn.self)
        run = try sym("retro_run", as: VoidFn.self)
        reset = try sym("retro_reset", as: VoidFn.self)
        serializeSize = try sym("retro_serialize_size", as: SerializeSize.self)
        serialize = try sym("retro_serialize", as: Serialize.self)
        unserialize = try sym("retro_unserialize", as: Unserialize.self)
        getMemoryData = try sym("retro_get_memory_data", as: GetMemoryData.self)
        getMemorySize = try sym("retro_get_memory_size", as: GetMemorySize.self)
        cheatReset = try sym("retro_cheat_reset", as: CheatReset.self)
        cheatSet = try sym("retro_cheat_set", as: CheatSet.self)
    }
}
