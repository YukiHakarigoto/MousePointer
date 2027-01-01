//
//  DeveloperView.swift
//  MousePointer
//
//  开发页：仅在设置里开启「开发者模式」后，侧边栏才会出现「开发」页。
//
//  结构：开发页是整合入口（hub），每类信息各占一个独立子页面；
//  以后新增诊断/工具也按「加一行 NavigationLink + 一个子页面」扩展，不再往单页里堆 Section。
//

import SwiftUI
import AppKit
import Observation

/// 开发者模式开关（设置页也可切换）
nonisolated let developerModeKey = "DeveloperModeEnabled"

// MARK: - 开发页共享状态

/// 开发页各子页面共享的检测结果，避免来回切换时重复初始化 Steam。
@MainActor
@Observable
final class DeveloperModel {
    var status: SteamStatus
    var isChecking = false
    var systemCursors: [SystemCursorEntry]

    init() {
        status = SteamService.shared.currentStatus()
        systemCursors = SystemCursorCatalog.entries()
    }

    var unmappedCursorCount: Int {
        systemCursors.filter { !$0.isMapped }.count
    }

    var appVersionText: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
    }

    /// 初始化会做一次真实的 Steam 调用，放到后台线程执行
    func refreshSteam() async {
        guard !isChecking else { return }
        isChecking = true
        let snapshot = await Task.detached(priority: .userInitiated) {
            SteamService.shared.initialize()
        }.value
        status = snapshot
        isChecking = false
    }

    func reloadSystemCursors() {
        systemCursors = SystemCursorCatalog.entries()
    }
}

// MARK: - 开发页入口

/// 开发页内部的子页面（不用 NavigationStack：macOS 下它的 push 页面会盖住
/// NavigationSplitView 的切页，导致切换侧边栏后仍显示子页面）
private enum DeveloperPage: String {
    case hub
    case steam
    case overlay
    case systemCursors
    case usage
    case cardOpacity
    case glassLevels
    case appInfo
    case libraryData
    case steamCloud
    case about
    case legacyPages
    case updateTest

    var title: String {
        switch self {
        case .hub:           return "开发"
        case .steam:         return "Steam 接入"
        case .overlay:       return "Steam 界面"
        case .systemCursors: return "系统鼠标指针总览"
        case .usage:         return "使用说明"
        case .cardOpacity:   return "卡片白度"
        case .glassLevels:   return "毛玻璃浓度"
        case .appInfo:       return "应用信息"
        case .libraryData:   return "库与数据"
        case .steamCloud:    return "Steam 云"
        case .about:         return "关于 MousePointer"
        case .legacyPages:   return "旧页面预览"
        case .updateTest:    return "更新测试"
        }
    }
}

struct DeveloperView: View {
    @State private var model = DeveloperModel()
    @AppStorage(developerModeKey) private var developerMode = true
    @AppStorage(developerDetachedWindowKey) private var detachedWindow = false
    @AppStorage(appWindowGlassLevelLightKey) private var glassLevelLightRaw = AppWindowGlassLevel.thick.rawValue
    @AppStorage(appWindowGlassLevelDarkKey) private var glassLevelDarkRaw = AppWindowGlassLevel.ultraThin.rawValue
    @AppStorage(appCardOpacityLightKey) private var cardLight = appCardOpacityLightDefault
    @AppStorage(appCardOpacityDarkKey) private var cardDark = appCardOpacityDarkDefault
    @Environment(\.dismissWindow) private var dismissWindow
    @State private var page: DeveloperPage = .hub
    @ObservedObject private var updates = UpdateService.shared

    private var glassLevelLight: AppWindowGlassLevel {
        AppWindowGlassLevel(rawValue: glassLevelLightRaw) ?? .thick
    }
    private var glassLevelDark: AppWindowGlassLevel {
        AppWindowGlassLevel(rawValue: glassLevelDarkRaw) ?? .ultraThin
    }

