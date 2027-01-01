//
//  LibraryView.swift
//  MousePointer
//

import SwiftUI
import AppKit

// MARK: - 排序方式

fileprivate enum LibrarySortOrder: String, CaseIterable, Identifiable {
    case recentlyImported
    case recentlyModified
    case recentlyUsed
    case nameAscending
    case nameDescending

    var id: String { rawValue }

    var title: String {
        switch self {
        case .recentlyImported: return L("最近导入")
        case .recentlyModified: return L("最近修改")
        case .recentlyUsed:     return L("最近使用")
        case .nameAscending:    return L("名称（A → Z）")
        case .nameDescending:   return L("名称（Z → A）")
        }
    }

    var systemImage: String {
        switch self {
        case .recentlyImported: return "tray.and.arrow.down"
        case .recentlyModified: return "square.and.pencil"
        case .recentlyUsed:     return "clock.arrow.circlepath"
        case .nameAscending:    return "textformat.abc"
        case .nameDescending:   return "textformat.abc"
        }
    }
}

/// 库页面的来源筛选
enum LibraryOriginFilter: String, CaseIterable, Identifiable {
    case all
    case local
    case possiblyWorkshop
    case authoredByMe
    case subscription

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all:              return L("全部")
        case .local:            return L("本地鼠标指针")
        case .possiblyWorkshop: return L("可能来自创意工坊")
        case .authoredByMe:     return L("我创作的")
        case .subscription:     return L("我的创意工坊订阅")
        }
    }

    func matches(_ origin: ThemeOrigin) -> Bool {
        switch self {
        case .all:              return true
        case .local:            return origin == .local
        case .possiblyWorkshop: return origin == .possiblyWorkshop
        case .authoredByMe:     return origin == .authoredByMe
        case .subscription:     return origin == .workshopSubscription
        }
    }
}

struct LibraryView: View {
    @Environment(\.openWindow) private var openWindow

    @Binding var selectedTheme: String?
    /// 跳转到创意工坊作者页
    var onOpenWorkshopAuthor: ((WorkshopAuthorTarget) -> Void)? = nil

    /// 直接观察已应用主题：菜单栏恢复鼠标指针后这里会同步刷新「已应用」标记
    @AppStorage("AppliedThemeName") private var appliedThemeName: String = ""

    @State private var themeNames: [String] = []
    @State private var previewCursors: [String: CursorDisplayItem] = [:]
    /// 来自创意工坊的主题及其作者，用于卡片副标题
    @State private var workshopThemeNames: Set<String> = []
    /// 位于 Steam 云同步目录中的主题
    @State private var cloudStoredThemeNames: Set<String> = []
    @State private var themeAuthors: [String: String] = [:]
    /// 工坊作品的线上标题（用于卡片主标题，避免显示作品 ID）
    @State private var workshopTitles: [String: String] = [:]
    /// 主题来源（决定筛选与只读）
    @State private var origins: [String: ThemeOrigin] = [:]
    /// 界面展示名（工坊用线上标题，其余用项目名）
    @State private var displayNames: [String: String] = [:]
    /// 工坊信息里的作者 SteamID（判定能否复制）
    @State private var workshopOwners: [String: String] = [:]
    /// 工坊作品 ID（删除时取消订阅用）
    @State private var workshopIDs: [String: String] = [:]
    /// 每个主题的对外链接（作者主页 / 项目发布页 / 作者工坊主页）
    /// 当前登录的 SteamID（0 表示未登录）
    @State private var currentUserSteamID: UInt64 = 0
    @State private var originFilter: LibraryOriginFilter = .all
    @State private var isLoading = true
    @State private var isImporting = false
    /// 导入进度：已完成 / 总数 / 当前项
    @State private var importProgress: (done: Int, total: Int, name: String)?
    @State private var isApplying = false
    @State private var applyingThemeName = ""
    @State private var searchText = ""
    @State private var sortOrder: LibrarySortOrder = .recentlyImported
    /// 卡片宽度（pt），用工具栏滑块调整并持久化
    @AppStorage("LibraryCardWidth") private var cardWidth: Double = 220
    /// 「最近导入 / 最近修改」排序用的时间戳（来自库索引）
    @State private var importedTimes: [String: Double] = [:]
    @State private var modifiedTimes: [String: Double] = [:]
    @State private var toast: Toast?

    // 确认弹窗
    @State private var themePendingDeletion: String?
    @State private var themePendingUnpublish: String?
    @State private var themePendingRename: String?
    @State private var renameText = ""
    @State private var showNewThemeSheet = false
    /// 「+」弹窗：选择新建还是导入
    @State private var showAddProjectOptions = false
    @State private var pendingOpenImportPicker = false
    @State private var pendingOpenNewProject = false
    @State private var newThemeError: String?
    /// 库刷新的防抖任务
    @State private var reloadDebounce: Task<Void, Never>?

    // 导出
    @State private var showExportSheet = false
    @State private var pendingExportName = ""

    static let cardWidthRange: ClosedRange<Double> = 190...300

    private var columns: [GridItem] {
        let width = min(Self.cardWidthRange.upperBound,
                        max(Self.cardWidthRange.lowerBound, cardWidth))
        return [GridItem(.adaptive(minimum: width, maximum: width), spacing: 10)]
    }

    var body: some View {
        libraryContent
    }

