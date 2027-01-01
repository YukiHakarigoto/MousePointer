//
//  AppMainWindow.swift
//  MousePointer
//
//  Created by YukiHakarigoto on 24/4/26.
//

import SwiftUI
import AppKit

struct AppMainWindow: View {
    @Environment(\.openWindow) private var openWindow
    @State private var publicationID: UInt64?
    @State private var workshopRequest = UUID()

    private func showPendingPublication() {
        guard let id = WorkshopDeepLink.pendingPublication else { return }
        WorkshopDeepLink.pendingPublication = nil
        publicationID = id
        workshopRequest = UUID()
        selectedTab = .workshop
    }

    @State private var selectedTab: Tab = {
        if let raw = ProcessInfo.processInfo.environment["MOUSEPOINTER_OPEN_TAB"],
           let tab = Tab(rawValue: raw) {
            return tab
        }
        return AppMainWindow.resolvedStartTab()
    }()
    @State private var selectedTheme: String? = nil
    @State private var lastNonDeveloperTab: Tab = .home
    /// 第一次成为 key window 时把恢复出来的窗口校正到主屏，之后不再打扰用户
    @State private var didPlaceMainWindow = false
    /// 启动页只在本次运行第一次出现主窗口时应用，避免窗口状态恢复覆盖用户设置
    @State private var didApplyStartPage = false
    @AppStorage(appAppearanceKey) private var appAppearance = 0
    @AppStorage(developerDetachedWindowKey) private var developerDetachedWindow = false
    @AppStorage(welcomeCompletedKey) private var welcomeCompleted = false
    @State private var showWelcome = false
    @State private var showUpdateSheet = false

    enum Tab: String, CaseIterable {
        case home = "探索"
        case library = "库"
        case workshop = "创意工坊"
        case developer = "开发"
        case about = "关于"
        case settings = "设置"

        var localizedTitle: LocalizedStringKey {
            switch self {
            case .home: return "教程"
            case .library: return "库"
            case .workshop: return "创意工坊"
            case .developer: return "开发"
            case .about: return "关于 \(AppBrand.displayName)"
            case .settings: return "设置"
            }
        }

        var icon: String {
            switch self {
            case .home: return "star.fill"
            case .library: return "square.grid.2x2.fill"
            case .workshop: return "square.grid.3x3.topleft.filled"
            case .developer: return "hammer.fill"
            case .about: return "info.circle"
            case .settings: return "gearshape.fill"
            }
        }
    }

    /// 配置为从库启动时，空库先落到教程，避免打开到空白页面。
    private static func resolvedStartTab() -> Tab {
        let configured = AppStartPage.current
        if configured == .library, CursorLibraryService.shared.listThemes().isEmpty {
            return .home
        }
        return configured.tab
    }

