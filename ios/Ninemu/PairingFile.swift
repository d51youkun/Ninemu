// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import Darwin

/// 内蔵デバッガ（Built-in StikJIT 方式）の土台。
///
/// ここにあるのは Ninemu 自前の判定・取り込み処理だけであり、
/// デバッガ本体（RemotePairing トンネル／DDI マウント／debugserver
/// アタッチ／TXM スクリプト実行）は含まない。それらは次段で
/// ヘルパー拡張（PlugIns/NinemuJITHelper.appex）側に
/// MPL-2.0 の StikJIT XCFramework を埋め込んで担わせる想定。
/// AGPL-3.0 の StikDebug 本体・スクリプトは写さない。
///
/// ペアリングファイルは秘密鍵を含む資格情報である。
/// 内容・鍵・identifier をログや画面に出してはならない。
/// 画面表示に使ってよいのは「種別」と「キー名」まで。

// MARK: - ペアリングファイルの種別判定

enum PairingFileKind: Equatable {
    /// RemotePairing (RPPairing) 形式。内蔵デバッガで使える。
    case remotePairing
    /// RemotePairing と lockdown の複合形式（SideStore 系が書く）。
    /// RemotePairing 部分だけ抜き出せば使える。
    case composite
    /// lockdown 形式のみ。RemotePairing トンネルは開けないため使えない。
    case lockdownOnly
    /// どちらでもない／壊れている。
    case unknown
}

struct PairingFileInfo: Equatable {
    let kind: PairingFileKind
    /// キー名の一覧（表示・切り分け用。値は含まない）。
    let keyNames: [String]
    /// alt_irk（Bonjour 発見用の任意キー）を持つか。
    let hasAltIRK: Bool
    /// UDID キーを持つか（一部ツールが付加する。必須ではない）。
    let hasUDID: Bool

    var isUsableForBuiltInJIT: Bool {
        kind == .remotePairing || kind == .composite
    }

    var kindLabel: String {
        switch kind {
        case .remotePairing: return "RemotePairing形式"
        case .composite: return "複合形式（RemotePairing部分を使用）"
        case .lockdownOnly: return "lockdown形式のみ（内蔵デバッガでは使えません）"
        case .unknown: return "不明な形式"
        }
    }
}

enum PairingFileError: Error, LocalizedError {
    case notPlistDictionary
    case invalidRemotePairing(String)

    var errorDescription: String? {
        switch self {
        case .notPlistDictionary:
            return "ペアリングファイルとして読めませんでした（plistの辞書ではありません）。"
        case .invalidRemotePairing(let reason):
            return "RemotePairing形式として不正です: \(reason)"
        }
    }
}

enum PairingFile {
    /// RPPairing の必須キー。identifier は UUID 文字列、
    /// public_key / private_key は Ed25519 鍵（各32バイトの data）。
    static let remotePairingRequiredKeys = ["identifier", "public_key", "private_key"]
    /// RPPairing の任意キー。alt_irk は16バイトの data。
    static let remotePairingOptionalKeys = ["alt_irk", "UDID"]
    /// lockdown 形式の代表キー（判定用）。
    static let lockdownKeys = [
        "HostID", "HostPrivateKey", "HostCertificate", "RootPrivateKey",
        "RootCertificate", "DeviceCertificate", "EscrowBag", "SystemBUID",
        "WiFiMACAddress",
    ]

