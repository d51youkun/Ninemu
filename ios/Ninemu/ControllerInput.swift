// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import SwiftUI
import GameController

// MARK: - シェイク（Wiiリモコン「振る」）

/// 振る方向。コア側では加速度波形の軸に変換する。
enum ShakeDirection: String, CaseIterable, Identifiable, Codable {
    case vertical   // 縦振り
    case horizontal // 横振り
    case thrust     // 突き（前方向）
    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .vertical: return "縦振り"
        case .horizontal: return "横振り"
        case .thrust: return "突き（前）"
        }
    }
}

/// シェイクの出し方。
enum ShakeMode: String, CaseIterable, Identifiable, Codable {
    case continuous // 押してる間ずっと振る
    case once       // 1回押して1回振る（持続時間ぶん）
    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .continuous: return "押してる間連続"
        case .once: return "1回押して1回"
        }
    }
}

/// シェイク設定。UserDefaults に永続化し、キーマッピング画面と
/// 入力マネージャーの両方から読む。
struct ShakeSettings: Equatable {
    var mode: ShakeMode = .continuous
    var direction: ShakeDirection = .vertical
    /// 強さ（g 単位の振幅）。Wiiリモコンの実振りは概ね 1〜3g。
    var strength: Double = 2.0
    /// 「1回」モードの持続時間（秒）。連続モードでは最低持続として使う。
    var duration: Double = 0.4

    static let modeKey = "shakeMode"
    static let directionKey = "shakeDirection"
    static let strengthKey = "shakeStrength"
    static let durationKey = "shakeDuration"

    static func load(from defaults: UserDefaults = .standard) -> ShakeSettings {
        var s = ShakeSettings()
        if let raw = defaults.string(forKey: modeKey),
           let mode = ShakeMode(rawValue: raw) { s.mode = mode }
        if let raw = defaults.string(forKey: directionKey),
           let dir = ShakeDirection(rawValue: raw) { s.direction = dir }
        let strength = defaults.double(forKey: strengthKey)
        if strength > 0 { s.strength = min(max(strength, 0.5), 3.5) }
        let duration = defaults.double(forKey: durationKey)
        if duration > 0 { s.duration = min(max(duration, 0.1), 2.0) }
        return s
    }
}

/// コア（Dolphin/iCube 等）へ渡すシェイク状態の抽象型。
/// コア統合時は、シェイク中この波形をWiiリモコンの加速度センサー値に
/// 合成するか、Dolphin側の「Shake」入力にマッピングする。
struct ShakeEvent: Equatable {
    var direction: ShakeDirection
    /// 振幅（g）。
    var strength: Double
    var startedAt: Date
    /// 終了予定。「連続」モードで押し続けている間は nil（離すまで継続）。
    var endsAt: Date?
    /// 発生源の表示名（例: "Joy-Con (R) ZR"）。
    var source: String

    func isActive(at date: Date = Date()) -> Bool {
        if let endsAt { return date < endsAt }
        return true
    }

    /// 時刻 date における合成加速度（g、x=横 / y=前後 / z=上下）。
    /// 静止時の重力 1g を z に含める。振りは約 6Hz の正弦波で近似する。
    func acceleration(at date: Date = Date()) -> (x: Double, y: Double, z: Double) {
        guard isActive(at: date) else { return (0, 0, 1) }
        let t = date.timeIntervalSince(startedAt)
        let wave = sin(t * 2 * .pi * 6) * strength
        switch direction {
        case .vertical:   return (0, 0, 1 + wave)
        case .horizontal: return (wave, 0, 1)
        case .thrust:     return (0, wave, 1)
        }
    }
}

// MARK: - コントローラー種別・スナップショット

enum ControllerKind: String, Equatable {
    case joyConL, joyConR, joyConPair, proController, other

    var displayName: String {
        switch self {
        case .joyConL: return "Joy-Con (L)"
        case .joyConR: return "Joy-Con (R)"
        case .joyConPair: return "Joy-Con L+R（両手持ち）"
        case .proController: return "Proコントローラー"
        case .other: return "コントローラー"
        }
    }

