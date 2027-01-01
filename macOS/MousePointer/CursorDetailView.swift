//
//  CursorDetailView.swift
//  MousePointer
//

import SwiftUI

fileprivate enum CoordinateSpaceName {
    static let detail = "DetailCoordinateSpace"
}

/// 详情页卡片位置（在 DetailCoordinateSpace 中），与库页的 key 分开以免互相覆盖
struct DetailCardPositionKey: PreferenceKey {
    static var defaultValue: [String: CGPoint] = [:]
    static func reduce(value: inout [String: CGPoint], nextValue: () -> [String: CGPoint]) {
        value.merge(nextValue()) { $1 }
    }
}

// MARK: - NSVisualEffectView 桥接

struct VisualEffect: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    let blendingMode: NSVisualEffectView.BlendingMode
    let state: NSVisualEffectView.State

    init(material: NSVisualEffectView.Material,
         blendingMode: NSVisualEffectView.BlendingMode = .behindWindow,
         state: NSVisualEffectView.State = .followsWindowActiveState) {
        self.material = material
        self.blendingMode = blendingMode
        self.state = state
    }

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = state
        view.wantsLayer = true
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
        nsView.state = state
    }
}

/// 鼠标指针状态网格的列数：详情栏最窄 280pt 时 3 列；
/// 按「N × 单卡 70pt + 30pt 余量」得到 4 列阈值 310pt、5 列阈值 380pt。
nonisolated enum CursorDetailGridLayout {
    static func columnCount(for availableWidth: CGFloat) -> Int {
        if availableWidth >= 380 { return 5 }
        if availableWidth >= 310 { return 4 }
        return 3
    }
}

struct CursorDetailView: View {
    let themeName: String
    let onDismiss: () -> Void
    /// 在创意工坊里打开某位作者的作品页
    var onOpenAuthorWorkshop: ((WorkshopAuthorTarget) -> Void)? = nil
    /// 在创意工坊里搜索某个标签
    var onSearchTag: ((String) -> Void)? = nil

    @Environment(\.openWindow) private var openWindow

    @State private var cursors: [CursorDisplayItem] = []
    @State private var isLoading = true
    /// 主题元数据（显示标题、作者与相关链接）
    @State private var themeInfo: ThemeProject?
    /// 创意工坊作品详情：有线上数据时完全按工坊详情展示
    @State private var remoteItem: WorkshopItem?
    @State private var hoveredID: String? = nil
    @State private var popupRequested = false
    @State private var cardPositions: [String: CGPoint] = [:]
    @AppStorage("AppliedThemeName") private var appliedThemeName = ""
    @State private var isApplying = false

    private let detailCardOuterWidth: CGFloat = 70
    private var detailCardInnerWidth: CGFloat { detailCardOuterWidth - 12 }
    private let detailPreviewSize: CGFloat = 50
    private let gridSpacing: CGFloat = 5

    private var normalCursorItem: CursorDisplayItem? {
        cursors.first(where: { baseCursorTypeName($0.id) == "Normal" }) ?? cursors.first
    }

    private var animatedCursorCount: Int {
        cursors.filter(\.isAnimated).count
    }

    private var isWorkshopTheme: Bool {
        CursorLibraryService.shared.isWorkshopTheme(named: themeName)
    }

    private var themeOrigin: ThemeOrigin {
        let location: ThemeLocation = isWorkshopTheme ? .workshop : .user
        let hasWorkshopInfo = themeInfo?.workshop?.isPublished == true
        let owner = themeInfo?.workshop?.steamId.flatMap(UInt64.init)
        let current = SteamService.shared.currentStatus().steamID
        return ThemeOriginClassifier.origin(location: location,
                                            hasWorkshopInfo: hasWorkshopInfo,
                                            ownerSteamID: owner,
                                            currentSteamID: current == 0 ? nil : current)
    }

    private var isAuthoredWorkshopItem: Bool {
        let current = SteamService.shared.currentStatus().steamID
        return ThemeOriginClassifier.canCopy(
            origin: themeOrigin,
            ownerSteamID: themeInfo?.workshop?.steamId.flatMap(UInt64.init),
            currentSteamID: current == 0 ? nil : current
        )
    }

