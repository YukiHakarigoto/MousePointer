//
//  WorkshopBrowserView.swift
//  MousePointer
//
//  库页的「创意工坊」浏览页：浏览 / 搜索 / 订阅 / 下载 / 自动导入。
//
//  ── 分层 ────────────────────────────────────────────────────────────────
//  本文件只做界面与「下载完成后自动导入」的编排：
//  · 所有 Steam 调用都交给 SteamWorkshop（数据层，内部跑在自己的串行队列上）；
//  · 所有文件操作（导入、删除、扫描本地库）都放到 Task.detached；
//  · 主线程只负责状态与动画。
//
//  ── 导入路径 ────────────────────────────────────────────────────────────
//  下载完成后调用 CursorLibraryService.importWorkshopItem(...)，由它负责
//  解压 pointer.poi、落到鼠标指针库、并把作品 ID / 标题 / 作者写进主题元数据
//  （本地主题名固定是「工坊 · <作品ID>」，靠 ID 定位，作者改名也不会失联）。
//  取消订阅与更新分别用 removeWorkshopTheme(publishedFileID:) 清掉本地那份。
//
//  ── 用法（库页工具栏按钮 → sheet）───────────────────────────────────────
//  ```swift
//  .sheet(isPresented: $showWorkshop) {
//      WorkshopBrowserView(
//          onLibraryChanged: { Task { await loadLibrary() } },
//          onClose: { showWorkshop = false }
//      )
//  }
//  ```
//

import SwiftUI
import AppKit

// MARK: - 浏览范围

nonisolated enum WorkshopScope: String, CaseIterable, Identifiable {
    case all
    case subscribed
    case mine

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return L("全部作品")
        case .mine: return L("我的作品")
        case .subscribed: return L("我的订阅")
        }
    }
}

// MARK: - 列表显示模式

/// 列表卡片的三种显示模式。选择持久化在 UserDefaults 里，重启 App 后保持。
nonisolated enum WorkshopListDisplayMode: String, CaseIterable, Identifiable {
    /// 模式 A：有背景封面（Steam 主预览图，自带主色背景）
    case backgroundCover = "backgroundCover"
    /// 模式 B：无背景封面（App 专用透明图）
    case appCover = "appCover"
    /// 模式 C：无背景的 3 个鼠标指针状态
    case cursorStates = "cursorStates"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .backgroundCover: return L("有背景封面")
        case .appCover: return L("无背景封面")
        case .cursorStates: return L("鼠标指针状态")
        }
    }

    var symbol: String {
        switch self {
        case .backgroundCover: return "photo.fill"
        case .appCover: return "photo"
        case .cursorStates: return "square.grid.3x3"
        }
    }
}

// MARK: - 可用性

/// 工坊页的三种形态：正在握手 / 可用 / 不可用（降级界面）
nonisolated enum WorkshopAvailability: Equatable {
    case checking
    case ready
    case unavailable(reason: SteamUnavailableReason, detail: String)
}

// MARK: - 界面层错误

nonisolated enum WorkshopUIFailure: LocalizedError {
    case contentMissing

    var errorDescription: String? {
        switch self {
        case .contentMissing:
            return L("Steam 说这个作品已经下载好了，但作品内容文件缺失，无法导入鼠标指针库。")
        }
    }
}

// MARK: - 本地已导入的工坊主题

/// 鼠标指针库里由工坊导入的一份主题
nonisolated struct WorkshopLocalTheme: Equatable, Sendable {
    /// 本地主题名（「工坊 · <作品ID>」）
    let themeName: String
    /// 展示名（「<标题>-<作者>」，缺失时退回主题名）
    let displayName: String
    /// 本地项目里保存的用户标签，用于线上标签暂时取不到时兜底
    var tags: [String] = []
    /// 项目里是否设置了作者自定义主预览图
    var hasCustomPoster: Bool = false
}

/// 作者作品页的目标作者
nonisolated struct WorkshopAuthorTarget: Identifiable, Sendable {
    let steamID: UInt64
    let displayName: String
    var id: UInt64 { steamID }

    var profileURL: URL? {
        URL(string: "https://steamcommunity.com/profiles/\(steamID)")
    }
}

/// 从库详情等其它页面跳转到创意工坊的待处理请求。
/// WorkshopBrowserView 在启动/切换回工坊时消费它。
@MainActor
enum WorkshopDeepLink {
    static var pendingAuthor: WorkshopAuthorTarget?
    static var pendingTag: String?
    static var pendingPublication: UInt64?
    static let publicationRequested = Notification.Name("MousePointer.showPublishedItem")

    static func openPublication(_ id: UInt64, openWindow: OpenWindowAction) {
        pendingAuthor = nil
        pendingTag = nil
        pendingPublication = id
        AppDelegate.showMainWindow(openWindow: openWindow)
        NotificationCenter.default.post(name: publicationRequested, object: nil)
        DispatchQueue.main.async { AppDelegate.mainWindow?.makeKeyAndOrderFront(nil) }
    }
}

extension WorkshopItem {
    /// 界面上展示的作者名：优先 Steam 昵称，不再用「我」作为当前用户占位。
    var displayAuthorName: String {
        if ownerSteamID != 0,
           let persona = SteamService.shared.personaName(forSteamID: ownerSteamID),
           !persona.isEmpty {
            return persona
        }
        if isPublishedByCurrentUser {
            let currentName = SteamService.shared.currentStatus().steamName
            if !currentName.isEmpty { return currentName }
            return "我"
        }
        if ownerSteamID == 0 { return L("未知") }
        return authorName
    }
}

// MARK: - 浏览页

/// 创意工坊浏览页。既可以直接嵌进详情区，也可以作为 sheet 呈现（传 onClose 会多一个「完成」按钮）。
struct WorkshopBrowserView: View {

    /// 作品被导入鼠标指针库之后回调（库页用它刷新列表）
    var onLibraryChanged: (() -> Void)? = nil
    /// 作为 sheet 呈现时传入
    var onClose: (() -> Void)? = nil

    // 列表
    @State private var availability: WorkshopAvailability = .checking
    @State private var scope: WorkshopScope
    @State private var publicationID: UInt64?
    @State private var scrollTarget: UInt64?

    init(publicationID: UInt64? = nil, onLibraryChanged: (() -> Void)? = nil, onClose: (() -> Void)? = nil) {
        _scope = State(initialValue: publicationID == nil ? .all : .mine)
        _publicationID = State(initialValue: publicationID)
        self.onLibraryChanged = onLibraryChanged
        self.onClose = onClose
    }

    @State private var sort: WorkshopSort = .trend
    @State private var searchText = ""
    @State private var isSearchPresented = false
    /// 显示模式：默认有背景封面，用户选过之后一直记住
    @AppStorage("WorkshopListDisplayMode") private var displayMode: WorkshopListDisplayMode = .backgroundCover
    /// 卡片宽度（pt），用工具栏滑块调整并持久化
    @AppStorage("WorkshopCardWidth") private var cardWidth: Double = 220
    /// 刷新令牌：每次刷新自增，让卡片缩略图重新加载（包括之前失败的图）
    @State private var previewReloadToken = 0
    @State private var items: [WorkshopItem] = []
    @State private var totalMatching: UInt32 = 0
    @State private var nextPage = 1
    @State private var hasMore = false
    @State private var isLoadingFirstPage = false
    @State private var isLoadingMore = false
    @State private var loadError: String?
    /// 每次重新加载自增，用来丢弃过期请求的结果（搜索/排序切换很快时会发生）
    @State private var generation = 0

    // 详情与单项状态
    @State private var selectedItem: WorkshopItem?
    /// 作者作品页（创意工坊内的进入式页面）
    @State private var authorTarget: WorkshopAuthorTarget?
    @State private var authorSort: WorkshopSort = .newest
    @State private var authorReloadToken = 0
    @State private var flagOverrides: [UInt64: WorkshopItemFlags] = [:]
    @State private var phases: [UInt64: WorkshopActionPhase] = [:]
    /// 鼠标指针库里已有的工坊主题（作品 ID → 本地主题），打开时扫一次，导入/删除后刷新
    @State private var localThemes: [UInt64: WorkshopLocalTheme] = [:]

    // 其它
    @State private var toast: Toast?
    /// 待删除的作品（需二次确认，删除不可撤销）
    @State private var pendingDelete: WorkshopItem?
    @State private var pendingUnsubscribe: WorkshopItem?
    @State private var isBulkUpdating = false
    @State private var searchDebounce: Task<Void, Never>?
    /// 当前搜索是否为「点击标签」触发的标签筛选（Steam AddRequiredTag）
    @State private var tagSearchQuery: String?
    /// 创意工坊详情栏宽度；默认最窄，可拖分隔线调宽
    @State private var detailPaneWidth: CGFloat = 300
    @State private var detailDragStartWidth: CGFloat?
    @State private var isDetailCollapsed = true

    /// 卡片尺寸滑块范围（pt）
    static let cardWidthRange: ClosedRange<Double> = 120...240

    /// 网格列宽跟随卡片尺寸滑块
    private var resolvedCardWidth: CGFloat {
        CGFloat(min(Self.cardWidthRange.upperBound,
                    max(Self.cardWidthRange.lowerBound, cardWidth)))
    }

    /// 网格间距保持常规值，不随卡片尺寸放大。
    private var cardGridSpacing: CGFloat { 16 }
    private var cardGridRowSpacing: CGFloat { 18 }

    private var columns: [GridItem] {
        [GridItem(.adaptive(minimum: resolvedCardWidth,
                            maximum: resolvedCardWidth * 1.3),
                 spacing: cardGridSpacing)]
    }

