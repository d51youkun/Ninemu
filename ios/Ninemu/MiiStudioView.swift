// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

/// Miiスタジオ: 共有Mii置き場（セーブ/Mii/）の一覧・取り込み・削除。
/// 対応形式: .3dsmii / .miigx / .mii / .mae / .rkg（Mii Info Editor CTR等）。
/// 形式仕様の参照先: https://kazuki-4ys.github.io/web_apps/MiiInfoEditorCTR/
/// （コードは写さず自前実装）。Wii共有Mii（RFL_DB.dat）への変換登録と
/// 顔パーツ編集は次段。現段階は原本保管＋一覧＋名前表示まで。
struct MiiStudioView: View {
    @EnvironmentObject private var library: GameLibrary
    @State private var miis: [URL] = []
    @State private var message: String?

    private var miiFolder: URL {
        library.savesFolderURL.appendingPathComponent("Mii", isDirectory: true)
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button("Miiファイルを取り込む") { importMii() }
                    Text("対応形式: .3dsmii / .miigx / .mii / .mae / .rkg。「セーブ/Mii」フォルダに置いても登録されます。取り込んだMiiは共有Mii置き場に入ります。")
                        .font(.footnote).foregroundStyle(.secondary)
                    if let message {
                        Text(message).font(.footnote)
                    }
                }
                Section("登録済みMii（\(miis.count)体）") {
                    if miis.isEmpty {
                        Text("まだMiiがありません").foregroundStyle(.secondary)
                    }
                    ForEach(miis, id: \.path) { url in
                        HStack {
                            Image(systemName: "person.crop.circle.fill")
                                .font(.title2).foregroundStyle(.blue)
                            VStack(alignment: .leading) {
                                Text(miiName(url) ?? url.deletingPathExtension().lastPathComponent)
                                Text(url.lastPathComponent)
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .swipeActions {
                            Button("削除", role: .destructive) {
                                try? FileManager.default.removeItem(at: url)
                                reload()
                            }
                        }
                    }
                }
                Section("共有について") {
                    Text("Wiiの似顔絵チャンネルで作ったMiiは共有NANDに入り、全部のWiiゲームで使えます。ここで取り込んだMiiのWii/WiiU/3DSへの変換登録と、顔パーツの編集は次段で追加します。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Miiスタジオ")
            .onAppear { reload() }
            .refreshable { reload() }
        }
    }

    private func reload() {
        try? FileManager.default.createDirectory(at: miiFolder,
                                                 withIntermediateDirectories: true)
        let exts = ["3dsmii", "miigx", "mii", "mae", "rkg"]
        miis = ((try? FileManager.default.contentsOfDirectory(
            at: miiFolder, includingPropertiesForKeys: nil)) ?? [])
            .filter { exts.contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    private func importMii() {
        DocumentPicker.present { result in
            switch result {
            case .success(let urls):
                Task {
                    for url in urls {
                        _ = await library.importROM(from: url, console: nil)
                    }
                    message = library.lastMessage
                    reload()
                }
            case .failure(let error):
                message = error.localizedDescription
            }
        }
    }

    /// Mii名の推定: UTF-16BEの日本語/英数字連続を先頭付近から探す。
    private func miiName(_ url: URL) -> String? {
        guard let data = try? Data(contentsOf: url), data.count >= 4 else { return nil }
        let bytes = [UInt8](data.prefix(512))
        var best: String?
        var i = 0
        while i + 1 < bytes.count {
            var chars: [UInt16] = []
            var j = i
            while j + 1 < bytes.count {
                let v = UInt16(bytes[j]) << 8 | UInt16(bytes[j + 1])
                let ok = (0x3040...0x30FF).contains(v) || (0x4E00...0x9FFF).contains(v)
                    || (0x41...0x5A).contains(v) || (0x61...0x7A).contains(v)
                    || (0x30...0x39).contains(v)
                if !ok { break }
                chars.append(v)
                j += 2
                if chars.count >= 10 { break }
            }
            if chars.count >= 2 {
                let s = String(utf16CodeUnits: chars, count: chars.count)
                if best == nil { best = s }
                break
            }
            i += 1
        }
        return best
    }
}
