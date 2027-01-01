//
//  LibraryThemeCard.swift
//  MousePointer
//
//  库页的主题卡片：预览图支持横向滑动切换鼠标指针状态。
//

import SwiftUI
import AppKit

struct ThemeCardView: View {
    @Environment(\.colorScheme) var colorScheme

    let themeName: String
    /// 卡片宽度，由库页滑块控制
    var cardWidth: CGFloat = 220

    /// 卡片设计基准尺寸；缩放时整体等比缩放，避免文字/按钮被压扁。
    private static let baseCardWidth: CGFloat = 200
    private static let baseCardHeight: CGFloat = 100
    /// 展示名：工坊作品用线上标题，其余用主题名
    var displayTitle: String? = nil
    let normalCursor: CursorDisplayItem?
    var allCursors: [CursorDisplayItem]? = nil
    var isApplied: Bool = false
    /// 作者显示名（工坊用线上作者名，本地项目用项目元数据里的作者）
    var authorName: String? = nil
    /// 是否来自创意工坊（兼容欢迎页的简单预览）
    var isFromWorkshop: Bool = false
    /// 库页传入的精确来源，用于区分本地原项目和工坊副本
    var origin: ThemeOrigin? = nil
    /// 是否存放在 Steam 云同步目录
    var isCloudStored: Bool = false
    /// 是否允许编辑类操作（重命名 / 导出）。工坊订阅的作品为 false
    var allowsEditing: Bool = true
    /// 是否允许复制（只有工坊作品的作者可以复制）
    var allowsDuplicate: Bool = true
    /// 工坊副本是否属于当前用户（决定菜单里是否显示「复制项目」）
    var isAuthoredByCurrentUser: Bool = false
    /// 菜单操作
    var onEdit: (() -> Void)? = nil
    var onCopyShareLink: (() -> Void)? = nil
    var onOpenInSteam: (() -> Void)? = nil
    var onViewAuthorWorks: (() -> Void)? = nil
    var onUnsubscribe: (() -> Void)? = nil
    var onUnpublish: (() -> Void)? = nil
    /// 是否显示「更多」菜单（欢迎页预览卡片不需要）
    var showsMoreMenu: Bool = true
    /// 删除按钮文案：工坊作品是「取消订阅」
    var deleteLabel: String = "删除"
    let onDelete: () -> Void
    var onExport: (() -> Void)? = nil
    var onRename: (() -> Void)? = nil
    var onDuplicate: (() -> Void)? = nil
    var onApply: (() -> Void)? = nil
    var onRestore: (() -> Void)? = nil
    var onHoverChanged: ((Bool) -> Void)? = nil

    @State private var isHovered = false
    @State private var scrubIndex: Int = 0
    @State private var isScrubbing = false
    @State private var loadedCursors: [CursorDisplayItem] = []
    @State private var isLoadingCursors = false

    private let previewSize: CGFloat = 72

