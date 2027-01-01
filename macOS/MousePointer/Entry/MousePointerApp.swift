//
//  MousePointerApp.swift
//  MousePointer
//
//  Created by YukiHakarigoto on 23/4/26.
//

import SwiftUI
import Foundation

nonisolated let menuBarExtraEnabledKey = "MenuBarExtraEnabled"
nonisolated let menuBarExtraEnabledDefault = true

/// AppDelegate 等非 SwiftUI 代码读取菜单栏开关时使用，保证与 @AppStorage 的默认值一致。
/// @AppStorage 的默认值只在读取时兜底，不会自动写回 UserDefaults。
nonisolated func menuBarExtraEnabledValue() -> Bool {
    (UserDefaults.standard.object(forKey: menuBarExtraEnabledKey) as? Bool) ?? menuBarExtraEnabledDefault
}

let appAppearanceKey = "AppAppearance"
/// 窗口效果：0 = 标准（系统默认底色），1 = 毛玻璃（透出桌面模糊）
let appWindowEffectKey = "AppWindowEffect"
/// 毛玻璃浓度（开发页调整）：浅色/深色分开存
let appWindowGlassLevelLightKey = "AppWindowGlassLevelLight"
let appWindowGlassLevelDarkKey = "AppWindowGlassLevelDark"

/// 设置页卡片白度（开发页可调）：浅色/深色分开存
let appCardOpacityLightKey = "AppCardOpacityLight"
let appCardOpacityDarkKey = "AppCardOpacityDark"
let appCardOpacityLightDefault = 0.30
let appCardOpacityDarkDefault = 0.055

/// 开发页是否用独立窗口打开
let developerDetachedWindowKey = "DeveloperDetachedWindow"

nonisolated enum AppWindowEffect: Int {
    case standard = 0
    case glass = 1
}

/// 毛玻璃浓度：对应系统 5 档材质（越往后越实、越白）
nonisolated enum AppWindowGlassLevel: Int, CaseIterable, Identifiable {
    case ultraThin = 1
    case thin = 2
    case regular = 3
    case thick = 4
    case ultraThick = 5

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .ultraThin: return L("很淡（最透）")
        case .thin:      return L("淡")
        case .regular:   return L("标准")
        case .thick:     return L("浓")
        case .ultraThick: return L("很浓（最实）")
        }
    }

    var systemImage: String {
        switch self {
        case .ultraThin: return "circle.dotted"
        case .thin:      return "circle.lefthalf.filled"
        case .regular:   return "circle.circle"
        case .thick:     return "circle.fill"
        case .ultraThick: return "circle.inset.filled"
        }
    }

    var material: Material {
        switch self {
        case .ultraThin: return .ultraThinMaterial
        case .thin:      return .thinMaterial
        case .regular:   return .regularMaterial
        case .thick:     return .thickMaterial
        case .ultraThick: return .ultraThickMaterial
        }
    }
}

/// 应用窗口外观: 0=跟随系统, 1=浅色, 2=深色
enum AppAppearance: Int {
    case system = 0
    case light = 1
    case dark = 2
}