    var body: some View {
        NavigationStack {
            content
                .navigationTitle(authorTarget?.displayName ?? L("创意工坊"))
                .toolbar { toolbarContent }
                .searchable(text: $searchText,
                            isPresented: $isSearchPresented,
                            placement: .toolbar,
                            prompt: "搜索创意工坊作品")
        }
        .frame(minWidth: 700, idealWidth: 1000, minHeight: 520, idealHeight: 700)
        .toast($toast)
        .task {
            await bootstrap()
            consumePendingDeepLink()
        }
        .onDisappear { searchDebounce?.cancel() }
        .onChange(of: searchText) { _, newValue in
            if let current = tagSearchQuery,
               newValue.trimmingCharacters(in: .whitespacesAndNewlines) != current {
                tagSearchQuery = nil
            }
            scheduleSearch()
        }
        .onChange(of: sort) { _, _ in Task { await reload() } }
        .onChange(of: scope) { _, _ in
            publicationID = nil
            Task { await reload() }
        }
        .onChange(of: authorSort) { _, _ in authorReloadToken += 1 }
        .confirmationDialog(
            pendingUnsubscribe.map { LF("取消订阅「%@」？", $0.title) } ?? L("取消订阅？"),
            isPresented: Binding(
                get: { pendingUnsubscribe != nil },
                set: { if !$0 { pendingUnsubscribe = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("取消订阅并删除本地鼠标指针", role: .destructive) {
                if let item = pendingUnsubscribe {
                    Task { await unsubscribe(item) }
                }
                pendingUnsubscribe = nil
            }
            Button("取消", role: .cancel) { pendingUnsubscribe = nil }
        } message: {
            Text("鼠标指针库中由这个作品导入的鼠标指针会一并删除，此操作不可撤销。作品本身不会被作者删掉，重新订阅即可再次下载。")
        }

        // 删除作品：不可撤销，文案要写清楚
        .confirmationDialog(
            pendingDelete.map { LF("从创意工坊下架「%@」？", $0.title.isEmpty ? L("未命名作品") : $0.title) } ?? L("从创意工坊下架此作品？"),
            isPresented: Binding(
                get: { pendingDelete != nil },
                set: { if !$0 { pendingDelete = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("从创意工坊下架", role: .destructive) {
                if let item = pendingDelete { Task { await deleteItem(item) } }
                pendingDelete = nil
            }
            Button("取消", role: .cancel) { pendingDelete = nil }
        } message: {
            Text("这会从 Steam 创意工坊移除该作品，无法撤销。已订阅它的用户也会失去这份内容。")
        }
    }

    // MARK: - 骨架

    @ViewBuilder
    private var content: some View {
        switch availability {
        case .checking:
            connectingView
        case .unavailable(let reason, let detail):
            WorkshopUnavailableView(reason: reason, detail: detail) {
                Task { await bootstrap() }
            }
        case .ready:
            browserBody
        }
    }

    @ViewBuilder
    private var browserBody: some View {
        if let target = authorTarget {
            GeometryReader { geo in
                let dividerWidth: CGFloat = 8
                let minAuthorWidth: CGFloat = 380
                let minDetailWidth: CGFloat = 300
                let maxDetailWidth = min(560, max(minDetailWidth, geo.size.width - minAuthorWidth - dividerWidth))
                let actualDetailWidth = min(max(detailPaneWidth, minDetailWidth), maxDetailWidth)

                HStack(spacing: 0) {
                    WorkshopAuthorWorksView(
                        target: target,
                        displayMode: displayMode,
                        cardWidth: cardWidth,
                        sort: authorSort,
                        reloadToken: authorReloadToken,
                        selectedItemID: selectedItem?.id,
                        onSelect: { item in
                            selectedItem = item
                            isDetailCollapsed = false
                        }
                    )
                    .frame(width: isDetailCollapsed
                           ? geo.size.width
                           : max(0, geo.size.width - actualDetailWidth - dividerWidth))
                    .frame(maxHeight: .infinity)

                    if !isDetailCollapsed {
                        paneDivider(totalWidth: geo.size.width, maxDetailWidth: maxDetailWidth)

                        detailPane
                            .frame(width: actualDetailWidth)
                            .frame(maxHeight: .infinity)
                    }
                }
            }
        } else {
            GeometryReader { geo in
                let dividerWidth: CGFloat = 8
                let minListWidth: CGFloat = 380
                let minDetailWidth: CGFloat = 300
                let maxDetailWidth = min(560, max(minDetailWidth, geo.size.width - minListWidth - dividerWidth))
                let actualDetailWidth = min(max(detailPaneWidth, minDetailWidth), maxDetailWidth)

                HStack(spacing: 0) {
                    listPane
                        .frame(width: isDetailCollapsed
                               ? geo.size.width
                               : max(0, geo.size.width - actualDetailWidth - dividerWidth))
                        .frame(maxHeight: .infinity)

                    if !isDetailCollapsed {
                        paneDivider(totalWidth: geo.size.width, maxDetailWidth: maxDetailWidth)

                        detailPane
                            .frame(width: actualDetailWidth)
                            .frame(maxHeight: .infinity)
                    }
                }
            }
        }
    }

    private func paneDivider(totalWidth: CGFloat, maxDetailWidth: CGFloat) -> some View {
        ZStack {
            Rectangle()
                .fill(Color.primary.opacity(0.12))
                .frame(width: 1)

            Color.clear
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 1)
                        .onChanged { value in
                            if detailDragStartWidth == nil {
                                detailDragStartWidth = detailPaneWidth
                            }
                            let start = detailDragStartWidth ?? detailPaneWidth
                            let proposed = start - value.translation.width
                            detailPaneWidth = min(max(proposed, 300),
                                                  min(560, max(300, totalWidth - 380 - 8)))
                        }
                        .onEnded { _ in
                            detailDragStartWidth = nil
                        }
                )
                .onHover { hovering in
                    if hovering { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
                }
        }
        .frame(width: 8)
    }

    private var connectingView: some View {
        VStack(spacing: 14) {
            ProgressView().controlSize(.large)
            Text("正在连接创意工坊…")
                .font(.callout)
                .foregroundColor(.secondary)
            Text("第一次连接要先和 Steam 握手，可能需要几秒。")
                .font(.caption)
                .foregroundColor(.secondary.opacity(0.6))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        if authorTarget != nil {
            ToolbarItem(placement: .navigation) {
                Button(action: leaveAuthorPage) {
                    Label("返回创意工坊", systemImage: "chevron.left")
                }
                .help("返回创意工坊")
            }
        }

        ToolbarItemGroup {
            if authorTarget == nil {
                Picker("浏览范围", selection: $scope) {
                    ForEach(WorkshopScope.allCases) { item in
                        Text(item.title).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .help("在全部作品与我的订阅之间切换")

                Menu {
                    Picker("排序方式", selection: $sort) {
                        ForEach(WorkshopSort.allCases, id: \.self) { item in
                            Text(item.displayName).tag(item)
                        }
                    }
                    .pickerStyle(.inline)
                } label: {
                    Label("排序", systemImage: "arrow.up.arrow.down")
                }
                .disabled(scope != .all || isSearching)
                .help(sortMenuHelp)
            } else {
                Menu {
                    Picker("排序方式", selection: $authorSort) {
                        ForEach(WorkshopSort.allCases, id: \.self) { option in
                            Text(option.displayName).tag(option)
                        }
                    }
                    .pickerStyle(.inline)
                } label: {
                    Label("排序", systemImage: "arrow.up.arrow.down")
                }
                .help("作者作品排序")
            }

            // 显示模式切换与卡片尺寸滑块放进**同一个**工具栏项：
            // 放在同一个 ToolbarItemGroup 里的独立项会被系统各自装进单独的胶囊，
            // 滑块会看起来和刷新按钮混在一起；合成一个项才能真正"在一起"。
            HStack(spacing: 10) {
                Picker("显示模式", selection: $displayMode) {
                    ForEach(WorkshopListDisplayMode.allCases) { mode in
                        Label(mode.title, systemImage: mode.symbol)
                            .labelStyle(.iconOnly)
                            .tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .help(displayModeHelp)

                Slider(value: $cardWidth, in: Self.cardWidthRange)
                    .frame(width: 110)
                    .controlSize(.small)
                    .help("调整卡片大小")
            }
        }

        if #available(macOS 26.0, *) {
            ToolbarItemGroup(placement: .primaryAction) {
                refreshToolbarButton
            }
            .sharedBackgroundVisibility(.hidden)
        } else {
            ToolbarItemGroup(placement: .primaryAction) {
                refreshToolbarButton
            }
        }

        if selectedItem != nil {
            if #available(macOS 26.0, *) {
                ToolbarItem(placement: .automatic) {
                    collapseDetailToolbarButton
                }
                .sharedBackgroundVisibility(.hidden)
            } else {
                ToolbarItem(placement: .automatic) {
                    collapseDetailToolbarButton
                }
            }
        }

        if let onClose {
            ToolbarItem(placement: .automatic) {
                Button("完成") { onClose() }
            }
        }
    }

    @ViewBuilder
    private var refreshToolbarButton: some View {
        if #available(macOS 26.0, *) {
            refreshToolbarButtonBase
                .buttonStyle(.glass)
        } else {
            refreshToolbarButtonBase
        }
    }

    private var refreshToolbarButtonBase: some View {
        Button(action: refreshCurrentPage) {
            if isLoadingFirstPage {
                ProgressView().scaleEffect(0.7).frame(width: 16, height: 16)
            } else {
                Label("刷新", systemImage: "arrow.clockwise")
            }
        }
        .disabled(isLoadingFirstPage)
        .help("刷新当前列表")
    }

    @ViewBuilder
    private var collapseDetailToolbarButton: some View {
        if #available(macOS 26.0, *) {
            collapseDetailToolbarButtonBase
                .buttonStyle(.glass)
        } else {
            collapseDetailToolbarButtonBase
        }
    }

    private var collapseDetailToolbarButtonBase: some View {
        Button {
            selectedItem = nil
            isDetailCollapsed = true
        } label: {
            Label("收起详情", systemImage: "sidebar.trailing")
        }
        .help("收起右侧作品详情")
    }

    private var sortMenuHelp: String {
        if scope == .mine { return L("我的作品按创建时间倒序（Steam 固定排序）") }
        if scope == .subscribed { return L("我的订阅按订阅时间倒序") }
        if isSearching { return L("搜索时由 Steam 按相关度排序") }
        return L("热门 / 最新 / 订阅最多 / 最近更新 / 好评最多")
    }

    private var displayModeHelp: String {
        switch displayMode {
        case .appCover:
            return L("显示模式：无背景封面（App 专用透明图，衬在卡片背景上）")
        case .backgroundCover:
            return L("显示模式：有背景封面（Steam 线上主预览图，自带主色背景）")
        case .cursorStates:
            return L("显示模式：鼠标指针状态（3 个透明小图，快速看这套鼠标指针长什么样）")
        }
    }

    // MARK: - 列表

    private var listPane: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !updatableItems.isEmpty {
                updateBanner
            }
            headerLine

            ScrollViewReader { proxy in
                ScrollView {
                    listContent
                }
                .scrollContentBackground(.hidden)
                .onChange(of: scrollTarget) { _, target in
                    guard let target else { return }
                    proxy.scrollTo(target, anchor: .center)
                    scrollTarget = nil
                }
            }
        }
    }

    @ViewBuilder
    private var listContent: some View {
        if isLoadingFirstPage, items.isEmpty {
            VStack(spacing: 12) {
                ProgressView()
                Text("正在加载作品…")
                    .font(.callout)
                    .foregroundColor(.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 260)
        } else if let loadError, items.isEmpty {
            inlineError(loadError)
        } else if items.isEmpty {
            emptyState
        } else {
            LazyVGrid(columns: columns, spacing: cardGridRowSpacing) {
                ForEach(items) { item in
                    WorkshopItemCard(
                        item: item,
                        state: state(for: item),
                        phase: phases[item.id] ?? .idle,
                        isSelected: selectedItem?.id == item.id,
                        displayMode: displayMode,
                        cursorSlots: cursorSlots(for: item),
                        reloadToken: previewReloadToken,
                        onSelect: {
                            selectedItem = item
                            isDetailCollapsed = false
                        }
                    )
                    .id(item.id)
                    .onAppear {
                        // 滚到最后一张时预取下一页
                        if item.id == items.last?.id {
                            Task { await loadNextPage() }
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)

            footer
        }
    }

    private var headerLine: some View {
        HStack(spacing: 10) {
            Text(countLine)
                .font(.caption)
                .foregroundColor(.secondary)
            Spacer()
        }
        .padding(.horizontal, 18)
        .padding(.top, 12)
        .padding(.bottom, 8)
    }

    private var countLine: String {
        if isSearching { return LF("「%@」共 %lld 个结果", trimmedSearch, Int64(totalMatching)) }
        if scope == .subscribed {
            return items.isEmpty ? L("还没有订阅作品") : LF("已加载 %lld 个订阅作品", Int64(items.count))
        }
        return LF("共 %lld 个作品", Int64(totalMatching))
    }

    @ViewBuilder
    private var footer: some View {
        if isLoadingMore {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("正在加载更多…")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 18)
        } else if let loadError {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundColor(.orange)
                Text(loadError)
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .lineLimit(2)
                Spacer()
                Button("重试") {
                    // 先清掉错误，否则 loadNextPage 的前置条件会把自己挡住
                    self.loadError = nil
                    Task { await loadNextPage() }
                }
                .buttonStyle(.link)
                .font(.caption)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
        } else if hasMore {
            Button {
                Task { await loadNextPage() }
            } label: {
                Label("加载更多", systemImage: "arrow.down.circle")
            }
            .buttonStyle(.link)
            .font(.callout)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 18)
        } else {
            Text("已经到底了")
                .font(.caption)
                .foregroundColor(.secondary.opacity(0.6))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 18)
        }
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: isSearching ? "magnifyingglass" : "paintbrush.pointed")
                .font(.system(size: 44))
                .foregroundColor(.secondary.opacity(0.35))

            if isSearching {
                Text(LF("没有匹配「%@」的作品", trimmedSearch))
                    .foregroundColor(.secondary)
                Text("换个关键词试试，或者清空搜索框浏览全部作品。")
                    .font(.caption)
                    .foregroundColor(.secondary.opacity(0.6))
            } else if scope == .subscribed {
                Text("还没有订阅任何作品")
                    .foregroundColor(.secondary)
                Text("在「全部作品」里挑一个喜欢的，订阅并下载后会自动导入鼠标指针库。")
                    .font(.caption)
                    .foregroundColor(.secondary.opacity(0.6))
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 320)
            } else {
                Text(emptyStateTitle)
                    .foregroundColor(.secondary)
                Text(emptyStateDetail)
                    .font(.caption)
                    .foregroundColor(.secondary.opacity(0.6))
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 380)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 280)
    }

    /// 空状态文案随范围不同 —— 直接说清"为什么看不到"，避免用户以为坏了
    private var emptyStateTitle: String {
        switch scope {
        case .all: return L("创意工坊还没有作品")
        case .mine: return L("你还没有发布过作品")
        case .subscribed: return L("你还没有订阅任何作品")
        }
    }

    private var emptyStateDetail: String {
        switch scope {
        case .all:
            return L("如果确认已经发布过作品，请切到「我的作品」查看。")
        case .mine:
            return L("在编辑器里打开一套鼠标指针，点右上角「发布至创意工坊」即可。")
        case .subscribed:
            return L("在「全部作品」里挑一套，点右侧「订阅并下载」。")
        }
    }

    private func inlineError(_ message: String) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "wifi.exclamationmark")
                .font(.system(size: 40))
                .foregroundColor(.secondary.opacity(0.35))
            Text("没能加载创意工坊")
                .foregroundColor(.secondary)
            Text(message)
                .font(.caption)
                .foregroundColor(.secondary.opacity(0.7))
                .multilineTextAlignment(.center)
                .frame(maxWidth: 380)
            Button("重试") { Task { await reload() } }
                .controlSize(.large)
        }
        .frame(maxWidth: .infinity, minHeight: 300)
    }

    // MARK: - 有新版本的提示

    private var updatableItems: [WorkshopItem] {
        items.filter { state(for: $0) == .installed(current: false) }
    }

    private var updateBanner: some View {
        HStack(spacing: 12) {
            Image(systemName: "arrow.triangle.2.circlepath")
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(.orange)

            VStack(alignment: .leading, spacing: 2) {
                Text(LF("有 %lld 个已订阅作品可以更新", Int64(updatableItems.count)))
                    .font(.callout)
                    .fontWeight(.medium)
                Text("更新会重新下载，并替换鼠标指针库里的鼠标指针。")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            Spacer(minLength: 8)

            Button(isBulkUpdating ? "更新中…" : "全部更新") {
                Task { await updateAll() }
            }
            .disabled(isBulkUpdating)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background {
            AppCardBackground(cornerRadius: 12, tint: Color.orange.opacity(0.10))
        }
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.orange.opacity(0.25), lineWidth: 1)
        )
        .padding(.horizontal, 16)
        .padding(.top, 12)
    }

    // MARK: - 详情

    @ViewBuilder
    private var detailPane: some View {
        if let item = selectedItem {
            WorkshopItemDetailPane(
                item: item,
                state: state(for: item),
                phase: phases[item.id] ?? .idle,
                localTheme: localThemes[item.id],
                onApply: {
                    guard let theme = localThemes[item.id] else { return }
                    applyWorkshopTheme(theme)
                },
                onRestore: {
                    restoreWorkshopCursors()
                },
                onInstall: { Task { await install(item) } },
                onReimport: { Task { await reimport(item) } },
                onUnsubscribe: { pendingUnsubscribe = item },
                onDelete: { pendingDelete = item },
                onOpenWeb: { openWebPage(item) },
                onOpenAuthor: { openAuthorWorks(for: item) },
                onCopyLink: { copyLink(item) },
                onSearchTag: { tag in searchTag(tag) },
                reloadToken: previewReloadToken
            )
            .id(item.id)
            .background { AppCardBackground(cornerRadius: 0) }
        } else {
            VStack(spacing: 14) {
                Image(systemName: "square.grid.2x2")
                    .font(.system(size: 40))
                    .foregroundColor(.secondary.opacity(0.35))
                Text("选择一个作品查看详情")
                    .foregroundColor(.secondary)
                Text("点右侧的「订阅并下载」，下载完成后会自动导入鼠标指针库。")
                    .font(.caption)
                    .foregroundColor(.secondary.opacity(0.6))
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 260)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background { AppCardBackground(cornerRadius: 0) }
        }
    }

    // MARK: - 状态工具

    private var trimmedSearch: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isSearching: Bool { !trimmedSearch.isEmpty }

    private func state(for item: WorkshopItem) -> WorkshopItemState {
        WorkshopItemState(flags: flagOverrides[item.id] ?? item.flags)
    }

    private func isBusy(_ item: WorkshopItem) -> Bool {
        phases[item.id]?.isBusy ?? false
    }

    // MARK: - 模式 B 的一行小图

    /// 把数据层的网格规格翻译成纯展示数据（卡片只认 `WorkshopCursorSlot`）。
    ///
    /// 副预览图是 3 行 × 6 列的正方形网格图，取靠前的 3 个鼠标指针状态；
    /// 界面按 `unitRect` 只显示其中一格，不做下载与切图。
    /// 拿不到副预览图（老作品没有）时返回空数组，卡片会自动退回模式 A。
    private func cursorSlots(for item: WorkshopItem) -> [WorkshopCursorSlot] {
        guard let grid = item.cursorStateThumbnails(limit: 3),
              grid.rows > 0, grid.columns > 0 else { return [] }
        // 副图是等分正方形网格，所以每格也是正方形
        let cellWidth = 1.0 / CGFloat(grid.columns)
        let cellHeight = 1.0 / CGFloat(grid.rows)
        let aspect = cellWidth / cellHeight
        let imageURL = grid.sourceURL
        return grid.indices.map { index in
            WorkshopCursorSlot(id: index,
                               sourceURL: imageURL,
                               unitRect: grid.unitRect(for: index),
                               aspect: aspect)
        }
    }

    // MARK: - 加载

    private func consumePendingDeepLink() {
        if let author = WorkshopDeepLink.pendingAuthor {
            WorkshopDeepLink.pendingAuthor = nil
            WorkshopDeepLink.pendingTag = nil
            selectedItem = nil
            isDetailCollapsed = true
            isSearchPresented = false
            authorTarget = author
        } else if let tag = WorkshopDeepLink.pendingTag {
            WorkshopDeepLink.pendingTag = nil
            authorTarget = nil
            selectedItem = nil
            isDetailCollapsed = true
            scope = .all
            tagSearchQuery = tag
            isSearchPresented = true
            if searchText == tag {
                Task { await reload() }
            } else {
                searchText = tag
            }
        }
    }

    private func bootstrap() async {
        availability = .checking
        if SteamService.shared.currentStatus().isInitialized {
            availability = .ready
            await reload()
            return
        }
        // 还没初始化：先握手一次（dlopen + InitSafe 都在 SteamWorkshop 自己的队列上跑）
        do {
            try await SteamWorkshop.shared.prepare()
            availability = .ready
            await reload()
        } catch {
            let status = SteamService.shared.currentStatus()
            availability = .unavailable(reason: status.unavailableReason,
                                        detail: WorkshopText.readable(error))
        }
    }

    private func reload() async {
        guard availability == .ready else { return }
        generation += 1
        previewReloadToken += 1
        let token = generation
        isLoadingFirstPage = true
        isLoadingMore = false
        loadError = nil
        do {
            let page = try await fetchPage(1)
            guard token == generation else { return }
            apply(page)
            if scope == .mine, let id = publicationID {
                // 刚创建的作品可能还没进入列表，更新的旧作品也可能在后续分页。
                let target = try await page.publishedItem(id: id) { try await SteamWorkshop.shared.fetchItem(id: $0) }
                guard token == generation, scope == .mine, publicationID == id, !Task.isCancelled else { return }
                if !items.contains(where: { $0.id == id }) {
                    items.insert(target, at: 0)
                    totalMatching = max(totalMatching, UInt32(items.count))
                }
                publicationID = nil
                selectedItem = target
                isDetailCollapsed = false
                scrollTarget = id
            }
            isLoadingFirstPage = false
        } catch {
            guard token == generation else { return }
            isLoadingFirstPage = false
            handleLoadFailure(error)
        }
    }

    private func loadNextPage() async {
        guard availability == .ready,
              hasMore,
              !isLoadingFirstPage,
              !isLoadingMore,
              loadError == nil else { return }
        let token = generation
        isLoadingMore = true
        do {
            let page = try await fetchPage(nextPage)
            guard token == generation else { return }
            append(page)
            isLoadingMore = false
        } catch {
            guard token == generation else { return }
            isLoadingMore = false
            loadError = WorkshopText.readable(error)
        }
    }

    private func fetchPage(_ index: Int) async throws -> WorkshopPage {
        switch scope {
        case .all:
            return try await SteamWorkshop.shared.listItems(
                page: index,
                sort: sort,
                searchText: tagSearchQuery == nil && isSearching ? trimmedSearch : nil,
                tag: tagSearchQuery
            )
        case .mine:
            return try await SteamWorkshop.shared.myPublishedItems(page: index)
        case .subscribed:
            return try await SteamWorkshop.shared.mySubscriptions(page: index)
        }
    }

    private func apply(_ page: WorkshopPage) {
        items = page.items
        totalMatching = page.totalMatching
        hasMore = page.hasMore
        nextPage = page.page + 1
        // 重新加载后同步选中项：还在列表里就换成最新数据（预览图/标题等），
        // 不在了就收起详情。否则详情页会一直显示刷新前的旧数据。
        if let selected = selectedItem {
            selectedItem = items.first(where: { $0.id == selected.id })
        }
        Task {
            await syncWorkshopMetadata(for: page.items)
            await refreshLocalThemes()
        }
    }

    /// 把最新的线上标题与作者同步到本地工坊主题（目录名会跟着改）
    private func syncWorkshopMetadata(for items: [WorkshopItem]) async {
        await Task.detached(priority: .utility) {
            let service = CursorLibraryService.shared
            for item in items {
                let author = SteamService.shared.personaName(forSteamID: item.ownerSteamID)
                _ = service.syncWorkshopTheme(
                    publishedFileID: item.id,
                    title: item.title,
                    authorName: author,
                    remoteUpdatedAt: item.updatedAt.map { ISO8601DateFormatter().string(from: $0) }
                )
            }
        }.value
    }

    private func append(_ page: WorkshopPage) {
        let known = Set(items.map(\.id))
        items.append(contentsOf: page.items.filter { !known.contains($0.id) })
        totalMatching = page.totalMatching
        hasMore = page.hasMore
        nextPage = page.page + 1
    }

    private func handleLoadFailure(_ error: Error) {
        AppLog.error(AppLog.steam, "创意工坊列表加载失败", error: error)
        // Steam 中途退出：回到降级界面，别让用户以为界面坏了
        if let workshopError = error as? SteamWorkshopError,
           case .steamUnavailable(let reason) = workshopError {
            availability = .unavailable(reason: reason, detail: WorkshopText.readable(error))
            return
        }
        loadError = WorkshopText.readable(error)
    }

    private func scheduleSearch() {
        searchDebounce?.cancel()
        let keyword = trimmedSearch
        searchDebounce = Task {
            try? await Task.sleep(for: .milliseconds(420))
            guard !Task.isCancelled, keyword == trimmedSearch else { return }
            await reload()
        }
    }

    // MARK: - 本地鼠标指针库里的工坊主题

    /// 扫一遍鼠标指针库，找出由工坊导入的主题。
    ///
    /// 只在主线程之外调用：一次目录遍历 + 每个文件夹主题读一个小 JSON。
    /// 跳过 zip / poi 主题 —— 读它们的元数据会触发解压，代价太高；
    /// 工坊导入的结果固定是文件夹格式（见 CursorLibraryService.importWorkshopItem）。
    private nonisolated static func scanLocalWorkshopThemes() -> [UInt64: WorkshopLocalTheme] {
        let service = CursorLibraryService.shared
        var result: [UInt64: WorkshopLocalTheme] = [:]
        for name in service.listThemes() {
            guard service.themeFormat(named: name) == .folder else { continue }
            guard let raw = service.loadThemeInfo(named: name).workshop?.publishedFileId,
                  let id = UInt64(raw) else { continue }
            let info = service.loadThemeInfo(named: name)
            result[id] = WorkshopLocalTheme(themeName: name,
                                            displayName: service.workshopDisplayName(forTheme: name),
                                            tags: info.tags,
                                            hasCustomPoster: info.workshop?.customPosterFile != nil)
        }
        return result
    }

    private func refreshLocalThemes() async {
        let scanned = await Task.detached(priority: .utility) {
            Self.scanLocalWorkshopThemes()
        }.value
        localThemes = scanned
    }

    // MARK: - 订阅 / 下载 / 导入

    /// 订阅（如需要）→ 下载 → 导入鼠标指针库。失败抛出可读错误，调用方负责提示。
    @discardableResult
    private func downloadAndImport(_ item: WorkshopItem) async throws -> WorkshopLocalTheme {
        do {
            let flags = flagOverrides[item.id] ?? item.flags
            // 本地已经有内容（可更新）：导入前要先清掉旧的那份，
            // importWorkshopItem 对同一个作品只会返回已有主题，不会覆盖内容
            let needsReplace = flags.contains(.installed)
            phases[item.id] = flags.isSubscribed ? .downloading(fraction: nil) : .subscribing

            // 进度回调跑在 Steam 的串行队列上，用中转盒子接住，主线程定时取
            let relay = WorkshopProgressRelay()
            let polling = Task { @MainActor in
                while !Task.isCancelled {
                    if let progress = relay.latest {
                        phases[item.id] = .downloading(fraction: progress.fraction)
                    }
                    try? await Task.sleep(for: .milliseconds(180))
                }
            }
            defer { polling.cancel() }

            let install = try await SteamWorkshop.shared.download(id: item.id, timeout: 900) { progress in
                relay.update(progress)
            }
            polling.cancel()

            phases[item.id] = .importing
            let local = try await importIntoLibrary(install: install,
                                                    item: item,
                                                    replacingExisting: needsReplace)

            if let fresh = try? await SteamWorkshop.shared.itemFlags(id: item.id) {
                flagOverrides[item.id] = fresh
            }
            phases[item.id] = .idle
            await refreshLocalThemes()
            return local
        } catch {
            phases[item.id] = .idle
            throw error
        }
    }

    private func install(_ item: WorkshopItem) async {
        guard !isBusy(item) else { return }
        do {
            let local = try await downloadAndImport(item)
            toast = .success(LF("已导入「%@」", local.displayName),
                             detail: LF("「%@」已经出现在鼠标指针库里", item.title))
            onLibraryChanged?()
        } catch is CancellationError {
            phases[item.id] = .idle
        } catch {
            AppLog.error(AppLog.steam, "工坊作品下载或导入失败 \(item.id)", error: error)
            let message = WorkshopText.readable(error)
            phases[item.id] = .failed(message)
            toast = .failure(LF("「%@」没能完成", item.title), detail: message)
        }
    }

    /// 内容已经在本地（比如主题被删了）：不重新下载，直接再导入一次
    private func reimport(_ item: WorkshopItem) async {
        guard !isBusy(item) else { return }
        do {
            guard let install = try await SteamWorkshop.shared.installInfo(id: item.id),
                  install.hasContent else {
                // 本地没有内容了，退回完整的下载流程
                await install(item)
                return
            }
            phases[item.id] = .importing
            let local = try await importIntoLibrary(install: install,
                                                    item: item,
                                                    replacingExisting: false)
            phases[item.id] = .idle
            await refreshLocalThemes()
            toast = .success(LF("已导入「%@」", local.displayName), detail: LF("来自创意工坊的「%@」", item.title))
            onLibraryChanged?()
        } catch is CancellationError {
            phases[item.id] = .idle
        } catch {
            AppLog.error(AppLog.steam, "工坊作品重新导入失败 \(item.id)", error: error)
            let message = WorkshopText.readable(error)
            phases[item.id] = .failed(message)
            toast = .failure("导入失败", detail: message)
        }
    }

    /// 走 CursorLibraryService 的工坊导入通道（解压 pointer.poi、落库、写工坊元数据）
    private func importIntoLibrary(install: WorkshopInstall,
                                   item: WorkshopItem,
                                   replacingExisting: Bool) async throws -> WorkshopLocalTheme {
        guard let contentURL = install.contentURL else {
            throw WorkshopUIFailure.contentMissing
        }
        let id = item.id
        let title = item.title
        let ownerSteamID = item.ownerSteamID

        let outcome = await Task.detached(priority: .userInitiated) { () -> Result<WorkshopLocalTheme, Error> in
            let service = CursorLibraryService.shared
            do {
                if replacingExisting {
                    _ = try? service.removeWorkshopTheme(publishedFileID: id)
                }
                // 作者昵称不在 SteamUGCDetails_t 里，用 ISteamFriends 反查；
                // 查不到就留空，避免展示里出现一串 SteamID
                let authorName = SteamService.shared.personaName(forSteamID: ownerSteamID)
                let themeName = try service.importWorkshopItem(publishedFileID: id,
                                                               title: title,
                                                               ownerSteamID: ownerSteamID,
                                                               authorName: authorName,
                                                               contentURL: contentURL)
                return .success(WorkshopLocalTheme(themeName: themeName,
                                                   displayName: service.workshopDisplayName(forTheme: themeName),
                                                   tags: item.tags,
                                                   hasCustomPoster: false))
            } catch {
                return .failure(error)
            }
        }.value

        return try outcome.get()
    }

    // MARK: - 从创意工坊下架作品

    /// 永久删除自己发布的作品。不可撤销，调用前已二次确认。
    private func deleteItem(_ item: WorkshopItem) async {
        do {
            try await SteamWorkshop.shared.deleteItem(id: item.id)
            // 本地已导入的那份也一并清掉，避免留下一个指向不存在作品的条目
            _ = try? CursorLibraryService.shared.removeWorkshopTheme(publishedFileID: item.id)
            toast = .success(LF("已删除「%@」", item.title.isEmpty ? L("未命名作品") : item.title),
                             detail: L("该作品已从创意工坊移除"))
            await reload()
        } catch {
            AppLog.error(AppLog.steam, "从创意工坊下架作品失败 \(item.id)", error: error)
            toast = .failure("删除失败", detail: WorkshopText.readable(error))
        }
    }

    // MARK: - 取消订阅

    private func unsubscribe(_ item: WorkshopItem) async {
        guard !isBusy(item) else { return }
        phases[item.id] = .unsubscribing
        do {
            try await SteamWorkshop.shared.unsubscribe(id: item.id)

            // 同时删掉本地由它导入的主题
            let id = item.id
            let removed = await Task.detached(priority: .userInitiated) { () -> Bool in
                do {
                    return try CursorLibraryService.shared.removeWorkshopTheme(publishedFileID: id)
                } catch {
                    AppLog.error(AppLog.library, "删除工坊导入的鼠标指针失败 \(id)", error: error)
                    return false
                }
            }.value

            flagOverrides[item.id] = WorkshopItemFlags(rawValue: 0)
            phases[item.id] = .idle
            if scope == .subscribed {
                items.removeAll { $0.id == item.id }
            }
            await refreshLocalThemes()

            toast = .success(LF("已取消订阅「%@」", item.title),
                             detail: L(removed ? "本地鼠标指针已一并删除" : "本地没有找到对应的鼠标指针"))
            onLibraryChanged?()
        } catch {
            AppLog.error(AppLog.steam, "取消订阅失败 \(item.id)", error: error)
            phases[item.id] = .failed(WorkshopText.readable(error))
            toast = .failure("取消订阅失败", detail: WorkshopText.readable(error))
        }
    }

    // MARK: - 全部更新

    private func updateAll() async {
        guard !isBulkUpdating else { return }
        isBulkUpdating = true
        defer { isBulkUpdating = false }

        let targets = updatableItems
        var succeeded = 0
        var failures: [String] = []
        for item in targets {
            do {
                try await downloadAndImport(item)
                succeeded += 1
            } catch is CancellationError {
                break
            } catch {
                AppLog.error(AppLog.steam, "批量更新失败 \(item.id)", error: error)
                phases[item.id] = .failed(WorkshopText.readable(error))
                failures.append(item.title)
            }
        }

        if succeeded > 0 { onLibraryChanged?() }
        if failures.isEmpty {
            toast = .success(LF("已更新 %lld 个作品", succeeded))
        } else {
            toast = .failure(LF("更新完成，%lld 个失败", failures.count),
                             detail: failures.joined(separator: AppLanguage.current.isChinese ? "、" : ", "))
        }
    }

    // MARK: - 外部链接

    /// 把已导入到库里的工坊主题应用到系统鼠标指针。
    private func applyWorkshopTheme(_ localTheme: WorkshopLocalTheme) {
        Task {
            let result = await SystemCursorInstaller.applyThemeAsync(named: localTheme.themeName)
            await MainActor.run {
                if result.success > 0 && result.failure == 0 {
                    if result.unmapped.isEmpty {
                        toast = .success(LF("已应用「%@」", localTheme.themeName),
                                         detail: LF("%lld 个鼠标指针状态已生效", result.success))
                    } else {
                        toast = .success(LF("已应用「%@」", localTheme.themeName),
                                         detail: LF("未映射到 macOS：%@", result.unmapped.joined(separator: AppLanguage.current.isChinese ? "、" : ", ")))
                    }
                } else if result.success > 0 {
                    toast = .info(L("应用完成"),
                                  detail: LF("%lld 个成功，%lld 个失败", result.success, result.failure))
                } else {
                    toast = .failure(L("应用失败"), detail: L("没有可映射到 macOS 的鼠标指针状态"))
                }
            }
        }
    }

    private func restoreWorkshopCursors() {
        Task {
            await SystemCursorInstaller.restoreAllCursorsAsync()
            await MainActor.run {
                toast = .info("已恢复系统默认鼠标指针")
            }
        }
    }

    private func openWebPage(_ item: WorkshopItem) {
        ExternalLinkGuard.requestOpen(item.webPageURL)
    }

    private func openAuthorWorks(for item: WorkshopItem) {
        guard item.ownerSteamID != 0 else { return }
        isSearchPresented = false
        // SteamUGCDetails_t 里没有作者昵称，优先用 ISteamFriends 反查
        let persona = SteamService.shared.personaName(forSteamID: item.ownerSteamID)
        authorTarget = WorkshopAuthorTarget(
            steamID: item.ownerSteamID,
            displayName: persona?.isEmpty == false ? persona! : item.displayAuthorName
        )
    }

    private func refreshCurrentPage() {
        if authorTarget != nil {
            authorReloadToken += 1
        } else {
            Task { await reload() }
        }
    }

    private func leaveAuthorPage() {
        authorTarget = nil
        selectedItem = nil
        isDetailCollapsed = true
    }

    private func searchTag(_ tag: String) {
        let keyword = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty else { return }
        scope = .all
        tagSearchQuery = keyword
        isSearchPresented = true
        if searchText == keyword {
            Task { await reload() }
        } else {
            searchText = keyword
        }
    }

    private func copyLink(_ item: WorkshopItem) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(item.webPageURL.absoluteString, forType: .string)
        toast = .info("已复制分享链接")
    }
}