    /// vendorName / productCategory から種別を判定する。
    /// 表記はOS・接続形態で揺れるため、両方を見て緩く判定する。
    static func detect(vendorName: String?, productCategory: String) -> ControllerKind {
        let name = (vendorName ?? "") + " " + productCategory
        let lower = name.lowercased()
        let isJoyCon = lower.contains("joy-con") || lower.contains("joycon")
        if isJoyCon {
            // L/R両接続時はiOSが1台に統合し "(L/R)" 等になる。
            // 先にペア判定しないと片側だけの表示になる。
            if lower.contains("l/r") || lower.contains("r/l")
                || lower.contains("pair") || lower.contains("両") {
                return .joyConPair
            }
            if lower.contains("(l)") || lower.contains("left") { return .joyConL }
            if lower.contains("(r)") || lower.contains("right") { return .joyConR }
            return .joyConPair
        }
        if lower.contains("pro controller") || lower.contains("proコン") {
            return .proController
        }
        return .other
    }
}

/// 入力テスト画面に出す、ある瞬間のコントローラー状態。
struct ControllerSnapshot: Identifiable, Equatable {
    var id: Int              // GCController の識別子（ObjectIdentifier 由来）
    var name: String         // vendorName そのまま
    var kind: ControllerKind
    var playerIndex: Int     // -1 = 未割当
    var batteryLevel: Float? // 0...1、取れなければ nil
    var pressedLabels: [String]        // 押下中ボタン（表示名）
    var pressedPhysical: [PhysicalInput] // キーマッピング上の物理入力
    var rawPressedElements: [String]   // GameController の要素名そのまま
    var leftStick: CGPoint
    var rightStick: CGPoint
}

// MARK: - 入力マネージャー

/// GameController フレームワークで Joy-Con L/R を個別認識し、
/// 押下状態とシェイク状態を公開する。ポーリング（60Hz）で読むため、
/// 接続・切断やボタン変化を取りこぼしにくい。
@MainActor
final class ControllerInputManager: ObservableObject {
    @Published private(set) var snapshots: [ControllerSnapshot] = []
    @Published private(set) var shakeEvent: ShakeEvent?
    @Published private(set) var shakeCount: Int = 0
    @Published private(set) var lastShakeAt: Date?
    /// 画面のテストボタンでシェイクを出している間 true。
    @Published private(set) var testShakeHeld = false

    /// Wiiプロファイルで「振る」に割り当てられた物理入力集合。
    /// InputMappingStore から注入される（既定は Joy-Con ZR）。
    var shakeInputs: Set<PhysicalInput> = [.joyConZR]

    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []
    private var triggerWasPressed = false
    private var shakeEndsAt: Date?

    init() { start() }

