//
//  Localization.swift
//  MousePointer
//
//  界面语言选择与本地化查找。
//  语言切换写入 AppleLanguages，重启 App 后由系统加载对应 .lproj。
//

import Foundation
import AppKit

nonisolated let appLanguageKey = "AppLanguage"

nonisolated enum AppLanguage: String, CaseIterable, Identifiable, Sendable {
    case system
    case en
    case zhHans = "zh-Hans"
    case zhHant = "zh-Hant"
    case es
    case ar
    case hi
    case id
    case pt
    case fr
    case ja
    case ru
    case de
    case ko
    case it
    case nl

    var id: String { rawValue }

    /// 写入 AppleLanguages 的值；跟随系统时为空
    var appleLanguageCode: String? {
        self == .system ? nil : rawValue
    }

    /// 菜单里显示的语言名（用各自母语，方便用户找到自己的语言）
    var displayName: String {
        switch self {
        case .system: return L("跟随系统")
        case .en: return "English"
        case .zhHans: return "简体中文"
        case .zhHant: return "繁體中文"
        case .es: return "Español"
        case .ar: return "العربية"
        case .hi: return "हिन्दी"
        case .id: return "Bahasa Indonesia"
        case .pt: return "Português"
        case .fr: return "Français"
        case .ja: return "日本語"
        case .ru: return "Русский"
        case .de: return "Deutsch"
        case .ko: return "한국어"
        case .it: return "Italiano"
        case .nl: return "Nederlands"
        }
    }

    var localeIdentifier: String {
        switch self {
        case .system: return Locale.current.identifier
        case .zhHans: return "zh-Hans"
        case .zhHant: return "zh-Hant"
        default: return rawValue
        }
    }

    /// 当前首版仅开放这两种语言；其余语言翻译保留在工程中，但不再出现在选项里。
    static let selectableLanguages: [AppLanguage] = [.zhHans, .en]

    static var systemFallback: AppLanguage {
        let systemLanguage = Locale.preferredLanguages.first
            .flatMap { Locale.Language(identifier: $0).languageCode?.identifier }
        return systemLanguage == "zh" ? .zhHans : .en
    }

    /// 把存储的原始值解析成首版可用的语言。
    static func resolved(raw: String, systemIsChinese: Bool) -> AppLanguage {
        if raw == AppLanguage.en.rawValue { return .en }
        if raw == AppLanguage.zhHans.rawValue { return .zhHans }
        if raw.isEmpty || raw == AppLanguage.system.rawValue {
            return systemIsChinese ? .zhHans : .en
        }
        // 以前选择过已隐藏的语言：首版统一回退到英文，不自动启用该语言。
        return .en
    }

    static var current: AppLanguage {
        let raw = UserDefaults.standard.string(forKey: appLanguageKey) ?? ""
        let systemIsChinese = systemFallback == .zhHans
        return resolved(raw: raw, systemIsChinese: systemIsChinese)
    }

    var isChinese: Bool {
        if self == .zhHans || self == .zhHant { return true }
        if self == .system {
            return Locale.current.language.languageCode?.identifier == "zh"
        }
        return false
    }
}

nonisolated final class LocalizationManager: @unchecked Sendable {
    static let shared = LocalizationManager()

    private let lock = NSLock()

    var current: AppLanguage {
        AppLanguage.current
    }

    /// 切换界面语言：写入 App 的 AppleLanguages，等待重启后生效。
    func setLanguage(_ language: AppLanguage) {
        guard AppLanguage.selectableLanguages.contains(language) else { return }
        lock.lock()
        UserDefaults.standard.set(language.rawValue, forKey: appLanguageKey)
        if let code = language.appleLanguageCode {
            UserDefaults.standard.set([code], forKey: "AppleLanguages")
        } else {
            UserDefaults.standard.removeObject(forKey: "AppleLanguages")
        }
        lock.unlock()
    }

    /// 首版只允许简体中文与 English。启动时把隐藏语言/跟随系统统一解析并写回 AppleLanguages，
    /// 既不会自动启用其他语言，也保留所有翻译资源供以后恢复。
    func enforceSupportedLanguage() {
        let defaults = UserDefaults.standard
        let raw = defaults.string(forKey: appLanguageKey) ?? ""
        let effective = AppLanguage.resolved(raw: raw, systemIsChinese: AppLanguage.systemFallback == .zhHans)
        defaults.set(effective.rawValue, forKey: appLanguageKey)
        defaults.set([effective.rawValue], forKey: "AppleLanguages")
    }

    /// 取当前 Bundle 对应语言的翻译；没有翻译时原样返回 key。
    func localized(_ key: String) -> String {
        Bundle.main.localizedString(forKey: key, value: key, table: nil)
    }

    /// 重启 App；重启后系统会按 AppleLanguages 加载新语言。
    /// 注意：菜单栏图标开启时 applicationShouldTerminate 会把普通退出拦截成「隐藏窗口」，
    /// 必须走强制退出，否则旧实例会留在后台，每切一次语言就多一个菜单栏图标。
    @MainActor
    func restartApplication() {
        guard !isRestarting else { return }
        isRestarting = true
        let appPath = Bundle.main.bundleURL.path
        let pid = ProcessInfo.processInfo.processIdentifier
        // open -n 拉起的实例可能是「没有 AppleEvent + 父进程 launchd」，会被当成登录启动藏窗口。
        // 明确标记这是一次前台重启，新进程会消费它并正常显示主窗口。
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: AppDelegate.pendingForegroundRelaunchKey)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        // 等旧进程完全退出后再启动新实例，避免新旧两个菜单栏图标短暂/永久并存。
        process.arguments = [
            "-c",
            "while kill -0 \"$2\" 2>/dev/null; do sleep 0.1; done; /usr/bin/open -n \"$1\"",
            "restart", appPath, String(pid)
        ]
        try? process.run()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            AppDelegate.shouldForceTerminate = true
            NSApp.terminate(nil)
        }
    }

    @MainActor private var isRestarting = false
}

/// 模型/枚举里的动态文案用这个查表；SwiftUI 字符串字面量会自动走 LocalizedStringKey。
nonisolated func L(_ key: String) -> String {
    LocalizationManager.shared.localized(key)
}

/// 带格式参数的本地化（如 "发现新版本 v%@"）。
nonisolated func LF(_ key: String, _ arguments: CVarArg...) -> String {
    let format = LocalizationManager.shared.localized(key)
    return String(format: format,
                  locale: Locale(identifier: AppLanguage.current.localeIdentifier),
                  arguments: arguments)
}
