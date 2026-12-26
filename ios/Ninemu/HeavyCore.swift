// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// 重い機種（3DS=Azahar / GC・Wii=iCube(Dolphin) / Wii U=77U(Cemu)）の
/// 共通アダプタ層。
///
/// コア本体は各上流を framework として同梱し、dlopen で読み込む。
/// 実行エントリは Ninemu 独自の薄い C ABI（下記シンボル）で受け渡す想定で、
/// 上流コア側にこの ABI を実装するブリッジを足して初めて「対応済み」になる。
/// framework が同梱されていても ABI シンボルが無ければ未対応として扱い、
/// UI に「準備中」と出す（ビルド同梱と実機で動くことは別物）。
///
///   void* ninemu_heavy_create(int console_id);
///   int   ninemu_heavy_load(void* core, const char* rom_path,
///                           const char* save_dir, int jit_available);
///   void  ninemu_heavy_run_frame(void* core);
///   void  ninemu_heavy_set_button(void* core, int player, int button, int pressed);
///   void  ninemu_heavy_set_stick(void* core, int player, float x, float y);
///   void  ninemu_heavy_set_touch(void* core, float x, float y, int pressed);
///   void  ninemu_heavy_shake(void* core, int direction, float strength_g);
///   void  ninemu_heavy_pointer(void* core, float x, float y, int pressed);
///   void  ninemu_heavy_destroy(void* core);
final class HeavyCore: NSObject, EmulatorCore, Identifiable {
    enum Kind {
        case azahar   // 3DS
        case dolphin  // GC / Wii (iCube)
        case cemu     // Wii U (77U、AGPLスクリプト除外)

        var frameworkName: String {
            switch self {
            case .azahar: return "AzaharCore"
            case .dolphin: return "DolphinBridge"
            case .cemu: return "CemuCore"
            }
        }
        var coreName: String {
            switch self {
            case .azahar: return "Azahar"
            case .dolphin: return "Dolphin (iCube)"
            case .cemu: return "Cemu (77U)"
            }
        }
        var licenseName: String {
            switch self {
            case .azahar: return "GPL-3.0"
            case .dolphin: return "GPL-2.0-or-later"
            case .cemu: return "MPL-2.0"
            }
        }
        /// セーブ配置先の相対パス（Documents/Saves/<console>/ 配下）。
        /// 形式は docs/cores.md / docs/save-import.md 参照。
        var saveLayoutNote: String {
            switch self {
            case .azahar: return "sdmc/NANDツリー（タイトルID配下savedata）をフォルダ単位で配置"
            case .dolphin: return "GC=.gci/.raw、Wii=NANDツリー/.bin を配置"
            case .cemu: return "mlc01/usr/save/<タイトルID>/ をフォルダ単位で配置"
            }
        }
    }

    let console: Console
    let kind: Kind
    var coreName: String { kind.coreName }
    var coreVersion: String { "同梱framework参照" }
    var licenseName: String { kind.licenseName }
    var usesJITWhenAvailable: Bool { true }
    var supportedSpeeds: [Double] { [1, 2] }
    var supportsRewind: Bool { false }
    private(set) var saveDataURL: URL?

    // 入力状態（コア未接続でも保持し、接続時にそのまま渡す）
    private var buttons: [Int: Set<EmuButton>] = [:]
    private var sticks: [Int: (Float, Float)] = [:]
    private var touch: (Float, Float, Bool) = (0.5, 0.5, false)
    /// Wiiポインター（タッチ既定）。座標は画面相対 0...1。
    private(set) var pointer: (Float, Float, Bool) = (0.5, 0.5, false)
    /// Wii U GamePad画面レイアウト。TV大+GamePad小が既定。
    enum GamePadLayout: String, CaseIterable {
        case tvAndGamePad, tvOnly, gamePadOnly, swapped, pictureInPicture
    }
    var gamePadLayout: GamePadLayout = .tvAndGamePad {
        didSet { forwardLayout() }
    }
    private var speed: Double = 1
    private var internalScale: Int = 2

