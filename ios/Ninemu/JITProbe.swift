// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import Darwin

@_silgen_name("csops")
private func csops(_ pid: pid_t, _ ops: UInt32,
                   _ useraddr: UnsafeMutableRawPointer, _ usersize: Int) -> Int32

/// JIT が使える状態かを判定する。
/// iOS では MAP_JIT 確保は通常 EPERM で、pthread_jit_write_protect_np も
/// iOS SDK に無いため、確保可否では判定しない。
/// 判定は csops の CS_DEBUGGED（デバッガ認可済み）と P_TRACED（今アタッチ中）。
/// TXM 環境（iOS 26 / A15+ / M2+）では認可済みページだけ実行可になるため、
/// 実際のコード領域認可は universal プロトコル（brk）でコア起動時に行う。
/// 未認可ページを実行するとプロセスが即死するので、ここでは実行プローブをしない。
enum JITProbe {
    private static let csOpsStatus: UInt32 = 0        // CS_OPS_STATUS
    private static let csDebugged: UInt32 = 0x1000_0000 // CS_DEBUGGED

    /// CS_DEBUGGED が立っているか（JIT 認可済み。デバッガ離脱後も残る）。
    static var isDebugged: Bool {
        var flags: UInt32 = 0
        let result = csops(getpid(), csOpsStatus, &flags, MemoryLayout<UInt32>.size)
        guard result == 0 else { return false }
        return (flags & csDebugged) != 0
    }

    /// デバッガが今アタッチされているか（P_TRACED）。
    /// TXM ハンドシェイク（brk）を発行してよいかの判定に使う。
    /// CS_DEBUGGED 確認前に brk を踏むと SIGTRAP で即死する。
    static var isDebuggerAttached: Bool {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        let result = sysctl(&mib, UInt32(mib.count), &info, &size, nil, 0)
        guard result == 0 else { return false }
        let pTraced: Int32 = 0x0000_0800 // P_TRACED
        return (info.kp_proc.p_flag & pTraced) != 0
    }

    /// csops の生フラグ（表示・切り分け用）。取得失敗は nil。
    static var codeSigningFlags: UInt32? {
        var flags: UInt32 = 0
        let result = csops(getpid(), csOpsStatus, &flags, MemoryLayout<UInt32>.size)
        return result == 0 ? flags : nil
    }

    /// コンテナ（AppNext等のゲスト）実行らしいか。表示の切り分け用。
    static var looksLikeContainerGuest: Bool {
        let bundle = Bundle.main.bundlePath
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?.path ?? ""
        return bundle.contains("LiveContainer") || bundle.contains("/AppGroup/")
            || docs.contains("/AppGroup/") || ProcessInfo.processInfo.environment["LIVECONTAINER"] != nil
    }

    private static var executableProbeCache: Bool?

    /// 実メモリプローブ: CS_DEBUGGED のときだけ RWX ページを確保し、
    /// arm64 の ret 命令を書いて実際に実行できるか確かめる。
    /// 未認可では実行しない（TXMで即死するため）。
    static func executableProbe() -> Bool {
        if let cached = executableProbeCache { return cached }
        guard isDebugged else { return false }
        let size = 16384
        let ptr = mmap(nil, size, PROT_READ | PROT_WRITE | PROT_EXEC,
                       MAP_PRIVATE | MAP_ANON, -1, 0)
        guard ptr != MAP_FAILED, let ptr else {
            executableProbeCache = false
            return false
        }
        defer { munmap(ptr, size) }
        // ret 命令 (0xd65f03c0) を書いて命令キャッシュを同期し、呼ぶ。
        ptr.storeBytes(of: UInt32(0xd65f03c0), as: UInt32.self)
        sys_icache_invalidate(ptr, 4)
        typealias Fn = @convention(c) () -> Void
        let fn = unsafeBitCast(ptr, to: Fn.self)
        fn()
        executableProbeCache = true
        return true
    }

    static func probe() -> Bool { isDebugged }
}
