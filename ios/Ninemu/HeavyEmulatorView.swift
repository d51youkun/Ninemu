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

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 12) {
                header
                GeometryReader { geo in
                    MetalLayerView(core: core)
                        .gesture(
                            DragGesture(minimumDistance: 0)
                                .onChanged { value in
                                    // ポインター=タッチ (画面相対0...1)
                                    let x = Float(value.location.x /
                                                  max(geo.size.width, 1))
                                    let y = Float(value.location.y /
                                                  max(geo.size.height, 1))
                                    core.setTouch(x: x, y: y, pressed: true)
                                    core.setButton(.a, player: 0, pressed: true)
                                }
                                .onEnded { _ in
                                    core.setTouch(x: 0.5, y: 0.5, pressed: false)
                                    core.setButton(.a, player: 0, pressed: false)
                                }
                        )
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
            Button(paused ? "再開" : "一時停止") {
                paused.toggle()
                if paused { core.pause() } else { core.resume() }
            }
            .foregroundStyle(.white)
        }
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
        guard !started, core.metalLayer != nil else { return }
        started = true
        do {
            try core.loadGame(at: game.url)
            core.start()
            message = "起動中…（実機確認中）"
        } catch {
            message = error.localizedDescription
            return
        }
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60.0,
                                     repeats: true) { _ in
            Task { @MainActor in syncButtons() }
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
            core.metalLayer = Unmanaged.passUnretained(metal).toOpaque()
        }
        return view
    }

    func updateUIView(_ uiView: LayerView, context: Context) {
        if let metal = uiView.layer as? CAMetalLayer {
            core.metalLayer = Unmanaged.passUnretained(metal).toOpaque()
            let scale = uiView.window?.screen.scale ?? 2
            let size = uiView.bounds.size
            if size.width > 0 {
                metal.drawableSize = CGSize(width: size.width * scale,
                                            height: size.height * scale)
            }
        }
    }
}
