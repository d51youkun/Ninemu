// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import SwiftUI
import GameController

/// 割り当て可能なアクション。通常ボタンに加え、モーション・マイク等の
/// 特殊操作もボタンで代用できる。
enum InputAction: String, CaseIterable, Identifiable, Codable {
    // 通常ボタン
    case up, down, left, right, a, b, x, y, l, r, zl, zr, start, select
    case cUp, cDown, cLeft, cRight
    // 特殊アクション
    case shakeRemote     // Wiiリモコンを振る（既定: Joy-Con ZR）
    case shakeNunchuk    // ヌンチャクを振る
    case tiltLeft, tiltRight
    case pointerCenter   // ポインターを中央へ
    case pointerTouch    // ポインターをタッチ位置へ（Wii既定）
    case pointerGyro     // ポインターをJoy-Conジャイロで操作
    case blow            // 吹く（DS/3DS マイク吹き操作の代用）
    case lidToggle       // DS 蓋の開閉
    case saveState, loadState
    case fastForward     // 押している間だけ倍速
    case speedToggle     // 倍速トグル切替
    case menu

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .up: return "上"; case .down: return "下"
        case .left: return "左"; case .right: return "右"
        case .a: return "A"; case .b: return "B"
        case .x: return "X"; case .y: return "Y"
        case .l: return "L"; case .r: return "R"
        case .zl: return "ZL"; case .zr: return "ZR"
        case .start: return "スタート"; case .select: return "セレクト"
        case .cUp: return "C上"; case .cDown: return "C下"
        case .cLeft: return "C左"; case .cRight: return "C右"
        case .shakeRemote: return "振る（リモコン）"
        case .shakeNunchuk: return "振る（ヌンチャク）"
        case .tiltLeft: return "左に傾ける"
        case .tiltRight: return "右に傾ける"
        case .pointerCenter: return "ポインター中央"
        case .pointerTouch: return "ポインター（タッチ）"
        case .pointerGyro: return "ポインター（ジャイロ）"
        case .blow: return "吹く（マイク）"
        case .lidToggle: return "蓋の開閉"
        case .saveState: return "ステートセーブ"
        case .loadState: return "ステートロード"
        case .fastForward: return "倍速（押してる間）"
        case .speedToggle: return "倍速切替"
        case .menu: return "メニュー"
        }
    }
}

/// 物理入力（Joy-Con L/R・Proコン・キーボード・タッチ）。
/// Joy-Con はペア／単体L／単体R のどれでも動き、全コントローラーを合算する。
enum PhysicalInput: String, CaseIterable, Identifiable, Codable {
    case joyConLStick, joyConRStick
    case joyConA, joyConB, joyConX, joyConY
    case joyConUp, joyConDown, joyConLeft, joyConRight
    case joyConL, joyConR, joyConZL, joyConZR
    case joyConSL, joyConSR
    case joyConPlus, joyConMinus
    case proA, proB, proX, proY, proL, proR, proZL, proZR
    case touchButton
    case touchScreen     // 画面タッチ（ポインター既定）
    case touchTap        // 画面タップ

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .joyConLStick: return "Joy-Con Lスティック"
        case .joyConRStick: return "Joy-Con Rスティック"
        case .joyConA: return "Joy-Con A"; case .joyConB: return "Joy-Con B"
        case .joyConX: return "Joy-Con X"; case .joyConY: return "Joy-Con Y"
        case .joyConUp: return "Joy-Con 上"; case .joyConDown: return "Joy-Con 下"
        case .joyConLeft: return "Joy-Con 左"; case .joyConRight: return "Joy-Con 右"
        case .joyConL: return "Joy-Con L"; case .joyConR: return "Joy-Con R"
        case .joyConZL: return "Joy-Con ZL"; case .joyConZR: return "Joy-Con ZR"
        case .joyConSL: return "Joy-Con SL"; case .joyConSR: return "Joy-Con SR"
        case .joyConPlus: return "Joy-Con ＋"; case .joyConMinus: return "Joy-Con −"
        case .proA: return "Proコン A"; case .proB: return "Proコン B"
        case .proX: return "Proコン X"; case .proY: return "Proコン Y"
        case .proL: return "Proコン L"; case .proR: return "Proコン R"
        case .proZL: return "Proコン ZL"; case .proZR: return "Proコン ZR"
        case .touchButton: return "タッチボタン"
        case .touchScreen: return "画面タッチ"
        case .touchTap: return "画面タップ"
        }
    }
}

