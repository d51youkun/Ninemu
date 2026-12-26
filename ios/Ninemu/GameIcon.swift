// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI
import UIKit
import PhotosUI

/// ゲームアイコン。
/// 優先順: 自分で設定した画像（セーブ/<ゲーム名>/icon.png）
///        > ゲームファイルと同名の画像（ゲーム名.png 等を同じフォルダに置く）
///        > 抽出キャッシュ（Icons/<機種>/<タイトル>.png）
///        > 機種別デザインの既定アイコン（自前描画、任天堂素材は使わない）
enum GameIconProvider {
    static var documentsURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }
    /// 自分で設定したアイコンの保存先。
    static func customIconURL(for game: GameItem) -> URL {
        documentsURL.appendingPathComponent("セーブ/\(game.title)/icon.png")
    }
    static func cachedIconURL(for game: GameItem) -> URL {
        documentsURL.appendingPathComponent(
            "Icons/\(game.console.folderName)/\(game.title).png")
    }
    /// ゲームファイルと同名の画像（同じフォルダ）。
    static func sidecarIconURL(for game: GameItem) -> URL? {
        let base = game.url.deletingPathExtension()
        for ext in ["png", "jpg", "jpeg", "webp"] {
            let url = base.appendingPathExtension(ext)
            if FileManager.default.fileExists(atPath: url.path) { return url }
        }
        return nil
    }
    static func iconImage(for game: GameItem) -> UIImage? {
        for url in [customIconURL(for: game), sidecarIconURL(for: game),
                    cachedIconURL(for: game)].compactMap({ $0 }) {
            if let image = UIImage(contentsOfFile: url.path) { return image }
        }
        return nil
    }
    static func hasCustomIcon(for game: GameItem) -> Bool {
        FileManager.default.fileExists(atPath: customIconURL(for: game).path)
    }
    /// 画像を正方形に切り抜いて512pxで保存する。
    @discardableResult
    static func setCustomIcon(for game: GameItem, image: UIImage) -> Bool {
        let side = min(image.size.width, image.size.height)
        guard side > 0 else { return false }
        let crop = CGRect(x: (image.size.width - side) / 2,
                          y: (image.size.height - side) / 2,
                          width: side, height: side)
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 512, height: 512))
        let squared = renderer.image { _ in
            image.draw(in: CGRect(x: -crop.origin.x * 512 / side,
                                  y: -crop.origin.y * 512 / side,
                                  width: image.size.width * 512 / side,
                                  height: image.size.height * 512 / side))
        }
        guard let data = squared.pngData() else { return false }
        let url = customIconURL(for: game)
        try? FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        return (try? data.write(to: url, options: [.atomic])) != nil
    }
    static func resetCustomIcon(for game: GameItem) {
        try? FileManager.default.removeItem(at: customIconURL(for: game))
    }
}

/// 写真ピッカー（UIKit直接提示。ゲストでも開く経路）。
@MainActor
enum PhotoPicker {
    private static var delegate: Delegate?
    static func present(onImage: @escaping (UIImage?) -> Void) {
        let scenes = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
        let window = scenes.flatMap(\.windows).first { $0.isKeyWindow }
            ?? scenes.flatMap(\.windows).first
        var top = window?.rootViewController
        while let presented = top?.presentedViewController { top = presented }
        guard let top else { onImage(nil); return }
        var config = PHPickerConfiguration()
        config.filter = .images
        config.selectionLimit = 1
        let picker = PHPickerViewController(configuration: config)
        let delegate = Delegate { image in
            self.delegate = nil
            onImage(image)
        }
        self.delegate = delegate
        picker.delegate = delegate
        top.present(picker, animated: true)
    }
    private final class Delegate: NSObject, PHPickerViewControllerDelegate {
        let completion: (UIImage?) -> Void
        init(completion: @escaping (UIImage?) -> Void) { self.completion = completion }
        func picker(_ picker: PHPickerViewController,
                    didFinishPicking results: [PHPickerResult]) {
            picker.dismiss(animated: true)
            guard let provider = results.first?.itemProvider,
                  provider.canLoadObject(ofClass: UIImage.self) else {
                completion(nil)
                return
            }
            provider.loadObject(ofClass: UIImage.self) { object, _ in
                DispatchQueue.main.async { self.completion(object as? UIImage) }
            }
        }
    }
}

