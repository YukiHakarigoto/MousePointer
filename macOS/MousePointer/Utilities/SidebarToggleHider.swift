//
//  SidebarToggleHider.swift
//  MousePointer
//
//  隐藏 NavigationSplitView 自动加在标题栏的「收起侧边栏」按钮。
//
//  ── 为什么需要它 ──────────────────────────────────────────────
//  两个窗口的侧栏都用常量可见性钉死（`columnVisibility: .constant(.all)`），
//  侧栏不允许收起，于是系统那个按钮点了没反应，留着只会让人以为坏了。
//  这是 macOS 这一侧的需要：窗口尺寸由用户随意拖拽，侧栏被收起后导航就没有入口。
//
//  ── 已试过的三条路，以及为什么选现在这条 ─────────────────────────
//  1. 移除：`.toolbar(removing: .sidebarToggle)` **加在侧栏内容上**确实能移除
//     （用工具栏项标识核对过：加在 NavigationSplitView 或 detail 上都无效，只有侧栏内容层生效）。
//     但移除后工具栏里只剩 SwiftUI 的占位项，系统会画出一条空底带，
//     首页/关于/设置等本来就没有工具栏按钮的页面，顶部反而多出一条空带子。→ 弃用
//  2. 改造成「关于」按钮：把图标换成 ⓘ、点击切到关于页。
//     但 SwiftUI 托管的工具栏项不接受外部改图标与改动作，实测无效。→ 弃用
//  3. 隐藏（当前方案）：只设置 isHidden，不摘项 —— 工具栏结构不变，不会出现空底带。
//
//  ── 已知代价：切回某些页面时会闪一帧 ─────────────────────────────
//  SwiftUI 重建工具栏的时机晚于我们能介入的时机，按钮会先渲染一帧再被隐藏。
//  已经用尽手头能拿到的钩子（willAddItemNotification + 下一拍复查 + 窗口更新兜底 +
//  每次视图更新立即尝试），仍无法完全消除。
//
//  **这一帧闪动目前无解，属于已知且可接受的代价。**
//  若日后系统 API 有变化（例如 toolbar(removing:) 不再留下空底带），
//  或有别的思路，再回来把它彻底去掉。
//

import SwiftUI
import AppKit

struct SidebarToggleHider: NSViewRepresentable {
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        context.coordinator.attach(to: view)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.attach(to: nsView)
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.detach()
    }

    final class Coordinator {
        private weak var window: NSWindow?
        private var observers: [NSObjectProtocol] = []

        func attach(to view: NSView) {
            // 每次视图更新都立刻尝试隐藏 —— 这是能抓到的最早时机之一
            DispatchQueue.main.async { [weak self, weak view] in
                guard let self, let window = view?.window else { return }
                self.observe(window)
            }
        }

        func detach() {
            observers.forEach(NotificationCenter.default.removeObserver)
            observers.removeAll()
        }

        private func observe(_ window: NSWindow) {
            guard self.window !== window else {
                hideToggle(in: window)
                return
            }
            detach()
            self.window = window

            let center = NotificationCenter.default
            // 工具栏增项：SwiftUI 重建工具栏时按钮会重新出现。
            // **必须在项进入工具栏之前**就把它标记为隐藏：
            // willAdd 触发时该项还没出现在 toolbar.items 里，若这时只重新扫描工具栏会扫不到，
            // 于是系统先渲染一帧再被隐藏。所以这里直接从通知里取该项处理。
            //
            // 这里**不校验是哪个工具栏实例**：重建瞬间 window.toolbar 可能还指向旧实例，
            // 校验身份会把该处理的通知漏掉。本 App 里所有窗口的这个按钮都该隐藏，
            // 因此不区分来源是安全的。
            observers.append(center.addObserver(
                forName: NSToolbar.willAddItemNotification, object: nil, queue: .main
            ) { [weak self] note in
                guard let self else { return }
                if let item = note.userInfo?[NSToolbarUserInfoKey.itemKey] as? NSToolbarItem {
                    self.hideIfToggle(item)
                    // 再复查一次：SwiftUI 可能在加入之后重置 isHidden，
                    // 放在下一个 runloop 处理，早于下一帧渲染
                    DispatchQueue.main.async { [weak self] in
                        self?.hideIfToggle(item)
                    }
                }
                self.hideToggle(in: self.window)
            })
            // 窗口更新兜底：切换导航、改变尺寸等都可能触发工具栏重建
            observers.append(center.addObserver(
                forName: NSWindow.didUpdateNotification, object: window, queue: .main
            ) { [weak self] _ in
                guard let self, let window = self.window else { return }
                self.hideToggle(in: window)
            })

            hideToggle(in: window)
        }

        /// 隐藏单个工具栏项（若它就是收起侧边栏按钮）
        @discardableResult
        private func hideIfToggle(_ item: NSToolbarItem) -> Bool {
            let raw = item.itemIdentifier.rawValue
            // 系统用的是 com.apple.SwiftUI.navigationSplitView.toggleSidebar，
            // 这里同时兼容 .toggleSidebar 与其它可能写法
            guard item.itemIdentifier == .toggleSidebar
                    || raw.localizedCaseInsensitiveContains("togglesidebar")
                    || raw.localizedCaseInsensitiveContains("sidebartoggle") else { return false }

            if #available(macOS 15.0, *) {
                // 只隐藏，不摘项：工具栏结构不变，不会留出空位
                if !item.isHidden { item.isHidden = true }
            }
            return true
        }

        private func hideToggle(in window: NSWindow?) {
            guard let toolbar = window?.toolbar else { return }
            // macOS 15 以下没有 isHidden，只能摘掉；从后往前删避免下标错位
            if #unavailable(macOS 15.0) {
                for index in stride(from: toolbar.items.count - 1, through: 0, by: -1) {
                    let item = toolbar.items[index]
                    let raw = item.itemIdentifier.rawValue
                    guard item.itemIdentifier == .toggleSidebar
                            || raw.localizedCaseInsensitiveContains("togglesidebar")
                            || raw.localizedCaseInsensitiveContains("sidebartoggle") else { continue }
                    toolbar.removeItem(at: index)
                }
                return
            }
            for item in toolbar.items {
                hideIfToggle(item)
            }
        }
    }
}

extension View {
    /// 隐藏系统自动添加的「收起侧边栏」按钮（保留该项，避免工具栏留出空位）
    func hidingSidebarToggle() -> some View {
        overlay(
            SidebarToggleHider()
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
        )
    }
}