/// キーマッピングのプロファイル。機種ごと＋ゲームごとに持てる。
struct InputProfile: Codable, Identifiable {
    var id: String          // "console:wii" / "game:<path>" / "default"
    var name: String
    var bindings: [String: String]  // PhysicalInput.rawValue -> InputAction.rawValue

    func action(for input: PhysicalInput) -> InputAction? {
        bindings[input.rawValue].flatMap(InputAction.init(rawValue:))
    }

    /// 既定マッピング。Wii の「振る」は Joy-Con ZR で代用する。
    static func `default`(for console: Console?) -> InputProfile {
        var b: [String: String] = [
            PhysicalInput.joyConA.rawValue: InputAction.a.rawValue,
            PhysicalInput.joyConB.rawValue: InputAction.b.rawValue,
            PhysicalInput.joyConX.rawValue: InputAction.x.rawValue,
            PhysicalInput.joyConY.rawValue: InputAction.y.rawValue,
            PhysicalInput.joyConUp.rawValue: InputAction.up.rawValue,
            PhysicalInput.joyConDown.rawValue: InputAction.down.rawValue,
            PhysicalInput.joyConLeft.rawValue: InputAction.left.rawValue,
            PhysicalInput.joyConRight.rawValue: InputAction.right.rawValue,
            PhysicalInput.joyConL.rawValue: InputAction.l.rawValue,
            PhysicalInput.joyConR.rawValue: InputAction.r.rawValue,
            PhysicalInput.joyConZL.rawValue: InputAction.zl.rawValue,
            PhysicalInput.joyConPlus.rawValue: InputAction.start.rawValue,
            PhysicalInput.joyConMinus.rawValue: InputAction.select.rawValue,
            PhysicalInput.proA.rawValue: InputAction.a.rawValue,
            PhysicalInput.proB.rawValue: InputAction.b.rawValue,
            PhysicalInput.proX.rawValue: InputAction.x.rawValue,
            PhysicalInput.proY.rawValue: InputAction.y.rawValue,
            PhysicalInput.proL.rawValue: InputAction.l.rawValue,
            PhysicalInput.proR.rawValue: InputAction.r.rawValue,
            PhysicalInput.proZL.rawValue: InputAction.zl.rawValue,
            PhysicalInput.proZR.rawValue: InputAction.zr.rawValue,
        ]
        switch console {
        case .wii:
            // 振る = Joy-Con ZR（洋平指定の既定）。ヌンチャク振りは SL。
            b[PhysicalInput.joyConZR.rawValue] = InputAction.shakeRemote.rawValue
            b[PhysicalInput.joyConSL.rawValue] = InputAction.shakeNunchuk.rawValue
            b[PhysicalInput.joyConSR.rawValue] = InputAction.pointerCenter.rawValue
            // ポインターはタッチが既定（タッチ位置=ポインター、ドラッグで移動、タップ=A）
            b[PhysicalInput.touchScreen.rawValue] = InputAction.pointerTouch.rawValue
            b[PhysicalInput.touchTap.rawValue] = InputAction.a.rawValue
        case .nintendoDS, .nintendo3DS:
            b[PhysicalInput.joyConZR.rawValue] = InputAction.blow.rawValue
            b[PhysicalInput.joyConSL.rawValue] = InputAction.lidToggle.rawValue
        default:
            b[PhysicalInput.joyConZR.rawValue] = InputAction.zr.rawValue
        }
        return InputProfile(id: "console:\(console?.rawValue ?? "default")",
                            name: console?.displayName ?? "共通",
                            bindings: b)
    }
}

@MainActor
final class InputMappingStore: ObservableObject {
    @Published var profiles: [InputProfile] = []
    @Published private(set) var connectedControllers: [String] = []

