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
    @State private var bootMessageCleared = false
    private var isWiiU: Bool { game.console == .wiiU }
    private var isWii: Bool { game.console == .wii }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 12) {
                header
                if isWiiU {
                    wiiUScreens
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
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                if let message {
                    Text(message)
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.85))
                        .multilineTextAlignment(.center)
                }
                touchControls
            }
            .padding()
        }
        .onDisappear { stopEmulation() }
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
                    pointerVisible.toggle()
                    // ON直後は中央、OFFは画面外＋非表示で送る
                    core.setPointer(x: 0.5, y: 0.5, visible: pointerVisible)
                    if !pointerVisible {
                        core.setButton(.a, player: 0, pressed: false)
                    }
                }
                .foregroundStyle(pointerVisible ? .yellow : .white)
            }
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
                // Wiiはポインタ表示ONのときだけタッチをポインタへ送る。
                // 座標はゲーム表示領域全体で0...1に正規化し、上端(0)まで届く。
                if isWii && !pointerVisible { return }
                let x = Float(value.location.x / max(size.width, 1))
                let y = Float(value.location.y / max(size.height, 1))
                core.setTouch(x: min(max(x, 0), 1), y: min(max(y, 0), 1),
                              pressed: true)
                if !isWiiU { core.setButton(.a, player: 0, pressed: true) }
            }
            .onEnded { _ in
                if isWii {
                    // 指を離してもポインタは最後の位置に残す（表示ON中）。
                    // Aだけ離す。OFF中は何も送らない。
                    core.setButton(.a, player: 0, pressed: false)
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
            .background(Color.white.opacity(touchButtons.contains(button) ? 0.45 : 0.18),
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
                        touchButtons.remove(button)
                        syncButtons()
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
                DispatchQueue.main.async {
                    core.start()
                    // ポインタはデフォルト非表示（明示的に隠して送る）
                    if isWii { core.setPointer(x: 0.5, y: 0.5, visible: false) }
                    message = isWiiU
                        ? "起動中…（Wii U実機確認中・JIT推奨）"
                        : "起動中…（実機確認中）"
                    timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60.0,
                                                 repeats: true) { _ in
                        Task { @MainActor in syncButtons() }
                    }
                }
            } catch {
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

    @State private var bootTicks = 0
    private func syncButtons() {
        // 起動成功（コア実行中が続いたらフレーム受信とみなす）で
        // 「起動中…」表示を消す。残し続けない。
        if !bootMessageCleared, core.isRunningNative {
            bootTicks += 1
            if bootTicks > 120 {
                bootMessageCleared = true
                if message?.hasPrefix("起動中") == true { message = nil }
            }
        }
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
        if pressed.contains(.a) {
            core.setButton(.a, player: 0, pressed: true)
        }
        if let snapshot = controllerInput.snapshots.first {
            core.setAnalogStick(player: 0,
                                x: Float(snapshot.leftStick.x),
                                y: Float(snapshot.leftStick.y))
            core.setRightStick(player: 0,
                               x: Float(snapshot.rightStick.x),
                               y: Float(snapshot.rightStick.y))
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