struct GameIconView: View {
    let game: GameItem
    var size: CGFloat = 72

    var body: some View {
        Group {
            if let image = GameIconProvider.iconImage(for: game) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                defaultIcon
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.22))
        .overlay(
            RoundedRectangle(cornerRadius: size * 0.22)
                .strokeBorder(.white.opacity(0.35), lineWidth: 1)
        )
    }

    /// 機種別デザインの既定アイコン（自前描画）。
    @ViewBuilder
    private var defaultIcon: some View {
        switch game.console {
        case .wii, .wiiU, .gameCube:
            discIcon
        case .nintendo3DS, .nintendoDS:
            packageIcon
        default:
            cartridgeIcon
        }
    }

    /// Wii/GC/WiiU: ディスクが入ってるチャンネル風。
    private var discIcon: some View {
        ZStack {
            LinearGradient(colors: [.white, Color(white: 0.88)],
                           startPoint: .top, endPoint: .bottom)
            Circle()
                .fill(LinearGradient(
                    colors: [game.console.themeColor.opacity(0.25),
                             game.console.themeColor.opacity(0.65),
                             .white.opacity(0.9)],
                    startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: size * 0.78, height: size * 0.78)
                .overlay(Circle().strokeBorder(.white.opacity(0.8), lineWidth: 1))
            Circle()
                .fill(.white)
                .frame(width: size * 0.24, height: size * 0.24)
                .overlay(Circle().strokeBorder(.gray.opacity(0.4), lineWidth: 1))
            VStack {
                Spacer()
                Text(game.title)
                    .font(.system(size: size * 0.13, weight: .bold))
                    .foregroundStyle(.black.opacity(0.75))
                    .lineLimit(1)
                    .padding(.horizontal, 4)
                    .padding(.bottom, size * 0.05)
            }
        }
    }

    /// 3DS/DS: ゲームパッケージ風（上帯＋ジャケット）。
    private var packageIcon: some View {
        ZStack {
            LinearGradient(colors: [game.console.themeColor,
                                    game.console.themeColor.opacity(0.6)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            VStack(spacing: 0) {
                HStack {
                    Text(game.console.shortName)
                        .font(.system(size: size * 0.15, weight: .heavy))
                        .foregroundStyle(.white)
                    Spacer()
                }
                .padding(.horizontal, size * 0.1)
                .padding(.vertical, size * 0.06)
                .background(.black.opacity(0.25))
                Spacer()
                Text(String(game.title.prefix(2)))
                    .font(.system(size: size * 0.3, weight: .bold))
                    .foregroundStyle(.white)
                Text(game.title)
                    .font(.system(size: size * 0.12, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.9))
                    .lineLimit(1)
                    .padding(.horizontal, 4)
                Spacer()
            }
        }
    }

    /// FC/SFC/GB/GBA/N64/VB等: カセット風（上部グリップ＋ラベル）。
    private var cartridgeIcon: some View {
        ZStack {
            Color(white: 0.82)
            VStack(spacing: 0) {
                HStack(spacing: size * 0.06) {
                    ForEach(0..<5, id: \.self) { _ in
                        RoundedRectangle(cornerRadius: 1)
                            .fill(Color(white: 0.65))
                            .frame(width: size * 0.05, height: size * 0.14)
                    }
                }
                .padding(.top, size * 0.07)
                ZStack {
                    RoundedRectangle(cornerRadius: size * 0.06)
                        .fill(LinearGradient(
                            colors: [game.console.themeColor,
                                     game.console.themeColor.opacity(0.55)],
                            startPoint: .topLeading, endPoint: .bottomTrailing))
                    VStack(spacing: 1) {
                        Text(String(game.title.prefix(2)))
                            .font(.system(size: size * 0.26, weight: .bold))
                            .foregroundStyle(.white)
                        Text(game.console.shortName)
                            .font(.system(size: size * 0.13, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.85))
                    }
                }
                .padding(.horizontal, size * 0.12)
                .padding(.top, size * 0.06)
                .padding(.bottom, size * 0.1)
            }
        }
    }
}