    /// 优先使用系统里 Steam 客户端自己的图标；没有安装 Steam 时退回手柄符号。
    private static let steamAppIcon: NSImage? = {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.valvesoftware.steam") else {
            return nil
        }
        return NSWorkspace.shared.icon(forFile: url.path)
    }()

    private var adaptiveBackground: Color {
        colorScheme == .dark ? .white : Color(white: 0.9)
    }

    private var sourceFallbackText: String {
        switch origin {
        case .workshopSubscription: return L("创意工坊")
        case .authoredByMe:         return L("本地原项目")
        case .possiblyWorkshop:     return L("来源待确认")
        case .local:                return L("来自导入")
        case nil:                   return isFromWorkshop ? L("创意工坊") : L("来自导入")
        }
    }

    private var sourceTint: Color {
        switch origin {
        case .workshopSubscription: return .blue
        case .authoredByMe:         return .green
        case .possiblyWorkshop:     return .orange
        case .local:                return .secondary
        case nil:                   return isFromWorkshop ? .blue : .secondary
        }
    }

    private var sourceIconName: String {
        switch origin {
        case .workshopSubscription: return "gamecontroller.fill"
        case .authoredByMe:         return "square.and.arrow.up.badge.checkmark"
        case .possiblyWorkshop:     return "questionmark.circle"
        case .local:                return cloudSyncEnabled ? "cloud.fill" : "internaldrive"
        case nil:                   return isFromWorkshop ? "gamecontroller.fill" : (cloudSyncEnabled ? "cloud.fill" : "internaldrive")
        }
    }

    private var sourceHelp: String {
        let base: String
        switch origin {
        case .workshopSubscription: base = "从 Steam 创意工坊订阅下载的只读副本"
        case .authoredByMe:         base = "你在本机创建的原始项目，已发布到创意工坊"
        case .possiblyWorkshop:     base = "本地项目带有工坊信息，但无法确认是否为你自己的作品"
        case .local:
            base = cloudSyncEnabled ? "导入到 Steam 云同步目录的鼠标指针" : "本机导入的本地鼠标指针"
        case nil:
            base = isFromWorkshop ? "来自 Steam 创意工坊" : (cloudSyncEnabled ? "Steam 云同步目录" : "来自导入")
        }
        let localizedBase = L(base)
        if let authorName, !authorName.isEmpty {
            return LF("%@\n作者：%@", localizedBase, authorName)
        }
        return localizedBase
    }

    /// 只有 Steam 云同步实际开启时，才把主库目录里的主题标成云主题。
    /// 只看目录会误导：目录固定存在，但用户可能关闭了 App 的云同步开关。
    private var cloudSyncEnabled: Bool {
        guard isCloudStored else { return false }
        guard let status = SteamService.shared.steamCloudStatus() else { return false }
        return status.accountEnabled && status.appEnabled
    }

    private var usesSteamAppIcon: Bool {
        switch origin {
        case .workshopSubscription: return true
        case nil: return isFromWorkshop
        default: return false
        }
    }

    /// scrubbing 时使用的 cursors 列表
    private var scrubCursors: [CursorDisplayItem] {
        allCursors ?? loadedCursors
    }

    /// 当前显示的 cursor（scrub 时按比例选取，否则用 normalCursor）
    private var displayCursor: CursorDisplayItem? {
        if isScrubbing {
            let cursors = scrubCursors
            if !cursors.isEmpty {
                let safe = min(scrubIndex, cursors.count - 1)
                return cursors[safe]
            }
        }
        return normalCursor
    }

    /// 若父级尚未提供完整列表，这里按需在后台加载，避免 hover 时同步解析整个主题卡住界面
    private func ensureCursorsLoaded() {
        guard allCursors == nil, loadedCursors.isEmpty, !isLoadingCursors else { return }
        isLoadingCursors = true
        Task {
            let items = await Task.detached(priority: .userInitiated) {
                CursorLibraryService.shared.loadThemeCursors(named: themeName)
            }.value
            await MainActor.run {
                loadedCursors = items
                isLoadingCursors = false
            }
        }
    }

    var body: some View {
        let scale = max(0.5, cardWidth / Self.baseCardWidth)
        let scaledWidth = Self.baseCardWidth * scale
        let scaledHeight = Self.baseCardHeight * scale

        return cardContent
            .frame(width: Self.baseCardWidth, height: Self.baseCardHeight, alignment: .leading)
            .scaleEffect(scale, anchor: .topLeading)
            .frame(width: scaledWidth, height: scaledHeight, alignment: .topLeading)
            .contentShape(Rectangle())
            .onHover { hovering in
                isHovered = hovering
                onHoverChanged?(hovering)
            }
            .onReceive(NotificationCenter.default.publisher(for: .themeContentDidChange)) { note in
                invalidateLoadedCursors(note)
            }
    }

    private var cardContent: some View {
        HStack(spacing: 14) {
            // 鼠标指针预览图（可横向滑动切换状态）
            if let cursor = displayCursor {
                AnimatedCursorView(
                    frames: cursor.frames,
                    fps: cursor.fps ?? 10.0,
                    displaySize: previewSize,
                    frameDelaysMs: cursor.frameDelaysMs
                )
                .frame(width: previewSize, height: previewSize)
                .overlay(
                    GeometryReader { geo in
                        Color.clear
                            .onContinuousHover { phase in
                                switch phase {
                                case .active(let location):
                                    ensureCursorsLoaded()
                                    isScrubbing = true
                                    let cursors = scrubCursors
                                    if !cursors.isEmpty {
                                        let ratio = max(0, min(1, location.x / geo.size.width))
                                        scrubIndex = Int(ratio * CGFloat(cursors.count - 1))
                                    }
                                case .ended:
                                    isScrubbing = false
                                }
                            }
                    }
                )
            } else {
                Image(systemName: "questionmark.square.dashed")
                    .font(.system(size: previewSize * 0.6))
                    .foregroundColor(.secondary.opacity(0.4))
                    .frame(width: previewSize, height: previewSize)
            }

            // 右侧信息 + 按钮
            VStack(alignment: .leading, spacing: 4) {
                Text(displayTitle ?? themeName)
                    .font(.headline)
                    .fontWeight(.bold)
                    .lineLimit(2)
                    .foregroundColor(.primary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 4) {
                    if usesSteamAppIcon {
                        if let steamIcon = Self.steamAppIcon {
                            Image(nsImage: steamIcon)
                                .resizable()
                                .interpolation(.high)
                                .frame(width: 12, height: 12)
                        } else {
                            Image(systemName: "gamecontroller.fill")
                                .font(.system(size: 9, weight: .medium))
                                .foregroundStyle(sourceTint)
                        }
                    } else {
                        Image(systemName: sourceIconName)
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(sourceTint)
                    }

                    if let authorName, !authorName.isEmpty {
                        Text(authorName)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    } else {
                        Text(sourceFallbackText)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .help(sourceHelp)

                Spacer(minLength: 0)

                HStack(spacing: 8) {
                    if isApplied {
                        Button {
                            onRestore?()
                        } label: {
                            Image(systemName: "arrow.uturn.backward")
                                .font(.subheadline)
                                .foregroundColor(.accentColor)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 3)
                                .background(Capsule().fill(adaptiveBackground))
                        }
                        .buttonStyle(.plain)
                        .help("恢复系统默认鼠标指针")
                    } else {
                        Button {
                            onApply?()
                        } label: {
                            Text("应用")
                                .font(.subheadline)
                                .foregroundColor(.accentColor)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 3)
                                .background(Capsule().fill(adaptiveBackground))
                        }
                        .buttonStyle(.plain)
                        .help("应用这套鼠标指针到系统")
                    }

                    if showsMoreMenu {
                        LibraryThemeMoreMenu(
                            origin: origin ?? (isFromWorkshop ? .workshopSubscription : .local),
                            isAuthoredByCurrentUser: isAuthoredByCurrentUser,
                            canUseSteam: SteamService.shared.currentStatus().isAvailable,
                            authorName: authorName ?? "",
                            actions: LibraryThemeMenuActions(
                                rename: allowsEditing ? onRename : nil,
                                edit: allowsEditing ? onEdit : nil,
                                duplicate: allowsDuplicate ? onDuplicate : nil,
                                export: allowsEditing ? onExport : nil,
                                copyShareLink: onCopyShareLink,
                                openInSteam: onOpenInSteam,
                                viewAuthorWorks: onViewAuthorWorks,
                                unsubscribe: onUnsubscribe,
                                unpublish: onUnpublish,
                                delete: onDelete
                            )
                        ) {
                            Image(systemName: "ellipsis")
                                .font(.subheadline)
                                .fontWeight(.bold)
                                .foregroundColor(.accentColor)
                                .frame(width: 24, height: 24)
                                .background(Circle().fill(adaptiveBackground))
                        }
                        .buttonStyle(.plain)
                        .opacity(isHovered ? 1 : 0)
                    }
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .padding(10)
        .frame(width: Self.baseCardWidth, height: Self.baseCardHeight, alignment: .leading)
        .background {
            AppCardBackground(cornerRadius: 12)
        }
    }

    /// 内容变化后作废本卡的兜底缓存。
    /// 卡片平时用父级传下来的 allCursors；只有父级没给时才用 loadedCursors，
    /// 那个缓存不清的话，父级刷新后它仍会显示旧内容。
    private func invalidateLoadedCursors(_ note: Notification) {
        let changed = note.userInfo?["themeName"] as? String
        guard changed == nil || changed == themeName else { return }
        loadedCursors = []
        isLoadingCursors = false
        scrubIndex = 0
    }
}