    var body: some View {
        Group {
            switch page {
            case .hub:
                hubForm
            case .steam:
                SteamStatusPage(model: model)
            case .overlay:
                OverlayPage(model: model)
            case .systemCursors:
                SystemCursorPage(model: model)
            case .usage:
                UsageDocsPage()
            case .cardOpacity:
                CardOpacityPage()
            case .glassLevels:
                GlassLevelsPage()
            case .appInfo:
                AppInfoPage(model: model)
            case .libraryData:
                LibraryDataPage()
            case .steamCloud:
                SteamCloudStatusPage()
            case .about:
                LegacyAboutView()
            case .legacyPages:
                TestPagesView()
            case .updateTest:
                UpdateTestPage()
            }
        }
        .navigationTitle(page.title)
        .toolbar {
            if page != .hub {
                ToolbarItem(placement: .navigation) {
                    Button {
                        page = .hub
                    } label: {
                        Label("返回", systemImage: "chevron.left")
                    }
                    .help("返回开发页")
                }
            }

            if page == .hub {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        Task { await model.refreshSteam() }
                    } label: {
                        if model.isChecking {
                            ProgressView().scaleEffect(0.7).frame(width: 16, height: 16)
                        } else {
                            Label("重新检测", systemImage: "arrow.clockwise")
                        }
                    }
                    .disabled(model.isChecking)
                    .help("重新检测 Steam 接入状态")
                }
            }
        }
        .task {
            if model.systemCursors.isEmpty {
                model.reloadSystemCursors()
            }
            await model.refreshSteam()
        }
    }

    private var hubForm: some View {
        Form {
            Section {
                Toggle(isOn: $detachedWindow) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("在独立窗口中打开开发页")
                        Text("开启后点击侧边栏「开发」会打开单独窗口，方便边调参数边看主窗口效果")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .toggleStyle(.switch)
                .onChange(of: detachedWindow) { _, enabled in
                    if !enabled {
                        dismissWindow(id: "developer-window")
                    }
                }
            } header: {
                Text("开发窗口")
            } footer: {
                Text("独立窗口模式只影响「开发」页；关闭开关后开发页回到主窗口侧边栏。")
            }

            Section {
                Button {
                    page = .steam
                } label: {
                    DeveloperRow(
                        icon: "gamecontroller.fill",
                        title: "Steam 接入",
                        subtitle: steamHeadline,
                        tone: steamTone,
                        badge: nil
                    )
                }

                Button {
                    page = .overlay
                } label: {
                    DeveloperRow(
                        icon: "rectangle.on.rectangle",
                        title: "Steam 界面（Overlay）",
                        subtitle: model.status.isOverlayEnabled ? "已开启 · 可能影响鼠标指针渲染" : "未开启",
                        tone: model.status.isOverlayEnabled ? .orange : .green,
                        badge: model.status.isOverlayEnabled ? "注意" : nil
                    )
                }

                Button {
                    page = .steamCloud
                } label: {
                    DeveloperRow(
                        icon: "cloud.fill",
                        title: "Steam 云",
                        subtitle: steamCloudHeadline,
                        tone: steamCloudTone,
                        badge: steamCloudBadge
                    )
                }
            } header: {
                Text("Steam")
            } footer: {
                Text("Steam 接入、Overlay 与云同步状态。")
            }

            Section {
                Button {
                    page = .systemCursors
                } label: {
                    DeveloperRow(
                        icon: "cursorarrow.rays",
                        title: "系统鼠标指针总览",
                        subtitle: systemCursorSubtitle,
                        tone: model.unmappedCursorCount > 0 ? .orange : .green,
                        badge: model.unmappedCursorCount > 0 ? "\(model.unmappedCursorCount) 未映射" : nil
                    )
                }

                Button {
                    page = .usage
                } label: {
                    DeveloperRow(
                        icon: "doc.text",
                        title: "使用说明",
                        subtitle: "根目录 README · Windows · Linux 说明模板（可编辑）",
                        tone: .secondary,
                        badge: nil
                    )
                }

                Button {
                    page = .appInfo
                } label: {
                    DeveloperRow(
                        icon: "info.circle",
                        title: "应用信息",
                        subtitle: "版本 \(model.appVersionText) · App ID \(SteamService.appID)",
                        tone: .secondary,
                        badge: nil
                    )
                }

                Button {
                    page = .libraryData
                } label: {
                    DeveloperRow(
                        icon: "folder.fill",
                        title: "库与数据",
                        subtitle: "主库、额外库文件夹与数据目录",
                        tone: .secondary,
                        badge: CursorLibraryService.shared.additionalThemesDirectories.isEmpty
                            ? nil : "\(CursorLibraryService.shared.additionalThemesDirectories.count) 个额外文件夹"
                    )
                }

                Button {
                    page = .about
                } label: {
                    DeveloperRow(
                        icon: "heart.text.square.fill",
                        title: "关于 MousePointer",
                        subtitle: "作者、鸣谢、版本与版权信息",
                        tone: .secondary,
                        badge: nil
                    )
                }
            } header: {
                Text("信息展示")
            } footer: {
                Text("查看当前运行环境、鼠标指针链路与数据目录。")
            }

            Section {
                Button {
                    NotificationCenter.default.post(name: .showWelcomeRequested, object: nil)
                } label: {
                    DeveloperRow(
                        icon: "hand.wave.fill",
                        title: "欢迎页",
                        subtitle: "重新查看首次启动的引导页面",
                        tone: .secondary,
                        badge: nil
                    )
                }

                Button {
                    page = .cardOpacity
                } label: {
                    DeveloperRow(
                        icon: "rectangle.on.rectangle",
                        title: "卡片白度",
                        subtitle: "浅色 \(percent(cardLight)) · 深色 \(percent(cardDark, decimals: 1))",
                        tone: .secondary,
                        badge: nil
                    )
                }

                Button {
                    page = .glassLevels
                } label: {
                    DeveloperRow(
                        icon: "square.3.layers.3d",
                        title: "毛玻璃浓度",
                        subtitle: "浅色：\(glassLevelLight.title) · 深色：\(glassLevelDark.title)",
                        tone: .secondary,
                        badge: nil
                    )
                }

                Button {
                    page = .legacyPages
                } label: {
                    DeveloperRow(
                        icon: "rectangle.on.rectangle",
                        title: "旧页面预览",
                        subtitle: "改版前的探索页与关于页",
                        tone: .secondary,
                        badge: nil
                    )
                }

                Button {
                    page = .updateTest
                } label: {
                    DeveloperRow(
                        icon: "arrow.down.circle.fill",
                        title: "更新测试",
                        subtitle: "模拟检查更新、侧边栏提示、下载与安装流程",
                        tone: .secondary,
                        badge: updates.isSimulating ? "模拟中" : nil
                    )
                }
            } header: {
                Text("测试工具")
            } footer: {
                Text("欢迎页、外观调参、更新流程等测试入口。")
            }
        }
        .formStyle(.grouped)
        .buttonStyle(.plain)
    }

    // MARK: - Steam 云摘要

    private var steamCloudHeadline: String {
        guard SteamService.isSteamBuild else { return "非 Steam 版 · 仅保存在本机" }
        if SteamService.isLocalDebugLaunch { return "本地调试启动 · 不会同步" }
        guard let status = SteamService.shared.steamCloudStatus() else { return "Steam 未就绪" }
        if !status.accountEnabled { return "Steam 账号云同步已关闭" }
        return status.appEnabled ? "已开启" : "已关闭"
    }

    private var steamCloudTone: Color {
        guard SteamService.isSteamBuild else { return .secondary }
        if SteamService.isLocalDebugLaunch { return .orange }
        guard let status = SteamService.shared.steamCloudStatus() else { return .secondary }
        if !status.accountEnabled { return .orange }
        return status.appEnabled ? .green : .orange
    }

    private var steamCloudBadge: String? {
        guard SteamService.isSteamBuild else { return nil }
        if SteamService.isLocalDebugLaunch { return "本地调试" }
        guard let status = SteamService.shared.steamCloudStatus() else { return nil }
        return status.accountEnabled && status.appEnabled ? nil : "未同步"
    }

    private var steamHeadline: String {
        if model.status.isInitialized { return "Steam 已就绪" }
        if model.status.isRuntimeLoaded { return "已加载运行时库，但未初始化" }
        return "未检测到 Steam"
    }

    private var steamTone: Color {
        if model.status.isInitialized { return .green }
        if model.status.isRuntimeLoaded { return .orange }
        return .secondary
    }

    private func percent(_ value: Double, decimals: Int = 0) -> String {
        String(format: "%.\(decimals)f%%", value * 100)
    }

    private var systemCursorSubtitle: String {
        model.systemCursors.isEmpty
            ? "未枚举到系统鼠标指针"
            : "\(model.systemCursors.count) 个系统鼠标指针 · \(model.unmappedCursorCount) 个未映射"
    }
}

