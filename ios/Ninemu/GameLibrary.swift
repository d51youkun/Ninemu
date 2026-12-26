// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import Compression

struct GameItem: Identifiable, Hashable {
    let console: Console
    let url: URL
    var id: String { url.path }
    var title: String { url.deletingPathExtension().lastPathComponent }
    /// セーブ/<ゲーム名>/ フォルダ。
    var saveFolderURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("セーブ/\(title)", isDirectory: true)
    }
    var fileSize: Int64 {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey])
        return Int64(values?.fileSize ?? 0)
    }
}

/// ROM / セーブデータの管理。
/// 主経路（洋平確定仕様）: Documents/ゲーム/ にISO/WBFS等を置くだけで
/// その場参照でライブラリに表示（コピーしない）。セーブは
/// Documents/セーブ/<ゲーム名>/ を自動作成してそこに置く。
/// 旧配置 Documents/Games/<機種>/・Documents/Saves/<機種>/ も読み続ける。
/// ファイルアプリからも見える（UIFileSharingEnabled）。
/// 取り込みの成否は必ず lastMessage とログ（Documents/ninemu-import.log）に残す。
/// 失敗を無言で握りつぶさない（実機で「選択しても読み込まれない」対策）。
@MainActor
final class GameLibrary: ObservableObject {
    @Published private(set) var games: [GameItem] = []
    @Published var lastMessage: String?
    @Published private(set) var logLines: [String] = []

    private let fm = FileManager.default

