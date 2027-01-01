//
//  ExternalLinkGuard.swift
//  MousePointer
//
//  所有外部链接的统一出口：先用一个轻量的 popover 询问用户，
//  而不是打断整个 App 的模态对话框。雪谋酱本人的相关站点直接放行。
//

import Foundation
import AppKit
import SwiftUI

enum ExternalLinkGuard {

    /// SwiftUI `Link` 使用的 openURL 环境动作。
    /// 放在 App 根视图的 `.environment(\.openURL, …)` 上后，
    /// 所有 `Link` 都会先经过免责声明确认。
    @MainActor
    static var openURLAction: OpenURLAction {
        OpenURLAction { url in
            requestOpen(url)
            return .handled
        }
    }

    /// 询问用户是否打开外部链接。可从任意线程调用。
    static func requestOpen(_ url: URL, preferSteam: Bool = false) {
        guard url.isFileURL == false else {
            NSWorkspace.shared.open(url)
            return
        }

        let steamAvailable = SteamService.shared.currentStatus().isAvailable
        let useSteam = shouldUseSteam(for: url, explicit: preferSteam, steamAvailable: steamAvailable)

        if isTrustedAuthorLink(url) {
            // 雪谋酱的链接不弹提示；Steam 商店 / 创意工坊仍优先走 Steam。
            openDirectly(url, preferSteam: useSteam)
            return
        }

        DispatchQueue.main.async {
            presentPopover(for: url, preferSteam: useSteam)
        }
    }

    /// 只有 Steam 商店、Steam 创意工坊，或调用方明确指定的链接才走 Steam。
    /// 其它所有外部链接（包括 Steam 个人资料页）都走系统浏览器。
    static func shouldUseSteam(for url: URL, explicit: Bool = false, steamAvailable: Bool) -> Bool {
        guard steamAvailable else { return false }
        return explicit || isSteamLink(url)
    }

    static let authorSteamProfilePath = "/profiles/76561198152144612"

    /// 雪谋酱本人的站点与主页，不弹第三方的免责声明。
    static func isTrustedAuthorLink(_ url: URL) -> Bool {
        let host = url.host?.lowercased() ?? ""
        if host == "steamcommunity.com" {
            guard url.scheme?.lowercased() == "https", url.user == nil,
                  url.password == nil, url.port == nil || url.port == 443 else { return false }
            return url.path == authorSteamProfilePath || url.path == authorSteamProfilePath + "/"
        }
        let raw = url.absoluteString.lowercased()

        if host == "yukihakarigoto.com" || host.hasSuffix(".yukihakarigoto.com") {
            return true
        }

        let trustedFragments = [
            "space.bilibili.com/3099872",
            "live.bilibili.com/3099872",
            "www.bilibili.com/3099872",
            "twitter.com/yukihakarigoto",
            "x.com/yukihakarigoto",
            "youtube.com/@yukihakarigoto",
            "youtube.com/c/yukihakarigoto",
            "github.com/yukihakarigoto",
        ]
        return trustedFragments.contains { raw.contains($0) }
    }

    /// 是否为应交给 Steam 打开的商店 / 创意工坊链接。
    static func isSteamLink(_ url: URL) -> Bool {
        if url.scheme?.lowercased() == "steam" { return true }

        let host = url.host?.lowercased() ?? ""
        let path = url.path.lowercased()

        if host == "store.steampowered.com" {
            return true
        }
        if host == "steamcommunity.com" || host.hasSuffix(".steamcommunity.com") {
            return path.contains("/sharedfiles/filedetails")
                || path.contains("/workshop")
                || path.contains("/myworkshopfiles")
        }
        return false
    }

    private static func openDirectly(_ url: URL, preferSteam: Bool) {
        if preferSteam,
           let steamURL = URL(string: "steam://openurl/" + url.absoluteString),
           NSWorkspace.shared.open(steamURL) {
            return
        }
        NSWorkspace.shared.open(url)
    }

    // MARK: - 轻量 popover

    @MainActor private static var activePopover: NSPopover?

    @MainActor
    private static func presentPopover(for url: URL, preferSteam: Bool) {
        if let activePopover, activePopover.isShown { return }

        guard let window = NSApp.keyWindow ?? NSApp.mainWindow ?? NSApp.windows.first(where: {
            $0.isVisible && $0.canBecomeKey
        }), let contentView = window.contentView else {
            return
        }

        let mouse = NSEvent.mouseLocation
        let windowPoint = window.convertPoint(fromScreen: mouse)
        let localPoint = contentView.convert(windowPoint, from: nil)
        let anchor = NSRect(x: localPoint.x - 1, y: localPoint.y - 1, width: 2, height: 2)

        let prompt = ExternalLinkPromptView(
            url: url,
            preferSteam: preferSteam,
            onOpen: {
                dismissPopover()
                openDirectly(url, preferSteam: preferSteam)
            },
            onCancel: {
                dismissPopover()
            }
        )

        let controller = NSHostingController(rootView: prompt)
        controller.view.layoutSubtreeIfNeeded()
        let fitting = controller.view.fittingSize

        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = true
        popover.contentViewController = controller
        popover.contentSize = NSSize(width: max(360, fitting.width), height: fitting.height)

        activePopover = popover
        let edge: NSRectEdge = mouse.y > (window.frame.midY) ? .minY : .maxY
        popover.show(relativeTo: anchor, of: contentView, preferredEdge: edge)
    }

    @MainActor
    private static func dismissPopover() {
        activePopover?.performClose(nil)
        activePopover = nil
    }
}

private struct ExternalLinkPromptView: View {
    let url: URL
    let preferSteam: Bool
    let onOpen: () -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "link.circle.fill")
                    .font(.title3)
                    .foregroundStyle(.blue)

                VStack(alignment: .leading, spacing: 3) {
                    Text("打开外部链接？")
                        .font(.headline)

                    Text(preferSteam
                         ? "将在 Steam 中打开，而不是在 MousePointer 内显示。"
                         : "将离开 MousePointer，在默认浏览器中打开。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 0)

                Button(action: onCancel) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("取消")
            }

            Text(url.absoluteString)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(3)
                .truncationMode(.middle)
                .textSelection(.enabled)
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 7, style: .continuous))

            Text("MousePointer 无法验证第三方网站的内容与安全性，请确认链接来源可信后再继续。")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                Spacer()

                Button("取消", action: onCancel)
                    .keyboardShortcut(.cancelAction)

                Button(preferSteam ? "用 Steam 打开" : "打开链接", action: onOpen)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 360)
    }
}

extension View {
    /// 把 SwiftUI `Link` / `openURL` 统一接到外链免责声明。
    func confirmsExternalLinks() -> some View {
        environment(\.openURL, ExternalLinkGuard.openURLAction)
    }
}