// MARK: - 通用行

private struct DeveloperRow: View {
    let icon: String
    let title: String
    let subtitle: String
    let tone: Color
    let badge: String?

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(Color.accentColor)
                .frame(width: 26, height: 26)
                .background(
                    RoundedRectangle(cornerRadius: 7)
                        .fill(Color.accentColor.opacity(0.12))
                )

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body)
                Text(L(subtitle))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 12)

            if let badge {
                Text(badge)
                    .font(.caption2)
                    .foregroundStyle(tone)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(tone.opacity(0.12)))
            } else {
                Circle()
                    .fill(tone)
                    .frame(width: 8, height: 8)
            }

            Image(systemName: "chevron.right")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}

// MARK: - Steam 接入

private struct SteamStatusPage: View {
    let model: DeveloperModel

    var body: some View {
        Form {
            Section {
                HStack(spacing: 8) {
                    Circle()
                        .fill(statusColor)
                        .frame(width: 9, height: 9)
                    Text(statusHeadline)
                        .fontWeight(.medium)
                }

                if !model.status.isInitialized {
                    Text(model.status.unavailableReason.message)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                LabeledContent("运行时库") {
                    Text(model.status.runtimeLibraryPath.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "未找到")
                        .foregroundStyle(.secondary)
                }
                LabeledContent("库已加载") {
                    Text(model.status.isRuntimeLoaded ? "是" : "否").foregroundStyle(.secondary)
                }
                LabeledContent("已初始化") {
                    Text(model.status.isInitialized ? "是" : "否").foregroundStyle(.secondary)
                }

                if model.status.isInitialized {
                    LabeledContent("Steam 账号") {
                        Text(model.status.steamName.isEmpty ? "（未知）" : model.status.steamName)
                            .foregroundStyle(.secondary)
                    }
                    LabeledContent("SteamID") {
                        Text(model.status.steamIDText)
                            .font(.callout.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                    LabeledContent("拥有此应用") {
                        Text(model.status.ownsApp ? "是" : "否")
                            .foregroundStyle(model.status.ownsApp ? .green : .orange)
                    }
                }

                if let path = model.status.runtimeLibraryPath {
                    Button {
                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                    } label: {
                        Label("在访达中显示运行时库", systemImage: "folder")
                    }
                    .buttonStyle(.link)
                    .font(.callout)
                }
            } header: {
                Text("Steam 状态")
            } footer: {
                Text(model.status.isInitialized
                     ? "Steam 接入正常，创意工坊功能可用。"
                     : "Steam 不可用时 App 其余功能照常工作，这是预期行为。")
            }
        }
        .formStyle(.grouped)

        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    Task { await model.refreshSteam() }
                } label: {
                    if model.isChecking {
                        ProgressView().scaleEffect(0.7).frame(width: 16, height: 16)
                    } else {
                        Label("重新检测", systemImage: "arrow.clockwise")
                    }
                }
                .disabled(model.isChecking)
            }
        }
    }

    private var statusColor: Color {
        if model.status.isInitialized { return .green }
        if model.status.isRuntimeLoaded { return .orange }
        return .secondary
    }

    private var statusHeadline: String {
        if model.status.isInitialized { return "Steam 已就绪" }
        if model.status.isRuntimeLoaded { return "已加载运行时库，但未初始化" }
        return "未检测到 Steam"
    }
}

