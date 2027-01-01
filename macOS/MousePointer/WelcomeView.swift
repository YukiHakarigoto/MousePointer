//
//  WelcomeView.swift
//  MousePointer
//
//  首次启动欢迎页：欢迎 → 鼠标指针项目预览 → 启动选项 → 去库/创意工坊。
//  可从「开发 → 欢迎页」重新打开。
//

import SwiftUI
import AppKit
import ServiceManagement

/// 是否已完成首次欢迎页（关掉窗口也算完成，不再自动弹出）
nonisolated let welcomeCompletedKey = "HasCompletedWelcome"

extension Notification.Name {
    /// 从开发页请求重新打开欢迎页
    static let showWelcomeRequested = Notification.Name("MousePointer.ShowWelcomeRequested")
}

struct WelcomeView: View {
    /// 关闭欢迎页；参数为完成后希望主窗口切换到的 tab（nil 表示保持当前页）
    let onFinish: (AppMainWindow.Tab?) -> Void

    @State private var step = 0
    @State private var direction = 1
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled

    @State private var preview: WelcomeProjectPreview?
    @State private var isLoadingPreview = true
    @AppStorage("AppliedThemeName") private var appliedThemeName = ""
    @State private var applyErrorMessage: String?
    @State private var isApplyingPreview = false

