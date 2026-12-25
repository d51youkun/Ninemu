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
                .onAppear {
                    library.reload()
                    jit.refreshProbe()
                    controllerInput.syncShakeInputs(from: inputStore)
                }
        }
    }
}