@main
struct MousePointerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @AppStorage(menuBarExtraEnabledKey) private var menuBarExtraEnabled = menuBarExtraEnabledDefault

    init() {
        guard !AppDelegate.isTestHost else { return }
        Self.migrateLegacyPreferencesIfNeeded()
        // 首版只保留简体中文与 English；其他语言资源保留，但不自动启用。
        LocalizationManager.shared.enforceSupportedLanguage()
        // 独立开发窗口只在本次运行内有效：每次启动都回到关闭状态
        UserDefaults.standard.set(false, forKey: developerDetachedWindowKey)
        // 自动检查更新默认开启（用户可在设置里关闭）
        UserDefaults.standard.register(defaults: [autoCheckForUpdatesKey: autoCheckForUpdatesDefault])
    }

    /// 旧构建的 Info.plist 缺少 CFBundleIdentifier，UserDefaults 实际落在 "MousePointer" 域。
    /// 补上 bundle id 后一次性迁移用户设置，避免升级后设置和窗口状态全部丢失。
    private static func migrateLegacyPreferencesIfNeeded() {
        let marker = "LegacyPreferencesMigrated"
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: marker) else { return }

        let legacyDomain = "MousePointer"
        if let legacy = UserDefaults(suiteName: legacyDomain)?
            .persistentDomain(forName: legacyDomain) {
            for (key, value) in legacy {
                // 窗口/分栏位置不迁移，交给新窗口的可见性校正。
                guard !key.hasPrefix("NSWindow Frame"),
                      !key.hasPrefix("NSSplitView"),
                      !key.hasPrefix("NSStatusItem") else { continue }
                defaults.set(value, forKey: key)
            }
        }
        defaults.set(true, forKey: marker)
    }

    var body: some Scene {
        // 主窗口必须只有一个：用 Window 而不是 WindowGroup。
        // WindowGroup 会把多窗口状态持久化，并允许 Cmd+N 再开一个主窗口；
        // Steam 正式版曾因此反复恢复出两个主窗口。编辑器窗口仍使用下面的 WindowGroup。
        Window(AppBrand.displayName, id: "main") {
            if !AppDelegate.isTestHost {
                AppMainWindow()
                    .confirmsExternalLinks()
            }
        }
        // 内容有最小尺寸时，窗口也不允许再缩小（见 AppMainWindow 的最小宽度说明）
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .appTermination) {
                Button("退出 \(AppBrand.displayName)") {
                    AppDelegate.handleCommandQ()
                }
                .keyboardShortcut("q", modifiers: .command)
            }
            MainWindowCommands()
        }

        WindowGroup(for: String.self) { $themeName in
            if let themeName = themeName {
                CursorEditorView(themeName: themeName)
                    .confirmsExternalLinks()
            }
        }
        .defaultSize(width: 1000, height: 600)
        .windowResizability(.contentSize)

        // 开发页独立窗口：边调参数边看主窗口效果
        Window("开发", id: "developer-window") {
            DeveloperView()
                .confirmsExternalLinks()
                .frame(minWidth: 680, minHeight: 560)
        }
        .defaultSize(width: 780, height: 700)
        .windowResizability(.contentMinSize)

        MenuBarExtra(LocalizedStringKey(AppBrand.displayName), systemImage: "cursorarrow.and.square.on.square.dashed", isInserted: AppDelegate.isTestHost ? .constant(false) : $menuBarExtraEnabled) {
            MenuBarCommands()
        }
        .menuBarExtraStyle(.menu)
    }
}

/// 给 AppDelegate 一个无主窗口时也能用的「打开主窗口」命令。
/// 主窗口是单 Window 场景；这里不会再创建第二个主窗口。
struct MainWindowCommands: Commands {
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("打开主窗口") {
                AppDelegate.showMainWindow(openWindow: openWindow)
            }
            .keyboardShortcut("n", modifiers: .command)
        }
    }
}

// MARK: - 菜单栏命令

/// 菜单栏命令视图，可直接访问 @Environment(\.openWindow) 打开主窗口
struct MenuBarCommands: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("恢复系统鼠标指针") {
            // 异步恢复：CGS 操作在专用队列执行，菜单栏不会卡住
            Task {
                await SystemCursorInstaller.restoreAllCursorsAsync()
            }
        }
        Divider()
        Button("打开主窗口") {
            AppDelegate.showMainWindow(openWindow: openWindow)
        }
        Button(LF("关于 %@", AppBrand.displayName)) {
            AppDelegate.showAbout(openWindow: openWindow)
        }
        Divider()
        Button("退出") {
            AppDelegate.shouldForceTerminate = true
            NSApplication.shared.terminate(nil)
        }
    }
}
