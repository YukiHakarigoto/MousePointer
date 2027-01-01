//
//  AppBrand.swift
//  MousePointer
//
//  App 在界面中展示的名称：中文用「鼠标指针」，其它语言用产品名 MousePointer。
//

import Foundation

nonisolated enum AppBrand {
    static var displayName: String {
        let language = AppLanguage.current
        if language == .zhHant { return "滑鼠指標" }
        if language == .zhHans { return "鼠标指针" }

        if language == .system,
           Locale.current.language.languageCode?.identifier == "zh" {
            let script = Locale.current.language.script?.identifier
            let region = Locale.current.region?.identifier ?? ""
            if script == "Hant" || ["TW", "HK", "MO"].contains(region) {
                return "滑鼠指標"
            }
            return "鼠标指针"
        }
        return "MousePointer"
    }

    static var windowTitle: String {
        SteamService.isSteamBuild ? "\(displayName) \(L("Steam 版"))" : displayName
    }

    /// 把既有文案里的产品名替换成当前语言的应用名（仅中文需要替换）。
    static func localized(_ key: String) -> String {
        let text = L(key)
        guard AppLanguage.current.isChinese else { return text }
        return text.replacingOccurrences(of: "MousePointer", with: displayName)
    }
}