    private var fileURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("input-profiles.json")
    }

    init() { load(); refreshControllers() }

    func profile(for console: Console) -> InputProfile {
        profiles.first { $0.id == "console:\(console.rawValue)" }
            ?? .default(for: console)
    }

    func setBinding(console: Console, input: PhysicalInput, action: InputAction?) {
        var p = profile(for: console)
        p.bindings[input.rawValue] = action?.rawValue
        if let idx = profiles.firstIndex(where: { $0.id == p.id }) {
            profiles[idx] = p
        } else {
            profiles.append(p)
        }
        save()
    }

    func reset(console: Console) {
        profiles.removeAll { $0.id == "console:\(console.rawValue)" }
        save()
    }

    func refreshControllers() {
        connectedControllers = GCController.controllers().map {
            $0.vendorName ?? "コントローラー"
        }
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([InputProfile].self, from: data)
        else { return }
        profiles = decoded
    }

    private func save() {
        if let data = try? JSONEncoder().encode(profiles) {
            try? data.write(to: fileURL)
        }
    }
}

// MARK: - キーマッピング画面

/// Joy-Con L/R の使い方（分割接続）。
enum JoyConMode: String, CaseIterable, Identifiable {
    case splitBothHands   // L+R両手持ち（Wiiリモコン＋ヌンチャク式）既定
    case splitTwoPlayers  // L単体・R単体を別プレイヤー（横持ち分割）
    case paired           // ペア合体を1コントローラーとして使う
    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .splitBothHands: return "両手持ち分割（リモコン＋ヌンチャク）"
        case .splitTwoPlayers: return "横持ち分割（L=1P / R=2P）"
        case .paired: return "ペア合体（1コントローラー）"
        }
    }
}

struct InputMappingView: View {
    @EnvironmentObject private var store: InputMappingStore
    @State private var console: Console = .wii
    @AppStorage("joyConMode") private var joyConModeRaw = JoyConMode.splitBothHands.rawValue

    var body: some View {
        NavigationStack {
            List {
                Section("接続中") {
                    if store.connectedControllers.isEmpty {
                        Text("コントローラー未接続（Joy-Conペア／単体・Proコン対応）")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(store.connectedControllers, id: \.self) { Text($0) }
                    }
                    Button("接続を確認") { store.refreshControllers() }
                    Text("接続状態はL/R別（バッテリー含む）に表示します。タッチ操作は予備として常に使えます。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Section("Joy-Conモード") {
                    Picker("Joy-Conモード", selection: $joyConModeRaw) {
                        ForEach(JoyConMode.allCases) { mode in
                            Text(mode.displayName).tag(mode.rawValue)
                        }
                    }
                    .pickerStyle(.menu)
                    Text("両手持ち分割ではRがWiiリモコン側（振る=ZR）、Lがヌンチャク側です。横持ち分割ではL/Rを1P/2Pのプレイヤースロットに割り当てます。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Section("機種") {
                    Picker("機種", selection: $console) {
                        ForEach(Console.allCases) { c in
                            Text(c.displayName).tag(c)
                        }
                    }
                    .pickerStyle(.menu)
                }
                Section("割り当て（\(console.displayName)）") {
                    ForEach(PhysicalInput.allCases) { input in
                        HStack {
                            Text(input.displayName)
                            Spacer()
                            Menu(store.profile(for: console).action(for: input)?.displayName ?? "なし") {
                                Button("なし") {
                                    store.setBinding(console: console, input: input, action: nil)
                                }
                                ForEach(InputAction.allCases) { action in
                                    Button(action.displayName) {
                                        store.setBinding(console: console, input: input, action: action)
                                    }
                                }
                            }
                        }
                    }
                    Button("既定に戻す", role: .destructive) { store.reset(console: console) }
                }
                Section {
                    Text("Wiiの「振る」は既定でJoy-Con ZR、ポインターは画面タッチ（タップ=A）です。ジャイロポインターにも変更できます。DS/3DSの「吹く」もボタンに割り当てられます。ゲームごとのプロファイルはコア実装時に追加します。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("キーマッピング")
            .onAppear { store.refreshControllers() }
        }
    }
}