    var documentsURL: URL {
        fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    var logURL: URL { documentsURL.appendingPathComponent("ninemu-import.log") }

    func gamesURL(for console: Console) -> URL {
        documentsURL.appendingPathComponent("Games/\(console.folderName)", isDirectory: true)
    }

    func savesURL(for console: Console) -> URL {
        documentsURL.appendingPathComponent("Saves/\(console.folderName)", isDirectory: true)
    }

    /// 「ゲーム」フォルダ（置くだけ主経路）。
    var gamesFolderURL: URL {
        documentsURL.appendingPathComponent("ゲーム", isDirectory: true)
    }
    /// 「セーブ」フォルダ（配下にゲーム名フォルダを自動作成）。
    var savesFolderURL: URL {
        documentsURL.appendingPathComponent("セーブ", isDirectory: true)
    }

    func ensureDirectories() {
        try? fm.createDirectory(at: gamesFolderURL, withIntermediateDirectories: true)
        try? fm.createDirectory(at: savesFolderURL, withIntermediateDirectories: true)
        try? fm.createDirectory(at: documentsURL.appendingPathComponent("Inbox", isDirectory: true),
                                withIntermediateDirectories: true)
        for console in Console.allCases {
            try? fm.createDirectory(at: gamesURL(for: console), withIntermediateDirectories: true)
            try? fm.createDirectory(at: savesURL(for: console), withIntermediateDirectories: true)
        }
        migrateMisplacedSaves()
    }

    /// 旧版で Saves/<機種>/ に入ってしまったセーブ実ファイルを
    /// セーブ/取り込みセーブ/ へ移行する（上書き時は .bak 退避）。
    func migrateMisplacedSaves() {
        let known = ["rksys.dat", "banner.bin", "wc24dl.vff", "wc24scr.vff"]
        let dir = savesFolderURL.appendingPathComponent("取り込みセーブ",
                                                        isDirectory: true)
        for console in Console.allCases {
            for name in known {
                let src = savesURL(for: console).appendingPathComponent(name)
                guard fm.fileExists(atPath: src.path) else { continue }
                try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
                let dest = dir.appendingPathComponent(name)
                if fm.fileExists(atPath: dest.path) {
                    let bak = dest.appendingPathExtension("bak")
                    try? fm.removeItem(at: bak)
                    try? fm.moveItem(at: dest, to: bak)
                }
                try? fm.moveItem(at: src, to: dest)
            }
        }
    }

    func log(_ message: String) {
        let stamp = ISO8601DateFormatter().string(from: Date())
        let line = "[\(stamp)] \(message)"
        logLines.append(line)
        if logLines.count > 200 { logLines.removeFirst(logLines.count - 200) }
        let text = logLines.joined(separator: "\n") + "\n"
        try? text.write(to: logURL, atomically: true, encoding: .utf8)
    }

    /// 失敗・キャンセルも含め、結果を画面とログに必ず出す。
    func report(_ message: String) {
        lastMessage = message
        log(message)
    }

    /// 取り込みフォルダの案内（画面表示用）。
    var importFolderDescription: String {
        "ファイルアプリの「Ninemu / ゲーム」フォルダにISO・WBFS等のゲームファイルを置いてください。置くだけで自動で表示され、セーブは「Ninemu / セーブ / ゲーム名」に自動で作られます。"
    }

    private var isScanningDocuments = false

    /// Documents直下とDocuments/Inboxに置かれたROMを自動取り込みする。
    /// ファイル選択が開けない環境（コンテナゲスト等）の代替経路。
    func scanDocumentsForROMs() {
        guard !isScanningDocuments else { return }
        isScanningDocuments = true
        ensureDirectories()
        let inbox = documentsURL.appendingPathComponent("Inbox", isDirectory: true)
        try? fm.createDirectory(at: inbox, withIntermediateDirectories: true)
        var candidates: [URL] = []
        for dir in [documentsURL, inbox] {
            let files = (try? fm.contentsOfDirectory(
                at: dir, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
            for file in files {
                if file.lastPathComponent.hasPrefix(".") { continue }
                if (try? file.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true { continue }
                let ext = file.pathExtension.lowercased()
                if ext == "zip" || Console.console(forROMExtension: ext) != nil || ["iso","rvz","wia","ciso","chd","nkit"].contains(ext) {
                    candidates.append(file)
                }
            }
        }
        guard !candidates.isEmpty else {
            isScanningDocuments = false
            return
        }
        log("Documents自動取り込み: \(candidates.count)件 \(candidates.map(\.lastPathComponent).joined(separator: ", "))")
        Task { @MainActor in
            var imported = 0
            for file in candidates {
                let ext = file.pathExtension.lowercased()
                if ext == "zip" {
                    if await importROM(from: file, console: nil) {
                        try? fm.removeItem(at: file)
                        imported += 1
                    }
                    continue
                }
                guard Console.console(forROMExtension: ext) != nil
                        || ["iso", "rvz", "wia", "ciso", "chd", "nkit"].contains(ext) else { continue }
                let destination = gamesFolderURL
                    .appendingPathComponent(file.lastPathComponent)
                if fm.fileExists(atPath: destination.path) {
                    log("自動取り込みスキップ（既にあります）: \(file.lastPathComponent)")
                    continue
                }
                do {
                    try fm.moveItem(at: file, to: destination)
                    imported += 1
                    log("自動取り込み完了: \(file.lastPathComponent) → ゲームフォルダ")
                } catch {
                    report("自動取り込みに失敗しました: \(file.lastPathComponent)（\(error.localizedDescription)）")
                }
            }
            isScanningDocuments = false
            if imported > 0 {
                report("Documentsから\(imported)本のゲームを自動で取り込みました。")
            }
            reload()
        }
    }

    /// ISO等のヘッダからGC/Wiiを判定する（Wii magic 0x5D1C9EA3 / GC magic 0xC2339F3D）。
    static func sniffDiscConsole(_ url: URL) -> Console? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        let data = (try? handle.read(upToCount: 65536)) ?? Data()
        func u32be(_ offset: Int) -> UInt32? {
            guard data.count >= offset + 4 else { return nil }
            return UInt32(data[offset]) << 24 | UInt32(data[offset + 1]) << 16
                | UInt32(data[offset + 2]) << 8 | UInt32(data[offset + 3])
        }
        if u32be(0x18) == 0x5D1C9EA3 { return .wii }
        if u32be(0x1C) == 0xC2339F3D { return .gameCube }
        // RVZ/WIA等は内部オフセットがずれるため先頭64KBを走査する
        if data.count >= 4 {
            for i in 0...(data.count - 4) {
                if u32be(i) == 0x5D1C9EA3 { return .wii }
                if u32be(i) == 0xC2339F3D { return .gameCube }
            }
        }
        return nil
    }

    func reload() {
        ensureDirectories()
        var found: [GameItem] = []
        // 主経路: 「ゲーム」フォルダをその場参照でスキャン（コピーしない）
        let folderFiles = (try? fm.contentsOfDirectory(
            at: gamesFolderURL, includingPropertiesForKeys: [.fileSizeKey, .isDirectoryKey])) ?? []
        for file in folderFiles {
            if file.lastPathComponent.hasPrefix(".") { continue }
            if (try? file.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true { continue }
            let ext = file.pathExtension.lowercased()
            let title = file.deletingPathExtension().lastPathComponent
            // セーブ/<ゲーム名>/ninemu-console.txt があれば機種指定を優先
            var console: Console? = nil
            let meta = savesFolderURL.appendingPathComponent("\(title)/ninemu-console.txt")
            if let raw = try? String(contentsOf: meta, encoding: .utf8) {
                console = Console(rawValue: raw.trimmingCharacters(in: .whitespacesAndNewlines))
            }
            if console == nil { console = Console.console(forROMExtension: ext) }
            if console == nil { console = Self.sniffDiscConsole(file) }
            guard let resolved = console else {
                log("ゲームフォルダ: 機種を判定できないため表示しません: \(file.lastPathComponent)")
                continue
            }
            let item = GameItem(console: resolved, url: file)
            try? fm.createDirectory(at: item.saveFolderURL, withIntermediateDirectories: true)
            found.append(item)
        }
        for console in Console.allCases {
            let dir = gamesURL(for: console)
            let files = (try? fm.contentsOfDirectory(
                at: dir, includingPropertiesForKeys: [.fileSizeKey, .isDirectoryKey])) ?? []
            for file in files {
                // 拡張子で弾かない。取り込んだものは必ず表示し、
                // 起動できない場合は起動時に理由を出す。
                if file.lastPathComponent.hasPrefix(".") { continue }
                let item = GameItem(console: console, url: file)
                try? fm.createDirectory(at: item.saveFolderURL, withIntermediateDirectories: true)
                if !found.contains(where: { $0.url == file }) { found.append(item) }
            }
        }
        games = found.sorted {
            ($0.console.shortName, $0.title) < ($1.console.shortName, $1.title)
        }
    }

    func games(for console: Console) -> [GameItem] {
        games.filter { $0.console == console }
    }

    /// fileImporter の結果をまとめて処理する。失敗・キャンセルも報告する。
    func handleImportResult(_ result: Result<[URL], Error>,
                            console: Console?, isSave: Bool) {
        switch result {
        case .failure(let error):
            // キャンセル（NSUserCancelledError）は静かに、他は理由を表示
            let ns = error as NSError
            if ns.domain == NSCocoaErrorDomain && ns.code == NSUserCancelledError {
                log("取り込みをキャンセルしました")
            } else {
                report("ファイル選択に失敗しました: \(error.localizedDescription)（\(ns.domain) \(ns.code)）")
            }
        case .success(let urls):
            if urls.isEmpty {
                report("ファイルが選択されませんでした。もう一度選んでください。")
                return
            }
            // 大きいファイル（Wii WBFS 6GB級）のコピーでUIを固めない
            Task { @MainActor in
                for url in urls {
                    if isSave, let console {
                        await importSave(from: url, console: console)
                    } else {
                        await importROM(from: url, console: console)
                    }
                }
            }
        }
    }

    /// ROM を取り込む。機種が nil の場合は拡張子から自動判定する。
    /// zip は中身のROMを取り出して取り込む。
    @discardableResult
    func importROM(from source: URL, console: Console?) async -> Bool {
        let ext = source.pathExtension.lowercased()
        log("ROM取り込み開始: \(source.lastPathComponent) ext=\(ext) 機種指定=\(console?.shortName ?? "自動")")
        if ext == "zip" {
            return await importROMFromZip(source, console: console)
        }
        // Miiファイルは共有Mii置き場へ（ゲーム登録しない）
        if ["3dsmii", "miigx", "mii", "mae", "rkg"].contains(ext) {
            let dir = savesFolderURL.appendingPathComponent("Mii",
                                                            isDirectory: true)
            return await copyInto(source, directory: dir,
                successMessage: "Miiを取り込みました",
                expectInLibrary: false)
        }
        // セーブ系ファイルはゲーム登録せずセーブ取り込みとして扱う
        let saveNames = ["rksys.dat", "banner.bin", "wc24dl.vff", "wc24scr.vff"]
        let saveExts = ["dat", "vff", "sav", "srm", "eep", "sra", "fla"]
        if saveNames.contains(source.lastPathComponent.lowercased())
            || saveExts.contains(ext) {
            let dir = savesFolderURL.appendingPathComponent("取り込みセーブ",
                                                            isDirectory: true)
            return await copyInto(source, directory: dir,
                successMessage: "セーブを取り込みました（次回ゲーム起動時に反映）",
                expectInLibrary: false)
        }
        guard let target = console ?? Console.console(forROMExtension: ext) else {
            report("「\(source.lastPathComponent)」は拡張子 .\(ext) から機種を判定できませんでした。機種タブで機種を選んでから取り込むか、対応拡張子のファイルを選んでください。")
            return false
        }
        let ok = await copyInto(source, directory: gamesFolderURL,
                        successMessage: "\(target.displayName) に「\(source.lastPathComponent)」を取り込みました。")
        if ok {
            let title = source.deletingPathExtension().lastPathComponent
            let dir = savesFolderURL.appendingPathComponent(title, isDirectory: true)
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            try? target.rawValue.write(to: dir.appendingPathComponent("ninemu-console.txt"),
                                       atomically: true, encoding: .utf8)
            reload()
        }
        return ok
    }

    private func importROMFromZip(_ source: URL, console: Console?) async -> Bool {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: source)
            let entries = try ZipReader.entries(in: data)
            let romEntries = entries.filter { entry in
                let ext = (entry.name as NSString).pathExtension.lowercased()
                return Console.allCases.contains { $0.romExtensions.contains(ext) }
            }
            guard let entry = romEntries.first else {
                let names = entries.map(\.name).prefix(5).joined(separator: ", ")
                report("zip「\(source.lastPathComponent)」の中に対応ROMが見つかりませんでした（中身: \(names)）。")
                return false
            }
            let ext = (entry.name as NSString).pathExtension.lowercased()
            guard let target = console ?? Console.console(forROMExtension: ext) else {
                report("zip内の「\(entry.name)」は拡張子 .\(ext) から機種を判定できませんでした。機種を選んでから取り込んでください。")
                return false
            }
            let romData = try ZipReader.extract(entry, from: data)
            ensureDirectories()
            let destination = gamesURL(for: target)
                .appendingPathComponent((entry.name as NSString).lastPathComponent)
            try romData.write(to: destination, options: .atomic)
            report("\(target.displayName) に「\(destination.lastPathComponent)」を取り込みました（zipから展開）。")
            reload()
            return true
        } catch {
            report("zipの取り込みに失敗しました: \(error.localizedDescription)")
            return false
        }
    }

    /// セーブデータを取り込む。対象機種は必須（拡張子が曖昧なため）。
    @discardableResult
    func importSave(from source: URL, console: Console) async -> Bool {
        log("セーブ取り込み開始: \(source.lastPathComponent) 機種=\(console.shortName)")
        return await copyInto(source, directory: savesURL(for: console),
                        successMessage: "セーブを取り込みました",
                        expectInLibrary: false)
    }

    private func copyInto(_ source: URL, directory: URL, successMessage: String, expectInLibrary: Bool = true) async -> Bool {
        ensureDirectories()
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        // iCloud上の未ダウンロードファイルは取得を試みる
        if (try? source.resourceValues(forKeys: [.isUbiquitousItemKey]))?.isUbiquitousItem == true {
            try? fm.startDownloadingUbiquitousItem(at: source)
        }
        let destination = directory.appendingPathComponent(source.lastPathComponent)
        let totalSize = (try? source.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        if totalSize > 100_000_000 {
            report("「\(source.lastPathComponent)」を取り込み中…（約\(totalSize / 1_000_000)MB、大きいファイルは時間がかかります）")
        }
        do {
            try? fm.createDirectory(at: directory, withIntermediateDirectories: true)
            if fm.fileExists(atPath: destination.path) {
                // 上書き可。念のため直前版を .bak に残す
                let bak = destination.appendingPathExtension("bak")
                try? fm.removeItem(at: bak)
                try? fm.moveItem(at: destination, to: bak)
            }
            // コピーはバックグラウンドで、進捗は宛先サイズで表示する
            let copyTask = Task.detached(priority: .userInitiated) {
                try FileManager.default.copyItem(at: source, to: destination)
            }
            while !copyTask.isCancelled {
                if totalSize > 100_000_000,
                   let done = (try? destination.resourceValues(forKeys: [.fileSizeKey]))?.fileSize {
                    lastMessage = "取り込み中… \(done * 100 / max(totalSize, 1))%（\(done / 1_000_000)MB / \(totalSize / 1_000_000)MB）"
                }
                // 完了チェックは短いsleepで回す
                let finished = await withTaskGroup(of: Bool.self) { group in
                    group.addTask { (try? await copyTask.value) != nil || true }
                    group.addTask { try? await Task.sleep(nanoseconds: 500_000_000); return false }
                    let first = await group.next() ?? false
                    group.cancelAll()
                    return first
                }
                if finished { break }
            }
            try await copyTask.value
            let size = (try? destination.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
            report("\(successMessage)（\(size)バイト）")
            reload()
            if expectInLibrary,
               !games.contains(where: { $0.url.path == destination.path }) {
                report("取り込みは完了しましたが、ライブラリに表示できませんでした（\(destination.lastPathComponent)）")
                return false
            }
            return true
        } catch {
            report("取り込みに失敗しました: \(error.localizedDescription)")
            return false
        }
    }

    func delete(_ game: GameItem) {
        try? fm.removeItem(at: game.url)
        reload()
    }
}

/// 最小zipリーダー（中央ディレクトリ解析＋stored/deflate展開）。
/// ROM入りzipの取り込み用。暗号化・zip64・複数ディスクは未対応で理由を返す。
enum ZipReader {
    struct Entry {
        let name: String
        let method: UInt16
        let compressedSize: Int
        let uncompressedSize: Int
        let localHeaderOffset: Int
    }

    enum ZipError: LocalizedError {
        case notZip
        case unsupported(String)
        case corrupt(String)
        var errorDescription: String? {
            switch self {
            case .notZip: return "zip形式として読めませんでした"
            case .unsupported(let m): return "未対応のzip形式です: \(m)"
            case .corrupt(let m): return "zipが壊れています: \(m)"
            }
        }
    }

    private static func u16(_ data: Data, _ offset: Int) -> Int {
        Int(data[offset]) | (Int(data[offset + 1]) << 8)
    }
    private static func u32(_ data: Data, _ offset: Int) -> Int {
        Int(data[offset]) | (Int(data[offset + 1]) << 8)
            | (Int(data[offset + 2]) << 16) | (Int(data[offset + 3]) << 24)
    }

    static func entries(in data: Data) throws -> [Entry] {
        guard data.count >= 22 else { throw ZipError.notZip }
        // End of Central Directory を末尾から探す
        var eocd: Int? = nil
        let minOffset = max(0, data.count - 22 - 65536)
        var i = data.count - 22
        while i >= minOffset {
            if u32(data, i) == 0x06054b50 { eocd = i; break }
            i -= 1
        }
        guard let eocd else { throw ZipError.notZip }
        let count = u16(data, eocd + 10)
        var offset = u32(data, eocd + 16)
        if count == 0xFFFF || offset == 0xFFFFFFFF {
            throw ZipError.unsupported("zip64")
        }
        var result: [Entry] = []
        for _ in 0..<count {
            guard offset + 46 <= data.count, u32(data, offset) == 0x02014b50 else {
                throw ZipError.corrupt("中央ディレクトリ")
            }
            let method = UInt16(u16(data, offset + 10))
            let compressed = u32(data, offset + 20)
            let uncompressed = u32(data, offset + 24)
            let nameLen = u16(data, offset + 28)
            let extraLen = u16(data, offset + 30)
            let commentLen = u16(data, offset + 32)
            let localOffset = u32(data, offset + 42)
            let nameData = data.subdata(in: (offset + 46)..<(offset + 46 + nameLen))
            let name = String(data: nameData, encoding: .utf8)
                ?? String(data: nameData, encoding: .shiftJIS)
                ?? "unknown"
            if !name.hasSuffix("/") {
                result.append(Entry(name: name, method: method,
                                    compressedSize: compressed,
                                    uncompressedSize: uncompressed,
                                    localHeaderOffset: localOffset))
            }
            offset += 46 + nameLen + extraLen + commentLen
        }
        return result
    }

    static func extract(_ entry: Entry, from data: Data) throws -> Data {
        let offset = entry.localHeaderOffset
        guard offset + 30 <= data.count, u32(data, offset) == 0x04034b50 else {
            throw ZipError.corrupt("ローカルヘッダ")
        }
        let nameLen = u16(data, offset + 26)
        let extraLen = u16(data, offset + 28)
        let start = offset + 30 + nameLen + extraLen
        guard start + entry.compressedSize <= data.count else {
            throw ZipError.corrupt("データ範囲")
        }
        let compressed = data.subdata(in: start..<(start + entry.compressedSize))
        switch entry.method {
        case 0:
            return compressed
        case 8:
            var output = Data(count: entry.uncompressedSize)
            let written = output.withUnsafeMutableBytes { dst -> Int in
                compressed.withUnsafeBytes { src -> Int in
                    compression_decode_buffer(
                        dst.bindMemory(to: UInt8.self).baseAddress!,
                        entry.uncompressedSize,
                        src.bindMemory(to: UInt8.self).baseAddress!,
                        entry.compressedSize,
                        nil, COMPRESSION_ZLIB)
                }
            }
            guard written == entry.uncompressedSize else {
                throw ZipError.corrupt("deflate展開（\(written)/\(entry.uncompressedSize)）")
            }
            return output
        default:
            throw ZipError.unsupported("圧縮方式 \(entry.method)")
        }
    }
}