    private var handle: UnsafeMutableRawPointer?
    private var nativeCore: UnsafeMutableRawPointer?

    init(console: Console, kind: Kind) {
        self.console = console
        self.kind = kind
    }

    static func make(console: Console) -> HeavyCore? {
        switch console {
        case .nintendo3DS: return HeavyCore(console: console, kind: .azahar)
        case .gameCube, .wii: return HeavyCore(console: console, kind: .dolphin)
        case .wiiU: return HeavyCore(console: console, kind: .cemu)
        default: return nil
        }
    }

    private var frameworkBinaryURL: URL? {
        Bundle.main.privateFrameworksURL?
            .appendingPathComponent("\(kind.frameworkName).framework/\(kind.frameworkName)")
    }

    /// framework が同梱されているか（ビルド同梱の確認用）。
    var isBundled: Bool {
        guard let url = frameworkBinaryURL else { return false }
        return FileManager.default.fileExists(atPath: url.path)
    }

    /// 実行ABIシンボルまで揃っているか。これが true のときだけ対応済み扱い。
    var hasExecutionEntry: Bool {
        // CemuCoreはMinimumOSVersion 26.0。26未満でdlopenするとdyldが落ちるため呼ばない。
        if kind == .cemu {
            if #available(iOS 26.0, *) {} else { return false }
        }
        guard isBundled, let url = frameworkBinaryURL,
              let h = dlopen(url.path, RTLD_NOW | RTLD_LOCAL) else { return false }
        defer { dlclose(h) }
        return dlsym(h, "ninemu_heavy_create") != nil
            && dlsym(h, "ninemu_heavy_load") != nil
    }

    enum HeavyError: LocalizedError {
        case frameworkMissing(String)
        case executionEntryMissing(String)
        case loadFailed(String)
        var errorDescription: String? {
            switch self {
            case .frameworkMissing(let n):
                return "コアframeworkが同梱されていません: \(n)"
            case .executionEntryMissing(let n):
                return "\(n) は同梱ビルド段階で、実行ブリッジ未接続のためまだ起動できません"
            case .loadFailed(let m):
                return "ゲームの読み込みに失敗しました: \(m)"
            }
        }
    }

    /// Dolphinブリッジ用: CAMetalLayerを渡して起動する。
    var metalLayer: UnsafeMutableRawPointer?
    /// Wii U GamePad (DRC) 用レイヤー。TVとは別CAMetalLayer。
    var gamePadLayer: UnsafeMutableRawPointer?
    var gamePadWidth: Float = 854
    var gamePadHeight: Float = 480
    var layerWidth: Float = 0
    var layerHeight: Float = 0
    var layerScale: Float = 2