    deinit {
        timer?.invalidate()
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    func start() {
        guard timer == nil else { return }
        let center = NotificationCenter.default
        for name in [Notification.Name.GCControllerDidConnect,
                     Notification.Name.GCControllerDidDisconnect] {
            observers.append(center.addObserver(forName: name, object: nil,
                                                queue: .main) { [weak self] _ in
                Task { @MainActor in self?.poll() }
            })
        }
        // 接続済みコントローラーの探索を促す（Bluetooth の取りこぼし対策）。
        GCController.startWirelessControllerDiscovery {}
        let t = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.poll() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        poll()
    }

    /// 入力テスト画面のボタン用。押してる間シェイク発生源になる。
    func setTestShakeHeld(_ held: Bool) {
        testShakeHeld = held
        poll()
    }

    var isShaking: Bool { shakeEvent?.isActive() ?? false }

    /// Wiiプロファイルで「振る」に割り当てられた物理入力を反映する。
    func syncShakeInputs(from store: InputMappingStore) {
        let profile = store.profile(for: .wii)
        let inputs = PhysicalInput.allCases.filter {
            profile.action(for: $0) == .shakeRemote
        }
        shakeInputs = inputs.isEmpty ? [.joyConZR] : Set(inputs)
    }

    /// 全コントローラー合算の押下中物理入力。
    var pressedPhysicalInputs: Set<PhysicalInput> {
        Set(snapshots.flatMap(\.pressedPhysical))
    }

    private func poll() {
        let now = Date()
        let newSnapshots = GCController.controllers().map(snapshot(of:))
        if newSnapshots != snapshots { snapshots = newSnapshots }
        updateShake(now: now)
    }

    private func snapshot(of controller: GCController) -> ControllerSnapshot {
        let kind = ControllerKind.detect(vendorName: controller.vendorName,
                                         productCategory: controller.productCategory)
        var labels: [String] = []
        var physical: [PhysicalInput] = []
        var leftStick = CGPoint.zero
        var rightStick = CGPoint.zero

        func button(_ input: GCControllerButtonInput?, _ label: String,
                    _ phys: PhysicalInput?) {
            guard let input, input.isPressed else { return }
            labels.append(label)
            if let phys { physical.append(phys) }
        }

        if let pad = controller.extendedGamepad {
            let isPro = kind == .proController
            button(pad.buttonA, "A", isPro ? .proA : .joyConA)
            button(pad.buttonB, "B", isPro ? .proB : .joyConB)
            button(pad.buttonX, "X", isPro ? .proX : .joyConX)
            button(pad.buttonY, "Y", isPro ? .proY : .joyConY)
            button(pad.dpad.up, "上", .joyConUp)
            button(pad.dpad.down, "下", .joyConDown)
            button(pad.dpad.left, "左", .joyConLeft)
            button(pad.dpad.right, "右", .joyConRight)
            // 単体Joy-Conでは肩ボタン位置に SL/SR が来る場合があるため、
            // 種別で物理入力を振り分ける（実機の要素名は raw 側で確認できる）。
            switch kind {
            case .joyConL:
                button(pad.leftShoulder, "L", .joyConL)
                button(pad.rightShoulder, "SR", .joyConSR)
                button(pad.leftTrigger, "ZL", .joyConZL)
                button(pad.rightTrigger, "SL", .joyConSL)
            case .joyConR:
                button(pad.leftShoulder, "SL", .joyConSL)
                button(pad.rightShoulder, "R", .joyConR)
                button(pad.leftTrigger, "SR", .joyConSR)
                button(pad.rightTrigger, "ZR", .joyConZR)
            default:
                button(pad.leftShoulder, "L", isPro ? .proL : .joyConL)
                button(pad.rightShoulder, "R", isPro ? .proR : .joyConR)
                button(pad.leftTrigger, "ZL", isPro ? .proZL : .joyConZL)
                button(pad.rightTrigger, "ZR", isPro ? .proZR : .joyConZR)
            }
            button(pad.buttonMenu, "＋", .joyConPlus)
            button(pad.buttonOptions, "−", .joyConMinus)
            button(pad.leftThumbstickButton, "Lスティック押し込み", .joyConLStickButton)
            button(pad.rightThumbstickButton, "Rスティック押し込み", .joyConRStickButton)
            button(pad.buttonHome, "ホーム", .joyConHome)

            leftStick = CGPoint(x: CGFloat(pad.leftThumbstick.xAxis.value),
                                y: CGFloat(pad.leftThumbstick.yAxis.value))
            rightStick = CGPoint(x: CGFloat(pad.rightThumbstick.xAxis.value),
                                 y: CGFloat(pad.rightThumbstick.yAxis.value))
            // 右スティック方向（N64のCボタン等に使う）。
            let threshold: Float = 0.5
            if pad.rightThumbstick.yAxis.value > threshold {
                labels.append("Rスティック上"); physical.append(.joyConRStickUp)
            }
            if pad.rightThumbstick.yAxis.value < -threshold {
                labels.append("Rスティック下"); physical.append(.joyConRStickDown)
            }
            if pad.rightThumbstick.xAxis.value < -threshold {
                labels.append("Rスティック左"); physical.append(.joyConRStickLeft)
            }
            if pad.rightThumbstick.xAxis.value > threshold {
                labels.append("Rスティック右"); physical.append(.joyConRStickRight)
            }
        }

        // extendedGamepadが無い形態（単体Joy-Con等）でも入力を拾う。
        // physicalInputProfileの要素名から物理入力へ寄せる。
        if controller.extendedGamepad == nil {
            let nameMap: [String: PhysicalInput] = [
                "Button A": .joyConA, "Button B": .joyConB,
                "Button X": .joyConX, "Button Y": .joyConY,
                "Direction Pad Up": .joyConUp, "Direction Pad Down": .joyConDown,
                "Direction Pad Left": .joyConLeft, "Direction Pad Right": .joyConRight,
                "Left Shoulder": .joyConL, "Right Shoulder": .joyConR,
                "Left Trigger": .joyConZL, "Right Trigger": .joyConZR,
                "Button Menu": .joyConPlus, "Button Options": .joyConMinus,
                "Button Home": .joyConHome,
                "Left Thumbstick Button": .joyConLStickButton,
                "Right Thumbstick Button": .joyConRStickButton,
            ]
            for (name, element) in controller.physicalInputProfile.buttons
            where element.isPressed {
                if let phys = nameMap[name], !physical.contains(phys) {
                    physical.append(phys)
                    labels.append(name)
                }
            }
            // 軸（スティック）も要素名で拾う
            for (name, axis) in controller.physicalInputProfile.axes {
                let v = CGFloat(axis.value)
                switch name {
                case "Left Thumbstick X Axis": leftStick.x = v
                case "Left Thumbstick Y Axis": leftStick.y = v
                case "Right Thumbstick X Axis": rightStick.x = v
                case "Right Thumbstick Y Axis": rightStick.y = v
                default: break
                }
            }
            if kind == .joyConR {
                // 単体Rのスティックは右スティックとして扱う
                if rightStick == .zero { rightStick = leftStick }
            }
        }

        // GameController の要素名そのまま（実機での割り当て確認用）。
        var raw: [String] = []
        for (name, element) in controller.physicalInputProfile.buttons
        where element.isPressed {
            raw.append(name)
        }
        raw.sort()

        // 名前が片側でも、両スティック＋ABXY＋十字が全部ある形態は
        // L/R統合ペアとして扱う（両手持ち）。
        var effectiveKind = kind
        if kind == .joyConL || kind == .joyConR,
           let pad = controller.extendedGamepad,
           pad.leftThumbstickButton != nil, pad.rightThumbstickButton != nil {
            effectiveKind = .joyConPair
        }

        return ControllerSnapshot(
            id: ObjectIdentifier(controller).hashValue,
            name: controller.vendorName ?? kind.displayName,
            kind: effectiveKind,
            playerIndex: controller.playerIndex.rawValue,
            batteryLevel: controller.battery?.batteryLevel,
            pressedLabels: labels,
            pressedPhysical: physical,
            rawPressedElements: raw,
            leftStick: leftStick,
            rightStick: rightStick
        )
    }

    private func updateShake(now: Date) {
        let settings = ShakeSettings.load()
        let pressed = pressedPhysicalInputs
        let triggerPressed = testShakeHeld
            || !pressed.intersection(shakeInputs).isEmpty
        let risingEdge = triggerPressed && !triggerWasPressed
        triggerWasPressed = triggerPressed

        switch settings.mode {
        case .continuous:
            if triggerPressed {
                if shakeEvent == nil || !(shakeEvent?.isActive(at: now) ?? false) {
                    beginShake(settings: settings, now: now, endsAt: nil)
                } else if var event = shakeEvent {
                    // 設定変更を即反映する。
                    event.direction = settings.direction
                    event.strength = settings.strength
                    event.endsAt = nil
                    if event != shakeEvent { shakeEvent = event }
                }
                shakeEndsAt = nil
            } else if shakeEvent != nil {
                // 離したら終了。ただし最低持続時間は守る。
                if let event = shakeEvent,
                   now.timeIntervalSince(event.startedAt) < settings.duration {
                    if shakeEndsAt == nil {
                        shakeEndsAt = event.startedAt
                            .addingTimeInterval(settings.duration)
                        var e = event; e.endsAt = shakeEndsAt; shakeEvent = e
                    } else if now >= (shakeEndsAt ?? now) {
                        shakeEvent = nil; shakeEndsAt = nil
                    }
                } else {
                    shakeEvent = nil; shakeEndsAt = nil
                }
            }
        case .once:
            if risingEdge {
                beginShake(settings: settings, now: now,
                           endsAt: now.addingTimeInterval(settings.duration))
            } else if let event = shakeEvent, !event.isActive(at: now) {
                shakeEvent = nil
            }
        }
    }

    private func beginShake(settings: ShakeSettings, now: Date, endsAt: Date?) {
        let source: String
        if testShakeHeld {
            source = "画面テストボタン"
        } else if let snap = snapshots.first(where: {
            !Set($0.pressedPhysical).intersection(shakeInputs).isEmpty
        }) {
            source = "\(snap.kind.displayName) ZR"
        } else {
            source = "Joy-Con ZR"
        }
        shakeEvent = ShakeEvent(direction: settings.direction,
                                strength: settings.strength,
                                startedAt: now, endsAt: endsAt, source: source)
        shakeCount += 1
        lastShakeAt = now
    }
}

// MARK: - 入力テスト画面

/// 実機確認用。接続中コントローラー（L/R別）、押下ボタン、
/// シェイク発生中かどうかが目で見て分かる。
struct InputTestView: View {
    @EnvironmentObject private var input: ControllerInputManager
    @EnvironmentObject private var store: InputMappingStore

