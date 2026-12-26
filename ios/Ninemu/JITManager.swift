// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import UIKit

/// JIT 有効化の導線をまとめる層。3経路に対応する。
///  1. 内蔵 JIT（Built-in StikJIT 方式: ヘルパー拡張＋RemotePairing、ペアリングファイル必須）
///  2. 外部 StikDebug からのアタッチ
///  3. AppNext 内で JIT 有効化して起動された場合（明示 JIT ON/OFF を尊重する）
/// どの経路でも、最終判定は JITProbe の実メモリプローブで行う。
/// JIT が無くても軽い機種はインタプリタで動く。
@MainActor
final class JITManager: ObservableObject {
    enum State: Equatable {
        case unknown
        case available          // プローブ成功。JIT 使用可
        case unavailable        // プローブ失敗。インタプリタで動作
    }

    @Published private(set) var state: State = .unknown
    @Published private(set) var debuggerAttached: Bool = false
    @Published private(set) var detail: String = "未確認"
    @Published private(set) var lastChecked: Date?
    @Published private(set) var pairingFileName: String?
    @Published var lastMessage: String?

    private var timer: Timer?

    init() {
        refreshProbe()
        loadPairingInfo()
        // AppNext側でJIT有効化してから戻る等、後から状態が変わるため定期再判定。
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshProbe() }
        }
        NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification,
            object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.refreshProbe() }
        }
    }

    var isJITAvailable: Bool { state == .available }

    var stateLabel: String {
        switch state {
        case .unknown: return "未確認"
        case .available: return "JIT有効"
        case .unavailable: return "JITなし（インタプリタ）"
        }
    }

    func refreshProbe() {
        debuggerAttached = JITProbe.isDebuggerAttached
        let debugged = JITProbe.isDebugged
        let execOK = debugged && JITProbe.executableProbe()
        state = debugged ? .available : .unavailable
        lastChecked = Date()
        let flags = JITProbe.codeSigningFlags.map { String(format: "0x%08x", $0) } ?? "取得失敗"
        var parts = ["CS_DEBUGGED: \(debugged ? "あり" : "なし")",
                     "デバッガ接続: \(debuggerAttached ? "あり" : "なし")",
                     "RWX確保: \(debugged ? (execOK ? "可" : "不可") : "未確認（未認可）")",
                     "署名フラグ: \(flags)"]
        if JITProbe.looksLikeContainerGuest {
            parts.append("コンテナ実行を検出（JITはホスト側の有効化に依存）")
        }
        if !debugged {
            if JITProbe.looksLikeContainerGuest || BuiltInJITPreflight.isContainerGuest {
                parts.append("理由: AppNextゲストでは、AppNext側でNinemuの「JITで起動」をONにし、JIT有効化方式（StikDebug／AppNext2内蔵デバッガ等）が設定された状態で起動しないと認可が届きません。ホスト側だけJIT有効化してもゲストには付きません")
            } else {
                parts.append("理由: デバッガ認可がこのプロセスに届いていません。「内蔵JITを有効化」かStikDebugから有効化してください")
            }
        }
        detail = parts.joined(separator: " / ")
    }

    // MARK: - 内蔵デバッガ（ペアリングファイル）

    var pairingURL: URL { PairingFile.storedURL }

    private func loadPairingInfo() {
        if let info = PairingFile.storedInfo() {
            pairingFileName = "pairingFile.plist（\(info.kindLabel)）"
        } else {
            pairingFileName = nil
        }
    }

    /// ペアリングファイルを取り込む（内蔵デバッガの土台）。
    /// plistとして読めるか検証し、Documents/Pairing/ に保存する。
    func importPairingFile(from source: URL) {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: source)
            let info = try PairingFile.importAndStore(data)
            loadPairingInfo()
            if info.isUsableForBuiltInJIT {
                lastMessage = "ペアリングファイルを取り込みました（\(info.kindLabel)）。Documents/StikJIT/pairingFile.plist に保存済みです。"
            } else {
                lastMessage = "このファイルは\(info.kindLabel)で、内蔵デバッガでは使えません。RemotePairing形式のペアリングファイルを取り込んでください。"
            }
        } catch {
            lastMessage = "ペアリングファイルの取り込みに失敗しました: \(error.localizedDescription)"
        }
    }

    /// 内蔵 JIT の有効化。ヘルパー拡張が同梱されたビルドでのみ実処理が入る。
    /// 骨組み段階では未実装を正直に表示する。
    func enableBuiltInJIT() {
        refreshProbe()
        if isJITAvailable {
            lastMessage = "JITは既に認可済みです（領域準備はコア起動時に行います）。"
            return
        }
        if let reason = BuiltInJITPreflight.current().blockingReason {
            lastMessage = reason
            return
        }
        lastMessage = "内蔵デバッガの接続処理（ヘルパー拡張＋RemotePairing）は次段で有効化します。"
    }

    /// 外部 StikDebug で JIT を有効化する。
    /// iCube 実績方式: stikdebug://enable-jit?bundle-id=<id>&pid=<pid>&script-name=universal.js
    /// pid が無いと起動経路に入って失敗する。TXM 環境では universal.js 指定が必須。
    /// URL を開けたこと自体は成功ではない。復帰後に CS_DEBUGGED をポーリング検証する。
    func openStikDebug() {
        let bundleID = Bundle.main.bundleIdentifier ?? ""
        let pid = ProcessInfo.processInfo.processIdentifier
        // StikDebugの主スキームは stikdebug:// で、universal.js指定が
        // TXM機の領域認可に必須。stikjit:// は旧スキームのフォールバック。
        // pid指定で今のプロセスへ直接アタッチさせる（ゲスト実行でも有効）。
        let candidates = [
            "stikdebug://enable-jit?bundle-id=\(bundleID)&pid=\(pid)&script-name=universal.js",
            "stikjit://enable-jit?bundle-id=\(bundleID)&pid=\(pid)",
        ]
        guard let url = candidates.compactMap(URL.init(string:))
            .first(where: { UIApplication.shared.canOpenURL($0) }) else {
            lastMessage = "StikDebugが見つかりません。AppNextのJIT有効化から起動するか、StikDebugを入れてください。"
            return
        }
        UIApplication.shared.open(url)
        lastMessage = "StikDebugでJITを有効化しています。戻ってきたら状態を確認します。"
        pollForJIT()
    }

    /// StikDebug から戻った後に CS_DEBUGGED が立つまで短くポーリングする。
    private func pollForJIT() {
        Task { @MainActor in
            for _ in 0..<20 {
                try? await Task.sleep(nanoseconds: 500_000_000)
                refreshProbe()
                if isJITAvailable {
                    lastMessage = "JITが有効になりました。"
                    return
                }
            }
        }
    }
}
