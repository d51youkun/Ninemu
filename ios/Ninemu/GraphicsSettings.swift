// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// アップスケーリング設定。全体設定（設定タブ「アップスケーリング」1〜4倍、
/// 4倍=4K目標）を既定とし、ゲーム別に上書きできる。
/// 適応解像度ON時は、重い機種・JITなしで自動的に1段下げる。
enum GraphicsSettings {
    static func globalScale() -> Int {
        let v = UserDefaults.standard.integer(forKey: "upscale")
        return v == 0 ? 2 : min(max(v, 1), 4) // 既定2x (0.11.1相当。3xは設定で選択)
    }
    static func scale(forTitle title: String) -> Int {
        let key = "upscale:\(title)"
        if UserDefaults.standard.object(forKey: key) != nil {
            return min(max(UserDefaults.standard.integer(forKey: key), 1), 4)
        }
        return globalScale()
    }
    static func setScale(_ scale: Int, forTitle title: String) {
        UserDefaults.standard.set(min(max(scale, 1), 4), forKey: "upscale:\(title)")
    }
    static var adaptive: Bool {
        UserDefaults.standard.object(forKey: "adaptiveResolution") == nil
            ? false : UserDefaults.standard.bool(forKey: "adaptiveResolution")
    }
    static var msaa: Int {
        let v = UserDefaults.standard.integer(forKey: "msaa")
        return v == 0 ? 0 : v // 既定MSAAなし (AA4xは設定で選択)
    }
    /// 実際にコアへ渡す倍率。適応ONかつJITなしの重い機種は1段下げる。
    static func effectiveScale(forTitle title: String, console: Console,
                               jitAvailable: Bool) -> Int {
        var scale = scale(forTitle: title)
        if adaptive && !jitAvailable {
            switch console {
            case .wii, .wiiU, .gameCube, .nintendo3DS:
                scale = max(1, scale - 1)
            default:
                break
            }
        }
        return scale
    }
    static func label(_ scale: Int) -> String {
        scale >= 4 ? "4倍（4K目標）" : "\(scale)倍"
    }
}