// MARK: - Steam 界面（Overlay）

private struct OverlayPage: View {
    let model: DeveloperModel
    @State private var copied = false

    var body: some View {
        Form {
            Section {
                HStack(spacing: 8) {
                    Image(systemName: model.status.isOverlayEnabled
                          ? "exclamationmark.triangle.fill"
                          : "checkmark.circle.fill")
                        .foregroundStyle(model.status.isOverlayEnabled ? .orange : .green)
                    Text(model.status.isOverlayEnabled ? "Steam 界面（Overlay）已开启" : "Steam 界面（Overlay）未开启")
                        .fontWeight(.medium)
                }

                if model.status.isOverlayEnabled {
                    Text("Overlay 会介入鼠标指针渲染，可能与本 App 冲突。App 无法自行关闭它，请按下面任一方式关闭：")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    VStack(alignment: .leading, spacing: 6) {
                        Text("方式一：Steam → 设置 → 游戏中 → 取消勾选「在游戏中启用 Steam 界面」")
                        Text("方式二：库 → 右键 MousePointer → 属性 → 启动选项，填入 -noverlay")
                    }
                    .font(.callout)
                    .textSelection(.enabled)

                    Button {
                        copyInstructions()
                    } label: {
                        Label(copied ? "已复制" : "复制关闭方法",
                              systemImage: copied ? "checkmark" : "doc.on.doc")
                    }
                    .buttonStyle(.bordered)
                }
            } footer: {
                Text("从 Xcode 或访达启动时 Overlay 不会注入，只有从 Steam 客户端启动才会，因此日常调试不受影响。")
            }
        }
        .formStyle(.grouped)

    }

    private func copyInstructions() {
        let text = """
        关闭 Steam Overlay 的方法：
        1. Steam → 设置 → 游戏中 → 取消勾选「在游戏中启用 Steam 界面」
        2. 或在库中右键 MousePointer → 属性 → 启动选项，填入 -noverlay
        """
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        copied = true
        Task {
            try? await Task.sleep(for: .seconds(2))
            await MainActor.run { copied = false }
        }
    }
}

// MARK: - 系统鼠标指针总览

private struct SystemCursorPage: View {
    let model: DeveloperModel
    @State private var copiedList = false

    var body: some View {
        Form {
            Section {
                if model.systemCursors.isEmpty {
                    Text("未枚举到系统鼠标指针")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(model.systemCursors) { entry in
                        HStack(spacing: 10) {
                            Text("\(entry.id)")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .frame(width: 32, alignment: .trailing)

                            Text(entry.name)
                                .font(.callout.monospaced())
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .textSelection(.enabled)

                            Spacer(minLength: 8)

                            if entry.isMapped {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(.green)
                                    .help("已映射到某个鼠标指针状态")
                            } else {
                                Text("未映射")
                                    .font(.caption2)
                                    .foregroundStyle(.orange)
                            }
                        }
                    }
                }
            } header: {
                Text("系统鼠标指针（\(model.systemCursors.count) 个）")
            } footer: {
                Text("由系统接口枚举得出，不是硬编码表。macOS 大版本升级后，新增的鼠标指针会显示为「未映射」，"
                     + "按需补进映射即可。此清单只覆盖系统定义鼠标指针；com.apple.cursor.N 那批属于运行时注册鼠标指针，不在此列。")
            }
        }
        .formStyle(.grouped)

        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button("重新枚举") {
                    model.reloadSystemCursors()
                }
                Button(copiedList ? "已复制" : "复制清单") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(
                        SystemCursorCatalog.plainText(model.systemCursors),
                        forType: .string
                    )
                    copiedList = true
                    Task {
                        try? await Task.sleep(for: .seconds(2))
                        await MainActor.run { copiedList = false }
                    }
                }
                .disabled(model.systemCursors.isEmpty)
            }
        }
    }
}

// MARK: - 应用信息

private struct AppInfoPage: View {
    let model: DeveloperModel
    @AppStorage(developerModeKey) private var developerMode = true

    var body: some View {
        Form {
            Section {
                LabeledContent("App ID") {
                    Text("\(SteamService.appID)").font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                }
                LabeledContent("macOS Depot") {
                    Text("\(SteamService.macDepotID)").font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                }
                LabeledContent("版本") {
                    Text(model.appVersionText).foregroundStyle(.secondary)
                }
                LabeledContent("构建") {
                    Text(SteamService.isSteamBuild ? "Steam 版" : "非 Steam 版")
                        .foregroundStyle(.secondary)
                }
                LabeledContent("鼠标指针库位置") {
                    Text(CursorLibraryService.shared.themesDirectory.path)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.trailing)
                }

                Button {
                    NSWorkspace.shared.open(CursorLibraryService.shared.themesDirectory)
                } label: {
                    Label("在访达中打开鼠标指针库", systemImage: "folder")
                }
                .buttonStyle(.link)
                .font(.callout)
            } header: {
                Text("应用信息")
            }

            Section {
                Toggle(isOn: $developerMode) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("开发者模式")
                        Text("关闭后侧边栏不再显示「开发」页")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .toggleStyle(.switch)
            } footer: {
                Text("上传到 Steam 的测试版本也会显示此页面，便于验证真实运行环境。")
            }
        }
        .formStyle(.grouped)

    }
}

// MARK: - 使用说明模板