    func loadGame(at url: URL) throws {
        if kind == .cemu {
            if #available(iOS 26.0, *) {} else {
                throw HeavyError.loadFailed("Wii UコアはiOS 26以降でのみ起動できます（77UがMetal 4前提）。他の機種はそのまま使えます。")
            }
            let ext = url.pathExtension.lowercased()
            if !["wua", "wud", "wux", "rpx"].contains(ext),
               !((try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false) {
                throw HeavyError.loadFailed("Wii U形式ではありません（.wua / .wud / .wux / .rpx / 展開フォルダ）。")
            }
        }
        guard isBundled, let fw = frameworkBinaryURL else {
            throw HeavyError.frameworkMissing(kind.frameworkName)
        }
        CrashLog.mark("コア読み込み: \(kind.frameworkName)")
        guard let h = dlopen(fw.path, RTLD_NOW | RTLD_LOCAL) else {
            throw HeavyError.loadFailed(String(cString: dlerror()))
        }
        handle = h
        typealias CreateFn = @convention(c) (Int32) -> UnsafeMutableRawPointer?
        typealias LoadFn = @convention(c) (UnsafeMutableRawPointer?, UnsafePointer<CChar>,
                                           UnsafePointer<CChar>, Int32,
                                           UnsafeMutableRawPointer?,
                                           Float, Float, Float) -> Int32
        guard let createSym = dlsym(h, "ninemu_heavy_create"),
              let loadSym = dlsym(h, "ninemu_heavy_load") else {
            throw HeavyError.executionEntryMissing(coreName)
        }
        let create = unsafeBitCast(createSym, to: CreateFn.self)
        let load = unsafeBitCast(loadSym, to: LoadFn.self)
        let consoleID: Int32 = switch console {
        case .nintendo3DS: 0
        case .gameCube: 1
        case .wii: 2
        case .wiiU: 3
        default: -1
        }
        guard let core = create(consoleID) else {
            throw HeavyError.loadFailed("コア生成に失敗")
        }
        nativeCore = core
        // セーブ配置先（インポートしたセーブはここへ置かれる）
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let title = url.deletingPathExtension().lastPathComponent
        let saveDir = docs.appendingPathComponent("セーブ/\(title)", isDirectory: true)
        let legacySaveDir = docs.appendingPathComponent("Saves/\(console.folderName)", isDirectory: true)
        try? FileManager.default.createDirectory(at: saveDir, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: legacySaveDir, withIntermediateDirectories: true)
        saveDataURL = saveDir
        if kind == .dolphin {
            mergeSharedMii(docs: docs)
            if console == .wii {
                installWiiSaveFiles(docs: docs, saveDir: saveDir, romURL: url)
            }
        }
        // DolphinUser / mlc01 実体へのリンクをゲーム名フォルダ配下に置く
        let fm = FileManager.default
        let dolphinUser = docs.appendingPathComponent("DolphinUser", isDirectory: true)
        try? fm.createDirectory(at: dolphinUser, withIntermediateDirectories: true)
        let duLink = saveDir.appendingPathComponent("DolphinUser")
        if !fm.fileExists(atPath: duLink.path) {
            try? fm.createSymbolicLink(at: duLink, withDestinationURL: dolphinUser)
        }
        if kind == .cemu { prepareCemuSaveLayout(docs: docs, saveDir: legacySaveDir)
            let mlcLink = saveDir.appendingPathComponent("mlc01")
            if !fm.fileExists(atPath: mlcLink.path) {
                try? fm.createSymbolicLink(at: mlcLink,
                    withDestinationURL: legacySaveDir.appendingPathComponent("mlc01", isDirectory: true))
            }
        }
        // JIT判定は実プローブ（JITProbe）で接続する。無ければインタプリタ系へ落とす想定。
        // GamePadレイヤーを先に接続（TVはload引数で渡す）
        if kind == .cemu, let sym = dlsym(h, "ninemu_heavy_set_gamepad_layer") {
            typealias Fn = @convention(c) (UnsafeMutableRawPointer?,
                                           UnsafeMutableRawPointer?,
                                           Float, Float) -> Void
            unsafeBitCast(sym, to: Fn.self)(core, gamePadLayer,
                                            gamePadWidth, gamePadHeight)
            forwardLayout(handle: h, core: core)
        }
        let jit: Int32 = JITProbe.probe() ? 1 : 0
        internalScale = GraphicsSettings.effectiveScale(
            forTitle: title, console: console, jitAvailable: jit != 0)
        forwardGraphics()
        CrashLog.mark("ゲーム起動: \(title) scale=\(internalScale) jit=\(jit)")
        let rc = url.path.withCString { rom in
            saveDir.path.withCString { save in
                load(core, rom, save, jit, metalLayer,
                     layerWidth, layerHeight, layerScale)
            }
        }
        if rc != 0 {
            var detail = "rc=\(rc)"
            if let sym = dlsym(h, "ninemu_heavy_last_error") {
                typealias ErrFn = @convention(c) (UnsafeMutableRawPointer?)
                    -> UnsafePointer<CChar>?
                if let cstr = unsafeBitCast(sym, to: ErrFn.self)(core) {
                    detail = String(cString: cstr)
                }
            }
            throw HeavyError.loadFailed(detail)
        }
    }