    private var originLabel: String {
        switch themeOrigin {
        case .workshopSubscription: return L("Steam 创意工坊")
        case .authoredByMe:         return L("本地项目 · 已发布到创意工坊")
        case .possiblyWorkshop:     return L("本地项目 · 工坊来源待确认")
        case .local:                return L("本地鼠标指针")
        }
    }

    // MARK: - 线上 / 本地数据

    private var remoteFooter: WorkshopRemoteFooter? {
        guard let description = remoteItem?.description else { return nil }
        return WorkshopRemoteFooter.parse(description)
    }

    private var hasWorkshopData: Bool {
        remoteItem != nil || themeInfo?.workshop?.isPublished == true || isWorkshopTheme
    }

    private var contentTitle: String {
        if let title = remoteItem?.title, !title.isEmpty { return title }
        if let title = themeInfo?.workshop?.title, !title.isEmpty { return title }
        if let name = themeInfo?.name, !name.isEmpty { return name }
        return themeName
    }

    private var contentAuthor: String {
        let remoteName = remoteItem?.displayAuthorName ?? ""
        if !remoteName.isEmpty, remoteName != L("未知") { return remoteName }
        if let name = themeInfo?.workshop?.authorName, !name.isEmpty { return name }
        if let name = themeInfo?.author, !name.isEmpty { return name }
        return remoteName
    }

    private var contentAuthorSteamID: UInt64? {
        if let id = remoteItem?.ownerSteamID, id != 0 { return id }
        return themeInfo?.workshop?.steamId.flatMap(UInt64.init)
    }

    private var rawRemoteDescription: String? {
        if let description = remoteItem?.description, !description.isEmpty { return description }
        if let description = themeInfo?.workshop?.remoteDescription, !description.isEmpty { return description }
        return nil
    }

