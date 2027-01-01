//
//  AppDelegate.swift
//  MousePointer
//
//  Created by YukiHakarigoto on 24/4/26.
//

import Foundation
import os
import SwiftUI
import AppKit
import ServiceManagement

// MARK: - 通知

nonisolated extension Notification.Name {
    static let showAboutRequested = Notification.Name("MousePointerShowAboutRequested")
    /// 通过访达双击 .poi 等文件要求导入（userInfo["urls"] 携带文件 URL）
    static let importFilesRequested = Notification.Name("MousePointerImportFilesRequested")
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    static private(set) var shared: AppDelegate! = nil

    /// 菜单栏"退出"按钮触发，跳过 terminate 拦截直接退出
    static var shouldForceTerminate = false

    /// 系统正在注销/关机，此时必须放行 terminate，否则会阻止注销
    private var isSystemPoweringOff = false

    /// 等待导入的文件（双击文件冷启动时，窗口还没建好，先存在这里）
    private var pendingImportURLs: [URL] = []

    /// 用户已就开机启动做过选择（无 @AppStorage 可用的非 UI 场景）
    static let launchAtLoginAskedKey = "LaunchAtLoginAsked"
    /// 用户是否选择了开启开机启动
    static let launchAtLoginWantedKey = "LaunchAtLoginWanted"
    /// Steam 版从登录启动被交回 Steam 重启时，用来把「这次应隐藏启动」带到新进程。
    static let pendingLoginStartupKey = "PendingLoginStartupAt"
    /// 设置里切换语言后的「立即重启」由 open -n 拉起；没有 AppleEvent 且父进程是 launchd，
    /// 单看启动方式会误判成登录启动并藏起主窗口。用一次性标记说明这是前台重启。
    static let pendingForegroundRelaunchKey = "PendingForegroundRelaunchAt"
    /// 本次进程由登录启动拉起，且菜单栏功能可用：启动时不要显示主窗口。
    @MainActor static private(set) var startHiddenForLaunch = false

    /// 由主窗口 onAppear 设置，作为打开主窗口的后备引用
    @MainActor static var openWindowAction: OpenWindowAction?
    @MainActor static weak var mainWindow: NSWindow?
    @MainActor static var pendingAbout = false

    // 单元测试使用 App 作为宿主，跳过单实例锁、登录项、鼠标指针恢复和外部服务。
    static let isTestHost = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        || NSClassFromString("XCTestCase") != nil

    func applicationWillFinishLaunching(_ notification: Notification) {
        guard !Self.isTestHost else { return }
        Self.shared = self
        // Steam 直接运行可执行文件会绕过 LaunchServices 的单实例约束；
        // 第二次启动只需通知已有实例显示主窗口，然后自己退出。
        guard SingleInstanceGuard.shared.acquireOrForwardToExistingInstance() else { exit(0) }
        SingleInstanceGuard.shared.startObservingShowRequests()

        Self.startHiddenForLaunch = Self.shouldStartHiddenAtLogin()
        if Self.startHiddenForLaunch {
            NSApp.setActivationPolicy(.accessory)
        }
    }

    /// 登录启动判定：SMAppService 的登录启动由 launchd 直接拉起（没有 AppleEvent），
    /// Steam 版本还会被交回 Steam 重启一次，所以要通过一次性的 UserDefaults 标记跨进程传递。
    private static func shouldStartHiddenAtLogin() -> Bool {
        let launchedAsLoginItem = AppLaunchMode.isLoginItemLaunch()
        let now = Date().timeIntervalSince1970
        let pendingAt = UserDefaults.standard.object(forKey: Self.pendingLoginStartupKey) as? Double
        UserDefaults.standard.removeObject(forKey: Self.pendingLoginStartupKey)
        let pendingIsRecent = pendingAt.map { now >= $0 && now - $0 <= 300 } ?? false
        let steamRelaunch = ProcessInfo.processInfo.environment["SteamClientLaunch"] == "1" && pendingIsRecent

        // 用 double(forKey:) 读取：正常是 Double；测试时也可用启动参数 `-PendingForegroundRelaunchAt <epoch>` 注入。
        let hasForegroundMarker = UserDefaults.standard.object(forKey: Self.pendingForegroundRelaunchKey) != nil
        let foregroundAt: Double? = hasForegroundMarker
            ? UserDefaults.standard.double(forKey: Self.pendingForegroundRelaunchKey) : nil
        UserDefaults.standard.removeObject(forKey: Self.pendingForegroundRelaunchKey)
        let foregroundRelaunch = foregroundAt.map { now >= $0 && now - $0 <= 300 } ?? false

        let shouldHide = AppLaunchMode.shouldStartHidden(
            launchedAsLoginItem: launchedAsLoginItem,
            steamRelaunch: steamRelaunch,
            foregroundRelaunch: foregroundRelaunch,
            menuBarEnabled: menuBarExtraEnabledValue()
        )
        AppLog.ui.info("启动方式：loginItem=\(launchedAsLoginItem, privacy: .public) steamPending=\(steamRelaunch, privacy: .public) foregroundRelaunch=\(foregroundRelaunch, privacy: .public) hidden=\(shouldHide, privacy: .public)")
        return shouldHide
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard !Self.isTestHost else { return }
        Self.shared = self

        // 注销/重启时系统会发这个通知，之后必须允许 App 退出
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(handleWillPowerOff),
            name: NSWorkspace.willPowerOffNotification,
            object: nil
        )

        // 清理上次运行遗留的主题解压目录
        CursorLibraryService.shared.prepareOnLaunch()

        // Steam 版：若本进程不是由 Steam 启动的，交回 Steam 重新拉起。
        // 必须放在 initialize() 之前 —— 实测从访达启动时拿不到 AppID，InitSafe 会失败。
        if SteamService.shared.shouldRestartThroughSteam() {
            if Self.startHiddenForLaunch {
                UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: Self.pendingLoginStartupKey)
            }
            AppLog.steam.info("非经 Steam 启动，交回 Steam 重新拉起")
            // Steam 已经接管，本进程立即退出
            exit(0)
        }

        // 尝试接入 Steam。失败不影响 App 任何其它功能（见《Steam 创意工坊指南》）。
        // 放后台线程：初始化会调用 Steam 客户端，不能阻塞启动。
        Task.detached(priority: .utility) {
            _ = SteamService.shared.initialize()
        }

        WindowInputGuard.shared.start()
        configureLaunchAtLoginIfNeeded()

        // 启动时若 App 接管过鼠标指针大小，先捕捉系统原值再重新应用。
        SystemCursorInstaller.reapplyUserCursorScaleIfNeeded()

        // 启动时恢复上次应用的鼠标指针。
        // 走异步 API：CGS 操作在专用队列执行，不阻塞启动完成。
        if let themeName = UserDefaults.standard.string(forKey: "AppliedThemeName") {
            Task {
                let result = await SystemCursorInstaller.applyThemeAsync(named: themeName)
                if result.success > 0 {
                    AppLog.cursor.info("启动时已恢复鼠标指针 \(themeName, privacy: .public)")
                } else {
                    AppLog.error(AppLog.cursor, "启动时恢复鼠标指针失败 \(themeName)")
                }
            }
        }

        if Self.startHiddenForLaunch {
            // SwiftUI 的 Window 场景仍会创建/恢复窗口；在它 order front 的几个时点压回去。
            // AppMainWindow.onAppear 里也会检查这个标记，避免把窗口重新激活。
            Self.shared?.hideAllWindowsForHiddenStartup()
            DispatchQueue.main.async { Self.shared?.hideAllWindowsForHiddenStartup() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { Self.shared?.hideAllWindowsForHiddenStartup() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { Self.shared?.hideAllWindowsForHiddenStartup() }
        } else {
            // 若上一次是「关闭所有窗口后留在菜单栏」再退出，SwiftUI 可能恢复成零窗口。
            // 单 Window 场景下再次 openWindow(id: "main") 不会产生第二个主窗口。
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                guard Self.mainWindow == nil else { return }
                Self.showMainWindow()
            }
        }
    }

    /// 登录启动时 SwiftUI 会先恢复窗口；确保窗口不显示、不抢焦点，只留菜单栏图标。
    func hideAllWindowsForHiddenStartup() {
        guard Self.startHiddenForLaunch else { return }
        hideAllWindows()
    }

    private static func hasVisibleMainWindow() -> Bool {
        NSApp.windows.contains { $0.canBecomeKey && $0.isVisible }
    }

    /// SwiftUI 的 WindowGroup 会在「文件」菜单里注册「新建窗口 / New Window」。
    /// 无窗口冷启动时 openWindow 环境动作可能还没被捕获，用它兜底打开主窗口。
    @discardableResult
    private static func openMainWindowFromMenu() -> Bool {
        guard let mainMenu = NSApp.mainMenu,
              let item = findNewWindowItem(in: mainMenu),
              let action = item.action else { return false }
        NSApp.sendAction(action, to: item.target, from: item)
        return true
    }

    private static func findNewWindowItem(in menu: NSMenu) -> NSMenuItem? {
        for item in menu.items {
            if item.keyEquivalent == "n",
               item.keyEquivalentModifierMask.contains(.command),
               item.action != nil {
                return item
            }
            if let submenu = item.submenu,
               let found = findNewWindowItem(in: submenu) {
                return found
            }
        }
        return nil
    }

    /// Dock 图标在无窗口时点击，重新打开主窗口。
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { Self.showMainWindow() }
        return true
    }

    /// 首次启动询问一次；此后只要用户同意过就静默重试，
    /// 失败不再被记成「已注册」，下次启动会继续尝试。
    private func configureLaunchAtLoginIfNeeded() {
        let service = SMAppService.mainApp
        if service.status == .enabled { return }

        let hasAsked = UserDefaults.standard.bool(forKey: Self.launchAtLoginAskedKey)

        if !hasAsked {
            let alert = NSAlert()
            alert.messageText = LF("要在登录时自动启动 %@ 吗？", AppBrand.displayName)
            alert.informativeText = LF("开启后，登录 Mac 时会自动启动 %@ 并恢复上次应用的鼠标指针。你可以随时在「系统设置 → 通用 → 登录项」中关闭。", AppBrand.displayName)
            alert.addButton(withTitle: L("开启"))
            alert.addButton(withTitle: L("暂不"))

            let wantsLaunchAtLogin = alert.runModal() == .alertFirstButtonReturn
            UserDefaults.standard.set(true, forKey: Self.launchAtLoginAskedKey)
            UserDefaults.standard.set(wantsLaunchAtLogin, forKey: Self.launchAtLoginWantedKey)
        }

        // 用户此前明确拒绝过就不再打扰
        guard UserDefaults.standard.bool(forKey: Self.launchAtLoginWantedKey) else { return }

        do {
            try service.register()
        } catch {
            AppLog.error(AppLog.ui, "注册开机启动失败，下次启动会重试", error: error)
        }
    }

    @objc private func handleWillPowerOff() {
        isSystemPoweringOff = true
    }

    func applicationWillTerminate(_ notification: Notification) {
        guard !Self.isTestHost else { return }
        // 兜底再广播一次：正常情况下 applicationShouldTerminate 里已经让编辑器收尾过，
        // 这里主要覆盖直接走 willTerminate 的退出路径。
        NotificationCenter.default.post(name: .appWillTerminate, object: nil)
        SteamService.shared.shutdown()
    }

    /// 在访达里双击已声明类型的文件（.poi）时调用。
    /// 这里只负责把主窗口带到前面并广播请求，实际导入与提示由库页面处理。
    func application(_ application: NSApplication, open urls: [URL]) {
        guard !urls.isEmpty else { return }

        // 双击文件冷启动时，SwiftUI 的场景可能还没建立好，
        // 因此先记住待导入文件，等主窗口就绪后再广播一次。
        pendingImportURLs.append(contentsOf: urls)

        // 延后一轮，等 SwiftUI 建好窗口
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            Self.showMainWindow()
            self.flushPendingImports()
        }
    }

    /// 主窗口已就绪（由 AppMainWindow.onAppear 调用）
    func mainWindowDidAppear() {
        flushPendingImports()
    }

    private func flushPendingImports() {
        guard !pendingImportURLs.isEmpty else { return }
        let urls = pendingImportURLs
        pendingImportURLs.removeAll()
        NotificationCenter.default.post(name: .importFilesRequested, object: nil, userInfo: ["urls": urls])
    }

    /// Command+Q 行为：菜单栏开启时只隐藏窗口，否则退出
    static func handleCommandQ() {
        if menuBarExtraEnabledValue() {
            shared?.hideAllWindows()
        } else {
            NSApp.terminate(nil)
        }
    }

    private func hideAllWindows() {
        NSApp.setActivationPolicy(.accessory)
        for win in NSApp.windows {
            win.orderOut(nil)
        }
    }

    /// 最后一个窗口关闭时隐藏 Dock 图标，保持菜单栏运行
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        guard menuBarExtraEnabledValue() else { return true }
        // 延迟切换到 accessory 模式，避免干扰窗口关闭流程。
        // 若下一轮已有新窗口（例如用户刚从菜单栏打开主窗口），不能再把 App 压回 accessory。
        DispatchQueue.main.async {
            let hasVisible = NSApp.windows.contains { $0.canBecomeKey && $0.isVisible }
            guard !hasVisible else {
                NSApp.setActivationPolicy(.regular)
                return
            }
            NSApp.setActivationPolicy(.accessory)
        }
        return false
    }

    /// 拦截 terminate（仅用于「菜单栏模式下关闭窗口而非退出」）
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // 退出前让打开的编辑器马上落盘并回写 zip/poi。
        // 此时窗口还在，同步通知能直接送到编辑器视图。
        NotificationCenter.default.post(name: .appWillTerminate, object: nil)
        if Self.shouldForceTerminate { return .terminateNow }
        // 注销 / 重启 / 关机必须放行，否则会阻止系统注销
        if isSystemPoweringOff { return .terminateNow }
        if menuBarExtraEnabledValue() {
            hideAllWindows()
            return .terminateCancel
        }
        return .terminateNow
    }

    static func showAbout(openWindow: OpenWindowAction) {
        Self.startHiddenForLaunch = false
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        if let window = mainWindow {
            if window.isMiniaturized { window.deminiaturize(nil) }
            ensureOnScreen(window)
            window.makeKeyAndOrderFront(nil)
            NotificationCenter.default.post(name: .showAboutRequested, object: window)
        } else {
            // 可能只有编辑器或菜单栏图标，等主窗口应用完启动页再导航。
            pendingAbout = true
            openWindow(id: "main")
        }
    }

    /// 显示主窗口
    /// - Parameter openWindow: 调用方提供的 openWindow action；为 nil 时使用后备引用
    static func showMainWindow(openWindow: OpenWindowAction? = nil) {
        Self.startHiddenForLaunch = false
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)

        // 编辑器可见时也要能单独打开主窗口。
        let shouldOpen = mainWindow == nil
        if shouldOpen {
            if let openWindow {
                openWindow(id: "main")
            } else if let fallback = openWindowAction {
                fallback(id: "main")
            } else {
                _ = openMainWindowFromMenu()
            }
        }

        bringWindowsBackAfterOpening(openedNewWindow: shouldOpen)
    }

    /// SwiftUI 打开窗口是异步的；下一轮把普通 App 身份、key window 和屏幕位置再校正一次。
    /// 菜单栏模式从 accessory 切回 regular 时，仅调用 openWindow 偶尔会只闪一下。
    private static func bringWindowsBackAfterOpening(openedNewWindow: Bool) {
        DispatchQueue.main.async {
            NSApp.setActivationPolicy(.regular)
            NSApp.activate(ignoringOtherApps: true)

            for win in NSApp.windows where win.canBecomeKey {
                if win.isMiniaturized { win.deminiaturize(nil) }
                if !win.isVisible {
                    win.makeKeyAndOrderFront(nil)
                } else {
                    win.orderFront(nil)
                }
                ensureOnScreen(win)
                if openedNewWindow { moveWindowToActiveScreen(win) }
            }
        }

        // 再补一轮，覆盖 SwiftUI 刚创建窗口时的时序。
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            guard NSApp.activationPolicy() != .regular else {
                for win in NSApp.windows where win.canBecomeKey {
                    if win.isMiniaturized { win.deminiaturize(nil) }
                    ensureOnScreen(win)
                    if openedNewWindow { moveWindowToActiveScreen(win) }
                }
                return
            }
            NSApp.setActivationPolicy(.regular)
            NSApp.activate(ignoringOtherApps: true)
            for win in NSApp.windows where win.canBecomeKey {
                if win.isMiniaturized { win.deminiaturize(nil) }
                win.makeKeyAndOrderFront(nil)
                ensureOnScreen(win)
                if openedNewWindow { moveWindowToActiveScreen(win) }
            }
        }
    }

    /// 新窗口优先出现在主屏，避免从已断开的显示器恢复后“打开却没反应”。
    @MainActor static func activeScreenForNewWindow() -> NSScreen? {
        // NSScreen.main 会跟随 key window；主窗口被恢复到副屏时它也会变成副屏。
        // 这里固定用屏幕列表的第一块（系统的 primary display）。
        NSScreen.screens.first ?? NSScreen.main
    }

    /// 把主窗口居中到当前活动屏幕；尺寸过小时恢复最小可读尺寸。
    @MainActor static func moveWindowToActiveScreen(_ window: NSWindow) {
        guard let screen = activeScreenForNewWindow() else { return }
        var size = window.frame.size
        if size.width < 700 || size.height < 500 {
            size = NSSize(width: 1100, height: 700)
        }
        let visible = screen.visibleFrame
        let origin = CGPoint(x: visible.midX - size.width / 2,
                             y: visible.midY - size.height / 2)
        window.setFrame(NSRect(origin: origin, size: size), display: true)
    }

    /// 窗口从已断开的显示器恢复时可能落在屏幕外，发现后拉回主屏中央。
    private static func ensureOnScreen(_ window: NSWindow) {
        guard let screen = window.screen ?? NSScreen.main else { return }
        guard !screen.visibleFrame.intersects(window.frame) else { return }
        window.center()
    }
}
