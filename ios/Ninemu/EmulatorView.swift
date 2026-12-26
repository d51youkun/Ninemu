// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI
import MetalKit

/// ゲーム実行画面。映像はMetalテクスチャへアップロードして
/// ニアレストネイバーで拡大表示する（整数スケーリング相当の見た目）。
/// 入力はJoy-Con等の実入力（ControllerInputManager＋キーマッピング）と
/// 画面タッチボタンの合算。
struct EmulatorView: View {
    let game: GameItem
    @ObservedObject var core: LibretroCore
    @EnvironmentObject private var controllerInput: ControllerInputManager
    @EnvironmentObject private var inputStore: InputMappingStore
    @Environment(\.dismiss) private var dismiss
    @State private var timer: Timer?
    @State private var message: String?
    @State private var speed: Double = 1
    @State private var touchButtons: Set<EmuButton> = []

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            // ゲーム画面は画面全体（アスペクト維持で最大化）
            GeometryReader { geo in
                MetalFrameView(core: core)
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                let x = Float(value.location.x /
                                              max(geo.size.width, 1)) * 2 - 1
                                let y = Float(value.location.y /
                                              max(geo.size.height, 1)) * 2 - 1
                                core.setTouch(x: x, y: y, pressed: true)
                            }
                            .onEnded { _ in
                                core.setTouch(x: 0, y: 0, pressed: false)
                            }
                    )
            }
            .aspectRatio(CGFloat(core.frameWidth) /
                         CGFloat(max(core.frameHeight, 1)),
                         contentMode: .fit)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .ignoresSafeArea()
            VStack {
                header
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(.black.opacity(0.35),
                                in: RoundedRectangle(cornerRadius: 14))
                Spacer()
                if let message {
                    Text(message)
                        .font(.footnote)
                        .foregroundStyle(.white)
                        .padding(8)
                        .background(.black.opacity(0.5),
                                    in: RoundedRectangle(cornerRadius: 10))
                }
                Text(controllerInput.snapshots.isEmpty
                     ? "コントローラー未接続"
                     : controllerInput.snapshots.map(\.kind.displayName)
                        .joined(separator: " / "))
                    .font(.caption2)
                    .foregroundStyle(controllerInput.snapshots.isEmpty
                                     ? .orange : .white.opacity(0.85))
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(.black.opacity(0.4), in: Capsule())
                touchControls
                    .opacity(controllerInput.snapshots.isEmpty ? 1 : 0.55)
            }
            .padding(10)
        }
        .onAppear { startEmulation() }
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
            Text("\(core.coreName) \(core.coreVersion)")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.6))
            Button(core.isRunning ? "一時停止" : "再開") {
                if core.isRunning { core.pause() } else { core.resume() }
            }
            .foregroundStyle(.white)
            Menu("倍速 \(speed, specifier: "%.0f")x") {
                ForEach(core.supportedSpeeds, id: \.self) { value in
                    Button("\(value, specifier: "%.0f")倍") {
                        speed = value
                        core.setSpeed(multiplier: value)
                    }
                }
            }
            .foregroundStyle(.white)
            Menu("メニュー") {
                Button("ステートセーブ") { saveState() }
                Button("ステートロード") { loadState() }
                Button("リセット") { core.reset() }
                Button("セーブを書き出す") {
                    core.flushSaveData()
                    message = "バッテリーセーブを書き出しました"
                }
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
                    touchButton("セレクト", .select, small: true)
                    touchButton("スタート", .start, small: true)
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

    // MARK: - 実行

    private func startEmulation() {
        do {
            try core.loadGame(at: game.url)
            core.setSpeed(multiplier: speed)
            core.start()
            message = nil
        } catch {
            message = error.localizedDescription
            return
        }
        // GB実機は約59.73fps。120Hz画面では表示側が補間なしで提示する。
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / max(core.fps, 1),
                                     repeats: true) { _ in
            Task { @MainActor in
                syncButtons()
                core.runFrame()
            }
        }
    }

    private func stopEmulation() {
        timer?.invalidate()
        timer = nil
        core.stop()
    }

    /// 実コントローラー（キーマッピング適用後）＋タッチを合算して渡す。
    private func syncButtons() {
        let profile = inputStore.profile(for: game.console)
        var pressed = touchButtons
        for physical in controllerInput.pressedPhysicalInputs {
            guard let action = profile.action(for: physical),
                  let button = EmuButton(rawValue: action.rawValue) else { continue }
            pressed.insert(button)
        }
        // 左スティックを十字キー代わりに（GB/GBC向け）
        for snapshot in controllerInput.snapshots {
            if snapshot.leftStick.x < -0.5 { pressed.insert(.left) }
            if snapshot.leftStick.x > 0.5 { pressed.insert(.right) }
            if snapshot.leftStick.y > 0.5 { pressed.insert(.up) }
            if snapshot.leftStick.y < -0.5 { pressed.insert(.down) }
        }
        for button in EmuButton.allCases {
            core.setButton(button, player: 0, pressed: pressed.contains(button))
        }
        // アナログスティック（N64の3Dスティック等）
        if let snapshot = controllerInput.snapshots.first {
            core.setAnalogStick(player: 0,
                                x: Float(snapshot.leftStick.x),
                                y: Float(snapshot.leftStick.y))
            core.setRightAnalogStick(player: 0,
                                     x: Float(snapshot.rightStick.x),
                                     y: Float(snapshot.rightStick.y))
        }
    }

    private var stateURL: URL {
        let documents = FileManager.default
            .urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = documents.appendingPathComponent(
            "States/\(game.console.folderName)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir,
                                                 withIntermediateDirectories: true)
        return dir.appendingPathComponent(
            "\(game.url.deletingPathExtension().lastPathComponent).state")
    }

    private func saveState() {
        do {
            try core.saveState(to: stateURL)
            message = "ステートを保存しました"
        } catch {
            message = "ステート保存に失敗: \(error.localizedDescription)"
        }
    }

    private func loadState() {
        do {
            try core.loadState(from: stateURL)
            message = "ステートを読み込みました"
        } catch {
            message = "ステート読み込みに失敗: \(error.localizedDescription)"
        }
    }
}