    private var descriptionBody: String {
        if let raw = rawRemoteDescription {
            return WorkshopText.plainText(from: stripRemoteFooter(raw))
        }
        return themeInfo?.description.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    private var displayTags: [String] {
        let raw = remoteItem?.tags
            ?? themeInfo?.workshop?.remoteTags
            ?? themeInfo?.tags
            ?? []
        return ThemeCategory.userTags(from: raw)
    }

    private var itemVersion: String? {
        if let value = remoteItem?.keyValueTags["version"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !value.isEmpty { return value }
        if let value = remoteFooter?.version, !value.isEmpty { return value }
        if let value = themeInfo?.workshop?.lastPublishedVersion, !value.isEmpty { return value }
        if let value = themeInfo?.version, !value.isEmpty { return value }
        return nil
    }

    private var updateNote: String? {
        guard let value = remoteItem?.keyValueTags["changenote"]?
            .trimmingCharacters(in: .whitespacesAndNewlines),
              !value.isEmpty else { return nil }
        return value
    }

    private var licenseTitle: String {
        if let title = remoteFooter?.licenseTitle, !title.isEmpty { return title }
        if let license = themeInfo?.license, license != .allRightsReserved { return license.title }
        return ThemeLicense.allRightsReserved.title
    }

    private var licenseURL: URL? {
        remoteFooter?.licenseURL ?? (themeInfo?.license.url)
    }

    private var authorPageURL: URL? {
        if let url = remoteFooter?.authorURL { return url }
        guard let raw = themeInfo?.authorURL, !raw.isEmpty else { return nil }
        let normalized = ProjectLink.normalized(raw)
        return ProjectLink.isValid(raw) ? URL(string: normalized) : nil
    }

    private var projectPageURL: URL? {
        if let url = remoteFooter?.projectURL { return url }
        guard let raw = themeInfo?.projectURL, !raw.isEmpty else { return nil }
        let normalized = ProjectLink.normalized(raw)
        return ProjectLink.isValid(raw) ? URL(string: normalized) : nil
    }

    private var workshopPageURL: URL? {
        if let remoteItem { return remoteItem.webPageURL }
        guard let raw = themeInfo?.workshop?.workshopURL, !raw.isEmpty else { return nil }
        return URL(string: raw)
    }

    private var workshopID: String? {
        remoteItem.map { String($0.id) } ?? themeInfo?.workshop?.publishedFileId
    }

    private var remoteCreatedAt: Date? {
        if let date = remoteItem?.createdAt { return date }
        return parseISO8601(themeInfo?.workshop?.createdAt)
    }

    private var remoteUpdatedAt: Date? {
        if let date = remoteItem?.updatedAt { return date }
        return parseISO8601(themeInfo?.workshop?.remoteUpdatedAt ?? themeInfo?.workshop?.updatedAt)
    }

    private var isApplied: Bool {
        !appliedThemeName.isEmpty && appliedThemeName == themeName
    }

    private var canUseSteam: Bool {
        SteamService.shared.currentStatus().isAvailable
    }

    // MARK: - 页面

    var body: some View {
        VStack(spacing: 0) {
            if #available(macOS 26.0, *) {
                detailActions.buttonStyle(.glass)
            } else {
                detailActions.buttonStyle(.bordered)
            }
            detailContent
        }
        .background {
            VisualEffect(material: .sidebar, blendingMode: .behindWindow)
        }
        .task(id: themeName) {
            await loadCursors()
        }
        .onReceive(NotificationCenter.default.publisher(for: .themeContentDidChange)) { note in
            let changed = note.userInfo?["themeName"] as? String
            guard changed == nil || changed == themeName else { return }
            Task { await loadCursors() }
        }
        .onPreferenceChange(DetailCardPositionKey.self) { positions in
            cardPositions = positions
        }
    }

    private var detailContent: some View {
        ZStack {
            if isLoading {
                loadingView
            } else if cursors.isEmpty {
                emptyView
            } else {
                GeometryReader { geo in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            headerSection
                            statsBar
                            previewSection(availableWidth: max(0, geo.size.width))
                            if !displayTags.isEmpty { tagsSection }
                            if let updateNote { updateNotesSection(updateNote) }
                            if !descriptionBody.isEmpty { descriptionSection }
                            infoSection
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 4)
                        .padding(.bottom, 20)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .scrollContentBackground(.hidden)
                }
            }

            if hoveredID != nil {
                HoverPopup(
                    content: hoverPopupContent,
                    isPresented: $popupRequested,
                    point: hoveredID.flatMap { cardPositions[$0] },
                    placement: .center,
                    estimatedSize: CGSize(width: 170, height: 230),
                    onHidden: { hoveredID = nil }
                )
            }
        }
        .coordinateSpace(name: CoordinateSpaceName.detail)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // 操作固定在详情栏内，滚动时仍可使用，也不会改变库的窗口工具栏。
    private var detailActions: some View {
        HStack(spacing: 10) {
            if isWorkshopTheme {
                Label("只读", systemImage: "lock")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .help("来自创意工坊订阅的作品，不能直接修改；可复制一份（仅原作者）")
            } else {
                Button("编辑") {
                    openWindow(value: themeName)
                }
            }
            Spacer(minLength: 8)
            ControlGroup {
                shareToolbarButton
                toolbarMoreMenu
            }
            .labelStyle(.iconOnly)
            Button(action: onDismiss) {
                Label("收起侧边栏", systemImage: "sidebar.trailing")
            }
            .labelStyle(.iconOnly)
            .help("收起侧边栏")
        }
        .controlSize(.large)
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 8)
    }

    // MARK: - 头部

