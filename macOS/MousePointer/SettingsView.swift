//
//  SettingsView.swift
//  MousePointer
//
//  Created by YukiHakarigoto on 24/4/26.
//

import SwiftUI
import ServiceManagement
import os

struct SettingsView: View {
    @AppStorage(menuBarExtraEnabledKey) private var menuBarExtraEnabled = menuBarExtraEnabledDefault
    @AppStorage(appAppearanceKey) private var appAppearance = 0
    @AppStorage(appWindowEffectKey) private var appWindowEffect = AppWindowEffect.glass.rawValue
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled

    /// 鼠标指针大小模式：0 = 跟随系统设置，1 = 由本 App 控制
    @AppStorage(SystemCursorInstaller.controlModeKey) private var cursorSizeMode = 0.0
    /// 开发者模式：开启后侧边栏显示「开发」页
    @AppStorage(developerModeKey) private var developerMode = false
    @AppStorage(appStartPageKey) private var appStartPage = AppStartPage.library.rawValue
    @AppStorage(autoCheckForUpdatesKey) private var autoCheckForUpdates = autoCheckForUpdatesDefault
    @ObservedObject private var updates = UpdateService.shared
    @State private var languageSelection = AppLanguage.current
    @State private var showLanguageRestartAlert = false
    @State private var steamCloudStatus: SteamService.SteamCloudStatus?
    @State private var steamCloudToggle = false
    @State private var steamCloudLoading = true
    @State private var steamCloudError: String?
    @State private var steamCloudLocalDebug = false
    @State private var sliderScale = SystemCursorInstaller.defaultCursorScale