/// 预览对象：README.md 展示 Markdown；README.txt / Windows / Linux 展示纯文本
private enum UsagePreviewKind: String, CaseIterable, Identifiable {
    case rootMarkdown
    case rootText
    case windows
    case linux

    var id: String { rawValue }

    var title: String {
        switch self {
        case .rootMarkdown: return "README.md"
        case .rootText:     return "README.txt"
        case .windows:      return "Windows"
        case .linux:        return "Linux"
        }
    }

    var systemImage: String {
        switch self {
        case .rootMarkdown: return "doc.text"
        case .rootText:     return "doc.plaintext"
        case .windows:      return "pc"
        case .linux:        return "terminal"
        }
    }
}

private struct UsageDocsPage: View {
    @State private var draft = UsageTemplateStore.shared.templates
    @State private var previewKind: UsagePreviewKind = .rootMarkdown
    @State private var showResetConfirmation = false
    @State private var copiedPreview = false
    @State private var saveTask: Task<Void, Never>?
    /// 只有真正编辑过才保存，避免离开页面时把内置默认文案误存成「自定义」
    @State private var hasUserEdited = false
    @State private var isCustomTemplate = UsageTemplateStore.shared.hasCustomContent

    var body: some View {
        Form {
            Section {
                SyntaxTextEditor(text: $draft.common, minHeight: 160)
                    .frame(height: 180)
                    .background(
                        RoundedRectangle(cornerRadius: 8)
                            .fill(Color.primary.opacity(0.04))
                    )
            } header: {
                Text("公共说明")
            } footer: {
                Text("三个平台文件共享这段介绍。可在其它模板里用 {{公共说明}} 引用它，避免重复维护。\n当前使用：\(isCustomTemplate ? "自定义模板" : "内置默认模板 v\(UsageTemplateStore.currentDefaultsVersion)")（App 更新默认模板时不会覆盖自定义内容；点右上角「恢复默认」可回到最新内置文案。）")
            }

            templateSection(title: "根目录 README.md",
                            text: $draft.root,
                            comment: "`.poi` 解压后根目录的说明文件。")
            templateSection(title: "Windows/README.txt",
                            text: $draft.windows,
                            comment: "Windows 导出与 `.poi` 里的 Windows/README.txt。")
            templateSection(title: "Linux/安装说明.txt",
                            text: $draft.linux,
                            comment: "Linux 导出与 `.poi` 里的 Linux/安装说明.txt。")

            Section {
                Picker("预览文件", selection: $previewKind) {
                    ForEach(UsagePreviewKind.allCases) { kind in
                        Label(kind.title, systemImage: kind.systemImage).tag(kind)
                    }
                }
                .pickerStyle(.segmented)

                Text(previewText)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .background(
                        RoundedRectangle(cornerRadius: 8)
                            .fill(Color.primary.opacity(0.04))
                    )

                HStack {
                    Text("预览使用示例名称「示例鼠标指针」")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(previewText, forType: .string)
                        copiedPreview = true
                        Task {
                            try? await Task.sleep(for: .seconds(2))
                            await MainActor.run { copiedPreview = false }
                        }
                    } label: {
                        Label(copiedPreview ? "已复制" : "复制预览",
                              systemImage: copiedPreview ? "checkmark" : "doc.on.doc")
                    }
                    .buttonStyle(.bordered)
                }
            } header: {
                Text("预览")
            } footer: {
                Text("Windows/README.txt、Linux/安装说明.txt 与 README.txt 展示的是导出后的纯文本效果；README.md 展示 Markdown 原样。可用占位符：{{公共说明}}、{{主题名}}、{{作者}}、{{作者链接}}、{{作品简介}}、{{版本}}、{{标签}}、{{作品链接}}、{{创意工坊链接}}、{{许可证}}、{{Linux目录名}}。")
            }
        }
        .formStyle(.grouped)

        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    showResetConfirmation = true
                } label: {
                    Label("恢复默认", systemImage: "arrow.counterclockwise")
                }
                .help("恢复三平台说明的默认文案")
            }
        }
        .confirmationDialog("恢复默认使用说明？", isPresented: $showResetConfirmation) {
            Button("恢复默认", role: .destructive) {
                draft = .defaults
                hasUserEdited = false
                isCustomTemplate = false
                UsageTemplateStore.shared.resetToDefaults()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("当前修改会被覆盖，此操作不可撤销。")
        }
        .onChange(of: draft) { _, newValue in
            hasUserEdited = true
            isCustomTemplate = true
            scheduleSave(newValue)
        }
        .onDisappear {
            guard hasUserEdited else { return }
            saveTask?.cancel()
            UsageTemplateStore.shared.update(draft, isCustom: true)
        }
    }

    private var previewText: String {
        let linuxName = PoiV2Readme.sanitizedThemeDirectoryName("示例鼠标指针")
        let rendered: String
        switch previewKind {
        case .rootMarkdown, .rootText:
            rendered = UsageTemplateRenderer.render(kind: .root,
                                                    templates: draft,
                                                    context: UsageTemplateContext.sample,
                                                    linuxDirectoryName: linuxName)
        case .windows:
            rendered = UsageTemplateRenderer.render(kind: .windows,
                                                    templates: draft,
                                                    context: UsageTemplateContext.sample,
                                                    linuxDirectoryName: linuxName)
        case .linux:
            rendered = UsageTemplateRenderer.render(kind: .linux,
                                                    templates: draft,
                                                    context: UsageTemplateContext.sample,
                                                    linuxDirectoryName: linuxName)
        }
        switch previewKind {
        case .rootMarkdown:
            return rendered
        case .rootText, .windows, .linux:
            return PlainTextRenderer.plainText(from: rendered)
        }
    }

    @ViewBuilder
    private func templateSection(title: String, text: Binding<String>, comment: String) -> some View {
        Section {
            SyntaxTextEditor(text: text, minHeight: 140)
                .frame(height: 160)
                .background(
                    RoundedRectangle(cornerRadius: 8)
                        .fill(Color.primary.opacity(0.04))
                )
        } header: {
            Text(title)
        } footer: {
            Text(comment)
        }
    }

    private func scheduleSave(_ templates: UsageTemplates) {
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            UsageTemplateStore.shared.update(templates)
        }
    }
}