/// Metalでフレームテクスチャを表示するビュー。
struct MetalFrameView: UIViewRepresentable {
    @ObservedObject var core: LibretroCore

    func makeCoordinator() -> Coordinator { Coordinator(core: core) }

    func makeUIView(context: Context) -> MTKView {
        let view = MTKView()
        view.device = MTLCreateSystemDefaultDevice()
        view.delegate = context.coordinator
        view.colorPixelFormat = .bgra8Unorm
        view.framebufferOnly = true
        view.enableSetNeedsDisplay = false
        view.isPaused = false
        view.preferredFramesPerSecond = 120
        view.backgroundColor = .black
        context.coordinator.setup(device: view.device)
        return view
    }

    func updateUIView(_ uiView: MTKView, context: Context) {
        context.coordinator.core = core
    }

    final class Coordinator: NSObject, MTKViewDelegate {
        var core: LibretroCore
        private var queue: MTLCommandQueue?
        private var pipeline: MTLRenderPipelineState?
        private var texture: MTLTexture?
        private var uploadedCounter = -1

        init(core: LibretroCore) { self.core = core }

        func setup(device: MTLDevice?) {
            guard let device else { return }
            queue = device.makeCommandQueue()
            let source = """
            #include <metal_stdlib>
            using namespace metal;
            struct VertexOut { float4 pos [[position]]; float2 uv; };
            vertex VertexOut vmain(uint vid [[vertex_id]]) {
                float2 p[4] = { float2(-1, -1), float2(1, -1),
                                float2(-1, 1), float2(1, 1) };
                float2 t[4] = { float2(0, 1), float2(1, 1),
                                float2(0, 0), float2(1, 0) };
                VertexOut out;
                out.pos = float4(p[vid], 0, 1);
                out.uv = t[vid];
                return out;
            }
            fragment float4 fmain(VertexOut in [[stage_in]],
                                  texture2d<float> tex [[texture(0)]]) {
                constexpr sampler s(mag_filter::nearest, min_filter::nearest);
                return tex.sample(s, in.uv);
            }
            """
            guard let library = try? device.makeLibrary(source: source,
                                                        options: nil),
                  let vertex = library.makeFunction(name: "vmain"),
                  let fragment = library.makeFunction(name: "fmain")
            else { return }
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = vertex
            descriptor.fragmentFunction = fragment
            descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
            pipeline = try? device.makeRenderPipelineState(descriptor: descriptor)
        }

        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

        func draw(in view: MTKView) {
            guard let device = view.device, let queue, let pipeline,
                  let drawable = view.currentDrawable,
                  let pass = view.currentRenderPassDescriptor else { return }
            if uploadedCounter != core.frameCounter,
               core.frameWidth > 0, core.frameHeight > 0,
               core.frameRGBA.count >= core.frameWidth * core.frameHeight * 4 {
                if texture == nil || texture!.width != core.frameWidth ||
                    texture!.height != core.frameHeight {
                    let descriptor = MTLTextureDescriptor
                        .texture2DDescriptor(pixelFormat: .rgba8Unorm,
                                             width: core.frameWidth,
                                             height: core.frameHeight,
                                             mipmapped: false)
                    descriptor.usage = [.shaderRead]
                    texture = device.makeTexture(descriptor: descriptor)
                }
                if let texture {
                    core.frameRGBA.withUnsafeBytes { raw in
                        texture.replace(
                            region: MTLRegionMake2D(0, 0, core.frameWidth,
                                                    core.frameHeight),
                            mipmapLevel: 0,
                            withBytes: raw.baseAddress!,
                            bytesPerRow: core.frameWidth * 4)
                    }
                    uploadedCounter = core.frameCounter
                }
            }
            guard let texture,
                  let commandBuffer = queue.makeCommandBuffer(),
                  let encoder = commandBuffer
                    .makeRenderCommandEncoder(descriptor: pass)
            else { return }
            encoder.setRenderPipelineState(pipeline)
            encoder.setFragmentTexture(texture, index: 0)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0,
                                   vertexCount: 4)
            encoder.endEncoding()
            commandBuffer.present(drawable)
            commandBuffer.commit()
        }
    }
}