    /// 设置页内容的最大宽度：窗口再宽也保持一列可读的卡片
    private let contentMaxWidth: CGFloat = 720

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                appearanceGroup
                startupGroup
                cursorGroup
                menuBarGroup
                #if STEAM_BUILD && DEBUG
                steamCloudGroup
                #endif
                languageGroup
                #if !STEAM_BUILD
                updateGroup
                #endif
                #if DEBUG
                developerGroup
                #endif
            }
            .frame(maxWidth: contentMaxWidth)
            .padding(.horizontal, 28)
            .padding(.top, 24)
            .padding(.bottom, 40)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .navigationTitle("设置")
        .alert("需要重启 App", isPresented: $showLanguageRestartAlert) {
            Button("立即重启") {
                LocalizationManager.shared.restartApplication()
            }
            Button("稍后", role: .cancel) {}
        } message: {
            Text("界面语言已保存，重启 App 后生效。")
        }
        .onAppear {
            // 旧版本把「模式」和「缩放值」存在同一个键里；升级时迁移一次。
            if UserDefaults.standard.object(forKey: SystemCursorInstaller.controlModeKey) == nil,
               SystemCursorInstaller.hasStoredUserScale {
                cursorSizeMode = 1
            }
            sliderScale = cursorSizeMode == 0
                ? SystemCursorInstaller.defaultCursorScale
                : SystemCursorInstaller.currentUserCursorScale()
        }
        .task {
            #if STEAM_BUILD && DEBUG
            await loadSteamCloudStatus()
            #endif
        }
    }

    // MARK: - Steam 云（Steam 版）

    #if STEAM_BUILD
    private var steamCloudGroup: some View {
        SettingsGroup(
            title: "Steam 云",
            footer: "由 Steam 客户端负责上传与下载。关闭后本机鼠标指针仍然可用，但不会与其它电脑同步；可随时在 Steam 客户端里重新开启。"
        ) {
            SettingsRow(
                icon: "cloud.fill",
                tint: .blue,
                title: "Steam 云同步",
                subtitle: steamCloudSubtitle,
                showsDivider: false
            ) {
                HStack(spacing: 8) {
                    if steamCloudLoading {
                        ProgressView().controlSize(.small)
                    }
                    Toggle("Steam 云同步", isOn: Binding(
                        get: { steamCloudToggle },
                        set: { setSteamCloud($0) }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .disabled(steamCloudLocalDebug || steamCloudLoading || steamCloudStatus?.accountEnabled == false || steamCloudStatus == nil)
                }
            }
        }
    }

    private var steamCloudSubtitle: String {
        if steamCloudLocalDebug {
            return "本地调试启动：Steam 客户端不会同步。请通过 Steam 启动安装版测试"
        }
        if let steamCloudError { return steamCloudError }
        guard let status = steamCloudStatus else {
            return steamCloudLoading ? "正在读取 Steam 云状态…" : "Steam 未就绪，无法读取云状态"
        }
        if !status.accountEnabled {
            return "Steam 账号已关闭云同步，请先在 Steam 设置里开启"
        }
        return status.appEnabled
            ? "已开启，鼠标指针项目会同步到 Steam 云"
            : "已关闭，本机鼠标指针仍然可用"
    }

    private func loadSteamCloudStatus() async {
        let result = await Task.detached(priority: .utility) { () -> (SteamService.SteamCloudStatus?, String?) in
            // Steam 初始化在 App 启动时后台进行；这里等它完成再读云状态
            for _ in 0..<20 {
                let snapshot = SteamService.shared.initialize()
                if snapshot.isInitialized { break }
                try? await Task.sleep(for: .milliseconds(100))
            }
            let status = SteamService.shared.currentStatus()
            guard status.isInitialized else {
                return (nil, "Steam 未就绪，无法读取云状态")
            }
            guard let cloud = SteamService.shared.steamCloudStatus() else {
                return (nil, "Steam 云接口不可用")
            }
            return (cloud, nil)
        }.value
        await MainActor.run {
            steamCloudLocalDebug = SteamService.isLocalDebugLaunch
            steamCloudStatus = result.0
            steamCloudError = result.1
            if let cloud = result.0 {
                steamCloudToggle = cloud.appEnabled
            }
            steamCloudLoading = false
        }
    }

    private func setSteamCloud(_ enabled: Bool) {
        guard var status = steamCloudStatus, status.accountEnabled else { return }
        let success = SteamService.shared.setSteamCloudEnabledForApp(enabled)
        guard success else {
            steamCloudError = "无法修改 Steam 云设置"
            steamCloudToggle = status.appEnabled
            return
        }
        // SetCloudEnabledForApp 后 Steam 的读取值可能稍有延迟；
        // 这里先乐观更新，下次进入设置页会重新读取真实状态。
        status.appEnabled = enabled
        steamCloudStatus = status
        steamCloudToggle = enabled
        steamCloudError = nil
    }
    #endif

    // MARK: - 外观

    private var appearanceGroup: some View {
        SettingsGroup(
            title: "外观",
            footer: "更改后立即应用到主窗口。毛玻璃会让窗口背景透出桌面模糊；鼠标指针编辑窗口始终使用标准外观。"
        ) {
            VStack(spacing: 0) {
                SettingsRow(
                    icon: "paintbrush.fill",
                    tint: .blue,
                    title: "应用窗口外观"
                ) {
                    Picker("应用窗口外观", selection: $appAppearance) {
                        Text("跟随系统").tag(0)
                        Text("浅色").tag(1)
                        Text("深色").tag(2)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }

                SettingsRow(
                    icon: "sparkles",
                    tint: .blue,
                    title: "窗口效果",
                    showsDivider: false
                ) {
                    Picker("窗口效果", selection: $appWindowEffect) {
                        Text("标准").tag(0)
                        Text("毛玻璃").tag(1)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
            }
        }
    }


    // MARK: - 启动

    private var startupGroup: some View {
        SettingsGroup(
            title: "启动",
            footer: "下次启动 App 时打开这个页面。"
        ) {
            SettingsRow(
                icon: "arrow.right.circle.fill",
                tint: .blue,
                title: "进入 App 时打开",
                subtitle: "默认打开「库」",
                showsDivider: false
            ) {
                Picker("进入 App 时打开", selection: $appStartPage) {
                    ForEach(AppStartPage.allCases) { page in
                        Text(page.title).tag(page.rawValue)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .fixedSize()
            }
        }
    }

    // MARK: - 鼠标指针

    private var cursorGroup: some View {
        SettingsGroup(title: "鼠标指针", footer: cursorFooterText) {
            VStack(spacing: 0) {
                SettingsRow(
                    icon: "cursorarrow",
                    tint: .green,
                    title: "大小来源",
                    showsDivider: cursorSizeMode != 0
                ) {
                    Picker("大小来源", selection: $cursorSizeMode) {
                        Text("跟随系统设置").tag(0.0)
                        Text(AppBrand.localized("由 MousePointer 控制")).tag(1.0)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }

                if cursorSizeMode != 0 {
                    SettingsRow(
                        icon: "cursorarrow.rays",
                        tint: .green,
                        title: "鼠标指针大小",
                        subtitle: "拖动后松手生效，1.0× 为系统默认大小"
                    ) {
                        HStack(spacing: 10) {
                            Image(systemName: "cursorarrow")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)

                            Slider(value: $sliderScale,
                                   in: SystemCursorInstaller.cursorScaleRange,
                                   step: SystemCursorInstaller.cursorScaleStep) { editing in
                                // 拖动中不写盘，松手后一次性生效并记住
                                if !editing {
                                    SystemCursorInstaller.setUserCursorScale(sliderScale)
                                }
                            }
                            .accessibilityLabel("鼠标指针大小")
                            .accessibilityValue(Text(String(format: "%.1f×", sliderScale)))

                            Image(systemName: "cursorarrow")
                                .font(.system(size: 22))
                                .foregroundStyle(.secondary)

                            Text(String(format: "%.1f×", sliderScale))
                                .font(.callout.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .frame(width: 46, alignment: .trailing)
                        }
                        .frame(width: 320)
                    }

                    SettingsRow(
                        icon: "arrow.counterclockwise",
                        tint: .green,
                        title: "重置鼠标指针大小",
                        subtitle: "把鼠标指针大小恢复为系统默认的 1.0×",
                        showsDivider: false
                    ) {
                        Button("恢复默认大小") {
                            sliderScale = SystemCursorInstaller.defaultCursorScale
                            SystemCursorInstaller.setUserCursorScale(sliderScale)
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }
        }
        .animation(.easeInOut(duration: 0.18), value: cursorSizeMode == 0)
        .onChange(of: cursorSizeMode) { _, newValue in
            if newValue == 0 {
                SystemCursorInstaller.resetCursorScaleToSystem()
            } else {
                SystemCursorInstaller.setUserCursorScale(sliderScale)
            }
        }
    }

    private var cursorFooterText: String {
        if cursorSizeMode == 0 {
            return AppBrand.localized("可在「系统设置 → 辅助功能 → 显示」中调整鼠标指针大小。要在这里调整，请选择「由 MousePointer 控制」。")
        } else {
            return L("调整后立即生效；应用鼠标指针时也会沿用这个大小。1.0× 为系统默认大小。")
        }
    }

    // MARK: - 菜单栏

    private var menuBarGroup: some View {
        SettingsGroup(title: "菜单栏") {
            VStack(spacing: 0) {
                SettingsRow(
                    icon: "menubar.rectangle",
                    tint: .gray,
                    title: "显示菜单栏图标",
                    subtitle: "在菜单栏显示快捷图标，可随时恢复系统鼠标指针"
                ) {
                    Toggle("显示菜单栏图标", isOn: $menuBarExtraEnabled)
                        .labelsHidden()
                        .toggleStyle(.switch)
                }

                SettingsRow(
                    icon: "power",
                    tint: .gray,
                    title: "开机启动",
                    subtitle: "登录时自动在菜单栏启动",
                    showsDivider: false
                ) {
                    Toggle("开机启动", isOn: $launchAtLogin)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .onChange(of: launchAtLogin) { _, enabled in
                            // 与 AppDelegate 的启动询问保持一致：用户在这里明确选择过就不再打扰
                            UserDefaults.standard.set(true, forKey: AppDelegate.launchAtLoginAskedKey)
                            UserDefaults.standard.set(enabled, forKey: AppDelegate.launchAtLoginWantedKey)
                            do {
                                if enabled {
                                    try SMAppService.mainApp.register()
                                } else {
                                    try SMAppService.mainApp.unregister()
                                }
                            } catch {
                                // 失败时以系统真实状态为准，避免开关显示与实际不符
                                launchAtLogin = SMAppService.mainApp.status == .enabled
                                AppLog.error(AppLog.ui, "开机启动设置失败", error: error)
                            }
                        }
                }
            }
        }
    }

    // MARK: - 开发者

    private var developerGroup: some View {
        SettingsGroup(title: "开发者", footer: developerFooterText) {
            SettingsRow(
                icon: "hammer.fill",
                tint: .red,
                title: "开发者模式",
                subtitle: "在侧边栏显示「开发」页，用于查看 Steam 接入与鼠标指针链路状态",
                showsDivider: false
            ) {
                Toggle("开发者模式", isOn: $developerMode)
                    .labelsHidden()
                    .toggleStyle(.switch)
            }
        }
    }



    // MARK: - 语言

    private var languageGroup: some View {
        SettingsGroup(
            title: "语言",
            footer: "更改界面语言后需要重启 App 才会应用到全部界面。"
        ) {
            SettingsRow(
                icon: "globe",
                tint: .blue,
                title: "界面语言",
                subtitle: "当前版本提供简体中文与 English；切换后重启生效",
                showsDivider: false
            ) {
                Picker("界面语言", selection: $languageSelection) {
                    ForEach(AppLanguage.selectableLanguages) { language in
                        Text(language.displayName).tag(language)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .fixedSize()
                .onChange(of: languageSelection) { _, newValue in
                    guard newValue != AppLanguage.current else { return }
                    LocalizationManager.shared.setLanguage(newValue)
                    showLanguageRestartAlert = true
                }
            }
        }
    }

    // MARK: - 更新（非 Steam 版）

    #if !STEAM_BUILD
    private var updateGroup: some View {
        SettingsGroup(
            title: "更新",
            footer: "非 Steam 版从 GitHub Releases 检查更新。Steam 版由 Steam 客户端负责更新；当前仓库地址可在 Info.plist 的 GitHubRepository 修改。"
        ) {
            VStack(spacing: 0) {
                SettingsRow(
                    icon: "arrow.down.circle.fill",
                    tint: .green,
                    title: "检查更新",
                    subtitle: updateStatusSubtitle,
                    showsDivider: true
                ) {
                    Button {
                        Task { await updates.checkForUpdates(manual: true) }
                    } label: {
                        if updates.isCheckingForUpdates {
                            ProgressView().controlSize(.small)
                        } else {
                            Text("检查更新")
                        }
                    }
                    .buttonStyle(.bordered)
                    .disabled(updates.isCheckingForUpdates)
                }

                SettingsRow(
                    icon: "clock.arrow.circlepath",
                    tint: .green,
                    title: "自动检查更新",
                    subtitle: "启动时在后台检查，有更新会在侧边栏「关于」上方提示",
                    showsDivider: hasUpdateDetails
                ) {
                    Toggle("自动检查更新", isOn: $autoCheckForUpdates)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .onChange(of: autoCheckForUpdates) { _, enabled in
                            if enabled {
                                Task { await updates.checkForUpdates(manual: false) }
                            }
                        }
                }

                if hasUpdateDetails {
                    updateDetails
                }
            }
        }
    }

    private var hasUpdateDetails: Bool {
        if updates.latestUpdate != nil { return true }
        if case .failed = updates.phase { return true }
        return false
    }

    private var updateStatusSubtitle: String {
        if let update = updates.latestUpdate {
            return LF("当前 v%@ · 新版本 v%@", updates.currentVersion, update.version)
        }
        switch updates.phase {
        case .idle:
            return LF("当前版本 v%@", updates.currentVersion)
        case .checking:
            return L("正在检查…")
        case .upToDate:
            return LF("已是最新版本 v%@", updates.currentVersion)
        case .failed:
            return L("检查失败，点右侧按钮重试")
        case .downloading, .installing, .installed:
            return updates.phaseDescription
        case .available(let update):
            return LF("当前 v%@ · 新版本 v%@", updates.currentVersion, update.version)
        }
    }

    private var updateDetails: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let update = updates.latestUpdate {
                HStack(spacing: 8) {
                    Text(LF("新版本 v%@", update.version))
                        .font(.system(size: 13, weight: .semibold))
                    if updates.isSimulating {
                        Text("测试模拟")
                            .font(.caption2)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color.orange.opacity(0.18)))
                            .foregroundStyle(.orange)
                    }
                    Spacer()
                    Button("查看详情") {
                        NotificationCenter.default.post(name: .showUpdateSheetRequested, object: nil)
                    }
                    .buttonStyle(.link)
                    .font(.caption)
                }

                if !update.notes.isEmpty {
                    Text(updateContentSummary(update.notes))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(4)
                        .fixedSize(horizontal: false, vertical: true)
                }

                HStack(spacing: 8) {
                    updateProgress
                    Spacer()
                    if let pageURL = update.pageURL {
                        Link("发布页", destination: pageURL)
                            .font(.caption)
                    }
                    if update.downloadURL != nil {
                        Button(updates.isSimulating ? "下载并安装（模拟）" : "下载并安装") {
                            Task { await updates.downloadAndInstall() }
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(isUpdating)
                    } else if let pageURL = update.pageURL {
                        Link("前往发布页", destination: pageURL)
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                    }
                }
            } else if case .failed(let message) = updates.phase {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    @ViewBuilder
    private var updateProgress: some View {
        switch updates.phase {
        case .downloading(let progress):
            if let progress {
                ProgressView(value: progress)
                    .frame(width: 180)
            } else {
                ProgressView().controlSize(.small)
            }
            Text(updates.phaseDescription)
                .font(.caption2)
                .foregroundStyle(.secondary)
        case .installing:
            ProgressView().controlSize(.small)
            Text("正在安装…")
                .font(.caption2)
                .foregroundStyle(.secondary)
        case .installed(let version):
            Label(updates.isSimulating
                  ? LF("模拟完成：已安装 v%@（不会重启）", version)
                  : LF("已安装 v%@，正在重启…", version),
                  systemImage: "checkmark.circle.fill")
                .font(.caption)
                .foregroundStyle(.green)
        default:
            EmptyView()
        }
    }

    private var isUpdating: Bool {
        switch updates.phase {
        case .downloading, .installing, .installed:
            return true
        default:
            return false
        }
    }

    private func updateContentSummary(_ notes: String) -> String {
        let lines = notes
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }
        return lines.joined(separator: " ")
    }
    #endif

    private var developerFooterText: String {
        developerMode
            ? "已开启。上传到 Steam 的测试版本也会保留此开关，便于验证真实运行环境。"
            : "面向开发与测试，正式使用时无需开启。"
    }
}

// MARK: - 原生设置页的卡片分组

/// 一组设置项：卡片外左上角的组标题 + 大圆角卡片 + 卡片下方的灰色说明。
private struct SettingsGroup<Content: View>: View {
    let title: LocalizedStringKey
    var footer: String?
    let content: Content

    init(title: LocalizedStringKey,
         footer: String? = nil,
         @ViewBuilder content: () -> Content) {
        self.title = title
        self.footer = footer
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.leading, 8)
                .padding(.bottom, 8)

            content
                .frame(maxWidth: .infinity, alignment: .leading)
                .background { SettingsCardBackground() }

            if let footer {
                Text(L(footer))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 8)
                    .padding(.top, 7)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// 卡片表面：浅色下是带细描边的暖白，深色下是一层轻微提亮的灰面。
private struct SettingsCardBackground: View {
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(appCardOpacityLightKey) private var lightOpacity = appCardOpacityLightDefault
    @AppStorage(appCardOpacityDarkKey) private var darkOpacity = appCardOpacityDarkDefault

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        shape
            .fill(colorScheme == .dark
                  ? Color.white.opacity(darkOpacity)
                  : Color.white.opacity(lightOpacity))
            .overlay {
                shape.strokeBorder(
                    Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.05),
                    lineWidth: 1
                )
            }
            .shadow(
                color: Color.black.opacity(colorScheme == .dark ? 0.20 : 0.02),
                radius: 3,
                x: 0,
                y: 1
            )
    }
}

// MARK: - 设置行

private enum SettingsSubtitleStyle {
    case caption
    case path
    case selectablePath
}

/// 一行设置：彩色图标块 + 标题/副标题 + 右侧控件。
/// 分隔线从标题左侧开始内缩，最后一行传 `showsDivider: false`。
private struct SettingsRow<Trailing: View>: View {
    let icon: String
    let tint: Color
    let title: LocalizedStringKey
    let subtitle: String?
    let subtitleStyle: SettingsSubtitleStyle
    let showsDivider: Bool
    let trailing: Trailing

    init(
        icon: String,
        tint: Color,
        title: LocalizedStringKey,
        subtitle: String? = nil,
        subtitleStyle: SettingsSubtitleStyle = .caption,
        showsDivider: Bool = true,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.icon = icon
        self.tint = tint
        self.title = title
        self.subtitle = subtitle
        self.subtitleStyle = subtitleStyle
        self.showsDivider = showsDivider
        self.trailing = trailing()
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            SettingsIcon(symbol: icon, tint: tint)

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 13))
                    .foregroundStyle(.primary)

                if let subtitle {
                    subtitleText(subtitle)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            trailing
                .controlSize(.regular)
                .fixedSize()
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .bottom) {
            if showsDivider {
                Divider()
                    .padding(.leading, 56)
            }
        }
    }

    @ViewBuilder
    private func subtitleText(_ text: String) -> some View {
        switch subtitleStyle {
        case .caption:
            Text(L(text))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)

        case .path:
            Text(verbatim: text)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .truncationMode(.middle)

        case .selectablePath:
            Text(verbatim: text)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .truncationMode(.middle)
                .textSelection(.enabled)
        }
    }
}

/// 系统设置风格的彩色图标块：圆角方形 + 白色 SF Symbol。
private struct SettingsIcon: View {
    let symbol: String
    let tint: Color

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 28, height: 28)
            .background {
                RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [tint.opacity(0.86), tint],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
            }
            .overlay {
                RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.20), lineWidth: 0.5)
            }
            .shadow(color: tint.opacity(0.22), radius: 2, x: 0, y: 1)
            .accessibilityHidden(true)
    }
}