// MARK: - 作品详情

private struct WorkshopItemDetailPane: View {
    let item: WorkshopItem
    let state: WorkshopItemState
    let phase: WorkshopActionPhase
    /// 鼠标指针库里已有的对应主题
    let localTheme: WorkshopLocalTheme?
    /// 已安装/已导入时，把本地主题应用到系统鼠标指针
    var onApply: (() -> Void)? = nil
    /// 已应用当前主题时，恢复系统鼠标指针
    var onRestore: (() -> Void)? = nil
    let onInstall: () -> Void
    let onReimport: () -> Void
    let onUnsubscribe: () -> Void
    /// 永久删除自己发布的作品
    var onDelete: (() -> Void)? = nil
    let onOpenWeb: () -> Void
    let onOpenAuthor: () -> Void
    let onCopyLink: () -> Void
    /// 点击标签后直接在工坊页搜索该标签
    var onSearchTag: ((String) -> Void)? = nil
    /// 刷新令牌：让详情页缩略图跟随「刷新」重新加载
    var reloadToken: Int = 0

    @State private var isDescriptionExpanded = false
    @State private var previewImage: WorkshopPreview?
    @State private var previewScrollIndex = 0
    @AppStorage("AppliedThemeName") private var appliedThemeName = ""
    @Environment(\.colorScheme) private var colorScheme