    /// 標準の保存場所。idevice_pair 等が直接置けるよう
    /// Documents/StikJIT/pairingFile.plist に揃える。
    static var storedURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("StikJIT/pairingFile.plist")
    }

    static func parse(_ data: Data) throws -> PairingFileInfo {
        let obj = try PropertyListSerialization.propertyList(from: data, format: nil)
        guard let dict = obj as? [String: Any], !dict.isEmpty else {
            throw PairingFileError.notPlistDictionary
        }
        let keys = Set(dict.keys)
        let hasRPKeys = remotePairingRequiredKeys.allSatisfy { keys.contains($0) }
        let hasLockdownKeys = lockdownKeys.contains { keys.contains($0) }

        if hasRPKeys {
            try validateRemotePairing(dict)
            return PairingFileInfo(
                kind: hasLockdownKeys ? .composite : .remotePairing,
                keyNames: dict.keys.sorted(),
                hasAltIRK: keys.contains("alt_irk"),
                hasUDID: keys.contains("UDID"))
        }
        return PairingFileInfo(
            kind: hasLockdownKeys ? .lockdownOnly : .unknown,
            keyNames: dict.keys.sorted(),
            hasAltIRK: keys.contains("alt_irk"),
            hasUDID: keys.contains("UDID"))
    }

    private static func validateRemotePairing(_ dict: [String: Any]) throws {
        guard let identifier = dict["identifier"] as? String,
              UUID(uuidString: identifier) != nil else {
            throw PairingFileError.invalidRemotePairing("identifier がUUIDではありません")
        }
        for key in ["public_key", "private_key"] {
            guard let value = dict[key] as? Data, value.count == 32 else {
                throw PairingFileError.invalidRemotePairing("\(key) が32バイトのdataではありません")
            }
        }
        if let altIRK = dict["alt_irk"] {
            guard let value = altIRK as? Data, value.count == 16 else {
                throw PairingFileError.invalidRemotePairing("alt_irk が16バイトのdataではありません")
            }
        }
    }

    /// ヘルパー拡張へ渡すための RemotePairing 部分だけの plist を作る。
    /// 複合形式から lockdown 側の秘密鍵を持ち回らないため。
    /// 使えない形式では nil。
    static func remotePairingPlistData(from data: Data) -> Data? {
        guard let obj = try? PropertyListSerialization.propertyList(from: data, format: nil),
              let dict = obj as? [String: Any] else {
            return nil
        }
        do {
            try validateRemotePairing(dict)
        } catch {
            return nil
        }
        var subset: [String: Any] = [:]
        for key in remotePairingRequiredKeys + remotePairingOptionalKeys {
            if let value = dict[key] { subset[key] = value }
        }
        return try? PropertyListSerialization.data(
            fromPropertyList: subset, format: .xml, options: 0)
    }

    /// 検証してから標準の場所へ原子的に保存する。
    /// 使えない形式（lockdownのみ／不明）は保存しない。
    @discardableResult
    static func importAndStore(_ data: Data) throws -> PairingFileInfo {
        let info = try parse(data)
        guard info.isUsableForBuiltInJIT,
              let normalized = remotePairingPlistData(from: data) else {
            return info
        }
        try FileManager.default.createDirectory(
            at: storedURL.deletingLastPathComponent(),
            withIntermediateDirectories: true)
        try normalized.write(to: storedURL, options: [.atomic, .completeFileProtection])
        return info
    }

    static func storedInfo() -> PairingFileInfo? {
        guard let data = try? Data(contentsOf: storedURL) else { return nil }
        return try? parse(data)
    }
}

// MARK: - 内蔵デバッガの事前判定（preflight）

/// 内蔵デバッガを起動してよいかの事前判定。
/// どれか1つでも欠けたら、理由をそのまま画面に出して止める。
/// 別の経路（StikDebug／AppNext）へ黙って切り替えない。
struct BuiltInJITPreflight {
    let isOSSupported: Bool          // iOS 17.4+
    let isContainerGuest: Bool       // AppNext等のゲスト実行
    let hasGetTaskAllow: Bool?       // nil = 判定不能
    let helperBundleID: String?      // 同梱ヘルパー拡張の実ID
    let pairingInfo: PairingFileInfo?

    /// 起動を止める理由。nil なら起動してよい。
    var blockingReason: String? {
        if isContainerGuest {
            return "コンテナ（AppNext）ゲスト実行では内蔵デバッガの拡張を登録できません。"
                + "AppNext側でNinemuのJITをONにして起動し直してください。"
        }
        if !isOSSupported {
            return "内蔵デバッガには iOS 17.4 以降が必要です。"
        }
        if hasGetTaskAllow == false {
            return "このインストールには get-task-allow がありません。"
                + "開発用署名（Apple ID署名）で入れ直してください。"
        }
        if helperBundleID == nil {
            return "内蔵デバッガのヘルパー拡張が同梱されていません（次段で追加）。"
        }
        guard let pairingInfo else {
            return "ペアリングファイルが必要です。取り込んでください。"
        }
        if !pairingInfo.isUsableForBuiltInJIT {
            return "取り込み済みファイルは\(pairingInfo.kindLabel)です。"
                + "RemotePairing形式のペアリングファイルを取り込んでください。"
        }
        return nil
    }

