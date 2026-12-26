// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @AppStorage("lastCrashStage") private var lastCrashStage = ""
    var body: some View {
        VStack(spacing: 0) {
            if !lastCrashStage.isEmpty {
                HStack {
                    Text("前回クラッシュ: \(lastCrashStage)（詳細はDocuments/crash.log）")
                        .font(.caption)
                    Spacer()
                    Button("閉じる") { lastCrashStage = "" }
                        .font(.caption)
                }
                .padding(8)
                .background(Color.red.opacity(0.2))
            }
            TabView {
            HomeMenuView()
                .tabItem { Label("ホーム", systemImage: "house") }
            ConsoleListView()
                .tabItem { Label("機種", systemImage: "gamecontroller") }
            LibraryView()
                .tabItem { Label("ライブラリ", systemImage: "books.vertical") }
            JITView()
                .tabItem { Label("JIT", systemImage: "bolt") }
            InputMappingView()
                .tabItem { Label("操作", systemImage: "gamecontroller.fill") }
            NavigationStack { InputTestView() }
                .tabItem { Label("入力テスト", systemImage: "waveform.path.ecg") }
            MiiStudioView()
                .tabItem { Label("Miiスタジオ", systemImage: "person.crop.circle") }
            SettingsView()
                .tabItem { Label("設定", systemImage: "gearshape") }
            }
        }
    }
}

// MARK: - ライブラリ

struct LibraryView: View {
    @EnvironmentObject private var library: GameLibrary

