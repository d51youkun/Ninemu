// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// UIKit の UIDocumentPickerViewController を直接提示するファイル選択。
/// SwiftUI fileImporter は AppNext（コンテナ）ゲスト内で提示されない／
/// 選択できない実機報告があったため使わない。
/// 全ファイル選択可（.item/.data）・複数選択。提示失敗も必ずコールバックで返す。
@MainActor
enum DocumentPicker {
    private static var delegate: PickerDelegate?

    /// 選択結果。キャンセルも失敗として理由付きで返す（無言にしない）。
    static func present(onResult: @escaping (Result<[URL], Error>) -> Void) {
        guard let presenter = topViewController() else {
            onResult(.failure(NSError(
                domain: "Ninemu.DocumentPicker", code: 1,
                userInfo: [NSLocalizedDescriptionKey:
                    "ファイル選択画面を開く場所が見つかりませんでした。アプリを再起動して試すか、ファイルアプリの「Ninemu」直下にROMを置いて「更新」を押してください。"])))
            return
        }
        let picker = UIDocumentPickerViewController(
            forOpeningContentTypes: [.item, .data], asCopy: true)
        picker.allowsMultipleSelection = true
        picker.shouldShowFileExtensions = true
        let delegate = PickerDelegate { result in
            self.delegate = nil
            onResult(result)
        }
        self.delegate = delegate
        picker.delegate = delegate
        picker.modalPresentationStyle = .formSheet
        presenter.present(picker, animated: true)
    }

    private static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
        let window = scenes.flatMap(\.windows).first { $0.isKeyWindow }
            ?? scenes.flatMap(\.windows).first
        var top = window?.rootViewController
        while let presented = top?.presentedViewController {
            top = presented
        }
        return top
    }

    private final class PickerDelegate: NSObject, UIDocumentPickerDelegate {
        let completion: (Result<[URL], Error>) -> Void
        init(completion: @escaping (Result<[URL], Error>) -> Void) {
            self.completion = completion
        }
        func documentPicker(_ controller: UIDocumentPickerViewController,
                            didPickDocumentsAt urls: [URL]) {
            completion(.success(urls))
        }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            completion(.failure(NSError(
                domain: NSCocoaErrorDomain, code: NSUserCancelledError,
                userInfo: [NSLocalizedDescriptionKey: "キャンセルしました"])))
        }
    }
}