    var body: some View {
        // 侧栏常驻，不允许收起。
        //
        // 用常量绑定把列可见性钉在 .all：侧栏始终显示，系统给的「收起侧边栏」
        // 按钮随之失效（常量改不了）。这是 macOS 这一侧的需要 ——
        // 窗口尺寸由用户随意拖拽，侧栏一旦被收起，导航就没有入口了。
        //
        // 标题栏那个按钮用 SidebarToggleHider 隐藏，但**切回首页时仍会闪一帧**。
        // 这一帧目前无解：SwiftUI 在那里重建工具栏的时机晚于我们能介入的时机。
        // 已试过三条路（移除 / 隐藏 / 改造成关于按钮），各自的代价见
        // SidebarToggleHider.swift 文件头。等以后系统 API 有变化，
        // 或者有别的办法时，再来把这帧闪动彻底去掉。
        NavigationSplitView(columnVisibility: .constant(.all)) {
            SidebarView(selectedTab: $selectedTab)
                // 库有自己的工具栏。让系统从一开始就不生成切换按钮，避免重排时再次显示。
                .toolbar(removing: selectedTab == .library ? .sidebarToggle : nil)
        } detail: {
            DetailView(selectedTab: selectedTab,
                       selectedTheme: $selectedTheme,
                       publicationID: publicationID,
                       workshopRequest: workshopRequest,
                       onNavigate: { tab in selectedTab = tab })
        }
        // 其他页面继续隐藏按钮。没有工具栏操作的页面直接移除按钮会留下空底带。
        .hidingSidebarToggle()
        .windowGlassEffect(unifiedTitlebar: selectedTab == .library)
        .frame(minWidth: 1100, minHeight: 600)
        .background(MainWindowAccessor { window in
            AppDelegate.mainWindow = window
            if AppDelegate.startHiddenForLaunch {
                // 登录启动：窗口可被创建以承载菜单栏命令，但不能显示或抢焦点。
                DispatchQueue.main.async { AppDelegate.shared?.hideAllWindowsForHiddenStartup() }
                return
            }
            guard !didPlaceMainWindow else { return }
            didPlaceMainWindow = true
            AppDelegate.moveWindowToActiveScreen(window)
            window.makeKeyAndOrderFront(nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                AppDelegate.moveWindowToActiveScreen(window)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                AppDelegate.moveWindowToActiveScreen(window)
            }
        })
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            guard !AppDelegate.startHiddenForLaunch, !didPlaceMainWindow else { return }
            didPlaceMainWindow = true
            DispatchQueue.main.async {
                guard let window = NSApp.keyWindow ?? NSApp.windows.first(where: { $0.canBecomeKey && $0.isVisible }) else { return }
                AppDelegate.moveWindowToActiveScreen(window)
            }
        }
        .onAppear {
            // 主窗口出现时必须恢复普通 App 身份，否则 Dock 图标会消失。
            // 登录启动时保持 accessory，只出现菜单栏图标，不能把窗口弹出来。
            if AppDelegate.startHiddenForLaunch {
                DispatchQueue.main.async { AppDelegate.shared?.hideAllWindowsForHiddenStartup() }
            } else {
                NSApp.setActivationPolicy(.regular)
                DispatchQueue.main.async {
                    guard let window = NSApp.windows.first(where: { $0.canBecomeKey && $0.isVisible }) else { return }
                    AppDelegate.moveWindowToActiveScreen(window)
                    window.makeKeyAndOrderFront(nil)
                }
                // SwiftUI 初次布局时窗口尺寸/位置可能还没定下来，等一拍再校正一次。
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    guard let window = NSApp.windows.first(where: { $0.canBecomeKey && $0.isVisible }) else { return }
                    AppDelegate.moveWindowToActiveScreen(window)
                }
            }
            AppDelegate.openWindowAction = openWindow

            if !didApplyStartPage {
                didApplyStartPage = true
                if ProcessInfo.processInfo.environment["MOUSEPOINTER_OPEN_TAB"] == nil {
                    selectedTab = AppMainWindow.resolvedStartTab()
                    if selectedTab != .developer {
                        lastNonDeveloperTab = selectedTab
                    }
                }
            }
            if AppDelegate.pendingAbout {
                AppDelegate.pendingAbout = false
                selectedTab = .about
            }
            showPendingPublication()
            // 调试用：直接打开某个主题的编辑器窗口
            // MOUSEPOINTER_OPEN_EDITOR=<主题目录名>
            if let themeName = ProcessInfo.processInfo.environment["MOUSEPOINTER_OPEN_EDITOR"],
               !themeName.isEmpty {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                    openWindow(value: themeName)
                }
            }
            applyAppearance()
            // 主窗口就绪：如果启动是被「双击 .poi 文件」触发的，这时才广播导入请求
            AppDelegate.shared?.mainWindowDidAppear()

            // 非 Steam 版：启动后自动检查更新（默认开启，可在设置里关闭）
            #if !STEAM_BUILD
            Task {
                try? await Task.sleep(for: .seconds(1.2))
                await UpdateService.shared.autoCheckIfEnabled()
            }
            #endif

            // 按用户要求：初次引导目前先不自动弹出。
            // WelcomeView 与手动触发入口保留，之后可直接恢复这里的自动弹出。

            // 独立开发窗口模式下，启动时不把开发页嵌在主窗口里
            if selectedTab == .developer && developerDetachedWindow {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                    openWindow(id: "developer-window")
                    selectedTab = lastNonDeveloperTab
                }
            }
        }
        .onChange(of: appAppearance) { _, _ in
            applyAppearance()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { note in
            if let window = note.object as? NSWindow, window === AppDelegate.mainWindow {
                AppDelegate.mainWindow = nil
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: WorkshopDeepLink.publicationRequested)) { _ in
            showPendingPublication()
        }
        .onReceive(NotificationCenter.default.publisher(for: .showAboutRequested)) { _ in
            selectedTab = .about
        }
        .onReceive(NotificationCenter.default.publisher(for: .showWelcomeRequested)) { _ in
            showWelcome = true
        }
        .onReceive(NotificationCenter.default.publisher(for: .showUpdateSheetRequested)) { _ in
            AppDelegate.showMainWindow(openWindow: openWindow)
            showUpdateSheet = true
        }
        .sheet(isPresented: $showUpdateSheet) {
            UpdateSheet()
        }
        .sheet(isPresented: $showWelcome, onDismiss: {
            welcomeCompleted = true
        }) {
            WelcomeView { tab in
                if let tab {
                    selectedTab = tab
                }
                showWelcome = false
            }
            .frame(width: 720, height: 560)
        }
        .onChange(of: selectedTab) { oldValue, newValue in
            if newValue != .workshop { publicationID = nil }
            if newValue == .developer && developerDetachedWindow {
                DispatchQueue.main.async {
                    openWindow(id: "developer-window")
                    selectedTab = (oldValue != .developer ? oldValue : lastNonDeveloperTab)
                }
            } else if newValue != .developer {
                lastNonDeveloperTab = newValue
            }
        }
        .onChange(of: developerDetachedWindow) { _, enabled in
            guard enabled, selectedTab == .developer else { return }
            DispatchQueue.main.async {
                openWindow(id: "developer-window")
                selectedTab = lastNonDeveloperTab
            }
        }
    }

    private func applyAppearance() {
        switch AppAppearance(rawValue: appAppearance) ?? .system {
        case .light:
            NSApp.appearance = NSAppearance(named: .aqua)
        case .dark:
            NSApp.appearance = NSAppearance(named: .darkAqua)
        case .system:
            NSApp.appearance = nil
        }
    }

}