    static func current() -> BuiltInJITPreflight {
        BuiltInJITPreflight(
            isOSSupported: ProcessInfo.processInfo.isOperatingSystemAtLeast(
                OperatingSystemVersion(majorVersion: 17, minorVersion: 4, patchVersion: 0)),
            isContainerGuest: isContainerGuest,
            hasGetTaskAllow: hasGetTaskAllow(),
            helperBundleID: discoverHelperBundleID(),
            pairingInfo: PairingFile.storedInfo())
    }

    /// LiveContainer系コンテナのゲスト実行か。
    /// 公式の判定は環境変数 LC_HOME_PATH。AppNextでも同系の
    /// 環境変数が立つかは実機で確認すること（立たない場合は
    /// バンドル配置のヒューリスティックで補う）。
    static var isContainerGuest: Bool {
        if getenv("LC_HOME_PATH") != nil { return true }
        let bundle = Bundle.main.bundlePath
        let docs = FileManager.default
            .urls(for: .documentDirectory, in: .userDomainMask).first?.path ?? ""
        return bundle.contains("/AppGroup/") || docs.contains("/AppGroup/")
    }

    /// 自プロセスの get-task-allow entitlement。
    /// Security フレームワークの SPI を dlsym で引く（リンク依存を増やさない）。
    /// 判定不能な場合は nil（止めずに次へ進め、失敗は実エラーで出す）。
    static func hasGetTaskAllow() -> Bool? {
        typealias CreateFromSelf = @convention(c) (UnsafeRawPointer?) -> UnsafeMutableRawPointer?
        typealias CopyValue = @convention(c) (
            UnsafeMutableRawPointer, UnsafeRawPointer,
            UnsafeMutablePointer<UnsafeMutableRawPointer?>?) -> UnsafeMutableRawPointer?
        guard let handle = dlopen(
                "/System/Library/Frameworks/Security.framework/Security", RTLD_NOW),
              let createSym = dlsym(handle, "SecTaskCreateFromSelf"),
              let copySym = dlsym(handle, "SecTaskCopyValueForEntitlement") else {
            return nil
        }
        let create = unsafeBitCast(createSym, to: CreateFromSelf.self)
        let copy = unsafeBitCast(copySym, to: CopyValue.self)
        guard let task = create(nil) else { return nil }
        defer { CFRelease(Unmanaged<CFTypeRef>.fromOpaque(task).takeUnretainedValue()) }
        let key = "get-task-allow" as CFString
        guard let value = copy(
                task, Unmanaged.passUnretained(key).toOpaque(), nil) else {
            return false
        }
        let isTrue = value == Unmanaged.passUnretained(kCFBooleanTrue).toOpaque()
        CFRelease(Unmanaged<CFTypeRef>.fromOpaque(value).takeUnretainedValue())
        return isTrue
    }

    /// 同梱ヘルパー拡張の実際の Bundle ID を PlugIns から探す。
    /// 署名ツールが本体と拡張の両方にチームID等の接尾辞を付けるため、
    /// IDを決め打ちせず実物から読む。
    static func discoverHelperBundleID() -> String? {
        let plugIns = Bundle.main.bundleURL.appendingPathComponent("PlugIns")
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: plugIns, includingPropertiesForKeys: nil) else {
            return nil
        }
        var fallback: String?
        for entry in entries where entry.pathExtension == "appex" {
            let plistURL = entry.appendingPathComponent("Info.plist")
            guard let data = try? Data(contentsOf: plistURL),
                  let obj = try? PropertyListSerialization.propertyList(from: data, format: nil),
                  let dict = obj as? [String: Any],
                  let bundleID = dict["CFBundleIdentifier"] as? String else {
                continue
            }
            if entry.lastPathComponent.contains("JITHelper") {
                return bundleID
            }
            fallback = fallback ?? bundleID
        }
        return fallback
    }
}
