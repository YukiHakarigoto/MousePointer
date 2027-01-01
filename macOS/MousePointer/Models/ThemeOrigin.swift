//
//  ThemeOrigin.swift
//  MousePointer
//
//  主题来源判定：决定库页面的筛选标签，以及哪些主题在界面上只读。
//
//  判定依据（不写进项目文件的字段）：
//  - 所在库根：用户根 / 工坊根
//  - 是否带工坊信息
//  - 工坊信息里的作者 SteamID 与当前登录用户是否一致
//

import Foundation

/// 主题所在库根
nonisolated enum ThemeLocation: String, Codable, Sendable {
    /// 用户根：自建、导入、别人分享的 poi
    case user
    /// 工坊根：从 Steam 订阅下载的副本
    case workshop
}

/// 库页面的来源分类
nonisolated enum ThemeOrigin: String, Sendable, CaseIterable {
    /// 用户根 + 无工坊信息
    case local
    /// 用户根 + 工坊信息 + 作者不是当前用户（含未登录/无法判定）
    case possiblyWorkshop
    /// 用户根 + 工坊信息 + 作者是当前用户
    case authoredByMe
    /// 工坊根
    case workshopSubscription
}

nonisolated enum ThemeOriginClassifier {
    /// - Parameters:
    ///   - location: 主题所在根
    ///   - hasWorkshopInfo: 项目里是否存在工坊关联信息
    ///   - ownerSteamID: 工坊信息里的作者 SteamID（解析失败为 nil）
    ///   - currentSteamID: 当前登录用户的 SteamID（未登录为 nil）
    static func origin(location: ThemeLocation,
                       hasWorkshopInfo: Bool,
                       ownerSteamID: UInt64?,
                       currentSteamID: UInt64?) -> ThemeOrigin {
        if location == .workshop { return .workshopSubscription }
        guard hasWorkshopInfo else { return .local }
        if let ownerSteamID, let currentSteamID, ownerSteamID == currentSteamID {
            return .authoredByMe
        }
        return .possiblyWorkshop
    }

    /// 工坊信息是否属于当前登录用户。
    /// 只有作者本人才能「更新已发布作品」；导入别人的作品发布会新建条目。
    static func isAuthoredByCurrentUser(hasWorkshopInfo: Bool,
                                        ownerSteamID: UInt64?,
                                        currentSteamID: UInt64?) -> Bool {
        guard hasWorkshopInfo, let ownerSteamID, let currentSteamID else { return false }
        return ownerSteamID == currentSteamID
    }

    /// 工坊根里的作品在界面上只读（不可编辑/导出/重命名/复制）
    static func isReadOnly(_ origin: ThemeOrigin) -> Bool {
        origin == .workshopSubscription
    }

    /// 只有工坊根里的**原作者**可以复制自己的作品；其余工坊作品禁止复制
    static func canCopy(origin: ThemeOrigin,
                        ownerSteamID: UInt64?,
                        currentSteamID: UInt64?) -> Bool {
        guard origin == .workshopSubscription else { return true }
        guard let ownerSteamID, let currentSteamID else { return false }
        return ownerSteamID == currentSteamID
    }

    /// 库页面的筛选标签文案
    static func title(for origin: ThemeOrigin) -> String {
        switch origin {
        case .local:              return L("本地鼠标指针")
        case .possiblyWorkshop:   return L("可能来自创意工坊")
        case .authoredByMe:       return L("我创作的")
        case .workshopSubscription: return L("我的创意工坊订阅")
        }
    }
}