/// 取得承载主窗口内容的真实 NSWindow，等它挂到视图层级后再校正位置。
private struct MainWindowAccessor: NSViewRepresentable {
    let onWindow: (NSWindow) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            if let window = view.window { onWindow(window) }
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async {
            if let window = nsView.window { onWindow(window) }
        }
    }
}

struct DetailView: View {
    var selectedTab: AppMainWindow.Tab
    @Binding var selectedTheme: String?
    var publicationID: UInt64?
    var workshopRequest: UUID
    var onNavigate: (AppMainWindow.Tab) -> Void = { _ in }

    @ViewBuilder
    var body: some View {
        switch selectedTab {
        case .home:
            TutorialView(onNavigate: onNavigate)
        case .library:
            libraryWithInspector
                // 分栏紧贴安全区上沿时，系统会把详情背景和分隔线延伸到搜索框后。
                .padding(.top, 1)
        case .workshop:
            WorkshopBrowserView(publicationID: publicationID).id(workshopRequest)
        case .developer:
            DeveloperView()
        case .about:
            SimpleAboutView()
        case .settings:
            SettingsView()
        }
    }

    @ViewBuilder
    private var libraryWithInspector: some View {
        // 原生 inspector 保留展开/收起动画。
        // 注意：系统 .inspector + NavigationSplitView 在窗口很窄时会出现 AppKit
        // 布局循环（update constraints 超上限后崩溃，已确认与毛玻璃、侧栏隐藏按钮无关）。
        // 规避方式：主窗口设置足够的最小宽度（见下 frame/minWidth）。改小之前请先看
        // docs/内部待办与本项目准则.md 里的记录。
        LibraryView(
            selectedTheme: $selectedTheme,
            onOpenWorkshopAuthor: { target in
                WorkshopDeepLink.pendingAuthor = target
                onNavigate(.workshop)
            }
        )
        .inspector(isPresented: Binding(
                get: { selectedTheme != nil },
                set: { if !$0 { selectedTheme = nil } }
            )) {
                if let theme = selectedTheme {
                    CursorDetailView(
                        themeName: theme,
                        onDismiss: { selectedTheme = nil },
                        onOpenAuthorWorkshop: { target in
                            WorkshopDeepLink.pendingAuthor = target
                            onNavigate(.workshop)
                        },
                        onSearchTag: { tag in
                            WorkshopDeepLink.pendingTag = tag
                            onNavigate(.workshop)
                        }
                    )
                    .inspectorColumnWidth(min: 280, ideal: 340, max: 430)
                }
            }
    }
}