    var body: some View {
            List {
                shakeSection
                Section("接続中コントローラー") {
                    if input.snapshots.isEmpty {
                        Text("未接続。Joy-Con L/R をBluetoothで接続してください（ペアでも単体でも可）。")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(input.snapshots) { snap in
                        controllerRow(snap)
                    }
                }
                Section("確認のしかた") {
                    Text("1. Joy-Con (R) のZRを押す → 上の「振る」が発生中になればOK。")
                    Text("2. L/Rを個別に接続すると、それぞれ別行に表示されます。")
                    Text("3. ボタンを押すと押下中ボタンと要素名が表示されます。要素名が想定と違う場合はその表示を教えてください。")
                    Text("4. コントローラーが無くても、下のテストボタン長押しでシェイク表示を確認できます。")
                }
                .font(.footnote)
            }
            .navigationTitle("入力テスト")
            .onAppear { input.syncShakeInputs(from: store) }
    }

    private var shakeSection: some View {
        Section("Wiiリモコン「振る」") {
            HStack {
                Circle()
                    .fill(input.isShaking ? Color.green : Color.secondary.opacity(0.3))
                    .frame(width: 18, height: 18)
                Text(input.isShaking ? "シェイク発生中" : "シェイクなし")
                    .font(.headline)
                Spacer()
                Text("回数 \(input.shakeCount)")
                    .foregroundStyle(.secondary)
            }
            if let event = input.shakeEvent {
                let acc = event.acceleration()
                Text("方向: \(event.direction.displayName) / 強さ: \(event.strength, specifier: "%.1f")g / 発生源: \(event.source)")
                    .font(.footnote)
                Text("合成加速度 x:\(acc.x, specifier: "%.2f") y:\(acc.y, specifier: "%.2f") z:\(acc.z, specifier: "%.2f") g")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            let settings = ShakeSettings.load()
            Text("設定: \(settings.mode.displayName) / \(settings.direction.displayName) / \(settings.strength, specifier: "%.1f")g / \(settings.duration, specifier: "%.1f")秒（操作タブで変更）")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Button {
            } label: {
                Text("長押しでシェイク（テスト）")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .simultaneousGesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in input.setTestShakeHeld(true) }
                    .onEnded { _ in input.setTestShakeHeld(false) }
            )
        }
    }

    private func controllerRow(_ snap: ControllerSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(snap.kind.displayName).font(.headline)
                Text(snap.name).font(.caption).foregroundStyle(.secondary)
                Spacer()
                if let battery = snap.batteryLevel {
                    Text("電池 \(Int(battery * 100))%")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Text("プレイヤー: \(snap.playerIndex >= 0 ? "\(snap.playerIndex + 1)P" : "未割当")")
                .font(.caption).foregroundStyle(.secondary)
            if snap.pressedLabels.isEmpty {
                Text("押下中: なし").font(.footnote).foregroundStyle(.secondary)
            } else {
                Text("押下中: \(snap.pressedLabels.joined(separator: " / "))")
                    .font(.footnote).bold()
            }
            if !snap.rawPressedElements.isEmpty {
                Text("要素名: \(snap.rawPressedElements.joined(separator: ", "))")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            Text("Lスティック (\(snap.leftStick.x, specifier: "%.2f"), \(snap.leftStick.y, specifier: "%.2f"))  Rスティック (\(snap.rightStick.x, specifier: "%.2f"), \(snap.rightStick.y, specifier: "%.2f"))")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }

}