    /// 共有Mii: DolphinUser/Wii/shared2/menu/FaceLib/RFL_DB.dat を正とし
    /// 全Wiiゲームで共有する。ゲーム別セーブ内にMiiデータ(RFL_DB.dat)が
    /// あれば、共有側が無い場合のみ取り込む（上書きで消さない）。
    /// 共有側がある場合は取り込み元を MiiImport/<フォルダ名>/ に保管する。
    private func mergeSharedMii(docs: URL) {
        let fm = FileManager.default
        let shared = docs.appendingPathComponent(
            "DolphinUser/Wii/shared2/menu/FaceLib/RFL_DB.dat")
        let savesRoot = docs.appendingPathComponent("セーブ", isDirectory: true)
        guard let games = try? fm.contentsOfDirectory(
            at: savesRoot, includingPropertiesForKeys: nil) else { return }
        for gameDir in games {
            guard let files = fm.enumerator(at: gameDir,
                includingPropertiesForKeys: nil) else { continue }
            for case let file as URL in files
            where file.lastPathComponent == "RFL_DB.dat" {
                if !fm.fileExists(atPath: shared.path) {
                    try? fm.createDirectory(
                        at: shared.deletingLastPathComponent(),
                        withIntermediateDirectories: true)
                    try? fm.copyItem(at: file, to: shared)
                } else if file.path != shared.path {
                    let keep = docs.appendingPathComponent(
                        "DolphinUser/MiiImport/\(gameDir.lastPathComponent)",
                        isDirectory: true)
                    let dest = keep.appendingPathComponent("RFL_DB.dat")
                    if !fm.fileExists(atPath: dest.path) {
                        try? fm.createDirectory(at: keep,
                                                withIntermediateDirectories: true)
                        try? fm.copyItem(at: file, to: dest)
                    }
                }
            }
        }
    }