    // MARK: - 数据

    private var displayTitle: String {
        item.title.isEmpty ? "未命名作品" : item.title
    }

    private var plainDescription: String {
        WorkshopText.plainText(from: descriptionBody)
    }

    /// 去掉发布时追加在描述末尾的作者链接 / 版本 / 许可证，
    /// 这些元信息已经挪到数据栏和「信息」区，作品介绍里只保留正文。
    private var descriptionBody: String {
        let lines = item.description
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
        return item.description.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var userTags: [String] {
        var merged = item.tags
        merged.append(contentsOf: localTheme?.tags ?? [])
        if let kvTags = item.keyValueTags["tags"], !kvTags.isEmpty {
            merged.append(contentsOf: kvTags.split(separator: ",").map(String.init))
        }
        return ThemeCategory.userTags(from: merged)
    }

    private var hasVotes: Bool {
        item.votesUp > 0 || item.votesDown > 0
    }

    private var voteValue: String {
        hasVotes ? item.votesUp.formatted() : "—"
    }

    private var voteLabel: String {
        hasVotes ? "赞" : "评价"
    }

    private var descriptionNeedsToggle: Bool {
        plainDescription.count > 260
    }

    private var remoteFooter: WorkshopRemoteFooter {
        WorkshopRemoteFooter.parse(item.description)
    }

    private var licenseTitle: String {
        remoteFooter.licenseTitle ?? ThemeLicense.allRightsReserved.title
    }

    private var itemVersion: String? {
        let value = item.keyValueTags["version"]?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let value, !value.isEmpty { return value }
        return remoteFooter.version
    }

    private var displayPreviews: [WorkshopPreview] {
        item.additionalPreviews.filter { preview in
            let name = preview.originalFileName.lowercased()
            // 只过滤掉生成的两张正方形封面图（主封面 / App 透明封面）；
            // 两张状态总览图（Steam 画廊总览、App 状态总览）保留展示。
            return name != WorkshopPreviewFiles.appCover.lowercased()
                && name != "preview.png"
        }
    }

    private var updateNote: String? {
        let value = item.keyValueTags["changenote"]?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let value, !value.isEmpty else { return nil }
        return value
    }

    private var adaptiveBackground: Color {
        colorScheme == .dark ? .white : Color(white: 0.9)
    }

    // MARK: - 页面

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                headerSection
                statsBar
                if !displayPreviews.isEmpty {
                    previewsSection
                }
                if !userTags.isEmpty {
                    tagsSection
                }
                if let updateNote {
                    updateNotesSection(updateNote)
                }
                if !plainDescription.isEmpty {
                    descriptionSection
                }
                infoSection
                Spacer(minLength: 24)
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)
            .padding(.bottom, 20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollContentBackground(.hidden)
        .sheet(item: $previewImage) { preview in
            WorkshopImagePreviewSheet(preview: preview)
        }
    }

