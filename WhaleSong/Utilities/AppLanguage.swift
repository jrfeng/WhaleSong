import AppKit
import Foundation

/// 界面语言：跟随系统 / 简体中文 / 繁体中文 / 日本語 / Deutsch / Français / Español / 한국어 / 英文
///
/// macOS 的本地化在进程启动时就确定了，没法在运行中热切换，所以这里的做法是：
/// 把选择写进 App 自己的 `UserDefaults`（包括 Foundation 认的 `AppleLanguages`），
/// 提示用户重启；重启后 Foundation 一启动就会用新的语言加载 .lproj。
enum AppLanguage: String, CaseIterable, Identifiable {
    case system
    case chinese
    case traditionalChinese
    case japanese
    case german
    case french
    case spanish
    case korean
    case english

    /// 用户选择的持久化键
    static let defaultsKey = "app.language"
    /// Foundation 读取的语言列表键
    static let appleLanguagesKey = "AppleLanguages"

    var id: String { rawValue }

    /// 写进 `AppleLanguages` 的语言代码；跟随系统时为 nil（表示不覆盖）
    var languageCode: String? {
        switch self {
        case .system: nil
        case .chinese: "zh-Hans"
        case .traditionalChinese: "zh-Hant"
        case .japanese: "ja"
        case .german: "de"
        case .french: "fr"
        case .spanish: "es"
        case .korean: "ko"
        case .english: "en"
        }
    }

    /// 语言名称用各自的语言显示，不随界面语言变化（中文选项在英文界面里也叫「中文（简体）」）
    var title: String {
        switch self {
        case .system: String(localized: "跟随系统")
        case .chinese: "中文（简体）"
        case .traditionalChinese: "繁體中文"
        case .japanese: "日本語"
        case .german: "Deutsch"
        case .french: "Français"
        case .spanish: "Español"
        case .korean: "한국어"
        case .english: "English"
        }
    }

    /// 当前保存的选择
    static var stored: AppLanguage {
        let raw = UserDefaults.standard.string(forKey: defaultsKey) ?? ""
        return AppLanguage(rawValue: raw) ?? .system
    }

    /// 保存选择，并同步 `AppleLanguages`。下次启动生效。
    static func select(_ language: AppLanguage) {
        let defaults = UserDefaults.standard
        defaults.set(language.rawValue, forKey: defaultsKey)
        if let code = language.languageCode {
            defaults.set([code], forKey: appleLanguagesKey)
        } else {
            defaults.removeObject(forKey: appleLanguagesKey)
        }
    }

    /// 清掉保存的选择（主要用于测试与「恢复默认」）
    static func reset() {
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: defaultsKey)
        defaults.removeObject(forKey: appleLanguagesKey)
    }

    /// 重新启动 App，让新的语言设置生效
    static func relaunch() {
        let bundleURL = Bundle.main.bundleURL
        guard bundleURL.pathExtension == "app" else {
            // 不是以 .app 形式运行（例如某些调试场景），只能提示手动重启
            return
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        process.arguments = ["-n", bundleURL.path]
        try? process.run()
        NSApp.terminate(nil)
    }
}