    private var headerSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 14) {
                coverView

                VStack(alignment: .leading, spacing: 8) {
                    Text(contentTitle)
                        .font(.system(size: 23, weight: .bold))
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)

                    if authorPageURL != nil || projectPageURL != nil || workshopPageURL != nil {
                        HStack(spacing: 6) {
                            if let authorPageURL {
                                linkButton("safari", tint: .orange, help: "打开作者主页") {
                                    ExternalLinkGuard.requestOpen(authorPageURL)
                                }
                            }
                            if let projectPageURL {
                                linkButton("play.rectangle.fill", tint: .green, help: "打开项目发布页") {
                                    ExternalLinkGuard.requestOpen(projectPageURL)
                                }
                            }
                            if let workshopPageURL {
                                linkButton("gamecontroller.fill", tint: .blue, help: "打开创意工坊页面") {
                                    ExternalLinkGuard.requestOpen(workshopPageURL, preferSteam: canUseSteam)
                                }
                            }
                        }
                    } else {
                        Color.clear.frame(height: 27)
                    }

                    HStack(spacing: 8) {
                        applyButton
                        moreMenu
                    }
                    .padding(.top, 1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.bottom, 10)
        }
    }

    private var isCustomCover: Bool {
        WorkshopCoverLayout.isCustomCover(
            keyValue: remoteItem?.keyValueTags[WorkshopCoverLayout.keyValueKey],
            hasLocalCustomPoster: themeInfo?.workshop?.customPosterFile != nil
        )
    }

    @ViewBuilder
    private var coverView: some View {
        if let url = remoteItem?.previewURL {
            WorkshopThumbnail(url: url,
                              cornerRadius: 22,
                              contentAspect: 1.0,
                              imageContentMode: .fill,
                              cropRect: isCustomCover ? nil : WorkshopCoverLayout.generatedHeroRect,
                              showsBorder: false)
                .frame(width: 96, height: 96)
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        } else {
            normalPreviewCard
        }
    }

    private var normalPreviewCard: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Color.accentColor.opacity(0.22),
                                 Color.purple.opacity(0.12),
                                 Color.primary.opacity(0.025)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )

            if let item = normalCursorItem {
                AnimatedCursorView(frames: item.frames,
                                   fps: item.fps ?? 10.0,
                                   displaySize: 58,
                                   frameDelaysMs: item.frameDelaysMs)
                    .frame(width: 74, height: 74)
            } else {
                Image(systemName: "cursorarrow")
                    .font(.system(size: 26, weight: .medium))
                    .foregroundStyle(Color.accentColor)
            }
        }
        .frame(width: 96, height: 96)
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        }
        .shadow(color: Color.black.opacity(0.10), radius: 8, x: 0, y: 3)
    }

    private var applyButton: some View {
        Button {
            toggleApplied()
        } label: {
            HStack(spacing: 5) {
                if isApplying {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: isApplied ? "arrow.uturn.backward" : "cursorarrow.rays")
                }
                Text(isApplied ? "恢复" : "应用")
                    .lineLimit(1)
            }
            .frame(width: 70)
        }
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.capsule)
        .controlSize(.large)
        .disabled(isApplying)
    }

    private var themeMenuActions: LibraryThemeMenuActions {
        LibraryThemeMenuActions(
            rename: { requestMenuAction(.rename) },
            edit: { openWindow(value: themeName) },
            duplicate: { requestMenuAction(.duplicate) },
            export: { requestMenuAction(.export) },
            copyShareLink: workshopPageURL == nil ? nil : { copyWorkshopLink() },
            openInSteam: workshopPageURL == nil ? nil : {
                if let workshopPageURL {
                    ExternalLinkGuard.requestOpen(workshopPageURL,
                                                  preferSteam: SteamService.shared.currentStatus().isAvailable)
                }
            },
            viewAuthorWorks: (contentAuthorSteamID == nil || onOpenAuthorWorkshop == nil) ? nil : {
                if let contentAuthorSteamID {
                    onOpenAuthorWorkshop?(WorkshopAuthorTarget(steamID: contentAuthorSteamID,
                                                                displayName: contentAuthor))
                }
            },
            unsubscribe: { requestMenuAction(.unsubscribe) },
            unpublish: { requestMenuAction(.unpublish) },
            delete: { requestMenuAction(.delete) }
        )
    }

    private var moreMenu: some View {
        LibraryThemeMoreMenu(
            origin: themeOrigin,
            isAuthoredByCurrentUser: isAuthoredWorkshopItem,
            canUseSteam: SteamService.shared.currentStatus().isAvailable,
            authorName: contentAuthor,
            actions: themeMenuActions
        ) {
            Image(systemName: "ellipsis")
                .font(.subheadline)
                .fontWeight(.bold)
                .foregroundStyle(Color.black.opacity(0.78))
                .frame(width: 28, height: 28)
                .background(Circle().fill(Color.white))
        }
        .buttonStyle(.plain)
        .fixedSize()
        .help("更多操作")
    }

    private var toolbarMoreMenu: some View {
        LibraryThemeMoreMenu(
            origin: themeOrigin,
            isAuthoredByCurrentUser: isAuthoredWorkshopItem,
            canUseSteam: SteamService.shared.currentStatus().isAvailable,
            authorName: contentAuthor,
            actions: themeMenuActions
        ) {
            Image(systemName: "ellipsis.circle")
        }
        .menuIndicator(.hidden)
        .accessibilityLabel("更多")
        .help("更多操作")
    }

    private var shareURL: URL? {
        if let workshopPageURL { return workshopPageURL }
        let local = CursorLibraryService.shared.themeURL(named: themeName)
        return FileManager.default.fileExists(atPath: local.path) ? local : nil
    }

    @ViewBuilder
    private var shareToolbarButton: some View {
        if let shareURL {
            ShareLink(item: shareURL) {
                Label("分享", systemImage: "square.and.arrow.up")
            }
            .help("分享")
        } else {
            Button {
            } label: {
                Label("分享", systemImage: "square.and.arrow.up")
            }
            .disabled(true)
            .help("没有可分享的内容")
        }
    }

    private func requestMenuAction(_ action: LibraryThemeMenuAction) {
        NotificationCenter.default.post(
            name: .libraryThemeMenuActionRequested,
            object: nil,
            userInfo: ["themeName": themeName, "action": action.rawValue]
        )
    }

    private func copyWorkshopLink() {
        guard let workshopPageURL else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(workshopPageURL.absoluteString, forType: .string)
    }

    private func toggleApplied() {
        guard !isApplying else { return }
        isApplying = true
        Task {
            if isApplied {
                await SystemCursorInstaller.restoreAllCursorsAsync()
            } else {
                _ = await SystemCursorInstaller.applyThemeAsync(named: themeName)
            }
            await MainActor.run { isApplying = false }
        }
    }

    private func linkButton(_ symbol: String,
                            tint: Color,
                            help: String,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 27, height: 27)
                .background(Circle().fill(tint.opacity(0.12)))
                .overlay(Circle().strokeBorder(tint.opacity(0.13), lineWidth: 1))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
    }

    // MARK: - 数据栏

    @ViewBuilder
    private var statsBar: some View {
        if hasWorkshopData {
            workshopStatsBar
        } else {
            localStatsBar
        }
    }

    private var workshopStatsBar: some View {
        HStack(alignment: .top, spacing: 0) {
            VStack(spacing: 4) {
                Text("评价")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text(remoteItem.map {
                    ($0.votesUp > 0 || $0.votesDown > 0) ? $0.votesUp.formatted() : "—"
                } ?? "—")
                    .font(.system(size: 16, weight: .semibold))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)

            statDivider

            VStack(spacing: 4) {
                Text("订阅")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 2)
                Text(remoteItem.map { $0.subscriptions.formatted() } ?? "—")
                    .font(.system(size: 24, weight: .bold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Spacer(minLength: 2)
            }
            .frame(maxWidth: .infinity)
            .frame(minHeight: 62)

            statDivider

            authorStatView
        }
        .padding(.vertical, 12)
        .background {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.primary.opacity(0.035))
        }
        .padding(.bottom, 10)
    }

    private var authorStatContent: some View {
        VStack(spacing: 4) {
            Text("作者")
                .font(.caption2)
                .foregroundStyle(.secondary)
            if let contentAuthorSteamID, contentAuthorSteamID != 0 {
                SteamAuthorAvatarView(steamID: contentAuthorSteamID, size: 24)
            } else {
                Image(systemName: "person.crop.circle.fill")
                    .font(.system(size: 22))
                    .foregroundStyle(.secondary)
            }
            Text(contentAuthor)
                .font(.system(size: authorNicknameFontSize, weight: .medium))
                .lineLimit(1)
                .minimumScaleFactor(0.45)
                .allowsTightening(true)
                .padding(.horizontal, 2)
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private var authorStatView: some View {
        if let onOpenAuthorWorkshop,
           let contentAuthorSteamID, contentAuthorSteamID != 0 {
            Button {
                onOpenAuthorWorkshop(WorkshopAuthorTarget(steamID: contentAuthorSteamID,
                                                           displayName: contentAuthor))
            } label: {
                authorStatContent
            }
            .buttonStyle(.plain)
            .help("在创意工坊中查看作者的全部作品")
        } else {
            authorStatContent
        }
    }

    private var localStatsBar: some View {
        HStack(alignment: .top, spacing: 0) {
            localStatColumn(label: "状态数", value: "\(cursors.count)")
            statDivider
            localStatColumn(label: "动态", value: "\(animatedCursorCount)")
            statDivider
            localStatColumn(label: "静态", value: "\(max(0, cursors.count - animatedCursorCount))")
        }
        .padding(.vertical, 12)
        .background {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.primary.opacity(0.035))
        }
        .padding(.bottom, 10)
    }

    private func localStatColumn(label: String, value: String) -> some View {
        VStack(spacing: 4) {
            Text(L(label))
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 16, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity)
    }

    private var authorNicknameFontSize: CGFloat {
        switch contentAuthor.count {
        case 0...5:  return 13
        case 6...9:  return 12
        case 10...14: return 10.5
        default:      return 9.5
        }
    }

    private var statDivider: some View {
        Divider()
            .frame(width: 1)
            .frame(maxHeight: .infinity)
            .padding(.horizontal, 4)
    }

    // MARK: - 预览

    private func previewSection(availableWidth: CGFloat) -> some View {
        let count = CursorDetailGridLayout.columnCount(for: availableWidth)
        let columns = Array(repeating: GridItem(.flexible(), spacing: gridSpacing), count: count)

        return VStack(alignment: .leading, spacing: 8) {
            sectionTitle("预览")

            LazyVGrid(columns: columns, spacing: gridSpacing) {
                ForEach(cursors) { item in
                    CursorCardView(
                        item: item,
                        isHovered: hoveredID == item.id,
                        onHoverChanged: { hovering in
                            if hovering {
                                hoveredID = item.id
                                popupRequested = true
                            } else if hoveredID == item.id {
                                popupRequested = false
                            }
                        },
                        cardWidth: detailCardInnerWidth,
                        previewSize: detailPreviewSize
                    )
                    .background(cardPositionBackground(for: item.id))
                }
            }
        }
        .padding(.bottom, 8)
    }

    // MARK: - 标签 / 更新说明 / 介绍

    private var tagsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle("标签")

            WorkshopTagWrapLayout(spacing: 6) {
                ForEach(displayTags.prefix(16), id: \.self) { tag in
                    let tint = tagColor(tag)
                    if let onSearchTag {
                        Button {
                            onSearchTag(tag)
                        } label: {
                            tagChip(tag, tint: tint)
                        }
                        .buttonStyle(.plain)
                        .help(LF("在创意工坊中搜索标签「%@」", tag))
                    } else {
                        tagChip(tag, tint: tint)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 10)
    }

    private func tagChip(_ tag: String, tint: Color) -> some View {
        Text(tag)
            .font(.caption)
            .foregroundStyle(tint)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(Capsule().fill(tint.opacity(0.11)))
            .overlay(Capsule().strokeBorder(tint.opacity(0.18), lineWidth: 1))
    }

    private func tagColor(_ tag: String) -> Color {
        var hash = 0
        for scalar in tag.unicodeScalars {
            hash = (hash &* 31) &+ Int(scalar.value)
        }
        let hue = Double(abs(hash % 360)) / 360.0
        return Color(hue: hue, saturation: 0.56, brightness: 0.92)
    }

    private func updateNotesSection(_ note: String) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            sectionTitle("更新说明")
            Text(note)
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        .padding(.vertical, 10)
    }

    private var descriptionSection: some View {
        VStack(alignment: .leading, spacing: 7) {
            sectionTitle("作品介绍")
            Text(descriptionBody)
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        .padding(.vertical, 10)
    }

    // MARK: - 信息

    @ViewBuilder
    private var infoSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle("信息")

            VStack(spacing: 0) {
                infoRow("作者") {
                    Text(contentAuthor.isEmpty ? "未知" : contentAuthor)
                }

                Divider()

                infoRow("来源") {
                    Text(originLabel)
                }

                if hasWorkshopData {
                    if let category = remoteItem?.category.displayName ?? themeInfo?.category.displayName {
                        Divider()
                        infoRow("类别") { Text(category) }
                    }

                    if let workshopID {
                        Divider()
                        infoRow("作品 ID") {
                            Text(workshopID).textSelection(.enabled)
                        }
                    }

                    Divider()
                    infoRow("发布时间") {
                        Text(WorkshopText.absolute(remoteCreatedAt))
                    }

                    Divider()
                    infoRow("最近更新") {
                        Text(WorkshopText.relative(remoteUpdatedAt))
                    }
                }

                if let itemVersion {
                    Divider()
                    infoRow("项目版本") { Text("v\(itemVersion)") }
                }

                if hasWorkshopData {
                    Divider()
                    infoRow("版权") {
                        if let licenseURL {
                            Link(licenseTitle, destination: licenseURL)
                                .foregroundStyle(Color.accentColor)
                        } else {
                            Text(licenseTitle)
                        }
                    }

                    if let remoteItem, remoteItem.votesUp > 0 || remoteItem.votesDown > 0 {
                        Divider()
                        infoRow("评价") {
                            Text(LF("%u 赞 · %u 踩", remoteItem.votesUp, remoteItem.votesDown))
                        }
                    }

                    if let workshopPageURL {
                        Divider()
                        infoRow("创意工坊页面") {
                            Link("在 Steam 查看", destination: workshopPageURL)
                                .foregroundStyle(Color.accentColor)
                        }
                    }

                    if let authorPageURL {
                        Divider()
                        infoRow("作者主页") {
                            Link("打开", destination: authorPageURL)
                                .foregroundStyle(Color.accentColor)
                        }
                    }

                    if let projectPageURL {
                        Divider()
                        infoRow("作品宣传页") {
                            Link("打开", destination: projectPageURL)
                                .foregroundStyle(Color.accentColor)
                        }
                    }
                } else {
                    Divider()
                    infoRow("版本") { Text("v\(itemVersion ?? "1.0")") }
                }
            }
        }
        .padding(.vertical, 10)
    }

    private func infoRow<Content: View>(_ label: String,
                                        @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 12) {
            Text(L(label))
                .font(.callout)
                .foregroundStyle(.secondary)
            Spacer(minLength: 12)
            content()
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.trailing)
        }
        .padding(.vertical, 8)
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(L(title))
            .font(.title3)
            .fontWeight(.semibold)
    }

    // MARK: - 卡片位置 / 悬浮

    private func cardPositionBackground(for id: String) -> some View {
        GeometryReader { geo in
            Color.clear
                .preference(
                    key: DetailCardPositionKey.self,
                    value: [id: CGPoint(
                        x: geo.frame(in: .named(CoordinateSpaceName.detail)).midX,
                        y: geo.frame(in: .named(CoordinateSpaceName.detail)).midY
                    )]
                )
        }
    }

    private var hoverPopupContent: ExpandedCard? {
        guard let id = hoveredID,
              let cursorItem = cursors.first(where: { $0.id == id }) else { return nil }
        return ExpandedCard(item: cursorItem)
    }

    // MARK: - 加载

    private func loadCursors() async {
        await MainActor.run {
            isLoading = true
            cursors = []
            remoteItem = nil
        }

        let payload = await Task.detached(priority: .userInitiated) {
            let items = CursorLibraryService.shared.loadThemeCursors(named: themeName)
            let info = CursorLibraryService.shared.loadThemeInfo(named: themeName)
            return (items, info)
        }.value

        await MainActor.run {
            cursors = payload.0
            themeInfo = payload.1
            isLoading = false
        }

        guard let rawID = payload.1.workshop?.publishedFileId,
              let id = UInt64(rawID),
              SteamService.shared.currentStatus().isAvailable else { return }
        if let remote = try? await SteamWorkshop.shared.fetchItem(id: id) {
            if Task.isCancelled { return }
            await MainActor.run {
                if themeName == self.themeName { remoteItem = remote }
            }
        }
    }

    private func parseISO8601(_ raw: String?) -> Date? {
        guard let raw, !raw.isEmpty else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: raw) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: raw)
    }

    private func stripRemoteFooter(_ description: String) -> String {
        let lines = description
            .replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n")
        let prefixes = ["作者主页：", "作者主页:", "作品宣传页：", "作品宣传页:",
                        "MousePointer 版本：", "许可证：", "许可证:",
                        "Creator page:", "Item page:", "MousePointer version:", "License:"]
        if let index = lines.firstIndex(where: { raw in
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            return prefixes.contains { line.hasPrefix($0) }
        }) {
            return lines[..<index].joined(separator: "\n")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return description.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - 加载中 / 空状态

    private var loadingView: some View {
        VStack(spacing: 16) {
            ProgressView().scaleEffect(1.2)
            Text("正在加载鼠标指针资源...")
                .foregroundColor(.secondary)
                .font(.callout)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyView: some View {
        VStack(spacing: 16) {
            Image(systemName: "cursorarrow")
                .font(.system(size: 48))
                .foregroundColor(.secondary.opacity(0.5))
            Text("未找到鼠标指针资源")
                .foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Preview

#Preview {
    CursorDetailView(themeName: "示例鼠标指针包", onDismiss: {})
        .frame(width: 380, height: 500)
}
