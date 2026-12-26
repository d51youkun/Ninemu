// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI
import UIKit
import QuartzCore

/// GC/Wii (Dolphinブリッジ) 実行画面。
/// 映像はDolphinがCAMetalLayerへ直接描く。入力はJoy-Con等
/// (キーマッピング適用) ＋画面タッチ (Wiiポインター、タップ=A) ＋
/// 振る (ZR既定、ControllerInputのShakeEvent) を60Hzで同期する。
struct HeavyEmulatorView: View {
    let game: GameItem
    let core: HeavyCore
    @EnvironmentObject private var controllerInput: ControllerInputManager
    @EnvironmentObject private var inputStore: InputMappingStore
    @Environment(\.dismiss) private var dismiss
    @State private var timer: Timer?
    @State private var message: String?
    @State private var paused = false
    @State private var started = false
    @State private var touchButtons: Set<EmuButton> = []
    @State private var layout: HeavyCore.GamePadLayout = .tvAndGamePad
    /// Wiiポインターはデフォルト非表示。「ポインタ表示」ONのときだけ出す。
    @State private var pointerVisible = false
    @State private var pointerPos = CGPoint(x: 0.5, y: 0.5)
    @State private var showMenu = false
    @State private var r3WasPressed = false
    @State private var homeWasPressed = false
    @State private var touchAHeld = false
    @State private var upscale = 2
    @AppStorage("shakeOnZR") private var shakeOnZR = false // ZRはクラコンZR優先
    @State private var mmuEnabled = false
    private var isWiiU: Bool { game.console == .wiiU }
    private var isWii: Bool { game.console == .wii }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            // ゲーム画面は画面全体（アスペクト維持はコア側、余白最小）
            if isWiiU {
                wiiUScreens.ignoresSafeArea()
            } else {
                GeometryReader { geo in
                    MetalLayerView(core: core)
                        .gesture(touchGesture(size: geo.size))
                        .onAppear {
                            core.layerWidth = Float(geo.size.width * 2)
                            core.layerHeight = Float(geo.size.height * 2)
                            core.layerScale = 2
                            startIfReady()
                        }
                        .onChange(of: geo.size) { _, size in
                            core.setLayerSize(width: Float(size.width * 2),
                                              height: Float(size.height * 2))
                        }
                }
                .ignoresSafeArea()
            }
            VStack {
                header
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 14))
                Spacer()
                if let message {
                    Text(message)
                        .font(.footnote)
                        .foregroundStyle(.white)
                        .padding(8)
                        .background(.black.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
                }
                controllerStatus
                touchControls
                    .opacity(controllerInput.snapshots.isEmpty ? 1 : 0.55)
            }
            .padding(10)
        }
        .onAppear {
            upscale = GraphicsSettings.scale(forTitle: game.title)
            if isWii { core.setWiiExtension(2) } // クラシック固定
            mmuEnabled = UserDefaults.standard.bool(forKey: "mmu:\(game.title)")
            core.setMMU(mmuEnabled)
        }
        .onDisappear { stopEmulation() }
        .sheet(isPresented: $showMenu) { gameMenu }
    }

    /// 接続中コントローラー表示（L/R別）。未接続なら理由が分かる表示。
    private var controllerStatus: some View {
        Group {
            if controllerInput.snapshots.isEmpty {
                Text("コントローラー未接続（Joy-ConをBluetoothで接続してください）")
                    .foregroundStyle(.orange)
            } else {
                Text(controllerInput.snapshots.map {
                    "\($0.kind.displayName)\($0.pressedLabels.isEmpty ? "" : ": " + $0.pressedLabels.joined(separator: ","))"
                }.joined(separator: " / "))
                .foregroundStyle(.white.opacity(0.85))
            }
        }
        .font(.caption2)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(.black.opacity(0.4), in: Capsule())
    }

    /// ゲーム中メニュー（ホームボタン／設定ボタンで開く）。
    private var gameMenu: some View {
        NavigationStack {
            List {
                Section(game.title) {
                    Button(paused ? "再開" : "一時停止") {
                        paused.toggle()
                        if paused { core.pause() } else { core.resume() }
                        showMenu = false
                    }
                    if isWii {
                        Toggle("ポインタ表示", isOn: Binding(
                            get: { pointerVisible },
                            set: { setPointerVisible($0) }))
                    }
                    if isWii {
                        Toggle("ZRで振る（OFF=クラコンZR優先）", isOn: $shakeOnZR)
                        Text("Joy-Con = クラシックコントローラ固定")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    Toggle("MMU有効化（次回起動から・遅くなる）", isOn: $mmuEnabled)
                        .onChange(of: mmuEnabled) { _, v in
                            UserDefaults.standard.set(v, forKey: "mmu:\(game.title)")
                        }
                    Text("コース開始時の警告で止まる場合はMMUをON。速度は落ちます。警告自体では止まらない設定です。")
                        .font(.footnote).foregroundStyle(.secondary)
                    Picker("アップスケーリング（次回起動から）", selection: $upscale) {
                        Text("等倍").tag(1)
                        Text("2倍").tag(2)
                        Text("3倍").tag(3)
                        Text("4倍（4K目標）").tag(4)
                    }
                    .onChange(of: upscale) { _, v in
                        GraphicsSettings.setScale(v, forTitle: game.title)
                    }
                    Text("コントローラー: \(controllerInput.snapshots.isEmpty ? "未接続" : controllerInput.snapshots.map(\.kind.displayName).joined(separator: " / "))")
                        .font(.footnote).foregroundStyle(.secondary)
                    Button("ゲームを終了", role: .destructive) {
                        showMenu = false
                        dismiss()
                    }
                }
            }
            .navigationTitle("設定")
            .toolbar {
                Button("閉じる") { showMenu = false }
            }
        }
        .presentationDetents([.medium])
    }

    private func setPointerVisible(_ visible: Bool) {
        pointerVisible = visible
        core.setPointer(x: Float(pointerPos.x), y: Float(pointerPos.y),
                        visible: visible)
        if !visible { core.setButton(.a, player: 0, pressed: false) }
    }

    private var header: some View {
        HStack(spacing: 16) {
            Button("もどる") { dismiss() }
                .foregroundStyle(.white)
            Text(game.title)
                .foregroundStyle(.white)
                .lineLimit(1)
            Spacer()
            Text(core.coreName)
                .font(.caption)
                .foregroundStyle(.white.opacity(0.6))
            if isWiiU {
                Button(layoutLabel) { cycleLayout() }
                    .foregroundStyle(.white)
            }
            if isWii {
                Button(pointerVisible ? "ポインタ表示中" : "ポインタ表示") {
                    setPointerVisible(!pointerVisible)
                }
                .foregroundStyle(pointerVisible ? .yellow : .white)
            }
            Button("設定") { showMenu = true }
                .foregroundStyle(.white)
            Button(paused ? "再開" : "一時停止") {
                paused.toggle()
                if paused { core.pause() } else { core.resume() }
            }
            .foregroundStyle(.white)
        }
    }

    private var layoutLabel: String {
        switch layout {
        case .tvAndGamePad: return "TV+GamePad"
        case .tvOnly: return "TVのみ"
        case .gamePadOnly: return "GamePadのみ"
        case .swapped: return "入れ替え"
        case .pictureInPicture: return "PiP"
        }
    }
    private func cycleLayout() {
        let all = HeavyCore.GamePadLayout.allCases
        let i = all.firstIndex(of: layout) ?? 0
        layout = all[(i + 1) % all.count]
        core.gamePadLayout = layout
    }
    /// Wii U 2画面: TV大+GamePad小が既定。タッチはGamePad画面のみ。
    private var wiiUScreens: some View {
        GeometryReader { geo in
            let tvH = layout == .gamePadOnly ? 0
                : (layout == .tvOnly ? geo.size.height : geo.size.height * 0.68)
            let padH = layout == .tvOnly ? 0 : geo.size.height - tvH - 8
            VStack(spacing: 8) {
                if layout != .gamePadOnly {
                    screenView(gamePad: layout == .swapped)
                        .frame(height: max(tvH, 0))
                }
                if layout != .tvOnly {
                    screenView(gamePad: layout != .swapped)
                        .frame(height: max(padH, 0))
                }
            }
            .onAppear {
                core.layerWidth = Float(geo.size.width * 2)
                core.layerHeight = Float(max(tvH, 1) * 2)
                core.layerScale = 2
                core.gamePadWidth = 854
                core.gamePadHeight = 480
                startIfReady()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    private func screenView(gamePad: Bool) -> some View {
        GeometryReader { geo in
            MetalLayerView(core: core, gamePad: gamePad)
                .gesture(gamePad ? gamePadTouchGesture(size: geo.size)
                                 : touchGesture(size: geo.size))
                .overlay(alignment: .topLeading) {
                    Text(gamePad ? "GamePad" : "TV")
                        .font(.caption2).foregroundStyle(.white.opacity(0.7))
                        .padding(6)
                }
        }
    }
    private func gamePadTouchGesture(size: CGSize) -> AnyGesture<DragGesture.Value> {
        AnyGesture(DragGesture(minimumDistance: 0)
            .onChanged { value in
                let x = Float(value.location.x / max(size.width, 1))
                let y = Float(value.location.y / max(size.height, 1))
                core.setTouch(x: min(max(x, 0), 1), y: min(max(y, 0), 1),
                              pressed: true)
            }
            .onEnded { _ in core.setTouch(x: 0.5, y: 0.5, pressed: false) })
    }
    private func touchGesture(size: CGSize) -> AnyGesture<DragGesture.Value> {
        AnyGesture(DragGesture(minimumDistance: 0)
            .onChanged { value in
                // タッチ中はポインタをその位置に表示して追従させる
                // （トグルOFFでも触っている間だけ出る。離すと隠れる）。
                // 座標はゲーム表示領域全体で0...1に正規化し、上端(0)まで届く。
                let x = Float(value.location.x / max(size.width, 1))
                let y = Float(value.location.y / max(size.height, 1))
                pointerPos = CGPoint(x: CGFloat(min(max(x, 0), 1)),
                                     y: CGFloat(min(max(y, 0), 1)))
                core.setPointer(x: Float(pointerPos.x), y: Float(pointerPos.y),
                                visible: true)
                core.setTouch(x: Float(pointerPos.x), y: Float(pointerPos.y),
                              pressed: true)
                if !isWiiU {
                    touchAHeld = true
                    core.setButton(.a, player: 0, pressed: true)
                }
            }
            .onEnded { _ in
                if isWii {
                    // 短いタップでも取りこぼさないようAは150ms保持して離す。
                    // トグルOFFならポインタも隠す。
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                        touchAHeld = false
                        core.setButton(.a, player: 0, pressed: false)
                        if !pointerVisible {
                            core.setPointer(x: Float(pointerPos.x),
                                            y: Float(pointerPos.y),
                                            visible: false)
                        }
                    }
                } else {
                    core.setTouch(x: 0.5, y: 0.5, pressed: false)
                    if !isWiiU { core.setButton(.a, player: 0, pressed: false) }
                }
            })
    }
    private var touchControls: some View {
        HStack(alignment: .bottom, spacing: 24) {
            VStack(spacing: 6) {
                touchButton("↑", .up)
                HStack(spacing: 6) {
                    touchButton("←", .left)
                    touchButton("↓", .down)
                    touchButton("→", .right)
                }
            }
            Spacer()
            VStack(spacing: 6) {
                HStack(spacing: 12) {
                    touchButton("−", .select, small: true)
                    touchButton("＋", .start, small: true)
                }
                HStack(spacing: 12) {
                    touchButton("B", .b)
                    touchButton("A", .a)
                }
            }
        }
        .padding(.horizontal, 8)
    }

    private func touchButton(_ label: String, _ button: EmuButton,
                             small: Bool = false) -> some View {
        Text(label)
            .font(small ? .caption : .headline)
            .foregroundStyle(.white)
            .frame(width: small ? 72 : 56, height: small ? 36 : 56)
            .background(Color.yellow.opacity(touchButtons.contains(button) ? 0.75 : 0.18),
                        in: RoundedRectangle(cornerRadius: 14))
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        if !touchButtons.contains(button) {
                            touchButtons.insert(button)
                            syncButtons()
                        }
                    }
                    .onEnded { _ in
                        // 最低150ms押下として保持（ポーリング取りこぼし防止）
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                            touchButtons.remove(button)
                            syncButtons()
                        }
                    }
            )
    }

    private func startIfReady() {
        guard !started else { return }
        guard core.metalLayer != nil else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                startIfReady()
            }
            return
        }
        started = true
        message = "読み込み中…"
        let core = core, url = game.url
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                try core.loadGame(at: url)
                CrashLog.clearStage()
                DispatchQueue.main.async {
                    core.start()
                    // ポインタはデフォルト非表示（明示的に隠して送る）
                    if isWii { core.setPointer(x: 0.5, y: 0.5, visible: false) }
                    message = nil
                    timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60.0,
                                                 repeats: true) { _ in
                        Task { @MainActor in syncButtons() }
                    }
                }
            } catch {
                CrashLog.clearStage()
                DispatchQueue.main.async {
                    message = error.localizedDescription
                }
            }
        }
    }

    private func stopEmulation() {
        timer?.invalidate()
        timer = nil
        core.stop()
    }

    private func syncButtons() {
        let profile = inputStore.profile(for: game.console)
        var pressed = touchButtons
        for physical in controllerInput.pressedPhysicalInputs {
            guard let action = profile.action(for: physical),
                  let button = EmuButton(rawValue: action.rawValue) else { continue }
            pressed.insert(button)
        }
        for button in EmuButton.allCases where button != .a {
            core.setButton(button, player: 0, pressed: pressed.contains(button))
        }
        // Aはタッチポインターのタップでも押すため合算のみ (離す処理はタッチ側)
        if pressed.contains(.a) || touchAHeld {
            core.setButton(.a, player: 0, pressed: true)
        } else {
            core.setButton(.a, player: 0, pressed: false)
        }
        if let snapshot = controllerInput.snapshots.first {
            core.setAnalogStick(player: 0,
                                x: Float(snapshot.leftStick.x),
                                y: Float(snapshot.leftStick.y))
            if !(isWii && pointerVisible) {
                core.setRightStick(player: 0,
                                   x: Float(snapshot.rightStick.x),
                                   y: Float(snapshot.rightStick.y))
            }
        }
        // Rスティック押し込みでポインタ表示/非表示（Wii）
        let r3 = controllerInput.pressedPhysicalInputs.contains(.joyConRStickButton)
        if isWii && r3 && !r3WasPressed { setPointerVisible(!pointerVisible) }
        r3WasPressed = r3
        // ホームボタンで設定（ゲーム中メニュー）
        let home = controllerInput.pressedPhysicalInputs.contains(.joyConHome)
        if home && !homeWasPressed { showMenu = true }
        homeWasPressed = home
        // Rスティックでポインタ移動（表示中のみ）
        if isWii && pointerVisible,
           let snap = controllerInput.snapshots.first {
            let sx = snap.rightStick.x, sy = snap.rightStick.y
            if abs(sx) > 0.15 || abs(sy) > 0.15 {
                pointerPos.x = min(max(pointerPos.x + sx * 0.02, 0), 1)
                pointerPos.y = min(max(pointerPos.y - sy * 0.02, 0), 1)
                core.setPointer(x: Float(pointerPos.x), y: Float(pointerPos.y),
                                visible: true)
            }
        }
        // 振る (ZR既定)
        if let event = controllerInput.shakeEvent {
            core.applyShake(event)
        }
    }
}

