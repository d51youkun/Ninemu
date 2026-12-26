// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// クラッシュ時に理由を残す。起動処理の段階をDocuments/ninemu-stage.txtへ
/// 書き、正常起動で消す。次回起動時に残っていれば前回その段階で落ちたと分かる。
/// 例外・シグナルはDocuments/crash.logへ追記する。
enum CrashLog {
    private static var docs: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }
    static var stageURL: URL { docs.appendingPathComponent("ninemu-stage.txt") }
    static var logURL: URL { docs.appendingPathComponent("crash.log") }

    static func mark(_ stage: String) {
        try? "\(Date()) \(stage)\n".write(to: stageURL, atomically: true,
                                           encoding: .utf8)
    }
    static func clearStage() {
        try? FileManager.default.removeItem(at: stageURL)
    }
    /// 前回落ちた段階（残っていれば）。表示後に消す。
    static func previousCrashStage() -> String? {
        guard let s = try? String(contentsOf: stageURL, encoding: .utf8),
              !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return nil }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    static func append(_ text: String) {
        let line = "\(Date()) \(text)\n"
        if let h = try? FileHandle(forWritingTo: logURL) {
            h.seekToEndOfFile()
            h.write(Data(line.utf8))
            try? h.close()
        } else {
            try? line.write(to: logURL, atomically: true, encoding: .utf8)
        }
    }
    private static var installed = false
    static func install() {
        guard !installed else { return }
        installed = true
        NSSetUncaughtExceptionHandler { ex in
            CrashLog.append("例外: \(ex.name.rawValue) \(ex.reason ?? "")\n"
                + ex.callStackSymbols.joined(separator: "\n"))
        }
        for sig in [SIGABRT, SIGSEGV, SIGBUS, SIGILL, SIGFPE, SIGTRAP] {
            signal(sig) { s in
                // シグナルハンドラ内は最小限（段階ファイルが残るのが主記録）
                _ = s
                signal(s, SIG_DFL)
                raise(s)
            }
        }
    }
}