    // MARK: - App Store 风格头部

    private var headerSection: some View {
        HStack(alignment: .top, spacing: 14) {
            coverIcon

            VStack(alignment: .leading, spacing: 8) {
                Text(displayTitle)
                    .font(.system(size: 23, weight: .bold))
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)

                // 创意工坊详情始终保留链接行：Steam 页面按钮一定存在。
                headerLinks

                HStack(spacing: 8) {
                    primaryButton

                    Menu {
                        Button {
                            onCopyLink()
                        } label: {
                            Label("复制分享链接", systemImage: "link")
                        }

                        Button {
                            onOpenWeb()
                        } label: {
                            if canUseSteam {
                                Label("在 Steam 中打开", systemImage: "gamecontroller.fill")
                            } else {
                                Label("在浏览器中打开", systemImage: "safari")
                            }
                        }

                        if isSubscribed {
                            Divider()
                            Button("取消订阅", role: .destructive) {
                                onUnsubscribe()
                            }
                        }

                        if let onDelete, item.isPublishedByCurrentUser {
                            Divider()
                            Button("从创意工坊下架此作品", role: .destructive) {
                                onDelete()
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.subheadline)
                            .fontWeight(.bold)
                            .foregroundStyle(Color.black.opacity(0.78))
                            .frame(width: 28, height: 28)
                            .background(Circle().fill(adaptiveBackground))
                    }
                    .buttonStyle(.plain)
                    .fixedSize()
                    .help("更多操作")

                }
                .padding(.top, 1)

                if let fraction = phase.fraction, phase.isBusy {
                    ProgressView(value: fraction)
                        .progressViewStyle(.linear)
                        .frame(maxWidth: 220)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.bottom, 10)
    }

    private var headerLinks: some View {
        HStack(spacing: 6) {
            if let authorURL = remoteFooter.authorURL {
                Link(destination: authorURL) {
                    headerLinkIcon("safari", tint: .orange)
                }
                .buttonStyle(.plain)
                .help("打开作者主页")
            }

            if let projectURL = remoteFooter.projectURL {
                Link(destination: projectURL) {
                    headerLinkIcon("play.rectangle.fill", tint: .green)
                }
                .buttonStyle(.plain)
                .help("打开作品宣传页")
            }

            Button(action: onOpenWeb) {
                headerLinkIcon("gamecontroller.fill", tint: .blue)
            }
            .buttonStyle(.plain)
            .help("在 Steam 中打开创意工坊页面")
        }
    }

    private func headerLinkIcon(_ symbol: String, tint: Color) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: 27, height: 27)
            .background(Circle().fill(tint.opacity(0.12)))
            .overlay(Circle().strokeBorder(tint.opacity(0.13), lineWidth: 1))
    }