    private var librarySurface: some View {
        ZStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if isLoading {
                        loadingView
                    } else if themeNames.isEmpty {
                        emptyView
                    } else {
                        // 筛选条必须始终可见：否则点到一个计数为 0 的来源标签后，
                        // visibleThemeNames 变空、整条筛选栏会跟着消失，用户就没法切回来了。
                        originFilterBar

                        if visibleThemeNames.isEmpty {
                            noSearchResultView
                        } else {
                            LazyVGrid(columns: columns, spacing: 16) {
                                ForEach(visibleThemeNames, id: \.self) { name in
                                    themeCard(for: name)
                                }
                            }
                            .padding(.horizontal, 24)
                        }
                    }
                    Spacer()
                }
                .padding(.top, 8)
            }
            .scrollContentBackground(.hidden)

            // 应用鼠标指针时的忙碌遮罩：避免误以为点击没反应而重复点击
            if isApplying {
                applyingOverlay
            }

            // 导入：转换在后台进行，这里显示进度，避免用户以为没反应
            if isImporting, let importProgress {
                importProgressOverlay(importProgress)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .navigationTitle("库")
        .searchable(text: $searchText, placement: .toolbar, prompt: "搜索鼠标指针")
        .dropDestination(for: URL.self) { urls, _ in
            guard !urls.isEmpty else { return false }
            importThemes(from: urls)
            return true
        }
        .toolbar {
            // 每个控件单独 ToolbarItem，避免 macOS 把相邻按钮合并成一组的胶囊
            ToolbarItem(placement: .automatic) {
                if appliedThemeName.isEmpty == false {
                    Button {
                        restoreSystemCursors()
                    } label: {
                        Label("恢复默认鼠标指针", systemImage: "arrow.uturn.backward")
                    }
                    .help("恢复系统默认鼠标指针")
                }
            }

            ToolbarItem(placement: .automatic) {
                Menu {
                    Picker("排序方式", selection: $sortOrder) {
                        ForEach(LibrarySortOrder.allCases) { order in
                            Label(order.title, systemImage: order.systemImage).tag(order)
                        }
                    }
                    .pickerStyle(.inline)
                } label: {
                    Label("排序方式", systemImage: "arrow.up.arrow.down")
                }
                .help("排序方式")
            }

            if #available(macOS 26.0, *) {
                ToolbarSpacer(.fixed)
            }

            ToolbarItem(placement: .automatic) {
                Slider(value: $cardWidth, in: Self.cardWidthRange)
                    .frame(width: 110)
                    .controlSize(.small)
                    .help("调整卡片大小")
            }

            if #available(macOS 26.0, *) {
                ToolbarSpacer(.fixed)
            }

            ToolbarItem(placement: .automatic) {
                Button {
                    Task { await loadLibrary() }
                } label: {
                    Label("刷新", systemImage: "arrow.clockwise")
                }
                .help("刷新鼠标指针库")
            }

            if #available(macOS 26.0, *) {
                ToolbarSpacer(.fixed)
            }

            ToolbarItem(placement: .automatic) {
                Button {
                    showAddProjectOptions = true
                } label: {
                    if isImporting {
                        ProgressView()
                            .scaleEffect(0.7)
                            .frame(width: 16, height: 16)
                    } else {
                        Label("新建鼠标指针项目", systemImage: "plus")
                            .labelStyle(.iconOnly)
                    }
                }
                .help("新建鼠标指针项目")
            }
        }
    }

    private var libraryContent: some View {
        librarySurface
        .task { await loadLibrary() }
        // 编辑器改完内容会发这个通知。库只在出现时加载过一次，
        // 不监听的话改完还显示旧内容，得手动点刷新。
        .onReceive(NotificationCenter.default.publisher(for: .themeContentDidChange)) { _ in
            scheduleLibraryReload()
        }
        .onReceive(NotificationCenter.default.publisher(for: .libraryLocationDidChange)) { _ in
            Task { await loadLibrary() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .libraryThemeMenuActionRequested)) { notification in
            handleThemeMenuAction(notification)
        }
        .onReceive(NotificationCenter.default.publisher(for: .themeDidRename)) { notification in
            guard let old = notification.userInfo?["old"] as? String,
                  let new = notification.userInfo?["new"] as? String else { return }
            if selectedTheme == old { selectedTheme = new }
            previewCursors[new] = previewCursors.removeValue(forKey: old)
            Task { await loadLibrary() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .importFilesRequested)) { notification in
            guard let urls = notification.userInfo?["urls"] as? [URL], !urls.isEmpty else { return }
            // 访达双击 .poi 等文件：走与拖拽导入完全相同的流程（含提示与刷新）
            importThemes(from: urls)
        }
        .toast($toast)
        .confirmationDialog(
            themePendingDeletion.map {
                isReadOnlyTheme($0)
                    ? "取消订阅并删除本地副本「\($0)」？"
                    : "确定要删除「\($0)」吗？"
            } ?? "确定要删除吗？",
            isPresented: Binding(
                get: { themePendingDeletion != nil },
                set: { if !$0 { themePendingDeletion = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("继续", role: .destructive) {
                if let name = themePendingDeletion { deleteTheme(named: name) }
                themePendingDeletion = nil
            }
            Button("取消", role: .cancel) { themePendingDeletion = nil }
        } message: {
            Text(themePendingDeletion.map { isReadOnlyTheme($0) } == true
                 ? "会从 Steam 取消订阅，并删除本地副本。之后仍可在创意工坊重新订阅。"
                 : "此操作不可撤销，鼠标指针文件会从鼠标指针库中移除。")
        }
        .confirmationDialog(
            themePendingUnpublish.map { LF("从创意工坊下架「%@」？", $0) } ?? L("从创意工坊下架此作品？"),
            isPresented: Binding(
                get: { themePendingUnpublish != nil },
                set: { if !$0 { themePendingUnpublish = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("从创意工坊下架", role: .destructive) {
                if let name = themePendingUnpublish { unpublishTheme(named: name) }
                themePendingUnpublish = nil
            }
            Button("取消", role: .cancel) { themePendingUnpublish = nil }
        } message: {
            Text("作品会从 Steam 创意工坊移除，本地原项目仍会保留。此操作不可撤销。")
        }
        .alert(
            "重命名鼠标指针",
            isPresented: Binding(
                get: { themePendingRename != nil },
                set: { if !$0 { themePendingRename = nil } }
            )
        ) {
            TextField("鼠标指针名称", text: $renameText)
            Button("取消", role: .cancel) { themePendingRename = nil }
            Button("保存") {
                if let oldName = themePendingRename { renameTheme(named: oldName, to: renameText) }
                themePendingRename = nil
            }
        } message: {
            Text("重命名后会同步更新鼠标指针项目内的 MousePointer.json。")
        }
        .sheet(isPresented: $showAddProjectOptions, onDismiss: {
            // 选项 sheet 完全收好后再打开文件选择器，避免 NSOpenPanel 与 sheet 模态冲突。
            if pendingOpenImportPicker {
                pendingOpenImportPicker = false
                presentImportPanel()
            } else if pendingOpenNewProject {
                pendingOpenNewProject = false
                showNewThemeSheet = true
            }
        }) {
            AddProjectOptionsView(
                isImporting: isImporting,
                onNewProject: {
                    pendingOpenNewProject = true
                    showAddProjectOptions = false
                },
                onImportProject: {
                    pendingOpenImportPicker = true
                    showAddProjectOptions = false
                }
            )
        }
        .sheet(isPresented: $showNewThemeSheet, onDismiss: { newThemeError = nil }) {
            NewThemeSheet(errorMessage: $newThemeError) { name, author, description in
                createBlankTheme(name: name, author: author, description: description)
            }
        }
        .sheet(isPresented: $showExportSheet) {
            ExportOptionsView(themeName: pendingExportName) { type in
                performExport(type: type)
            }
        }
    }

    private func handleThemeMenuAction(_ notification: Notification) {
        guard let name = notification.userInfo?["themeName"] as? String,
              let raw = notification.userInfo?["action"] as? String,
              let action = LibraryThemeMenuAction(rawValue: raw) else { return }

        switch action {
        case .rename:
            guard !isReadOnlyTheme(name) else { return }
            beginRename(theme: name)
        case .export:
            guard !isReadOnlyTheme(name) else { return }
            showExportSheet(for: name)
        case .duplicate:
            duplicateTheme(named: name)
        case .delete, .unsubscribe:
            themePendingDeletion = name
        case .unpublish:
            themePendingUnpublish = name
        }
    }

    // MARK: - 卡片构造

    /// 单独抽出来：参数过多会让编译器类型检查超时
    private func themeCard(for name: String) -> some View {
        let readOnly = isReadOnlyTheme(name)
        let copyAllowed = canCopyTheme(name)
        return ThemeCardView(
            themeName: name,
            cardWidth: CGFloat(cardWidth),
            displayTitle: displayNames[name],
            normalCursor: previewCursors[name],
            isApplied: appliedThemeName == name,
            authorName: themeAuthors[name],
            isFromWorkshop: workshopThemeNames.contains(name),
            origin: origins[name] ?? .local,
            isCloudStored: cloudStoredThemeNames.contains(name),
            allowsEditing: !readOnly,
            allowsDuplicate: copyAllowed,
            isAuthoredByCurrentUser: copyAllowed,
            onEdit: readOnly ? nil : { openWindow(value: name) },
            onCopyShareLink: workshopURL(for: name) == nil ? nil : { copyShareLink(for: name) },
            onOpenInSteam: workshopURL(for: name) == nil ? nil : { openWorkshopPage(for: name) },
            onViewAuthorWorks: workshopOwnerTarget(for: name) == nil ? nil : { openAuthorWorks(for: name) },
            onUnsubscribe: readOnly ? { themePendingDeletion = name } : nil,
            onUnpublish: origins[name] == .authoredByMe ? { themePendingUnpublish = name } : nil,
            deleteLabel: L(readOnly ? "取消订阅" : "删除"),
            onDelete: { themePendingDeletion = name },
            onExport: readOnly ? nil : { showExportSheet(for: name) },
            onRename: readOnly ? nil : { beginRename(theme: name) },
            onDuplicate: copyAllowed ? { duplicateTheme(named: name) } : nil,
            onApply: { applyTheme(named: name) },
            onRestore: { restoreSystemCursors() }
        )
        .onTapGesture {
            selectedTheme = name
        }
    }

    /// 只读 = 工坊订阅的作品
    private func isReadOnlyTheme(_ name: String) -> Bool {
        ThemeOriginClassifier.isReadOnly(origins[name] ?? .local)
    }

    /// 工坊作品只有原作者能复制；其余情况不限制
    private func canCopyTheme(_ name: String) -> Bool {
        ThemeOriginClassifier.canCopy(
            origin: origins[name] ?? .local,
            ownerSteamID: workshopOwners[name].flatMap(UInt64.init),
            currentSteamID: currentUserSteamID == 0 ? nil : currentUserSteamID
        )
    }

    // MARK: - 来源筛选条

    private var originFilterBar: some View {
        HStack(spacing: 8) {
            ForEach(LibraryOriginFilter.allCases) { filter in
                let count = themeNames.filter {
                    filter.matches(origins[$0] ?? .local)
                }.count
                Button {
                    originFilter = filter
                } label: {
                    HStack(spacing: 5) {
                        Text(filter.title)
                            .font(.callout)
                        Text("\(count)")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(
                        Capsule().fill(originFilter == filter
                                       ? Color.accentColor.opacity(0.18)
                                       : Color.primary.opacity(0.06))
                    )
                }
                .buttonStyle(.plain)
            }
            Spacer()
        }
        .padding(.horizontal, 24)
    }

    // MARK: - 过滤与排序

    /// 展示名：工坊作品用线上标题，其余用主题名
    private func displayName(for name: String) -> String {
        displayNames[name] ?? workshopTitles[name] ?? name
    }

    private var visibleThemeNames: [String] {
        let keyword = searchText.trimmingCharacters(in: .whitespaces).lowercased()
        let filteredByOrigin = themeNames.filter { name in
            originFilter.matches(origins[name] ?? .local)
        }
        let filtered = keyword.isEmpty
            ? filteredByOrigin
            : filteredByOrigin.filter {
                displayName(for: $0).lowercased().contains(keyword)
                    || $0.lowercased().contains(keyword)
            }

        switch sortOrder {
        case .nameAscending:
            return filtered.sorted {
                displayName(for: $0).localizedStandardCompare(displayName(for: $1)) == .orderedAscending
            }
        case .nameDescending:
            return filtered.sorted {
                displayName(for: $0).localizedStandardCompare(displayName(for: $1)) == .orderedDescending
            }
        case .recentlyImported:
            return filtered.sorted { lhs, rhs in
                let l = importedTimes[lhs] ?? 0
                let r = importedTimes[rhs] ?? 0
                if l != r { return l > r }
                return displayName(for: lhs).localizedStandardCompare(displayName(for: rhs)) == .orderedAscending
            }
        case .recentlyModified:
            return filtered.sorted { lhs, rhs in
                let l = modifiedTimes[lhs] ?? 0
                let r = modifiedTimes[rhs] ?? 0
                if l != r { return l > r }
                return displayName(for: lhs).localizedStandardCompare(displayName(for: rhs)) == .orderedAscending
            }
        case .recentlyUsed:
            let recency = ThemeRecencyStore.shared.allLastUsed()
            return filtered.sorted { lhs, rhs in
                let l = recency[lhs] ?? .distantPast
                let r = recency[rhs] ?? .distantPast
                if l != r { return l > r }
                return displayName(for: lhs).localizedStandardCompare(displayName(for: rhs)) == .orderedAscending
            }
        }
    }

    // MARK: - 忙碌遮罩

    private func importProgressOverlay(_ progress: (done: Int, total: Int, name: String)) -> some View {
        ZStack {
            Color.black.opacity(0.12)
                .ignoresSafeArea()
            VStack(spacing: 10) {
                ProgressView(value: Double(progress.done), total: Double(max(progress.total, 1)))
                    .frame(width: 220)
                Text(LF("正在转换 %lld/%lld", progress.done, progress.total))
                    .font(.callout)
                if !progress.name.isEmpty {
                    Text(progress.name)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 22)
            .background {
                AppCardBackground(cornerRadius: 14)
                    .shadow(radius: 12)
            }
        }
        .transition(.opacity)
    }

    private var applyingOverlay: some View {
        ZStack {
            Color.black.opacity(0.12)
                .ignoresSafeArea()
            VStack(spacing: 12) {
                ProgressView()
                Text(LF("正在应用「%@」...", L(applyingThemeName)))
                    .font(.callout)
                    .foregroundStyle(.primary)
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 22)
            .background {
                AppCardBackground(cornerRadius: 14)
            }
            .shadow(color: .black.opacity(0.18), radius: 18, x: 0, y: 8)
        }
        .transition(.opacity)
    }

    // MARK: - Library

    /// 防抖重载：连续保存（改热点、帧率会触发多次保存）时只真正加载一次。
    private func scheduleLibraryReload() {
        reloadDebounce?.cancel()
        reloadDebounce = Task {
            // 稍等一下，把同一批写入合并成一次刷新
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            await loadLibrary()
        }
    }

    private func loadLibrary() async {
        await MainActor.run { isLoading = true }
        // 后台线程加载主题名与默认状态预览，避免阻塞主线程 UI
        let names = await Task.detached(priority: .userInitiated) {
            CursorLibraryService.shared.listThemes()
        }.value
        await MainActor.run {
            themeNames = names
            isLoading = false
        }
        // 库摘要：命中索引用缓存，变化的条目重新读取（压缩包只读元数据条目）
        let currentSteamID = SteamService.shared.currentStatus().steamID
        let snapshot = await Task.detached(priority: .utility) {
            CursorLibraryService.shared.librarySnapshot()
        }.value
        await MainActor.run {
            var originSet: Set<String> = []
            var authors: [String: String] = [:]
            var titles: [String: String] = [:]
            var originMap: [String: ThemeOrigin] = [:]
            var display: [String: String] = [:]

            for entry in snapshot {
                let owner = entry.ownerSteamID.flatMap(UInt64.init)
                originMap[entry.name] = ThemeOriginClassifier.origin(
                    location: entry.location,
                    hasWorkshopInfo: entry.hasWorkshopInfo,
                    ownerSteamID: owner,
                    currentSteamID: currentSteamID == 0 ? nil : currentSteamID
                )
                display[entry.name] = entry.displayName
                if let author = entry.authorName, !author.isEmpty {
                    authors[entry.name] = author
                }
                guard entry.hasWorkshopInfo else { continue }
                originSet.insert(entry.name)
                if let title = entry.title, !title.isEmpty { titles[entry.name] = title }
            }

            workshopThemeNames = originSet
            let cloudRoot = CursorLibraryService.shared.steamCloudDirectory.standardizedFileURL.path
            var cloudSet: Set<String> = []
            for entry in snapshot {
                let path = CursorLibraryService.shared.themeURL(named: entry.name).standardizedFileURL.path
                if path == cloudRoot || path.hasPrefix(cloudRoot + "/") {
                    cloudSet.insert(entry.name)
                }
            }
            cloudStoredThemeNames = cloudSet
            themeAuthors = authors
            workshopTitles = titles
            origins = originMap
            displayNames = display
            importedTimes = Dictionary(uniqueKeysWithValues: snapshot.map {
                ($0.name, $0.importedAt ?? 0)
            })
            modifiedTimes = Dictionary(uniqueKeysWithValues: snapshot.map {
                ($0.name, $0.fingerprint)
            })
            currentUserSteamID = currentSteamID
            workshopOwners = Dictionary(uniqueKeysWithValues: snapshot.compactMap { entry in
                entry.ownerSteamID.map { (entry.name, $0) }
            })
            workshopIDs = Dictionary(uniqueKeysWithValues: snapshot.compactMap { entry in
                entry.publishedFileID.map { (entry.name, $0) }
            })
        }

        // 预览鼠标指针补齐：先把列表显示出来，再慢慢填预览图。
        // 主题多时逐个加载很慢，这里并发解析（最多 4 个），完成一个回填一个。
        await withTaskGroup(of: (String, CursorDisplayItem?).self) { group in
            var nextIndex = 0
            let maxConcurrent = 4
            func addNextTask() -> Bool {
                guard nextIndex < names.count else { return false }
                let name = names[nextIndex]
                nextIndex += 1
                group.addTask(priority: .utility) {
                    (name, CursorLibraryService.shared.loadNormalCursor(themeName: name))
                }
                return true
            }
            for _ in 0..<min(maxConcurrent, names.count) {
                _ = addNextTask()
            }
            for await (name, item) in group {
                if let item { previewCursors[name] = item }
                _ = addNextTask()
            }
        }
        await MainActor.run {
            previewCursors = previewCursors.filter { names.contains($0.key) }
        }
    }

    // MARK: - Import

    /// 新建空白主题；成功后直接打开编辑器 —— 新主题是空的，
    /// 用户下一步必然要添加鼠标指针状态，省掉一次「回列表再点开」。
    private func createBlankTheme(name: String, author: String, description: String) {
        newThemeError = nil
        do {
            let url = try CursorThemeBuilder.createBlankTheme(
                in: CursorLibraryService.shared.themesDirectory,
                name: name, author: author, description: description)
            let themeName = url.deletingPathExtension().lastPathComponent
            showNewThemeSheet = false
            toast = .success(LF("已新建鼠标指针「%@」", themeName))
            Task { await loadLibrary() }
            openWindow(value: themeName)
        } catch {
            newThemeError = (error as? CursorThemeBuilderError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    private func importThemes(from urls: [URL]) {
        isImporting = true
        importProgress = (0, max(urls.count, 1), "")
        Task {
            let report = await Task.detached(priority: .userInitiated) {
                CursorLibraryService.shared.importThemes(from: urls) { done, total, displayName in
                    Task { @MainActor in
                        importProgress = (done, total, displayName)
                    }
                }
            }.value
            await MainActor.run {
                isImporting = false
                importProgress = nil
                Task { await loadLibrary() }
                showImportResult(report)
            }
        }
    }

    /// 汇总导入结果：成功用 toast，失败/跳过用带细节的 toast
    private func showImportResult(_ report: ImportReport) {
        let importedText = report.imported.joined(separator: listSeparator)
        let skippedText = report.skipped.joined(separator: listSeparator)

        if let failureText = report.failureSummary {
            let message = report.imported.isEmpty
                ? L("导入失败")
                : LF("已导入 %lld 个鼠标指针，部分失败", report.imported.count)
            toast = .failure(message, detail: failureText)
            return
        }

        if report.imported.isEmpty {
            toast = .info(
                "未找到可导入的鼠标指针文件",
                detail: skippedText.isEmpty ? L("支持 inf / 文件夹 / zip / poi / cur / ani") : LF("已跳过：%@", skippedText)
            )
            return
        }

        toast = .success(
            LF("已导入 %lld 个鼠标指针", report.imported.count),
            detail: skippedText.isEmpty ? importedText : LF("%@；已跳过：%@", importedText, skippedText)
        )
    }

    // MARK: - 重命名 / 复制 / 删除

    private func beginRename(theme name: String) {
        renameText = name
        themePendingRename = name
    }

    private func renameTheme(named oldName: String, to newName: String) {
        Task {
            let result = await Task.detached(priority: .userInitiated) { () -> Result<String, Error> in
                do {
                    try CursorLibraryService.shared.renameTheme(named: oldName, to: newName)
                    return .success(newName.trimmingCharacters(in: .whitespacesAndNewlines))
                } catch {
                    return .failure(error)
                }
            }.value

            await MainActor.run {
                switch result {
                case .success(let finalName):
                    if selectedTheme == oldName { selectedTheme = finalName }
                    toast = .success(LF("已重命名为「%@」", finalName))
                    Task { await loadLibrary() }
                case .failure(let error):
                    toast = .failure("重命名失败", detail: error.localizedDescription)
                }
            }
        }
    }

    private func duplicateTheme(named name: String) {
        Task {
            let result = await Task.detached(priority: .userInitiated) { () -> Result<String, Error> in
                do {
                    return .success(try CursorLibraryService.shared.duplicateTheme(named: name))
                } catch {
                    return .failure(error)
                }
            }.value

            await MainActor.run {
                switch result {
                case .success(let newName):
                    toast = .success(LF("已复制为「%@」", newName))
                    Task { await loadLibrary() }
                case .failure(let error):
                    toast = .failure("复制失败", detail: error.localizedDescription)
                }
            }
        }
    }

    private func workshopURL(for name: String) -> URL? {
        guard let raw = workshopIDs[name], let id = UInt64(raw) else { return nil }
        return URL(string: "https://steamcommunity.com/sharedfiles/filedetails/?id=\(id)")
    }

    private func workshopOwnerTarget(for name: String) -> WorkshopAuthorTarget? {
        guard let raw = workshopOwners[name], let id = UInt64(raw), id != 0 else { return nil }
        let author = themeAuthors[name] ?? ""
        return WorkshopAuthorTarget(steamID: id, displayName: author)
    }

    private func copyShareLink(for name: String) {
        guard let url = workshopURL(for: name) else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(url.absoluteString, forType: .string)
        toast = .info("已复制分享链接")
    }

    private func openWorkshopPage(for name: String) {
        guard let url = workshopURL(for: name) else { return }
        ExternalLinkGuard.requestOpen(url, preferSteam: SteamService.shared.currentStatus().isAvailable)
    }

    private func openAuthorWorks(for name: String) {
        guard let target = workshopOwnerTarget(for: name) else { return }
        if let onOpenWorkshopAuthor {
            onOpenWorkshopAuthor(target)
        } else {
            toast = .failure("无法打开作者页", detail: "当前窗口不支持跳转创意工坊")
        }
    }

    private func unpublishTheme(named name: String) {
        guard let rawID = workshopIDs[name], let id = UInt64(rawID) else {
            toast = .failure("下架失败", detail: "找不到这个作品的工坊 ID")
            return
        }
        Task {
            do {
                try await SteamWorkshop.shared.deleteItem(id: id)
                let service = CursorLibraryService.shared
                let folder = service.resolveThemeFolder(named: name)
                var info = service.loadThemeInfo(named: name, workingFolder: folder)
                info.workshop = nil
                service.saveThemeInfo(info, for: name, folder: folder)
                await MainActor.run {
                    toast = .success(LF("已从创意工坊下架「%@」", name))
                    NotificationCenter.default.post(name: .themeContentDidChange,
                                                    object: nil,
                                                    userInfo: ["themeName": name])
                    Task { await loadLibrary() }
                }
            } catch {
                await MainActor.run {
                    toast = .failure("下架失败", detail: error.localizedDescription)
                }
            }
        }
    }

    private func deleteTheme(named name: String) {
        let isWorkshopCopy = isReadOnlyTheme(name)
        let workshopID = workshopIDs[name].flatMap(UInt64.init)

        // 工坊订阅的作品：删除本地副本等价于「取消订阅」，
        // 否则下次启动/更新时 Steam 会把内容再拉回来。
        guard isWorkshopCopy, let workshopID else {
            removeLocalTheme(named: name, toastText: isWorkshopCopy ? "已删除本地副本" : "已删除")
            return
        }

        Task {
            var unsubscribeFailed = false
            do {
                try await SteamWorkshop.shared.unsubscribe(id: workshopID)
            } catch {
                unsubscribeFailed = true
                AppLog.error(AppLog.steam, "取消订阅失败 \(workshopID)", error: error)
            }
            await MainActor.run {
                removeLocalTheme(named: name,
                                 toastText: unsubscribeFailed ? "已删除本地副本（取消订阅失败）" : "已取消订阅")
            }
        }
    }

    /// 只删除本地文件与界面状态
    private func removeLocalTheme(named name: String, toastText: String) {
        do {
            try CursorLibraryService.shared.deleteTheme(named: name)
            previewCursors.removeValue(forKey: name)
            themeNames.removeAll { $0 == name }
            if selectedTheme == name { selectedTheme = nil }
            toast = .success(LF("%@「%@」", L(toastText), name))
            Task { await loadLibrary() }
        } catch {
            toast = .failure("删除失败", detail: error.localizedDescription)
        }
    }

    // MARK: - Export

    private func showExportSheet(for name: String) {
        pendingExportName = name
        showExportSheet = true
    }

    private func performExport(type: ExportType) {
        showExportSheet = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            switch type {
            case .poi:
                exportThemeAsPoi(named: pendingExportName)
            case .windowsFolder:
                exportTheme(named: pendingExportName)
            case .linuxFolder:
                exportThemeAsLinux(named: pendingExportName)
            }
        }
    }

    private func exportTheme(named name: String) {
        guard let folderURL = selectFolder(title: "选择导出目录") else { return }
        let accessing = folderURL.startAccessingSecurityScopedResource()

        Task {
            let result = await Task.detached(priority: .userInitiated) { () -> Result<String, Error> in
                defer { if accessing { folderURL.stopAccessingSecurityScopedResource() } }
                do {
                    let destFolder = try Self.stageWindowsFolderExport(themeName: name, into: folderURL)
                    return .success(destFolder.lastPathComponent)
                } catch {
                    AppLog.error(AppLog.library, "导出 Windows 鼠标指针失败 \(name)", error: error)
                    return .failure(error)
                }
            }.value

            await MainActor.run {
                switch result {
                case .success(let folderName):
                    toast = .success(LF("已导出「%@」", folderName), detail: L("包含 install.inf，可直接在 Windows 使用"))
                case .failure(let error):
                    toast = .failure("导出失败", detail: error.localizedDescription)
                }
            }
        }
    }

    private func exportThemeAsPoi(named name: String) {
        guard let folderURL = selectFolder(title: "选择导出目录") else { return }
        let accessing = folderURL.startAccessingSecurityScopedResource()

        Task {
            let result = await Task.detached(priority: .userInitiated) { () -> Result<URL, Error> in
                defer { if accessing { folderURL.stopAccessingSecurityScopedResource() } }
                do {
                    let poiURL = try Self.stagePoiExport(themeName: name, into: folderURL)
                    return .success(poiURL)
                } catch {
                    AppLog.error(AppLog.library, "导出 poi 失败 \(name)", error: error)
                    return .failure(error)
                }
            }.value

            await MainActor.run {
                switch result {
                case .success(let poiURL):
                    toast = .success(LF("已导出「%@」", poiURL.lastPathComponent), detail: L("压缩包内直接是鼠标指针文件，并已带有 install.inf"))
                case .failure(let error):
                    toast = .failure("导出失败", detail: error.localizedDescription)
                }
            }
        }
    }

    private func exportThemeAsLinux(named name: String) {
        guard let folderURL = selectFolder(title: "选择导出目录") else { return }
        let accessing = folderURL.startAccessingSecurityScopedResource()

        Task {
            let result = await Task.detached(priority: .userInitiated) { () -> Result<String, Error> in
                defer { if accessing { folderURL.stopAccessingSecurityScopedResource() } }
                do {
                    let destURL = try Self.stageLinuxExport(themeName: name, into: folderURL)
                    return .success(destURL.lastPathComponent)
                } catch {
                    AppLog.error(AppLog.library, "导出 Linux 鼠标指针失败 \(name)", error: error)
                    return .failure(error)
                }
            }.value

            await MainActor.run {
                switch result {
                case .success(let fileName):
                    toast = .success(LF("已导出「%@」", fileName), detail: L("含 Xcursor 主题、install.sh 与安装说明"))
                case .failure(let error):
                    toast = .failure("导出失败", detail: error.localizedDescription)
                }
            }
        }
    }

    /// 在临时目录准备好导出内容后，再原子替换目标，避免导出失败时丢掉用户原有文件
    nonisolated private static func stageWindowsFolderExport(themeName: String, into folderURL: URL) throws -> URL {
        let service = CursorLibraryService.shared
        let srcFolder = service.resolveThemeFolder(named: themeName)

        if !service.isWorkshopTheme(named: themeName) {
            _ = try PoiV2Migration.upgradeIfNeeded(folder: srcFolder, themeName: themeName)
        }

        // 目标名冲突时另起序号，绝不删除用户已有目录
        let destFolder = uniqueDestination(in: folderURL, baseName: themeName, isDirectory: true)
        let tmpFolder = folderURL.appendingPathComponent(".\(UUID().uuidString).tmp", isDirectory: true)
        do {
            try PoiV2Finalizer.exportWindows(folder: srcFolder, themeName: themeName, to: tmpFolder)
            try CursorLibraryService.replaceItem(at: destFolder, with: tmpFolder)
        } catch {
            try? FileManager.default.removeItem(at: tmpFolder)
            throw error
        }
        return destFolder
    }

    nonisolated private static func stageLinuxExport(themeName: String, into folderURL: URL) throws -> URL {
        let service = CursorLibraryService.shared
        let srcFolder = service.resolveThemeFolder(named: themeName)

        if !service.isWorkshopTheme(named: themeName) {
            _ = try PoiV2Migration.upgradeIfNeeded(folder: srcFolder, themeName: themeName)
        }
        try PoiV2Finalizer.ensureDerived(folder: srcFolder, themeName: themeName)

        let linuxFolder = PoiV2Paths.linuxDirectory(in: srcFolder)
        guard FileManager.default.fileExists(atPath: linuxFolder.path) else {
            throw MousePointerError.noCursorFiles(themeName)
        }

        let destURL = uniqueDestination(in: folderURL,
                                        baseName: "\(themeName)-Linux.zip",
                                        isDirectory: false)
        let tmpURL = folderURL.appendingPathComponent(".\(UUID().uuidString).tmp")
        do {
            try ZipUtils.storeContents(folder: linuxFolder, to: tmpURL)
            try CursorLibraryService.replaceItem(at: destURL, with: tmpURL)
        } catch {
            try? FileManager.default.removeItem(at: tmpURL)
            throw error
        }
        return destURL
    }

    nonisolated private static func stagePoiExport(themeName: String, into folderURL: URL) throws -> URL {
        let service = CursorLibraryService.shared
        let srcFolder = service.resolveThemeFolder(named: themeName)

        if !service.isWorkshopTheme(named: themeName) {
            _ = try PoiV2Migration.upgradeIfNeeded(folder: srcFolder, themeName: themeName)
        }
        try PoiV2Finalizer.ensureDerived(folder: srcFolder, themeName: themeName)

        let staging = FileManager.default.temporaryDirectory
            .appendingPathComponent("MousePointer_export_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: staging) }
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)

        // 完整版：根元数据 + 数据源 + 两平台派生物 + 说明；不含 original/
        let exportNames = [
            ThemeProject.fileName,
            PoiV2.dataDirectoryName,
            PoiV2.windowsDirectoryName,
            PoiV2.linuxDirectoryName,
            PoiV2.previewCoverFileName,
            PoiV2.previewOverviewFileName,
            PoiV2.readmeFileName,
            PoiV2.readmeTextFileName,
        ]
        for name in exportNames {
            let source = srcFolder.appendingPathComponent(name)
            guard FileManager.default.fileExists(atPath: source.path) else { continue }
            try FileManager.default.copyItem(at: source,
                                             to: staging.appendingPathComponent(name))
        }

        let baseName = "\(themeName).poi"
        let destURL = uniqueDestination(in: folderURL, baseName: baseName, isDirectory: false)
        let tmpURL = folderURL.appendingPathComponent(".\(UUID().uuidString).tmp")
        do {
            // 依据《poi 文件指南》：poi 是 store 模式的 zip，根目录直接是项目文件
            try ZipUtils.storeContents(folder: staging, to: tmpURL)
            try CursorLibraryService.replaceItem(at: destURL, with: tmpURL)
        } catch {
            try? FileManager.default.removeItem(at: tmpURL)
            throw error
        }
        return destURL
    }

    /// 目标目录/文件已存在时另起序号，不覆盖用户已有内容
    nonisolated private static func uniqueDestination(in folderURL: URL, baseName: String, isDirectory: Bool) -> URL {
        let fm = FileManager.default
        var candidate = folderURL.appendingPathComponent(baseName)
        guard fm.fileExists(atPath: candidate.path) else { return candidate }

        let ext = isDirectory ? "" : (baseName as NSString).pathExtension
        let stem = isDirectory ? baseName : (baseName as NSString).deletingPathExtension
        var index = 2
        while fm.fileExists(atPath: candidate.path) {
            let name = ext.isEmpty ? "\(stem) \(index)" : "\(stem) \(index).\(ext)"
            candidate = folderURL.appendingPathComponent(name)
            index += 1
        }
        return candidate
    }

    /// 确保目录内有 install.inf（缺失时按《inf 文件指南》生成）
    nonisolated private static func ensureInfFile(in folder: URL, schemeName: String) throws {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
        let cursorFilenames = Set(files.filter { ["cur", "ani"].contains($0.pathExtension.lowercased()) }.map { $0.lastPathComponent })
        guard !cursorFilenames.isEmpty else { throw MousePointerError.noCursorFiles(schemeName) }

        if !files.contains(where: { $0.pathExtension.lowercased() == "inf" }) {
            try generateInf(cursors: cursorFilenames, schemeName: schemeName, outputDir: folder)
        }
    }

    // MARK: - Apply / Restore

    private var listSeparator: String {
        AppLanguage.current.isChinese ? "、" : ", "
    }

    private func applyTheme(named name: String) {
        guard !isApplying else { return }
        isApplying = true
        applyingThemeName = name

        Task {
            let result = await SystemCursorInstaller.applyThemeAsync(named: name)
            await MainActor.run {
                isApplying = false
                if result.success > 0 && result.failure == 0 {
                    if result.unmapped.isEmpty {
                        toast = .success(LF("已应用「%@」", name), detail: LF("%lld 个鼠标指针状态已生效", result.success))
                    } else {
                        toast = .success(
                            LF("已应用「%@」", name),
                            detail: LF("%lld 个成功；未映射到 macOS：%@", result.success, result.unmapped.joined(separator: listSeparator))
                        )
                    }
                } else if result.success > 0 {
                    toast = .info(
                        LF("应用「%@」完成", name),
                        detail: LF("%lld 个成功，%lld 个失败（详见日志）", result.success, result.failure)
                    )
                } else {
                    toast = .failure(LF("应用「%@」失败", name), detail: L("没有可映射到 macOS 的鼠标指针状态"))
                }
            }
        }
    }

    private func restoreSystemCursors() {
        guard !isApplying else { return }
        isApplying = true
        applyingThemeName = "系统默认鼠标指针"

        Task {
            await SystemCursorInstaller.restoreAllCursorsAsync()
            await MainActor.run {
                isApplying = false
                toast = .success("已恢复系统默认鼠标指针")
            }
        }
    }

    // MARK: - File pickers

    private func presentImportPanel() {
        let panel = NSOpenPanel()
        panel.title = L("选择要导入的鼠标指针文件")
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        // 不限制类型，允许 inf / poi / cur / ani / zip / 文件夹等所有格式
        let completion: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK else { return }
            let urls = panel.urls
            DispatchQueue.main.async {
                if !urls.isEmpty {
                    importThemes(from: urls)
                }
            }
        }
        // 不要 attach 到正在关闭的选项 sheet 上；稍等一拍后以独立面板打开，
        // 否则 NSOpenPanel 会跟着旧 sheet 一起被收掉。
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            NSApp.activate(ignoringOtherApps: true)
            panel.begin(completionHandler: completion)
        }
    }

    private func selectFolder(title: String) -> URL? {
        let panel = NSOpenPanel()
        panel.title = L(title)
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        let response = panel.runModal()
        return response == .OK ? panel.urls.first : nil
    }

    // MARK: - States

    private var loadingView: some View {
        VStack(spacing: 16) {
            ProgressView().scaleEffect(1.2)
            Text("正在加载鼠标指针库...")
                .foregroundColor(.secondary)
                .font(.callout)
        }
        .frame(maxWidth: .infinity, maxHeight: 300)
    }

    private var emptyView: some View {
        VStack(spacing: 16) {
            Image(systemName: "square.grid.2x2")
                .font(.system(size: 48))
                .foregroundColor(.secondary.opacity(0.4))
            Text("还没有导入鼠标指针")
                .foregroundColor(.secondary)
            Text("点击右上角「新建鼠标指针项目」创建或导入，也可以把鼠标指针文件夹直接拖进窗口")
                .font(.caption)
                .foregroundColor(.secondary.opacity(0.6))
        }
        .frame(maxWidth: .infinity, maxHeight: 300)
    }

    private var noSearchResultView: some View {
        VStack(spacing: 12) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 36))
                .foregroundColor(.secondary.opacity(0.4))
            Text(searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                 ? L("这个分类下还没有鼠标指针")
                 : LF("没有匹配「%@」的鼠标指针", searchText))
                .foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: 300)
    }
}