// MARK: - 毛玻璃浓度（开发者调整）

private struct GlassLevelsPage: View {
    @AppStorage(appWindowGlassLevelLightKey) private var lightRaw = AppWindowGlassLevel.thick.rawValue
    @AppStorage(appWindowGlassLevelDarkKey) private var darkRaw = AppWindowGlassLevel.ultraThin.rawValue
    @AppStorage(appWindowEffectKey) private var effectRaw = AppWindowEffect.glass.rawValue

    var body: some View {
        Form {
            Section {
                Picker("浅色模式", selection: $lightRaw) {
                    ForEach(AppWindowGlassLevel.allCases) { level in
                        Label(level.title, systemImage: level.systemImage).tag(level.rawValue)
                    }
                }

                Picker("深色模式", selection: $darkRaw) {
                    ForEach(AppWindowGlassLevel.allCases) { level in
                        Label(level.title, systemImage: level.systemImage).tag(level.rawValue)
                    }
                }

                Button("恢复默认（浅色：浓 / 深色：最透）") {
                    lightRaw = AppWindowGlassLevel.thick.rawValue
                    darkRaw = AppWindowGlassLevel.ultraThin.rawValue
                }
                .buttonStyle(.bordered)
            } header: {
                Text("毛玻璃浓度")
            } footer: {
                Text("对应系统 5 档材质：越往后越实、越白。默认浅色用「浓」、深色用「很淡（最透）」；修改后立即生效（需当前窗口效果为毛玻璃）。这项设置只在开发者模式里，暂不向普通用户开放。")
            }

            if AppWindowEffect(rawValue: effectRaw) != .glass {
                Section {
                    Label("当前窗口效果是「标准」，浓度不会生效。可在设置 → 外观里切到毛玻璃。",
                          systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
            }
        }
        .formStyle(.grouped)

    }
}

// MARK: - 卡片白度

private struct CardOpacityPage: View {
    @AppStorage(appCardOpacityLightKey) private var lightOpacity = appCardOpacityLightDefault
    @AppStorage(appCardOpacityDarkKey) private var darkOpacity = appCardOpacityDarkDefault

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("浅色模式卡片白度")
                        Spacer()
                        Text(String(format: "%.0f%%", lightOpacity * 100))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    Slider(value: $lightOpacity, in: 0...1, step: 0.01)
                    Text("0% 完全透明，100% 纯白；默认 30%")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("深色模式卡片白度")
                        Spacer()
                        Text(String(format: "%.1f%%", darkOpacity * 100))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    Slider(value: $darkOpacity, in: 0...0.3, step: 0.005)
                    Text("深色模式默认 5.5%；范围 0–30%")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)

                Button("恢复默认（浅色 30% / 深色 5.5%）") {
                    lightOpacity = appCardOpacityLightDefault
                    darkOpacity = appCardOpacityDarkDefault
                }
                .buttonStyle(.bordered)
            } header: {
                Text("设置页卡片")
            } footer: {
                Text("调整后立即生效。配合「独立窗口打开开发页」，可以一边拖滑块一边观察主窗口设置页。")
            }
        }
        .formStyle(.grouped)

    }
}

// MARK: - 更新测试（开发页）

private struct UpdateTestPage: View {
    @ObservedObject private var updates = UpdateService.shared