/// CAMetalLayerをbacking layerに持つUIView。生成時にcoreへ渡す。
struct MetalLayerView: UIViewRepresentable {
    let core: HeavyCore
    var gamePad: Bool = false

    final class LayerView: UIView {
        override class var layerClass: AnyClass { CAMetalLayer.self }
    }

    func makeUIView(context: Context) -> LayerView {
        let view = LayerView()
        view.backgroundColor = .black
        if let metal = view.layer as? CAMetalLayer {
            metal.device = MTLCreateSystemDefaultDevice()
            metal.pixelFormat = .bgra8Unorm
            metal.framebufferOnly = true
            if gamePad {
                core.gamePadLayer = Unmanaged.passUnretained(metal).toOpaque()
            } else {
                core.metalLayer = Unmanaged.passUnretained(metal).toOpaque()
            }
        }
        return view
    }

    func updateUIView(_ uiView: LayerView, context: Context) {
        if let metal = uiView.layer as? CAMetalLayer {
            if gamePad {
                core.gamePadLayer = Unmanaged.passUnretained(metal).toOpaque()
            } else {
                core.metalLayer = Unmanaged.passUnretained(metal).toOpaque()
            }
            let scale = uiView.window?.screen.scale ?? 2
            let size = uiView.bounds.size
            if size.width > 0 {
                metal.drawableSize = CGSize(width: size.width * scale,
                                            height: size.height * scale)
            }
        }
    }
}