    /// ディスクID（先頭4文字）を読む。ISOは先頭、WBFSは0x100。
    private func discID4(_ url: URL) -> String? {
        guard let fh = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? fh.close() }
        func readAt(_ offset: UInt64) -> String? {
            try? fh.seek(toOffset: offset)
            guard let data = try? fh.read(upToCount: 4), data.count == 4,
                  let str = String(data: data, encoding: .ascii),
                  str.allSatisfy({ $0.isLetter || $0.isNumber }) else { return nil }
            return str
        }
        if let magic = readAt(0), magic == "WBFS" { return readAt(0x100) }
        return readAt(0)
    }

    /// 「セーブ/<ゲーム名>/」に置かれたWiiセーブ実ファイル
    /// (rksys.dat / banner.bin / wc24dl.vff / wc24scr.vff 等) を
    /// 共有NANDの該当タイトルセーブへ配置する。
    /// 配置先: DolphinUser/Wii/title/00010000/<タイトルID下位>/data/
    /// 既存ファイルは上書き前に .bak へ退避する（消さない）。
    private func installWiiSaveFiles(docs: URL, saveDir: URL, romURL: URL) {
        guard let id4 = discID4(romURL) else { return }
        let hex = id4.utf8.map { String(format: "%02x", $0) }.joined()
        let fm = FileManager.default
        let dataDir = docs.appendingPathComponent(
            "DolphinUser/Wii/title/00010000/\(hex)/data", isDirectory: true)
        let known = ["rksys.dat", "banner.bin", "wc24dl.vff", "wc24scr.vff"]
        let importDir = docs.appendingPathComponent("セーブ/取り込みセーブ",
                                                    isDirectory: true)
        for name in known {
            var src = saveDir.appendingPathComponent(name)
            if !fm.fileExists(atPath: src.path) {
                src = importDir.appendingPathComponent(name)
            }
            guard fm.fileExists(atPath: src.path) else { continue }
            try? fm.createDirectory(at: dataDir, withIntermediateDirectories: true)
            let dest = dataDir.appendingPathComponent(name)
            if fm.fileExists(atPath: dest.path) {
                let srcSize = (try? fm.attributesOfItem(atPath: src.path)[.size] as? Int) ?? -1
                let dstSize = (try? fm.attributesOfItem(atPath: dest.path)[.size] as? Int) ?? -2
                if srcSize == dstSize { continue }
                let bak = dataDir.appendingPathComponent(name + ".bak")
                if !fm.fileExists(atPath: bak.path) {
                    try? fm.copyItem(at: dest, to: bak)
                }
                try? fm.removeItem(at: dest)
            }
            try? fm.copyItem(at: src, to: dest)
        }
    }

    /// Cemuセーブ配置: Documents/mlc01 -> Saves/wiiU/mlc01 シンボリックリンク。
    /// 取り込んだCemu形式フォルダ (mlc01/usr/save/<titleID>/) がそのまま実体になる。
    private func prepareCemuSaveLayout(docs: URL, saveDir: URL) {
        let fm = FileManager.default
        let target = saveDir.appendingPathComponent("mlc01", isDirectory: true)
        try? fm.createDirectory(at: target.appendingPathComponent("usr/save"),
                                withIntermediateDirectories: true)
        let link = docs.appendingPathComponent("mlc01")
        if (try? fm.destinationOfSymbolicLink(atPath: link.path)) == nil,
           !fm.fileExists(atPath: link.path) {
            try? fm.createSymbolicLink(at: link, withDestinationURL: target)
        }
        // 自分で用意したkeys.txtがセーブ側にあればDocumentsへ配置 (.wud/.wux用)
        let keysSrc = saveDir.appendingPathComponent("keys.txt")
        let keysDst = docs.appendingPathComponent("keys.txt")
        if fm.fileExists(atPath: keysSrc.path), !fm.fileExists(atPath: keysDst.path) {
            try? fm.copyItem(at: keysSrc, to: keysDst)
        }
    }
    private func forwardLayout(handle h: UnsafeMutableRawPointer? = nil,
                               core c: UnsafeMutableRawPointer? = nil) {
        guard let h = h ?? handle, let core = c ?? nativeCore,
              let sym = dlsym(h, "ninemu_heavy_set_layout") else { return }
        typealias Fn = @convention(c) (UnsafeMutableRawPointer?, Int32) -> Void
        let idx = GamePadLayout.allCases.firstIndex(of: gamePadLayout) ?? 0
        unsafeBitCast(sym, to: Fn.self)(core, Int32(idx))
        // 入れ替え等でレイヤー割当が変わったら再接続する
        if kind == .cemu, nativeCore != nil {
            if let s2 = dlsym(h, "ninemu_heavy_set_tv_layer") {
                typealias F2 = @convention(c) (UnsafeMutableRawPointer?,
                                               UnsafeMutableRawPointer?,
                                               Float, Float) -> Void
                unsafeBitCast(s2, to: F2.self)(core, metalLayer,
                                               layerWidth, layerHeight)
            }
            setGamePadLayerSize(width: gamePadWidth, height: gamePadHeight)
        }
    }
    func setGamePadLayerSize(width: Float, height: Float) {
        gamePadWidth = width; gamePadHeight = height
        guard kind == .cemu, let h = handle, let core = nativeCore,
              let sym = dlsym(h, "ninemu_heavy_set_gamepad_layer") else { return }
        typealias Fn = @convention(c) (UnsafeMutableRawPointer?,
                                       UnsafeMutableRawPointer?,
                                       Float, Float) -> Void
        unsafeBitCast(sym, to: Fn.self)(core, gamePadLayer, width, height)
    }
    func start() {}
    func pause() { setPaused(true) }
    func resume() { setPaused(false) }
    private func setPaused(_ paused: Bool) {
        guard let h = handle, let core = nativeCore,
              let sym = dlsym(h, "ninemu_heavy_pause") else { return }
        typealias Fn = @convention(c) (UnsafeMutableRawPointer?, Int32) -> Void
        unsafeBitCast(sym, to: Fn.self)(core, paused ? 1 : 0)
    }
    var isRunningNative: Bool {
        guard let h = handle, let core = nativeCore,
              let sym = dlsym(h, "ninemu_heavy_is_running") else { return false }
        typealias Fn = @convention(c) (UnsafeMutableRawPointer?) -> Int32
        return unsafeBitCast(sym, to: Fn.self)(core) != 0
    }
    func setLayerSize(width: Float, height: Float) {
        layerWidth = width; layerHeight = height
        guard let h = handle, let core = nativeCore,
              let sym = dlsym(h, "ninemu_heavy_set_layer_size") else { return }
        typealias Fn = @convention(c) (UnsafeMutableRawPointer?, Float, Float) -> Void
        unsafeBitCast(sym, to: Fn.self)(core, width, height)
    }
    func setRightStick(player: Int, x: Float, y: Float) {
        guard let h = handle, let core = nativeCore,
              let sym = dlsym(h, "ninemu_heavy_set_stick2") else { return }
        typealias Fn = @convention(c) (UnsafeMutableRawPointer?, Int32, Float, Float) -> Void
        unsafeBitCast(sym, to: Fn.self)(core, Int32(player), x, y)
    }
    func stop() {
        if let h = handle, let core = nativeCore,
           let sym = dlsym(h, "ninemu_heavy_destroy") {
            typealias DestroyFn = @convention(c) (UnsafeMutableRawPointer?) -> Void
            unsafeBitCast(sym, to: DestroyFn.self)(core)
        }
        nativeCore = nil
        if let h = handle { dlclose(h) }
        handle = nil
    }
    func reset() {}
    func setSpeed(multiplier: Double) { speed = multiplier }
    func saveState(to url: URL) throws {
        throw HeavyError.executionEntryMissing(coreName)
    }
    func loadState(from url: URL) throws {
        throw HeavyError.executionEntryMissing(coreName)
    }
    func applyCheats(_ cheats: [CheatCode]) {}
    func rewind(seconds: Double) {}
    func screenshotPNG() -> Data? { nil }
    func setInternalResolution(scale: Int) { internalScale = scale }
    func swapDisc(to url: URL) throws {
        throw HeavyError.executionEntryMissing(coreName)
    }
    func setGraphics(scale: Double, textureFilter: String,
                     anisotropic: Int, msaa: Int, adaptive: Bool) {
        internalScale = min(max(1, Int(scale.rounded())), 4)
        forwardGraphics(msaa: msaa)
    }
    /// アップスケーリングをブリッジへ渡す（Dolphin EFBスケール等）。
    func forwardGraphics(msaa: Int = GraphicsSettings.msaa) {
        guard let h = handle, let core = nativeCore,
              let sym = dlsym(h, "ninemu_heavy_set_graphics") else { return }
        typealias Fn = @convention(c) (UnsafeMutableRawPointer?, Int32, Int32) -> Void
        unsafeBitCast(sym, to: Fn.self)(core, Int32(internalScale), Int32(msaa))
    }
    func setDisplay(refresh120: Bool, unlockFrameRate: Bool,
                    frameInterpolation: Bool) {}

    func setButton(_ button: EmuButton, player: Int, pressed: Bool) {
        if pressed { buttons[player, default: []].insert(button) }
        else { buttons[player]?.remove(button) }
        forwardButton(button, player: player, pressed: pressed)
    }
    func setAnalogStick(player: Int, x: Float, y: Float) {
        sticks[player] = (x, y)
        guard let h = handle, let core = nativeCore,
              let sym = dlsym(h, "ninemu_heavy_set_stick") else { return }
        typealias Fn = @convention(c) (UnsafeMutableRawPointer?, Int32, Float, Float) -> Void
        unsafeBitCast(sym, to: Fn.self)(core, Int32(player), x, y)
    }
    /// 3DS/Wii U GamePadのタッチ。Wiiではポインターとしても使う（タッチ既定）。
    func setTouch(x: Float, y: Float, pressed: Bool) {
        touch = (x, y, pressed)
        pointer = (x, y, pressed)
        guard let h = handle, let core = nativeCore else { return }
        if let sym = dlsym(h, "ninemu_heavy_set_touch") {
            typealias Fn = @convention(c) (UnsafeMutableRawPointer?, Float, Float, Int32) -> Void
            unsafeBitCast(sym, to: Fn.self)(core, x, y, pressed ? 1 : 0)
        }
        if console == .wii, let sym = dlsym(h, "ninemu_heavy_pointer") {
            typealias Fn = @convention(c) (UnsafeMutableRawPointer?, Float, Float, Int32) -> Void
            unsafeBitCast(sym, to: Fn.self)(core, x, y, pressed ? 1 : 0)
        }
    }
    /// Wiiポインター表示ON/OFF。OFF時は画面外座標＋非表示で送る。
    /// 座標は画面相対0...1（上端=0）。表示ON直後は中央に出す。
    /// Wii拡張種別: 0=なし 1=ヌンチャク 2=クラシック（既定）。
    func setWiiExtension(_ kind: Int) {
        typealias Fn = @convention(c) (UnsafeMutableRawPointer?, Int32) -> Void
        if let sym = dlsym(handle, "ninemu_heavy_set_extension") {
            unsafeBitCast(sym, to: Fn.self)(nativeCore, Int32(kind))
        }
    }

    func setMMU(_ enabled: Bool) {
        typealias Fn = @convention(c) (UnsafeMutableRawPointer?, Int32) -> Void
        if let sym = dlsym(handle, "ninemu_heavy_set_mmu") {
            unsafeBitCast(sym, to: Fn.self)(nativeCore, enabled ? 1 : 0)
        }
    }

    func setPointer(x: Float, y: Float, visible: Bool) {
        pointer = (x, y, visible)
        guard console == .wii, let h = handle, let core = nativeCore,
              let sym = dlsym(h, "ninemu_heavy_pointer") else { return }
        typealias Fn = @convention(c) (UnsafeMutableRawPointer?, Float, Float, Int32) -> Void
        unsafeBitCast(sym, to: Fn.self)(core, visible ? x : -1, visible ? y : -1,
                                        visible ? 1 : 0)
    }
    /// Wiiリモコン振る動作（Joy-Con ZR既定）。ControllerInputのShakeEventを受ける。
    func applyShake(_ event: ShakeEvent) {
        guard let h = handle, let core = nativeCore,
              let sym = dlsym(h, "ninemu_heavy_shake") else { return }
        typealias Fn = @convention(c) (UnsafeMutableRawPointer?, Int32, Float, Int32) -> Void
        let dir: Int32 = switch event.direction {
        case .vertical: 0
        case .horizontal: 1
        case .thrust: 2
        }
        unsafeBitCast(sym, to: Fn.self)(core, dir, Float(event.strength),
                                        event.isActive() ? 1 : 0)
    }

    private func forwardButton(_ button: EmuButton, player: Int, pressed: Bool) {
        guard let h = handle, let core = nativeCore,
              let sym = dlsym(h, "ninemu_heavy_set_button") else { return }
        typealias Fn = @convention(c) (UnsafeMutableRawPointer?, Int32, Int32, Int32) -> Void
        let index = EmuButton.allCases.firstIndex(of: button) ?? 0
        unsafeBitCast(sym, to: Fn.self)(core, Int32(player), Int32(index), pressed ? 1 : 0)
    }
}