    var body: some View {
        Form {
            Section {
                LabeledContent("当前版本") {
                    Text("v\(updates.currentVersion)")
                        .foregroundStyle(.secondary)
                }
                LabeledContent("更新状态") {
                    Text(updates.phaseDescription)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.trailing)
                }
                LabeledContent("自动检查更新") {
                    Text(updates.autoCheckEnabled ? "开启" : "关闭")
                        .foregroundStyle(.secondary)
                }
                if updates.isSimulating {
                    Label("正在使用测试模拟数据", systemImage: "testtube.2")
                        .foregroundStyle(.orange)
                }
            } header: {
                Text("当前状态")
            } footer: {
                Text("更新源：GitHub Releases（\(UpdateConfiguration.repository)）。Steam 版构建不会真实检查更新。")
            }

            Section {
                Button("模拟发现新版本") {
                    updates.simulateUpdateAvailable()
                }
                Button("模拟已是最新版本") {
                    updates.simulateUpToDate()
                }
                Button("模拟检查失败") {
                    updates.simulateFailure()
                }
                Button("模拟下载并安装") {
                    Task { await updates.simulateDownloadAndInstall() }
                }
                .disabled(updates.latestUpdate == nil)
                Button("显示更新弹窗") {
                    NotificationCenter.default.post(name: .showUpdateSheetRequested, object: nil)
                }
                Button("清除模拟", role: .destructive) {
                    updates.clearSimulation()
                }
            } header: {
                Text("模拟")
            } footer: {
                Text("模拟不会访问网络、下载文件或替换 App。模拟发现新版本后，侧边栏「关于」上方与设置页底部会同步显示更新状态。")
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - 库与数据（开发页）

private struct LibraryDataPage: View {
    @State private var libraryPath = CursorLibraryService.shared.userThemesDirectory.path
    @State private var additionalFolders = CursorLibraryService.shared.additionalThemesDirectories
    @State private var errorMessage: String?
    @State private var showError = false

    var body: some View {
        Form {
            Section {
                LabeledContent("主库位置") {
                    Text(libraryPath)
                        .font(.caption)
                        .textSelection(.enabled)
                        .multilineTextAlignment(.trailing)
                }

                HStack {
                    Button("在 Finder 中打开", systemImage: "folder") {
                        NSWorkspace.shared.activateFileViewerSelecting([CursorLibraryService.shared.userThemesDirectory])
                    }
                    .buttonStyle(.bordered)

                    Spacer()
                }

                Label(primaryLibraryNote, systemImage: "cloud.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                ForEach(additionalFolders, id: \.self) { folder in
                    HStack(spacing: 10) {
                        Image(systemName: "folder")
                            .foregroundStyle(.secondary)
                        Text(folder.path)
                            .font(.caption)
                            .textSelection(.enabled)
                            .lineLimit(2)
                        Spacer(minLength: 12)
                        Button("打开") {
                            NSWorkspace.shared.open(folder)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        Button("移除此文件夹", role: .destructive) {
                            CursorLibraryService.shared.removeAdditionalThemesDirectory(folder)
                            refreshFolders()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }

                Button("添加库文件夹…", systemImage: "folder.badge.plus") {
                    chooseAdditionalFolders()
                }
                .buttonStyle(.bordered)
            } header: {
                Text("鼠标指针库")
            } footer: {
                Text("额外库文件夹会与主库一起在「库」页面聚合显示；导入和新建鼠标指针仍然放进主库。同名鼠标指针以主库为准。额外库文件夹只在本机聚合，不会上传到 Steam Cloud。")
            }

            Section {
                LabeledContent("存储位置") {
                    Text(CursorLibraryService.shared.themesDirectory.path)
                        .font(.caption)
                        .textSelection(.enabled)
                        .multilineTextAlignment(.trailing)
                }
                Button("在 Finder 中打开", systemImage: "folder") {
                    CursorLibraryService.shared.openThemesDirectory()
                }
                .buttonStyle(.bordered)
            } header: {
                Text("数据管理")
            } footer: {
                Text("导入的鼠标指针包存储在此文件夹中；Steam 订阅作品固定在 App 数据目录，不受额外库文件夹影响。")
            }
        }
        .formStyle(.grouped)
        .alert("操作失败", isPresented: $showError) {
            Button("好", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private var primaryLibraryNote: String {
        #if STEAM_BUILD
        return "Steam 版主库固定为 SteamCloud，由 Steam 客户端同步 *.poi 文件，不能在 App 内更改。"
        #else
        return "主库固定为 SteamCloud；非 Steam 版只保存在本机，以后升级到 Steam 版时同一目录可直接参与云同步。"
        #endif
    }

    private func refreshFolders() {
        libraryPath = CursorLibraryService.shared.userThemesDirectory.path
        additionalFolders = CursorLibraryService.shared.additionalThemesDirectories
    }

    private func chooseAdditionalFolders() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.canCreateDirectories = false
        panel.prompt = "添加为库文件夹"
        panel.message = "选择要聚合显示在「库」页面的文件夹"
        guard panel.runModal() == .OK else { return }
        do {
            for url in panel.urls {
                try CursorLibraryService.shared.addAdditionalThemesDirectory(url)
            }
            refreshFolders()
        } catch {
            errorMessage = error.localizedDescription
            showError = true
        }
    }

}


// MARK: - Steam 云状态（开发页）

private struct SteamCloudStatusPage: View {
    @State private var cloudStatus: SteamService.SteamCloudStatus?
    @State private var steamInitialized = false
    @State private var isLoading = true
    @State private var poiCount = 0
    @State private var poiBytes: UInt64 = 0
    @State private var logText = "正在读取 Steam 云日志…"
    @State private var logURL: URL?

    private var cloudDirectory: URL { CursorLibraryService.shared.steamCloudDirectory }

    var body: some View {
        Form {
            Section {
                LabeledContent("构建") {
                    Text(SteamService.isSteamBuild ? "Steam 版" : "非 Steam 版")
                        .foregroundStyle(.secondary)
                }
                LabeledContent("启动方式") {
                    Text(SteamService.isLocalDebugLaunch ? "本地调试（steam_appid.txt）" : "Steam 客户端 / 其它")
                        .foregroundStyle(.secondary)
                }
                LabeledContent("Steam 状态") {
                    Text(steamInitialized ? "已就绪" : (isLoading ? "检测中…" : "未就绪"))
                        .foregroundStyle(steamInitialized ? .green : .secondary)
                }
            } header: {
                Text("构建与启动")
            }

            Section {
                LabeledContent("账号级云同步") {
                    Text(boolText(cloudStatus?.accountEnabled, unavailable: "不可用"))
                        .foregroundStyle(cloudStatus?.accountEnabled == true ? .green : .secondary)
                }
                LabeledContent("本 App 云同步") {
                    Text(boolText(cloudStatus?.appEnabled, unavailable: "不可用"))
                        .foregroundStyle(cloudStatus?.appEnabled == true ? .green : .secondary)
                }
                LabeledContent("本地云目录") {
                    Text(cloudDirectory.path)
                        .font(.caption)
                        .textSelection(.enabled)
                        .multilineTextAlignment(.trailing)
                        .lineLimit(2)
                }
                LabeledContent("云目录 .poi") {
                    Text("\(poiCount) 个 · \(ByteCountFormatter.string(fromByteCount: Int64(poiBytes), countStyle: .file))")
                        .foregroundStyle(.secondary)
                }

                HStack {
                    Button("在 Finder 中打开", systemImage: "folder") {
                        NSWorkspace.shared.open(cloudDirectory)
                    }
                    .buttonStyle(.bordered)
                    Button("重新检测", systemImage: "arrow.clockwise") {
                        Task { await refresh() }
                    }
                    .buttonStyle(.bordered)
                    .disabled(isLoading)
                    Spacer()
                }
            } header: {
                Text("Steam 云")
            } footer: {
                Text("Auto-Cloud 只匹配本地云目录里的 *.poi 文件；Steam 客户端负责上传与下载。")
            }

            Section {
                if !SteamService.isSteamBuild {
                    Label("当前是非 Steam 版：只保存在本地 SteamCloud 文件夹，不参与 Steam 云同步。",
                          systemImage: "info.circle")
                        .foregroundStyle(.secondary)
                } else if SteamService.isLocalDebugLaunch {
                    Label("当前是本地调试启动（steam_appid.txt）：Steam 客户端不会启用 Auto-Cloud，云开关状态不可靠，也不会真正上传/下载。请通过 Steam 客户端启动安装版验证。",
                          systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                } else if cloudStatus?.accountEnabled == false {
                    Label("Steam 账号级云同步已关闭，请先在 Steam 设置里开启。",
                          systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                } else if cloudStatus?.appEnabled == false {
                    Label("本 App 的 Steam 云同步目前是关闭状态，可在设置页打开。",
                          systemImage: "info.circle")
                        .foregroundStyle(.secondary)
                } else {
                    Label("云同步状态正常。", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                }
            } header: {
                Text("说明")
            }

            Section {
                ScrollView {
                    Text(logText)
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                }
                .frame(minHeight: 120, maxHeight: 220)
                .background {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(Color.primary.opacity(0.04))
                }

                if let logURL {
                    Button("在 Finder 中显示日志", systemImage: "doc.text") {
                        NSWorkspace.shared.activateFileViewerSelecting([logURL])
                    }
                    .buttonStyle(.bordered)
                }
            } header: {
                Text("Steam 云日志（最近）")
            } footer: {
                Text("显示 Steam 客户端 cloud_log.txt 里与 AppID \(SteamService.appID) 相关的最近记录。")
            }
        }
        .formStyle(.grouped)
        .task {
            await refresh()
        }
    }

    private func boolText(_ value: Bool?, unavailable: String) -> String {
        guard let value else { return unavailable }
        return value ? "已开启" : "已关闭"
    }

    private func refresh() async {
        isLoading = true
        let appID = SteamService.appID
        let cloudDir = cloudDirectory

        let result = await Task.detached(priority: .utility) { () -> (
            SteamService.SteamCloudStatus?, Bool, Int, UInt64, String, URL?
        ) in
            // 等待 App 启动时的 Steam 初始化完成
            for _ in 0..<20 {
                let snapshot = SteamService.shared.initialize()
                if snapshot.isInitialized { break }
                try? await Task.sleep(for: .milliseconds(100))
            }
            let initialized = SteamService.shared.currentStatus().isInitialized
            let status = SteamService.shared.steamCloudStatus()

            let fm = FileManager.default
            var count = 0
            var bytes: UInt64 = 0
            if let enumerator = fm.enumerator(at: cloudDir,
                                             includingPropertiesForKeys: [.fileSizeKey],
                                             options: [.skipsHiddenFiles]) {
                while let url = enumerator.nextObject() as? URL {
                    guard url.pathExtension.lowercased() == "poi" else { continue }
                    count += 1
                    if let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize {
                        bytes += UInt64(size)
                    }
                }
            }

            let steamLog = fm.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support/Steam/logs/cloud_log.txt")
            var logText = "（没有找到 Steam cloud_log.txt）"
            let logExists = fm.fileExists(atPath: steamLog.path)
            if logExists, let content = try? String(contentsOf: steamLog, encoding: .utf8) {
                let lines = content.split(whereSeparator: \.isNewline)
                    .filter { $0.contains("[AppID \(appID)]") }
                    .suffix(24)
                logText = lines.isEmpty ? "（日志里还没有 AppID \(appID) 的记录）" : lines.joined(separator: "\n")
            }
            return (status, initialized, count, bytes, logText, logExists ? steamLog : nil)
        }.value

        await MainActor.run {
            cloudStatus = result.0
            steamInitialized = result.1
            poiCount = result.2
            poiBytes = result.3
            logText = result.4
            logURL = result.5
            isLoading = false
        }
    }
}