    private let totalSteps = 4

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 14)

            appIcon
                .frame(width: 88, height: 88)
                .padding(.bottom, 14)

            Group {
                switch step {
                case 0: introStep
                case 1: projectPreviewStep
                case 2: startupStep
                default: destinationStep
                }
            }
            .frame(maxWidth: 600)
            .transition(.asymmetric(
                insertion: .move(edge: direction > 0 ? .trailing : .leading).combined(with: .opacity),
                removal: .move(edge: direction > 0 ? .leading : .trailing).combined(with: .opacity)
            ))

            Spacer(minLength: 14)

            footer
        }
        .padding(.horizontal, 36)
        .padding(.vertical, 10)
        .frame(width: 720, height: 560)
        .background(AppWindowMaterialBackground())
        .overlay(alignment: .topTrailing) {
            Button {
                onFinish(nil)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(Color.primary.opacity(0.06)))
            }
            .buttonStyle(.plain)
            .padding(12)
            .help("关闭欢迎页")
        }
        .task {
            await loadPreviewIfNeeded()
        }
        .alert("无法应用鼠标指针", isPresented: Binding(
            get: { applyErrorMessage != nil },
            set: { if !$0 { applyErrorMessage = nil } }
        )) {
            Button("好", role: .cancel) { applyErrorMessage = nil }
        } message: {
            Text(applyErrorMessage ?? "")
        }
    }

    private func applyPreviewTheme(_ themeName: String) {
        guard !isApplyingPreview else { return }
        isApplyingPreview = true
        Task {
            let result = await SystemCursorInstaller.applyThemeAsync(named: themeName)
            await MainActor.run {
                isApplyingPreview = false
                if result.success == 0 {
                    applyErrorMessage = "这个鼠标指针项目没有可应用到 macOS 的状态。"
                }
            }
        }
    }

    private func restorePreviewTheme() {
        Task {
            await SystemCursorInstaller.restoreAllCursorsAsync()
        }
    }

    // MARK: - 图标

    private var appIcon: some View {
        Group {
            if hasBundleIcon, let icon = NSApp.applicationIconImage {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(LinearGradient(colors: [.accentColor, .indigo],
                                             startPoint: .topLeading,
                                             endPoint: .bottomTrailing))
                    Image(systemName: "cursorarrow.rays")
                        .font(.system(size: 40, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .shadow(color: .black.opacity(0.16), radius: 8, x: 0, y: 4)
            }
        }
    }

    private var hasBundleIcon: Bool {
        guard let iconName = Bundle.main.object(forInfoDictionaryKey: "CFBundleIconFile") as? String,
              !iconName.isEmpty else { return false }
        return Bundle.main.url(forResource: iconName, withExtension: nil) != nil
    }

    // MARK: - 第 1 页：欢迎

    private var introStep: some View {
        VStack(spacing: 14) {
            welcomeTitleText
                .font(.system(size: 32, weight: .bold))
                .multilineTextAlignment(.center)

            Text("给你的 macOS 换一套喜欢的鼠标指针。")
                .font(.title3)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
    }

    /// 第一页标题：把 App 名称用高亮色显示；按当前语言找出产品名的位置
    private var welcomeTitleText: Text {
        let appName = AppBrand.displayName
        let full = LF("欢迎使用 %@", appName)
        guard let range = full.range(of: appName) else {
            return Text(full)
        }
        return Text(String(full[..<range.lowerBound]))
            + Text(appName).foregroundColor(Color.accentColor)
            + Text(String(full[range.upperBound...]))
    }

    // MARK: - 第 2 页：鼠标指针项目预览

    private var projectPreviewStep: some View {
        VStack(spacing: 12) {
            Text("看看鼠标指针项目长什么样")
                .font(.system(size: 26, weight: .bold))

            Text("导入的鼠标指针项目可以整组应用到系统，随时恢复默认。\n这里先拿你库里的第一个鼠标指针项目当例子。")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            if isLoadingPreview {
                ProgressView()
                    .controlSize(.small)
                    .frame(height: 168)
            } else if let preview {
                ThemeCardView(
                    themeName: preview.themeName,
                    displayTitle: preview.title,
                    normalCursor: preview.cursors.first,
                    allCursors: preview.cursors,
                    isApplied: appliedThemeName == preview.themeName,
                    authorName: preview.author,
                    isFromWorkshop: preview.isWorkshop,
                    allowsEditing: false,
                    allowsDuplicate: false,
                    showsMoreMenu: false,
                    deleteLabel: L("删除"),
                    onDelete: {},
                    onApply: { applyPreviewTheme(preview.themeName) },
                    onRestore: { restorePreviewTheme() }
                )
                .frame(width: 220)
                .shadow(color: .black.opacity(0.10), radius: 10, x: 0, y: 4)
            } else {
                emptyPreviewCard
            }
        }
    }

    private var emptyPreviewCard: some View {
        VStack(spacing: 8) {
            Image(systemName: "cursorarrow.and.square.on.square.dashed")
                .font(.system(size: 30))
                .foregroundStyle(.secondary.opacity(0.5))
            Text("库里还没有鼠标指针项目")
                .font(.callout)
                .foregroundStyle(.secondary)
            Text("导入或新建后，就会出现在这里")
                .font(.caption)
                .foregroundStyle(.secondary.opacity(0.7))
        }
        .frame(width: 236, height: 160)
        .background {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.primary.opacity(0.04))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
        }
    }

    // MARK: - 第 3 页：启动选项

    private var startupStep: some View {
        VStack(spacing: 14) {
            Text("启动选项")
                .font(.system(size: 26, weight: .bold))

            Text("登录 macOS 后自动在后台待命，需要时从菜单栏打开。")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            HStack(spacing: 12) {
                Image(systemName: "power")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 30, height: 30)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.gray))

                VStack(alignment: .leading, spacing: 2) {
                    Text("登录时自动启动")
                    Text("开机后无需手动打开 App")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Toggle("", isOn: $launchAtLogin)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .onChange(of: launchAtLogin) { _, enabled in
                        UserDefaults.standard.set(true, forKey: AppDelegate.launchAtLoginAskedKey)
                        UserDefaults.standard.set(enabled, forKey: AppDelegate.launchAtLoginWantedKey)
                        do {
                            if enabled {
                                try SMAppService.mainApp.register()
                            } else {
                                try SMAppService.mainApp.unregister()
                            }
                        } catch {
                            launchAtLogin = SMAppService.mainApp.status == .enabled
                            AppLog.error(AppLog.ui, "开机启动设置失败", error: error)
                        }
                    }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: 360)
            .background {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.primary.opacity(0.04))
            }
            .padding(.top, 8)
        }
    }

    // MARK: - 第 4 页：去哪看看

    private var isSteamBuild: Bool {
        #if STEAM_BUILD
        return true
        #else
        return false
        #endif
    }

    private var destinationStep: some View {
        VStack(spacing: 12) {
            Text(L(isSteamBuild ? "去创意工坊看看" : "去鼠标指针库看看"))
                .font(.system(size: 26, weight: .bold))

            Text(L(isSteamBuild
                   ? "在创意工坊发现社区制作的鼠标指针，订阅后自动下载导入。"
                   : "在库里导入现成的鼠标指针，或者新建一个自己的项目。"))
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            // 占位图：替换 MousePointer/Assets.xcassets/WelcomeSidebarSteam.imageset
            // 与 WelcomeSidebarDefault.imageset 内的 PNG 即可（保持文件名不变）
            Image(isSteamBuild ? "WelcomeSidebarSteam" : "WelcomeSidebarDefault")
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .frame(width: 500, height: 230)
                .padding(.top, 6)

            if isSteamBuild {
                Text("Steam 版的侧边栏会多出「创意工坊」")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - 底部按钮

    private var footer: some View {
        VStack(spacing: 6) {
            glassPrimaryButton(primaryTitle) {
                if step < totalSteps - 1 {
                    go(to: step + 1)
                } else {
                    finish(openTab: destinationTab)
                }
            }

            if step == totalSteps - 1 {
                Button("稍后再说") {
                    finish(openTab: nil)
                }
                .buttonStyle(.plain)
                .font(.callout)
                .foregroundStyle(.secondary)
            }
        }
        .padding(.top, 6)
        .padding(.bottom, 26)
    }

    private var primaryTitle: String {
        switch step {
        case 0: return "开始"
        case 1, 2: return "继续"
        default: return isSteamBuild ? "前往创意工坊" : "前往库"
        }
    }

    private var destinationTab: AppMainWindow.Tab {
        isSteamBuild ? .workshop : .library
    }

    @ViewBuilder
    private func glassPrimaryButton(_ title: String, action: @escaping () -> Void) -> some View {
        if #available(macOS 26.0, *) {
            Button(action: action) {
                Text(L(title))
                    .font(.system(size: 15, weight: .semibold))
                    .padding(.horizontal, 38)
                    .padding(.vertical, 7)
            }
            .buttonStyle(.glassProminent)
            .controlSize(.large)
        } else {
            Button(action: action) {
                Text(L(title))
                    .font(.system(size: 15, weight: .semibold))
                    .padding(.horizontal, 38)
                    .padding(.vertical, 7)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
    }

    private func go(to index: Int) {
        direction = index > step ? 1 : -1
        withAnimation(.easeInOut(duration: 0.22)) {
            step = max(0, min(totalSteps - 1, index))
        }
    }

    private func finish(openTab: AppMainWindow.Tab? = nil) {
        onFinish(openTab)
    }

    // MARK: - 第一张鼠标指针项目

    private func loadPreviewIfNeeded() async {
        guard preview == nil else { return }
        isLoadingPreview = true
        let loaded = await Task.detached(priority: .userInitiated) { () -> WelcomeProjectPreview? in
            let service = CursorLibraryService.shared
            let entries = service.librarySnapshot().sorted {
                ($0.importedAt ?? 0) > ($1.importedAt ?? 0)
            }
            guard let entry = entries.first else { return nil }
            let cursors = service.loadThemeCursors(named: entry.name)
            return WelcomeProjectPreview(themeName: entry.name,
                                         title: entry.displayName,
                                         cursors: cursors,
                                         author: entry.authorName,
                                         isWorkshop: entry.hasWorkshopInfo)
        }.value
        preview = loaded
        isLoadingPreview = false
    }
}

private struct WelcomeProjectPreview {
    let themeName: String
    let title: String
    let cursors: [CursorDisplayItem]
    let author: String?
    let isWorkshop: Bool
}

#Preview {
    WelcomeView { _ in }
        .frame(width: 720, height: 560)
}
