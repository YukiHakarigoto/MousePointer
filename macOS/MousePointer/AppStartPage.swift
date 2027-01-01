//
//  AppStartPage.swift
//  MousePointer
//
//  启动时默认打开的页面。
//

import Foundation

nonisolated let appStartPageKey = "AppStartPage"

nonisolated enum AppStartPage: String, CaseIterable, Identifiable, Sendable {
    case explore
    case library
    case workshop

    var id: String { rawValue }

    static var current: AppStartPage {
        AppStartPage(rawValue: UserDefaults.standard.string(forKey: appStartPageKey) ?? "") ?? .library
    }

    var tab: AppMainWindow.Tab {
        switch self {
        case .explore:  return .home
        case .library:  return .library
        case .workshop: return .workshop
        }
    }

    var title: String {
        switch self {
        case .explore:  return L("教程")
        case .library:  return L("库")
        case .workshop: return L("创意工坊")
        }
    }
}