    private var isCustomCover: Bool {
        WorkshopCoverLayout.isCustomCover(
            keyValue: item.keyValueTags[WorkshopCoverLayout.keyValueKey],
            hasLocalCustomPoster: localTheme?.hasCustomPoster ?? false
        )
    }

    private var coverIcon: some View {
        WorkshopThumbnail(url: item.previewURL,
                          cornerRadius: 22,
                          contentAspect: 1.0,
                          imageContentMode: .fill,
                          cropRect: isCustomCover ? nil : WorkshopCoverLayout.generatedHeroRect,
                          showsBorder: false,
                          reloadToken: reloadToken)
            .frame(width: 96, height: 96)
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    // MARK: - 主操作

    private var isLocalThemeApplied: Bool {
        guard let localTheme else { return false }
        return !appliedThemeName.isEmpty && appliedThemeName == localTheme.themeName
    }

    private var isPrimaryEnabled: Bool {
        if phase.isBusy { return false }
        switch state {
        case .installed(let current):
            if current {
                if localTheme == nil { return true }
                return isLocalThemeApplied ? onRestore != nil : onApply != nil
            }
            return true
        default:
            return true
        }
    }

    private var primaryTitle: String {
        if phase.isBusy { return phase.statusText ?? L("处理中…") }
        switch state {
        case .notSubscribed: return L("订阅")
        case .subscribedNotDownloaded: return L("下载")
        case .downloading: return L("下载中…")
        case .installed(let current):
            if current {
                if localTheme == nil { return L("导入到鼠标指针库") }
                return isLocalThemeApplied ? L("恢复") : L("应用")
            }
            return L("更新")
        }
    }

    private var primarySymbol: String {
        switch state {
        case .notSubscribed, .subscribedNotDownloaded, .downloading:
            return "arrow.down.circle"
        case .installed(let current):
            if current {
                if localTheme == nil { return "square.and.arrow.down" }
                return isLocalThemeApplied ? "arrow.uturn.backward" : "cursorarrow.rays"
            }
            return "arrow.triangle.2.circlepath"
        }
    }

    private var primaryButtonWidth: CGFloat {
        if phase.isBusy { return 132 }
        switch primaryTitle.count {
        case 0...2: return 58
        case 3...4: return 78
        default: return 112
        }
    }

    private var primaryButton: some View {
        Button(action: performPrimary) {
            HStack(spacing: 5) {
                if phase.isBusy {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: primarySymbol)
                }
                Text(primaryTitle)
                    .lineLimit(1)
            }
            .frame(width: primaryButtonWidth)
        }
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.capsule)
        .controlSize(.large)
        .disabled(!isPrimaryEnabled)
    }

    private func performPrimary() {
        switch state {
        case .installed(let current) where current:
            if localTheme == nil {
                onReimport()
            } else if isLocalThemeApplied {
                onRestore?()
            } else {
                onApply?()
            }
        default:
            onInstall()
        }
    }

    private var canUseSteam: Bool {
        SteamService.shared.currentStatus().isAvailable
    }

    private var isSubscribed: Bool {
        switch state {
        case .notSubscribed: return false
        default: return true
        }
    }

    // MARK: - 数据栏

    private var statsBar: some View {
        HStack(alignment: .top, spacing: 0) {
            statColumn(label: voteLabel, value: voteValue)
            statDivider
            subscriptionStatColumn
            statDivider
            authorStatColumn
        }
        .padding(.vertical, 12)
        .background {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.primary.opacity(0.035))
        }
        .padding(.bottom, 10)
    }

    private func statColumn(label: String, value: String) -> some View {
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

    private var subscriptionStatColumn: some View {
        VStack(spacing: 4) {
            Text("订阅")
                .font(.caption2)
                .foregroundStyle(.secondary)

            Spacer(minLength: 2)

            Text(item.subscriptions.formatted())
                .font(.system(size: 24, weight: .bold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)

            Spacer(minLength: 2)
        }
        .frame(maxWidth: .infinity)
        .frame(minHeight: 62)
    }

    private var authorNicknameFontSize: CGFloat {
        switch item.displayAuthorName.count {
        case 0...5:  return 13
        case 6...9:  return 12
        case 10...14: return 10.5
        default:      return 9.5
        }
    }

    private var authorStatColumn: some View {
        Button(action: onOpenAuthor) {
            VStack(spacing: 4) {
                Text("作者")
                    .font(.caption2)
                    .foregroundStyle(.secondary)

                SteamAuthorAvatarView(steamID: item.ownerSteamID, size: 24)

                Text(item.displayAuthorName)
                    .font(.system(size: authorNicknameFontSize, weight: .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.45)
                    .allowsTightening(true)
                    .truncationMode(.tail)
                    .padding(.horizontal, 2)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(item.ownerSteamID == 0)
        .help("查看作者的全部作品")
    }

    private var statDivider: some View {
        Divider()
            .frame(width: 1)
            .frame(maxHeight: .infinity)
            .padding(.horizontal, 4)
    }

    // MARK: - 大图预览

    private var previewsSection: some View {
        ScrollViewReader { proxy in
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    sectionTitle("预览")
                    Spacer()

                    Button {
                        scrollPreview(by: -1, proxy: proxy)
                    } label: {
                        Image(systemName: "chevron.left")
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.circle)
                    .controlSize(.small)
                    .disabled(previewScrollIndex <= 0)

                    Button {
                        scrollPreview(by: 1, proxy: proxy)
                    } label: {
                        Image(systemName: "chevron.right")
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.circle)
                    .controlSize(.small)
                    .disabled(previewScrollIndex >= displayPreviews.count - 1)
                }

                ScrollView(.horizontal, showsIndicators: true) {
                    HStack(spacing: 12) {
                        ForEach(displayPreviews) { preview in
                            previewCard(preview)
                                .id(preview.id)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
            .padding(.bottom, 8)
        }
    }

    private func scrollPreview(by delta: Int, proxy: ScrollViewProxy) {
        guard !displayPreviews.isEmpty else { return }
        let next = min(max(previewScrollIndex + delta, 0),
                       displayPreviews.count - 1)
        previewScrollIndex = next
        withAnimation(.easeInOut(duration: 0.2)) {
            proxy.scrollTo(displayPreviews[next].id, anchor: .center)
        }
    }

    private func previewCard(_ preview: WorkshopPreview) -> some View {
        Button {
            if preview.imageURL != nil {
                previewImage = preview
            } else {
                openPreview(preview)
            }
        } label: {
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color.primary.opacity(0.07),
                                     Color.accentColor.opacity(0.08)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )

                if let imageURL = preview.imageURL {
                    WorkshopThumbnail(url: imageURL,
                                      cornerRadius: 14,
                                      contentAspect: 1.6,
                                      imageContentMode: .fit,
                                      showsBorder: false,
                                      reloadToken: reloadToken)
                        .padding(6)
                } else {
                    VStack(spacing: 7) {
                        Image(systemName: preview.type == .youTubeVideo
                              ? "play.rectangle.fill" : "cube.fill")
                            .font(.system(size: 26, weight: .medium))
                            .foregroundStyle(.secondary)
                        Text(L(preview.type == .youTubeVideo ? "视频" : "模型"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .frame(width: 250, height: 156)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(preview.imageURL != nil ? "点击预览大图" : "在浏览器中打开")
    }

    private func openPreview(_ preview: WorkshopPreview) {
        if let external = preview.externalURL {
            ExternalLinkGuard.requestOpen(external)
        } else if let imageURL = preview.imageURL {
            ExternalLinkGuard.requestOpen(imageURL)
        }
    }

    // MARK: - 来源 / 描述 / 标签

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
            Text(plainDescription)
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineSpacing(3)
                .lineLimit(isDescriptionExpanded ? nil : 7)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)

            if descriptionNeedsToggle {
                Button(isDescriptionExpanded ? "收起" : "更多") {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        isDescriptionExpanded.toggle()
                    }
                }
                .buttonStyle(.link)
                .font(.caption)
            }
        }
        .padding(.vertical, 10)
    }

    private var tagsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle("标签")
            WorkshopTagWrapLayout(spacing: 6) {
                ForEach(userTags.prefix(16), id: \.self) { tag in
                    let tint = tagColor(tag)
                    Button {
                        onSearchTag?(tag)
                    } label: {
                        Text(tag)
                            .font(.caption)
                            .foregroundStyle(tint)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(tint.opacity(0.11)))
                            .overlay(Capsule().strokeBorder(tint.opacity(0.18), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .help(LF("搜索标签「%@」", tag))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 10)
    }

    private func tagColor(_ tag: String) -> Color {
        var hash = 0
        for scalar in tag.unicodeScalars {
            hash = (hash &* 31) &+ Int(scalar.value)
        }
        let hue = Double(abs(hash % 360)) / 360.0
        return Color(hue: hue, saturation: 0.56, brightness: 0.92)
    }

    // MARK: - 信息

    private var infoSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle("信息")

            VStack(spacing: 0) {
                infoRow("作者") {
                    Button(action: onOpenAuthor) {
                        Text(item.displayAuthorName)
                            .foregroundStyle(Color.accentColor)
                    }
                    .buttonStyle(.plain)
                    .disabled(item.ownerSteamID == 0)
                }

                Divider()

                infoRow("类别") {
                    Text(item.category.displayName)
                }

                Divider()

                infoRow("作品 ID") {
                    Text(String(item.id))
                        .textSelection(.enabled)
                }

                Divider()

                infoRow("发布时间") {
                    Text(WorkshopText.absolute(item.createdAt))
                }

                Divider()

                infoRow("最近更新") {
                    Text(WorkshopText.relative(item.updatedAt))
                }

                Divider()

                infoRow("项目版本") {
                    Text(itemVersion.map { "v\($0)" } ?? "未知")
                }

                Divider()

                infoRow("版权") {
                    if let url = remoteFooter.licenseURL {
                        Link(licenseTitle, destination: url)
                            .foregroundStyle(Color.accentColor)
                    } else {
                        Text(licenseTitle)
                    }
                }

                if hasVotes {
                    Divider()
                    infoRow("评价") {
                        Text(LF("%u 赞 · %u 踩", item.votesUp, item.votesDown))
                    }
                }

                Divider()
                infoRow("创意工坊页面") {
                    Link("在 Steam 查看", destination: item.webPageURL)
                        .foregroundStyle(Color.accentColor)
                }

                if let authorURL = remoteFooter.authorURL {
                    Divider()
                    infoRow("作者主页") {
                        Link("打开", destination: authorURL)
                            .foregroundStyle(Color.accentColor)
                    }
                }

                if let projectURL = remoteFooter.projectURL {
                    Divider()
                    infoRow("作品宣传页") {
                        Link("打开", destination: projectURL)
                            .foregroundStyle(Color.accentColor)
                    }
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
        .padding(.vertical, 9)
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(L(title))
            .font(.title3)
            .fontWeight(.semibold)
    }
}

// MARK: - 预览图弹窗

private struct WorkshopImagePreviewSheet: View {
    let preview: WorkshopPreview
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            Color.clear

            if let url = preview.imageURL {
                AsyncImage(url: url) { phase in
                    Group {
                        switch phase {
                        case .empty:
                            ProgressView()
                                .controlSize(.large)
                        case .success(let image):
                            image
                                .resizable()
                                .interpolation(.high)
                                .aspectRatio(contentMode: .fit)
                                .padding(18)
                        case .failure:
                            VStack(spacing: 10) {
                                Image(systemName: "photo.badge.exclamationmark")
                                    .font(.system(size: 28))
                                Text("图片加载失败")
                                    .font(.callout)
                            }
                            .foregroundStyle(.secondary)
                        @unknown default:
                            EmptyView()
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(width: 900, height: 450)
        .overlay(alignment: .topTrailing) {
            closeButton
                .padding(14)
        }
        .presentationBackground(.clear)
        .background(Color.clear)
    }

    @ViewBuilder
    private var closeButton: some View {
        if #available(macOS 26.0, *) {
            Button {
                dismiss()
            } label: {
                closeIcon
            }
            .buttonStyle(.glass)
            .buttonBorderShape(.circle)
            .help("关闭")
        } else {
            Button {
                dismiss()
            } label: {
                closeIcon
                    .background(.ultraThinMaterial, in: Circle())
            }
            .buttonStyle(.plain)
            .help("关闭")
        }
    }

    private var closeIcon: some View {
        Image(systemName: "xmark")
            .font(.system(size: 12, weight: .bold))
            .foregroundStyle(.primary)
            .frame(width: 32, height: 32)
            .contentShape(Circle())
    }
}

// MARK: - 标签换行布局

struct WorkshopTagWrapLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var widest: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > maxWidth {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += size.width + spacing
            widest = max(widest, x - spacing)
            rowHeight = max(rowHeight, size.height)
        }

        let width = proposal.width ?? widest
        return CGSize(width: width, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

// MARK: - 工坊描述里的附加元数据

/// 发布时写进描述末尾的作者链接 / 作品链接 / 版本 / 许可证。
/// SteamUGCDetails_t 没有对应的独立字段，只能从描述里解析。
struct WorkshopRemoteFooter {
    var authorURL: URL?
    var projectURL: URL?
    var version: String?
    var licenseTitle: String?
    var licenseURL: URL?

    static func parse(_ description: String) -> WorkshopRemoteFooter {
        var result = WorkshopRemoteFooter()
        let lines = description
            .replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n")

        for (index, rawLine) in lines.enumerated() {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if let value = value(in: line, prefix: "作者主页：") ?? value(in: line, prefix: "作者主页:") {
                result.authorURL = URL(string: value)
            } else if let value = value(in: line, prefix: "作品宣传页：") ?? value(in: line, prefix: "作品宣传页:") {
                result.projectURL = URL(string: value)
            } else if let value = value(in: line, prefix: "MousePointer 版本：") {
                result.version = value.replacingOccurrences(of: "^[vV]", with: "", options: .regularExpression)
            } else if let value = value(in: line, prefix: "许可证：") ?? value(in: line, prefix: "许可证:") {
                if let newline = value.firstIndex(where: { $0.isNewline }) {
                    result.licenseTitle = String(value[..<newline]).trimmingCharacters(in: .whitespaces)
                    let urlText = String(value[value.index(after: newline)...]).trimmingCharacters(in: .whitespacesAndNewlines)
                    result.licenseURL = URL(string: urlText)
                } else {
                    result.licenseTitle = value
                    if index + 1 < lines.count {
                        let next = lines[index + 1].trimmingCharacters(in: .whitespacesAndNewlines)
                        if next.hasPrefix("http://") || next.hasPrefix("https://") {
                            result.licenseURL = URL(string: next)
                        }
                    }
                }
            }
        }
        return result
    }

    private static func value(in line: String, prefix: String) -> String? {
        guard line.hasPrefix(prefix) else { return nil }
        let value = String(line.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }
}

// MARK: - Steam 不可用时的降级界面

/// 工坊不可用的形态。浏览页与「发布至创意工坊」入口都可以用它，
/// 目的只有一个：让用户知道「这不是坏了」，并且知道下一步能做什么。
struct WorkshopUnavailableView: View {

    enum Purpose {
        case browse
        case publish
    }

    var purpose: Purpose = .browse
    var reason: SteamUnavailableReason = .runtimeLibraryMissing
    var detail: String? = nil
    /// 传 nil 就不显示「重试」
    var onRetry: (() -> Void)? = nil

    private static let websiteURL = URL(string: "https://yukihakarigoto.com/")!

    private var headline: String {
        switch purpose {
        case .publish:
            return L("创意工坊需要 Steam 版本")
        case .browse:
            switch reason {
            case .steamNotRunning: return L("创意工坊需要先启动 Steam")
            case .appNotOwned: return L("这个 Steam 账号还没有 MousePointer")
            case .runtimeLibraryMissing, .runtimeLibraryLoadFailed, .missingSymbols:
                return L("当前是官网版本，创意工坊不可用")
            case .initializationFailed, .notInitialized:
                return L("创意工坊暂时连接不上")
            }
        }
    }

    private var bodyText: String {
        switch purpose {
        case .publish:
            return L("发布作品需要通过 Steam 客户端登录。当前这个版本没有可用的 Steam 组件，App 的其余功能不受影响。")
        case .browse:
            switch reason {
            case .steamNotRunning:
                return L("Steam 没有在运行，或者还没有登录。启动并登录 Steam 客户端后，回到这里点「重试」就能浏览创意工坊了。")
            case .appNotOwned:
                return L("请确认已经通过开发者压缩包或测试 Key 获得这个应用。App 的其余功能照常可用。")
            case .runtimeLibraryMissing, .runtimeLibraryLoadFailed, .missingSymbols:
                return L("官网版本的 MousePointer 不包含 Steam 组件，所以看不到创意工坊 —— 这是正常的，不是出了问题。鼠标指针库、编辑器、导入导出都照常可用。")
            case .initializationFailed, .notInitialized:
                return L("暂时没能和 Steam 建立连接。App 的其余功能照常可用，稍后再试一次就行。")
            }
        }
    }

    var body: some View {
        VStack(spacing: 18) {
            ZStack {
                Circle()
                    .fill(Color.accentColor.opacity(0.12))
                    .frame(width: 84, height: 84)
                Image(systemName: "paintbrush.pointed.fill")
                    .font(.system(size: 34, weight: .medium))
                    .foregroundColor(.accentColor)
            }

            Text(headline)
                .font(.title3)
                .fontWeight(.semibold)
                .multilineTextAlignment(.center)

            Text(bodyText)
                .font(.callout)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 440)

            if let detail, !detail.isEmpty {
                Text(detail)
                    .font(.caption)
                    .foregroundColor(.secondary.opacity(0.65))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 440)
            }

            HStack(spacing: 10) {
                Link(destination: Self.websiteURL) {
                    Label("前往官网了解更多", systemImage: "safari")
                        .frame(minWidth: 130)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)

                if let onRetry {
                    Button("重试") { onRetry() }
                        .controlSize(.large)
                }
            }
            .padding(.top, 2)

            shareHint
                .padding(.top, 6)
        }
        .padding(36)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var shareHint: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "lightbulb")
                .font(.callout)
                .foregroundColor(.secondary)
            VStack(alignment: .leading, spacing: 3) {
                Text("没有工坊也能分享鼠标指针")
                    .font(.caption)
                    .fontWeight(.medium)
                Text("在库里选一个鼠标指针，用「导出 → 导出为全平台鼠标指针」生成 .poi 文件，直接发给朋友，对方拖进窗口就能用。")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .frame(maxWidth: 460, alignment: .leading)
        .background {
            AppCardBackground(cornerRadius: 12)
        }
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.07), lineWidth: 1)
        )
    }
}

// MARK: - 作者作品页

/// 点击作品详情里的作者后打开的独立页面：
/// 在 App 内浏览该作者发布的作品，点作品回到主浏览页查看详情。
private struct WorkshopAuthorWorksView: View {
    let target: WorkshopAuthorTarget
    let displayMode: WorkshopListDisplayMode
    let cardWidth: Double
    let sort: WorkshopSort
    let reloadToken: Int
    let selectedItemID: UInt64?
    let onSelect: (WorkshopItem) -> Void

    @State private var items: [WorkshopItem] = []
    @State private var totalMatching = 0
    @State private var currentPage = 1
    @State private var isLoading = false
    @State private var isLoadingMore = false
    @State private var errorMessage: String?
    @State private var profile: SteamProfileSummary?
    @State private var profileExpanded = false

    private var resolvedCardWidth: CGFloat {
        CGFloat(min(WorkshopBrowserView.cardWidthRange.upperBound,
                    max(WorkshopBrowserView.cardWidthRange.lowerBound, cardWidth)))
    }

    private var gridSpacing: CGFloat { 16 }
    private var gridRowSpacing: CGFloat { 18 }

    private var columns: [GridItem] {
        [GridItem(.adaptive(minimum: resolvedCardWidth,
                            maximum: resolvedCardWidth * 1.3),
                 spacing: gridSpacing)]
    }

    var body: some View {
        VStack(spacing: 0) {
            header

            Divider()

            content
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task { await load(reset: true) }
        .task(id: target.steamID) {
            let requestedID = target.steamID
            profile = nil
            profileExpanded = false
            let loaded = await SteamProfileService.shared.profile(forSteamID: requestedID)
            guard !Task.isCancelled, requestedID == target.steamID else { return }
            profile = loaded
        }
        .onChange(of: reloadToken) { _, _ in
            Task { await load(reset: true) }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 14) {
            headerTop

            if let profile, profile.hasDisplayContent {
                Rectangle()
                    .fill(Color.primary.opacity(0.08))
                    .frame(height: 1)

                profileSection(profile)
            }
        }
        .padding(18)
        .background {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Color.accentColor.opacity(0.10),
                                 Color.purple.opacity(0.05),
                                 Color.primary.opacity(0.02)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
        }
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.07), lineWidth: 1)
        }
        .padding(.horizontal, 22)
        .padding(.top, 16)
        .padding(.bottom, 14)
    }

    private var headerTop: some View {
        HStack(spacing: 16) {
            SteamAuthorAvatarView(steamID: target.steamID, size: 64)
                .shadow(color: Color.black.opacity(0.12), radius: 8, x: 0, y: 3)

            VStack(alignment: .leading, spacing: 5) {
                Text("创意工坊作者")
                    .font(.caption2)
                    .fontWeight(.medium)
                    .foregroundStyle(.secondary)

                Text(target.displayName)
                    .font(.title2)
                    .fontWeight(.bold)
                    .lineLimit(1)

                HStack(spacing: 5) {
                    Image(systemName: "square.grid.2x2.fill")
                        .font(.system(size: 9, weight: .medium))
                    Text(isLoading && items.isEmpty
                         ? L("正在读取作品…")
                         : LF("共 %lld 个作品", Int64(totalMatching)))
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            if let profileURL = target.profileURL {
                Button {
                    ExternalLinkGuard.requestOpen(profileURL)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "gamecontroller.fill")
                            .font(.system(size: 11, weight: .semibold))
                        Text("Steam 主页")
                            .font(.caption)
                            .fontWeight(.medium)
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 7)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.primary.opacity(0.10), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .help("打开作者 Steam 主页")
            }
        }
    }

    @ViewBuilder
    private func profileSection(_ profile: SteamProfileSummary) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let headline = profile.headline, !headline.isEmpty {
                Text(headline)
                    .font(.callout)
                    .fontWeight(.medium)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if !profile.summary.isEmpty {
                Text(profile.summary)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(profileExpanded ? nil : 4)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)

                if profile.summary.count > 220 {
                    Button(profileExpanded ? "收起" : "展开") {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            profileExpanded.toggle()
                        }
                    }
                    .buttonStyle(.plain)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Color.accentColor)
                }
            }

            if !profile.links.isEmpty {
                WorkshopTagWrapLayout(spacing: 8) {
                    ForEach(profile.links) { link in
                        profileLinkChip(link)
                    }
                }
            }

            HStack(spacing: 5) {
                Label("简介来自 Steam 个人资料", systemImage: "info.circle")
                Spacer(minLength: 8)
                if let profileURL = profile.profileURL {
                    Button("查看资料") {
                        ExternalLinkGuard.requestOpen(profileURL)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.accentColor)
                    .help("打开 Steam 个人资料")
                }
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
    }

    private func profileLinkChip(_ link: SteamProfileLink) -> some View {
        Button {
            ExternalLinkGuard.requestOpen(link.url)
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "link")
                    .font(.system(size: 9, weight: .bold))
                Text(link.title)
                    .font(.caption)
                    .lineLimit(1)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(Color.primary.opacity(0.10), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .help(link.url.absoluteString)
    }

    @ViewBuilder
    private var content: some View {
        if isLoading && items.isEmpty {
            VStack(spacing: 12) {
                ProgressView()
                Text("正在读取作者作品…")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let errorMessage, items.isEmpty {
            VStack(spacing: 12) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 26))
                    .foregroundStyle(.orange)
                Text(errorMessage)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 420)
                Button("重试") {
                    Task { await load(reset: true) }
                }
                .buttonStyle(.bordered)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if items.isEmpty {
            VStack(spacing: 12) {
                Image(systemName: "tray")
                    .font(.system(size: 30))
                    .foregroundStyle(.secondary.opacity(0.45))
                Text("暂时看不到这位作者的作品")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Text("如果作品已发布但应用商店页还没上线，Steam 会把它们标为隐藏，只有作者本人可见。")
                    .font(.caption)
                    .foregroundStyle(.secondary.opacity(0.7))
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 420)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                VStack(spacing: 16) {
                    LazyVGrid(columns: columns, spacing: gridRowSpacing) {
                        ForEach(items) { item in
                            WorkshopItemCard(
                                item: item,
                                state: WorkshopItemState(flags: item.flags),
                                phase: .idle,
                                isSelected: selectedItemID == item.id,
                                displayMode: displayMode,
                                cursorSlots: cursorSlots(for: item),
                                reloadToken: reloadToken,
                                onSelect: { onSelect(item) }
                            )
                        }
                    }

                    if isLoadingMore {
                        ProgressView()
                            .controlSize(.small)
                            .padding(.vertical, 10)
                    } else if items.count < totalMatching {
                        Button("加载更多") {
                            Task { await load(reset: false) }
                        }
                        .buttonStyle(.bordered)
                        .padding(.vertical, 10)
                    }
                }
                .padding(22)
            }
        }
    }

    private func load(reset: Bool) async {
        guard !isLoading, !isLoadingMore else { return }
        if reset {
            isLoading = true
            errorMessage = nil
        } else {
            isLoadingMore = true
        }
        defer {
            isLoading = false
            isLoadingMore = false
        }

        do {
            if reset {
                var all: [WorkshopItem] = []
                var page = 1
                var total = 0

                while true {
                    let result = try await SteamWorkshop.shared.publishedItems(
                        ownerSteamID: target.steamID,
                        page: page
                    )
                    total = Int(result.totalMatching)
                    all.append(contentsOf: result.items)
                    if result.items.isEmpty || all.count >= total || page >= 50 {
                        break
                    }
                    page += 1
                }

                items = sortedItems(all)
                totalMatching = total
                currentPage = page + 1
            } else {
                let result = try await SteamWorkshop.shared.publishedItems(
                    ownerSteamID: target.steamID,
                    page: currentPage
                )
                items = sortedItems(items + result.items)
                totalMatching = Int(result.totalMatching)
                currentPage += 1
            }
            if items.isEmpty { errorMessage = nil }
        } catch {
            if items.isEmpty {
                errorMessage = WorkshopText.readable(error)
            }
        }
    }

    private func sortedItems(_ raw: [WorkshopItem]) -> [WorkshopItem] {
        switch sort {
        case .trend:
            return raw.sorted {
                if $0.score == $1.score { return $0.votesUp > $1.votesUp }
                return $0.score > $1.score
            }
        case .newest:
            return raw.sorted { ($0.createdAt ?? .distantPast) > ($1.createdAt ?? .distantPast) }
        case .mostSubscribed:
            return raw.sorted { $0.subscriptions > $1.subscriptions }
        case .lastUpdated:
            return raw.sorted { ($0.updatedAt ?? .distantPast) > ($1.updatedAt ?? .distantPast) }
        case .votesUp:
            return raw.sorted { $0.votesUp > $1.votesUp }
        }
    }

    private func cursorSlots(for item: WorkshopItem) -> [WorkshopCursorSlot] {
        guard let grid = item.cursorStateThumbnails(limit: 3),
              grid.rows > 0, grid.columns > 0 else { return [] }
        let cellWidth = 1.0 / CGFloat(grid.columns)
        let cellHeight = 1.0 / CGFloat(grid.rows)
        let aspect = cellWidth / cellHeight
        return grid.indices.map { index in
            WorkshopCursorSlot(id: index,
                               sourceURL: grid.sourceURL,
                               unitRect: grid.unitRect(for: index),
                               aspect: aspect)
        }
    }
}