    var body: some View {
        NavigationStack {
            List {
                if library.games.isEmpty {
                    Section {
                        Text("まだゲームがありません。右上の＋からROMを選ぶか、\(library.importFolderDescription)")
                            .foregroundStyle(.secondary)
                    }
                }
                ForEach(Console.allCases) { console in
                    let items = library.games(for: console)
                    if !items.isEmpty {
                        Section(console.displayName) {
                            ForEach(items) { game in
                                HStack {
                                    VStack(alignment: .leading) {
                                        Text(game.title)
                                        Text(game.url.lastPathComponent)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if !CoreRegistry.isImplemented(console) {
                                        Text("準備中")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                            .onDelete { offsets in
                                offsets.map { items[$0] }.forEach(library.delete)
                            }
                        }
                    }
                }
                if let message = library.lastMessage {
                    Section { Text(message).font(.footnote) }
                }
            }
            .navigationTitle("Ninemu")
            .toolbar {
                Button {
                    library.report("ファイル選択を開いています…")
                    DocumentPicker.present { result in
                        library.handleImportResult(result, console: nil, isSave: false)
                    }
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("ROMを取り込む")
            }
            .refreshable { library.scanDocumentsForROMs(); library.reload() }
        }
    }
}

// MARK: - 機種

struct ConsoleListView: View {
    @EnvironmentObject private var library: GameLibrary
    @EnvironmentObject private var jit: JITManager

    enum ImportKind { case rom, save }

    var body: some View {
        NavigationStack {
            List(Console.allCases) { console in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(console.displayName)
                        Spacer()
                        Text(CoreRegistry.isImplemented(console) ? "対応済み" : "準備中")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    HStack(spacing: 8) {
                        Text(console.jitRequirementLabel)
                        Text("ゲーム \(library.games(for: console).count) 本")
                        if console.jitRequirement != .notNeeded && !jit.isJITAvailable {
                            Text("JITなしでは遅くなります")
                                .foregroundStyle(.orange)
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    HStack {
                        Button("ROMを取り込む") {
                            library.report("ファイル選択を開いています…")
                            DocumentPicker.present { result in
                                library.handleImportResult(result, console: console, isSave: false)
                            }
                        }
                        Button("セーブを取り込む") {
                            library.report("ファイル選択を開いています…")
                            DocumentPicker.present { result in
                                library.handleImportResult(result, console: console, isSave: true)
                            }
                        }
                    }
                    .font(.caption)
                    .buttonStyle(.borderless)
                }
                .padding(.vertical, 2)
            }
            .navigationTitle("機種")
            .safeAreaInset(edge: .bottom) {
                if let message = library.lastMessage {
                    HStack {
                        Text(message).font(.footnote)
                        Spacer()
                        ShareLink(item: library.logURL) {
                            Label("ログ共有", systemImage: "square.and.arrow.up")
                                .font(.caption)
                        }
                    }
                    .padding(10)
                    .background(.thinMaterial)
                }
            }
        }
    }
}

// MARK: - JIT

struct JITView: View {
    @EnvironmentObject private var jit: JITManager

    var body: some View {
        NavigationStack {
            List {
                Section("状態") {
                    HStack {
                        Text("JIT")
                        Spacer()
                        Text(jit.stateLabel)
                            .foregroundStyle(jit.isJITAvailable ? .green : .secondary)
                    }
                    HStack {
                        Text("デバッガ接続")
                        Spacer()
                        Text(jit.debuggerAttached ? "あり" : "なし")
                            .foregroundStyle(.secondary)
                    }
                    Button("もう一度確認する") { jit.refreshProbe() }
                    Text(jit.detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if let checked = jit.lastChecked {
                        Text("最終確認: \(checked.formatted(date: .omitted, time: .standard))（3秒ごとに自動再判定）")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Section("有効化") {
                    Button("内蔵JITを有効化") { jit.enableBuiltInJIT() }
                    Button(jit.pairingFileName == nil
                           ? "ペアリングファイルを取り込む"
                           : "ペアリングファイルを取り込み直す") {
                        DocumentPicker.present { result in
                            switch result {
                            case .success(let urls):
                                if let url = urls.first { jit.importPairingFile(from: url) }
                            case .failure(let error):
                                jit.lastMessage = "ファイル選択に失敗しました: \(error.localizedDescription)"
                            }
                        }
                    }
                    if let name = jit.pairingFileName {
                        Text(name).font(.caption).foregroundStyle(.secondary)
                    }
                    Button("StikDebugを開く") { jit.openStikDebug() }
                    Text("AppNextから起動する場合は、AppNext側でNinemuの「JITで起動」をONにし、JIT有効化方式が設定された状態で起動してください。ホスト側だけ有効化してもゲストには付きません。付かない場合は、Ninemuを起動したまま上の「StikDebugを開く」で今のプロセスへ直接アタッチし、戻ってからゲームを起動してください（Wii/GCは起動時にTXM認可を行います）。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Text("JITがなくてもファミコン〜DSはそのまま動きます。N64・3DS・ゲームキューブ・WiiはJITがあると大幅に速くなります。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                if let message = jit.lastMessage {
                    Section { Text(message).font(.footnote) }
                }
            }
            .navigationTitle("JIT")
            .onAppear { jit.refreshProbe() }
        }
    }
}

// MARK: - 設定

struct SettingsView: View {
    @EnvironmentObject private var sound: SoundEngine
    @AppStorage("homeTheme") private var themeRaw = HomeTheme.wiiU.rawValue
    @AppStorage("appAccent") private var accentRaw = AppAccent.blue.rawValue
    @AppStorage("speedAudio") private var speedAudioRaw = "mute"
    @AppStorage("videoFilter") private var filterRaw = "none"
    @AppStorage("dualLayout") private var layoutRaw = "vertical"
    // 既定値は iPad Pro M5 512GB（RAM 12GB / 120Hz / Metal）基準。
    @AppStorage("internalResolution") private var resolutionRaw = 2
    @AppStorage("autoFullscreen") private var autoFullscreen = true
    @AppStorage("respectSilent") private var respectSilent = true
    @AppStorage("upscale") private var upscaleRaw = 2
    @AppStorage("textureFilter") private var texFilterRaw = "standard"
    @AppStorage("msaa") private var msaaRaw = 0
    @AppStorage("integerScaling") private var integerScaling = true
    @AppStorage("adaptiveResolution") private var adaptiveResolution = true
    @AppStorage("refresh120") private var refresh120 = true
    @AppStorage("unlockFPS") private var unlockFPS = false
    @AppStorage("frameInterpolation") private var frameInterpolation = false
    @AppStorage("showFPS") private var showFPS = false

    var body: some View {
        NavigationStack {
            List {
                Section("Ninemu") {
                    HStack {
                        Text("バージョン")
                        Spacer()
                        Text(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?")
                            .foregroundStyle(.secondary)
                    }
                    Text("ファミコンからWii Uまでを1つのアプリで動かすエミュレータです（Wii UはiOS 26以降のみ・JIT推奨・実機未確認）。ROMやセーブデータは自分で用意したファイルを取り込んで使います。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Section("見た目と音") {
                    Picker("ホームテーマ", selection: $themeRaw) {
                        ForEach(HomeTheme.allCases) { t in
                            Text(t.displayName).tag(t.rawValue)
                        }
                    }
                    Picker("色", selection: $accentRaw) {
                        ForEach(AppAccent.allCases) { a in
                            Text(a.displayName).tag(a.rawValue)
                        }
                    }
                    Toggle("メニュー音", isOn: $sound.isEnabled)
                    Picker("倍速時の音声", selection: $speedAudioRaw) {
                        Text("ミュート").tag("mute")
                        Text("ピッチ維持").tag("pitch")
                        Text("そのまま").tag("raw")
                    }
                    Text("音は自作シンセ音です。ファイルアプリの「Ninemu / Sounds」に cursor / decide / back / launch / startup の音源（wav・mp3・m4a）を置くと差し替わります。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Section("セーブとチート") {
                    NavigationLink("セーブマネージャー") { SaveManagerView() }
                    NavigationLink("チート") { CheatView() }
                }
                Section("表示") {
                    Picker("フィルター", selection: $filterRaw) {
                        Text("なし").tag("none")
                        Text("CRT").tag("crt")
                        Text("携帯機画面").tag("handheld")
                        Text("シャープ").tag("sharp")
                    }
                    Picker("2画面レイアウト（DS/3DS）", selection: $layoutRaw) {
                        Text("上下").tag("vertical")
                        Text("左右").tag("horizontal")
                        Text("上画面のみ").tag("top")
                        Text("下画面のみ").tag("bottom")
                    }
                    Picker("内部解像度", selection: $resolutionRaw) {
                        Text("等倍").tag(1)
                        Text("2倍").tag(2)
                        Text("3倍").tag(3)
                        Text("4倍").tag(4)
                    }
                    Picker("アップスケーリング", selection: $upscaleRaw) {
                        Text("等倍").tag(1)
                        Text("2倍").tag(2)
                        Text("3倍").tag(3)
                        Text("4倍（4K目標）").tag(4)
                    }
                    Picker("テクスチャフィルタ", selection: $texFilterRaw) {
                        Text("標準").tag("standard")
                        Text("バイリニア").tag("bilinear")
                        Text("ニアレスト").tag("nearest")
                    }
                    Picker("MSAA", selection: $msaaRaw) {
                        Text("なし").tag(0)
                        Text("2x").tag(2)
                        Text("4x").tag(4)
                        Text("8x").tag(8)
                    }
                    Toggle("整数スケーリング（2D）", isOn: $integerScaling)
                    Toggle("適応解像度（重い時に自動で下げる）", isOn: $adaptiveResolution)
                    Toggle("120Hz表示（ProMotion）", isOn: $refresh120)
                    Toggle("フレームレート上限解放", isOn: $unlockFPS)
                    Toggle("フレーム補間（遅延が増えます）", isOn: $frameInterpolation)
                    Toggle("FPS表示", isOn: $showFPS)
                    Toggle("自動フルスクリーン", isOn: $autoFullscreen)
                    Toggle("サイレントモードを尊重", isOn: $respectSilent)
                }
                Section("データの場所") {
                    Text("ゲーム: ファイルアプリの「Ninemu / ゲーム」にISO・WBFS等を置くだけ")
                    Text("セーブ: ファイルアプリの「Ninemu / セーブ / ゲーム名」（自動作成）")
                    Text("音源: ファイルアプリの「Ninemu / Sounds」")
                }
                .font(.footnote)
                Section("ライセンス") {
                    Text("Ninemu本体はGPL-3.0-or-laterです。組み込む各コアのライセンス表記は、コア実装時にこの画面へ追加します。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("設定")
        }
    }
}
