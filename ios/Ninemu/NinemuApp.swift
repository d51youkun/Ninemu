// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

@main
struct NinemuApp: App {
    @StateObject private var library = GameLibrary()
    @StateObject private var jit = JITManager()
    @StateObject private var sound = SoundEngine()
    @StateObject private var inputStore = InputMappingStore()
    @StateObject private var cheatStore = CheatStore()
    @StateObject private var controllerInput = ControllerInputManager()
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("appAccent") private var accentRaw = AppAccent.blue.rawValue

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(library)
                .environmentObject(jit)
                .environmentObject(sound)
                .environmentObject(inputStore)
                .environmentObject(cheatStore)
                .environmentObject(controllerInput)
                .tint((AppAccent(rawValue: accentRaw) ?? .blue).color)
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active {
                        library.scanDocumentsForROMs()
                        library.reload()
                        jit.refreshProbe()
                    }
                }
                .onAppear {
                    CrashLog.install()
                    if let prev = CrashLog.previousCrashStage() {
                        CrashLog.append("前回クラッシュ段階: \(prev)")
                        UserDefaults.standard.set(prev, forKey: "lastCrashStage")
                        CrashLog.clearStage()
                    }
                    library.reload()
                    library.scanDocumentsForROMs()
                    jit.refreshProbe()
                    controllerInput.syncShakeInputs(from: inputStore)
                }
        }
    }
}
