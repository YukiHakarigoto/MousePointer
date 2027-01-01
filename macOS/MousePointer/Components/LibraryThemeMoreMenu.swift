//
//  LibraryThemeMoreMenu.swift
//  MousePointer
//
//  库卡片与库详情共用的「更多」菜单，按主题来源展示对应操作。
//

import SwiftUI

/// 库页面「更多」菜单里会转发给 LibraryView 执行的操作。
/// 详情面板通过 NotificationCenter 请求，卡片则直接调用闭包。
nonisolated enum LibraryThemeMenuAction: String {
    case rename
    case export
    case duplicate
    case delete
    case unsubscribe
    case unpublish
}

extension Notification.Name {
    static let libraryThemeMenuActionRequested =
        Notification.Name("MousePointer.libraryThemeMenuActionRequested")
}

struct LibraryThemeMenuActions {
    var rename: (() -> Void)?
    var edit: (() -> Void)?
    var duplicate: (() -> Void)?
    var export: (() -> Void)?
    var copyShareLink: (() -> Void)?
    var openInSteam: (() -> Void)?
    var viewAuthorWorks: (() -> Void)?
    var unsubscribe: (() -> Void)?
    var unpublish: (() -> Void)?
    var delete: (() -> Void)?
}

/// 按来源统一决定菜单项和顺序，卡片/详情共用同一个实现。
struct LibraryThemeMoreMenu<Label: View>: View {
    let origin: ThemeOrigin
    let isAuthoredByCurrentUser: Bool
    let canUseSteam: Bool
    let authorName: String
    let actions: LibraryThemeMenuActions
    @ViewBuilder var label: () -> Label

    var body: some View {
        Menu {
            switch origin {
            case .workshopSubscription:
                workshopSubscriptionItems
            case .authoredByMe:
                authoredLocalItems
            case .local, .possiblyWorkshop:
                importedLocalItems
            }
        } label: {
            label()
        }
    }

    @ViewBuilder
    private var importedLocalItems: some View {
        if let rename = actions.rename {
            Button("重命名…", action: rename)
        }
        if let edit = actions.edit {
            Button("编辑项目", action: edit)
        }
        if let duplicate = actions.duplicate {
            Button("复制项目", action: duplicate)
        }
        if let export = actions.export {
            Divider()
            Button("导出", action: export)
        }
        if actions.delete != nil {
            Divider()
        }
        if let delete = actions.delete {
            Button("删除", role: .destructive, action: delete)
        }
    }

    @ViewBuilder
    private var workshopSubscriptionItems: some View {
        if isAuthoredByCurrentUser, let duplicate = actions.duplicate {
            Button("复制项目", action: duplicate)
            Divider()
        }
        if let copyLink = actions.copyShareLink {
            Button("复制分享链接", action: copyLink)
        }
        if let openSteam = actions.openInSteam {
            Button(canUseSteam ? "在 Steam 中打开" : "在浏览器中打开", action: openSteam)
        }
        if let viewAuthor = actions.viewAuthorWorks {
            Button(authorWorksTitle, action: viewAuthor)
        }
        if actions.unsubscribe != nil {
            Divider()
        }
        if let unsubscribe = actions.unsubscribe {
            Button("取消订阅", role: .destructive, action: unsubscribe)
        }
    }

    @ViewBuilder
    private var authoredLocalItems: some View {
        if let rename = actions.rename {
            Button("重命名…", action: rename)
        }
        if let edit = actions.edit {
            Button("编辑项目", action: edit)
        }
        if let duplicate = actions.duplicate {
            Button("复制项目", action: duplicate)
        }

        if let export = actions.export {
            Divider()
            Button("导出", action: export)
        }

        if actions.copyShareLink != nil || actions.openInSteam != nil || actions.viewAuthorWorks != nil {
            Divider()
        }
        if let copyLink = actions.copyShareLink {
            Button("复制分享链接", action: copyLink)
        }
        if let openSteam = actions.openInSteam {
            Button(canUseSteam ? "在 Steam 中打开" : "在浏览器中打开", action: openSteam)
        }
        if let viewAuthor = actions.viewAuthorWorks {
            Button(authorWorksTitle, action: viewAuthor)
        }

        if actions.unpublish != nil || actions.delete != nil {
            Divider()
        }
        if let unpublish = actions.unpublish {
            Button("从创意工坊下架此作品", role: .destructive, action: unpublish)
        }
        if let delete = actions.delete {
            Button("删除", role: .destructive, action: delete)
        }
    }

    private var authorWorksTitle: String {
        let name = authorName.trimmingCharacters(in: .whitespacesAndNewlines)
        return LF("查看「%@」的更多作品", name.isEmpty ? L("该作者") : name)
    }
}
