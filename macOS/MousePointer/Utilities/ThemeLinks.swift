//
//  ThemeLinks.swift
//  MousePointer
//
//  主题相关的对外链接：作者主页、项目发布页、作者的创意工坊主页。
//  库页面与详情页用它们展示可点击的入口。
//

import Foundation
import AppKit

nonisolated struct ThemeLinks: Equatable, Sendable {
    /// 作者主页（例如哔哩哔哩个人空间）
    var authorURL: String?
    /// 项目发布/宣传页（例如宣传视频）
    var projectURL: String?
    /// 作者的 SteamID（用于拼作者的创意工坊主页）
    var authorSteamID: String?

    var hasAny: Bool {
        availableAuthorURL != nil
            || availableProjectURL != nil
            || availableAuthorWorkshopURL != nil
    }

    /// 去掉空值，方便按需显示
    var availableAuthorURL: String? {
        guard let authorURL, !authorURL.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        return authorURL
    }

    var availableProjectURL: String? {
        guard let projectURL, !projectURL.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        return projectURL
    }

    var availableAuthorWorkshopURL: URL? {
        guard let authorSteamID else { return nil }
        return ProjectLinkOpener.authorWorkshopURL(steamID: authorSteamID)
    }
}

nonisolated enum ProjectLinkOpener {
    /// 本应用在 Steam 上的 App ID
    static let steamAppID = "4855690"

    /// 作者在创意工坊里的作品列表页
    static func authorWorkshopURL(steamID: String) -> URL? {
        let trimmed = steamID.trimmingCharacters(in: .whitespaces)
        // SteamID64 是纯数字；不是数字的（或空）就不生成链接
        guard !trimmed.isEmpty, trimmed.allSatisfy(\.isNumber) else { return nil }
        return URL(string:
            "https://steamcommunity.com/profiles/\(trimmed)/myworkshopfiles/?appid=\(steamAppID)")
    }

    /// 用浏览器打开用户填写的链接（自动补齐 https://）
    @MainActor
    static func open(_ raw: String) {
        let normalized = ProjectLink.normalized(raw)
        guard let url = URL(string: normalized), ProjectLink.isValid(raw) else { return }
        ExternalLinkGuard.requestOpen(url)
    }

    @MainActor
    static func open(_ url: URL) {
        ExternalLinkGuard.requestOpen(url)
    }

    /// 在 Steam 客户端里打开网页（作者工坊主页这类链接）。
    /// 用 steam://openurl/ 让 Steam 用自己的内置浏览器打开；
    /// 没装 Steam 或协议打不开时回退到系统浏览器。
    @MainActor
    static func openInSteam(_ url: URL) {
        ExternalLinkGuard.requestOpen(url, preferSteam: true)
    }

    /// 构造「让 Steam 打开这个网页」的链接；构造失败时返回 nil
    static func steamOpenURL(for url: URL) -> URL? {
        URL(string: "steam://openurl/" + url.absoluteString)
    }
}
