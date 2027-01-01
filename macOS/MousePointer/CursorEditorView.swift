//
//  CursorEditorView.swift
//  MousePointer
//

import SwiftUI
import AppKit
import UniformTypeIdentifiers

// MARK: - 鼠标指针状态编辑窗口（三段式布局）

private let frameSpacing: CGFloat = 2
/// 帧格下方预留的空间：当前帧的底部高亮条画在格子下面，
/// 需要一点余量，否则会被容器边缘裁掉。
private let frameBottomHighlightSpace: CGFloat = 10

/// 中间栏的尺寸计算。
///
/// 抽成纯函数是为了能直接对**极端窗口尺寸**做测试 ——
/// 这些取值靠肉眼看很容易漏掉重叠或过小的情形。
/// 中间栏的尺寸计算。
///
/// 抽成纯函数是为了能对**极端窗口尺寸**做测试 —— 这些取值靠肉眼看很容易漏。
///
/// **不要在这里引入依赖父级高度的推导**：内容高度一旦参与容器高度计算，
/// AppKit 约束引擎会陷入循环并抛异常中止（真实崩溃教训，见 cursorContentCenter）。
/// 画布高度所以是固定上限，只让宽度自适应。
nonisolated enum EditorLayoutMath {
    static let canvasMin: CGFloat = 150
    static let canvasMax: CGFloat = 320
    /// 画布区域的高度预算：编辑器最小高度 500pt 下，
    /// 减去留白 48、序列 79、控制条 62、间距 40 后仍有余量。
    static let canvasChrome: CGFloat = 24
    /// 中间栏上下留白（空间不足时收紧）
    static let compactPadding: CGFloat = 8
    static let compactHeightThreshold: CGFloat = 420
    static let playbackRowHeight: CGFloat = 66

    /// 中间栏上下留白：空间不足时收紧
    static func padding(paneHeight: CGFloat) -> CGFloat {
        paneHeight < compactHeightThreshold ? compactPadding : normalPadding
    }

    /// 画布之外的部分占用多少高度。
    /// 帧序列**总是**占一块高度；播放控件只在多帧（hasPlayback）时才有。
    static func otherContentHeight(spriteRowHeight: CGFloat, hasPlayback: Bool) -> CGFloat {
        spriteRowHeight
            + (hasPlayback ? playbackRowHeight + spacing : 0)
            + spacing
    }
    static let canvasWidthRatio: CGFloat = 0.72
    static let spacing: CGFloat = 20
    static let normalPadding: CGFloat = 24

    /// 画布边长：宽高同时约束后夹在上下限之间。
    ///
    /// - 栏很窄：保下限，宁可让外层滚动也不把画布缩到看不清
    /// - 窗口很矮：保下限，改由外层纵向滚动兜底，避免各块互相挤压
    /// - 空间充足：不超过上限，免得像素画被拉得过大
    static func canvasSide(paneWidth: CGFloat, availableHeight: CGFloat) -> CGFloat {
        let byWidth = max(paneWidth * canvasWidthRatio, canvasMin)
        let byHeight = max(availableHeight - canvasChrome, canvasMin)
        return min(min(byWidth, byHeight), canvasMax)
    }

    /// 中间栏左右留白：栏很窄时收紧，把宽度让给画布
    static let compactHorizontalPadding: CGFloat = 10
    static let compactWidthThreshold: CGFloat = 320
    static let normalHorizontalPadding: CGFloat = 24

    static func horizontalPadding(paneWidth: CGFloat) -> CGFloat {
        paneWidth < compactWidthThreshold ? compactHorizontalPadding : normalHorizontalPadding
    }
}

/// 一次待确认的“疑似精灵图”导入
private struct SpriteSheetQuestion: Identifiable {
    let id = UUID()
    let image: NSImage
    let fileName: String
    let state: String
    let append: Bool
    let candidate: SpriteSheetCandidate
}

struct CursorEditorView: View {
    let themeName: String

    @State var cursors: [CursorDisplayItem] = []
    @State private var selectedID: String?
    @State private var isLoading = true

    // 项目元数据（保存在主题项目内的 MousePointer.json）
    @State var themeInfo = ThemeProject(name: "")
    /// 用 item 形式展示表单：入口模式随这次展示一起传过去，
    /// 避免「先改状态再置 true」时 sheet 内容拿到旧模式（第一次打开不勾选的问题）
    @State private var projectSheet: ProjectEditorPresentation?

    struct ProjectEditorPresentation: Identifiable {
        let id = UUID()
        let mode: ProjectEditorSheet.EntryMode
    }
    /// 导入图片后的提示（例如"已按精灵图拆成 N 帧"）
    @State private var importNotice: String?
    /// 待确认的精灵图导入
    @State private var spriteSheetImport: SpriteSheetImportRequest?
    /// 检测到疑似精灵图时，先问用户图片类型，再决定是否打开切图编辑器。
    @State private var spriteSheetQuestion: SpriteSheetQuestion?

    /// 通知库页面刷新。编辑器和库是两个窗口，改完内容库需要知道自己过时了。
    func notifyThemeContentChanged() {
        NotificationCenter.default.post(name: .themeContentDidChange,
                                        object: nil,
                                        userInfo: ["themeName": themeName])
    }
    /// 用户手动展开过的分组
    @State private var expandedStateGroups = Set<String>()
    /// 用户手动收起过的分组
    @State private var collapsedStateGroups = Set<String>()

    // 备选&未识别组
    @State private var renamingAlternativeID: String?
    @State private var renameAlternativeDraft = ""
    @FocusState private var renameAlternativeFocus: String?

    // 动画控制
    @State private var isPlaying = true
    /// 被"激活"的帧（再次点击当前帧）：显示整框高亮并弹出复制/删除浮层
    @State private var activeFrameIndex: Int?
    /// 预览缩放倍数（相对编辑器默认显示大小）。**只影响显示，不改文件尺寸。**
    /// 预览缩放倍数（相对鼠标指针真实分辨率）。
    /// nil 表示"自动适应可用区域"；**只影响显示，不改保存的文件尺寸。**
    @State private var previewScale: CGFloat?
    /// 缩放面板是否展开
    @State private var showZoomPopover = false
    /// 中部是否正有图片拖进来（用于高亮提示可放）
    @State private var isMiddleDropTargeted = false
    /// 左栏里正被拖入的状态（用于高亮该行）
    @State private var dropTargetedState: String?
    /// 文件拖到列表空白区域时高亮整块列表
    @State private var isSidebarDropTargeted = false
    /// 正在拖拽的帧下标
    @State private var draggingFrameIndex: Int?
    /// 拖拽落点目标下标（用于画插入标记）
    @State private var dropTargetFrameIndex: Int?
    @State private var currentFrameIndex = 0
    @State private var timer: Timer?
    @State private var showHotspot = true
    /// 「技术细节」是否展开。
    /// 不用 DisclosureGroup：它在 Form 里的点击区域不可靠（实测点不动），
    /// 因此自己做展开/收起。
    @State private var showTechDetails = false

    // Inspector 可编辑字段
    @State private var editedFpsText: String = ""
    @State private var editedHotspotXText: String = ""
    @State private var editedHotspotYText: String = ""

    // 热点拖拽
    @State private var isDraggingHotspot = false
    @State private var dragStartHotspotX = 0
    @State private var dragStartHotspotY = 0

    // 编辑工作目录（zip/poi 主题解压后的目录）
    @State var workingFolder: URL?
    /// 延迟保存任务（debounce，避免每次按键都写盘）
    @State var saveTask: Task<Void, Never>?
    @State var pendingParameterIDs: Set<String> = []
    /// 本次窗口里是否真的改过鼠标指针（没改就不在关闭时落盘）
    @State var hasCursorEdits = false
    /// 打开编辑器时的项目信息快照，用来判断项目信息是否真的变了
    @State var loadedThemeInfo: ThemeProject?
    /// Inspector 字段的初始文本；只有用户真的改了字段才触发保存
    @State private var baselineFpsText = ""
    @State private var baselineHotspotXText = ""
    @State private var baselineHotspotYText = ""

    // 创意工坊发布
    // 写盘失败提示（保存/重命名/重新打包）
    @State var saveFailedMessage: String?
    @State var repackFailedMessage: String?

    var body: some View {
        // 左中右三栏常驻，左侧状态列表不允许收起。
        //
        // 与主窗口同理（详见 AppMainWindow 里的说明）：用常量绑定把列可见性钉在 .all。
        // 「收起侧边栏」按钮由 SidebarToggleHider 隐藏，切回某些页面时可能闪一帧，
        // 该闪动目前无解，等系统 API 有变化时再处理。
        NavigationSplitView(columnVisibility: .constant(.all)) {
            cursorListSidebar
                .navigationSplitViewColumnWidth(min: 220, ideal: 240, max: 300)
        } content: {
            cursorContentCenter
        } detail: {
            cursorInspectorDetail
                .navigationSplitViewColumnWidth(min: 260, ideal: 300, max: 340)
        }
        // 同主窗口：隐藏（而非移除）「收起侧边栏」按钮
        .hidingSidebarToggle()
        // 编辑器窗口不使用毛玻璃：窗口透明会让中栏/标题栏透出桌面，
        // 且系统 .inspector 相关的窗口透明组合不够稳定。
        // 只有主窗口遵循「窗口效果」设置。
        .navigationTitle(AppBrand.windowTitle)
        .navigationSubtitle(editorSubtitle)
        .toolbar {
            ToolbarItem(placement: .automatic) {
                Button {
                    projectSheet = ProjectEditorPresentation(mode: .publish)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "square.and.arrow.up")
                        Text(L(isPublishedToWorkshop ? "更新创意工坊作品" : "发布至创意工坊"))
                    }
                }
                .help(isPublishedToWorkshop
                      ? "编辑项目信息，并更新已发布的创意工坊作品"
                      : "编辑项目信息，并发布到 Steam 创意工坊")
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("完成") {
                    NSApp.keyWindow?.close()
                }
            }
        }
        .frame(minWidth: 800, idealWidth: 1000, maxWidth: .infinity,
               minHeight: 500, idealHeight: 600, maxHeight: .infinity)
        .task {
            await loadCursors()
            themeInfo = CursorLibraryService.shared.loadThemeInfo(named: themeName, workingFolder: workingFolder)
            if saveFailedMessage == nil && renameCursorFilesToSaveGuide() { hasCursorEdits = true }
            loadedThemeInfo = themeInfo
        }
        .sheet(item: $projectSheet) { presentation in
            ProjectEditorSheet(
                themeName: themeName,
                workingFolder: workingFolder,
                themeInfo: $themeInfo,
                onClose: { projectSheet = nil },
                entryMode: presentation.mode
            )
        }
        .alert("这张图片是精灵图吗？", isPresented: Binding(
            get: { spriteSheetQuestion != nil },
            // 不在 setter 里清数据：按钮动作本身需要读取这次检测结果。
            set: { _ in }
        )) {
            Button("是，按精灵图导入") {
                confirmSpriteSheetQuestion(asSpriteSheet: true)
            }
            Button("不是，作为单张图片") {
                confirmSpriteSheetQuestion(asSpriteSheet: false)
            }
            Button("取消", role: .cancel) {
                spriteSheetQuestion = nil
            }
        } message: {
            Text("检测到这张图片可能由多帧鼠标指针排列而成。选择“是”会打开切图编辑器，你仍可以在里面调整参数。")
        }
        .sheet(item: $spriteSheetImport) { request in
            SpriteSheetImportSheet(
                request: request,
                onCancel: { spriteSheetImport = nil },
                onImport: { frames, fps in
                    spriteSheetImport = nil
                    importSpriteSheet(frames: frames, request: request, fps: fps)
                },
                onSingle: {
                    spriteSheetImport = nil
                    importSpriteSheet(frames: [request.image], request: request, fps: 12)
                }
            )
        }
        .onChange(of: renameAlternativeFocus) { oldValue, newValue in
            if oldValue != nil, oldValue != newValue, renamingAlternativeID != nil {
                commitAlternativeRename()
            }
        }
        .onChange(of: selectedID) { _, _ in
            currentFrameIndex = 0
            isPlaying = true
            if let cursor = selectedCursor {
                syncInspector(cursor)
                startTimer(cursor: cursor)
            }
        }
        .onChange(of: isPlaying) { _, newValue in
            if newValue, let cursor = selectedCursor {
                startTimer(cursor: cursor)
            } else {
                stopTimer()
            }
        }
        .alert("保存失败", isPresented: Binding(
            get: { saveFailedMessage != nil },
            set: { if !$0 { saveFailedMessage = nil } }
        )) {
            Button("好", role: .cancel) { saveFailedMessage = nil }
        } message: {
            Text(L(saveFailedMessage ?? ""))
        }
        .alert("重新打包失败", isPresented: Binding(
            get: { repackFailedMessage != nil },
            set: { if !$0 { repackFailedMessage = nil } }
        )) {
            Button("好", role: .cancel) { repackFailedMessage = nil }
        } message: {
            Text(LF("%@\n\n原压缩包未被修改，可以重新打开编辑窗口再试一次。", repackFailedMessage ?? ""))
        }
        .onDisappear {
            flushAndFinalizeOnClose()
        }
        // App 退出（⌘Q / 注销 / 关机）时窗口不一定会走 onDisappear，
        // 这里同步落盘并回写，避免最后一次修改丢失。
        .onReceive(NotificationCenter.default.publisher(for: .appWillTerminate)) { _ in
            flushAndFinalizeOnClose()
        }
    }

    /// 是否由**当前账号**发布过（决定工具栏显示「发布」还是「更新」）。
    /// 导入别人的作品时带着原作者的工坊信息，不能显示成更新。
    private var isPublishedToWorkshop: Bool {
        ThemeOriginClassifier.isAuthoredByCurrentUser(
            hasWorkshopInfo: themeInfo.workshop?.isPublished == true,
            ownerSteamID: themeInfo.workshop?.steamId.flatMap(UInt64.init),
            currentSteamID: SteamService.shared.currentStatus().steamID == 0
                ? nil : SteamService.shared.currentStatus().steamID
        )
    }

    // MARK: - 左侧 Sidebar

    private var cursorListSidebar: some View {
        Group {
            if isLoading {
                ProgressView("加载中...")
                    .padding()
            } else {
                VStack(spacing: 0) {
                    projectSettingsCard
                    Divider()
                        .padding(.horizontal, 8)
                    // 全部支持的状态永远都在这里，只区分"有没有内容"。
                    // 点击只是选中 —— 状态的存废由"是否放了图"决定，不需要添加/删除动作。
                    ScrollViewReader { listProxy in
                    List(selection: $selectedID) {
                        ForEach(stateGroups) { group in
                            Section {
                                if isGroupExpanded(group) {
                                    ForEach(group.items, id: \.rowIdentity) { stateRow($0) }
                                }
                            } header: {
                                groupHeader(group)
                            }
                        }
                    }
                    .listStyle(.sidebar)
                    // 给列表底部留一点滚出空间：备选组在最后，
                    // 组头的 + 按钮不能贴着窗口底边，否则点击区域会被裁掉。
                    .contentMargins(.bottom, 22, for: .scrollContent)
                    .safeAreaInset(edge: .bottom, spacing: 0) {
                        // 备选组在最后，给底部留出可点击的窗口内边距，
                        // 避免组头的 + 按钮贴到窗口底边、点击区域被裁掉。
                        Color.clear.frame(height: 24)
                    }
                    // 拖到列表空白处也接收：多文件按文件名自动分配，
                    // 单个文件落到当前选中的状态上
                    .dropDestination(for: URL.self) { urls, _ in
                        isSidebarDropTargeted = false
                        guard !urls.isEmpty else { return false }
                        if urls.count > 1, applyAutoAssignedDrop(urls) { return true }
                        guard urls.count == 1,
                              let id = selectedID,
                              ThemeContentStore.isValidStateName(editorStateName(id)) else { return false }
                        handleDroppedImages(urls, state: editorStateName(id), append: false)
                        return true
                    } isTargeted: { targeted in
                        // 多文件拖拽 = 按文件名分配，高亮整块列表；
                        // 单文件拖拽到空白处没有明确目标行，不高亮。
                        isSidebarDropTargeted = targeted && isMultiFileDrag
                        if isSidebarDropTargeted { dropTargetedState = nil }
                    }
                    .overlay {
                        if isSidebarDropTargeted {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(Color.accentColor.opacity(0.7),
                                              style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                                .padding(4)
                                .allowsHitTesting(false)
                        }
                    }
                    // 换状态后不保留上一个状态的导入提示与帧激活状态
                    .onChange(of: selectedID) { _, _ in
                        importNotice = nil
                        activeFrameIndex = nil
                        previewScale = nil
                    }
                    .onChange(of: renamingAlternativeID) { _, id in
                        guard let id else { return }
                        DispatchQueue.main.async {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                listProxy.scrollTo("state-\(id)", anchor: .center)
                            }
                        }
                    }
                    }
                }
            }
        }
    }

    // MARK: - 状态列表

    /// 列表分组：常用（不可折叠）+ 更多（默认折叠）
    private var stateGroups: [CursorStateListGroup] {
        CursorStateListModel.groups(
            materialized: Set(cursors.map(\.id)),
            alternativeIDs: cursors.map(\.id).filter(isAlternativeStateID),
            emptyAlternativeNames: themeInfo.alternativeStates.filter { name in
                !cursors.contains { $0.id == name }
            }
        )
    }

    /// Section 的 header 本身不能折叠，所以自己画一个可点的头部。
    /// 项数为 0 的组直接不显示，免得出现空标题。
    @ViewBuilder
    private func groupHeader(_ group: CursorStateListGroup) -> some View {
        if group.items.isEmpty && group.kind != .alternatives {
            EmptyView()
        } else if group.kind == .alternatives {
            alternativeGroupHeader(group)
        } else if group.isCollapsible {
            let expanded = isGroupExpanded(group)
            Button {
                if expanded {
                    expandedStateGroups.remove(group.title)
                    collapsedStateGroups.insert(group.title)
                } else {
                    collapsedStateGroups.remove(group.title)
                    expandedStateGroups.insert(group.title)
                }
            } label: {
                headerLabel(group, showsChevron: true, expanded: expanded)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help(expanded ? LF("收起「%@」", group.title) : LF("展开「%@」", group.title))
        } else {
            // 不可折叠的组：只显示标题，不做成按钮
            headerLabel(group, showsChevron: false, expanded: true)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func alternativeGroupHeader(_ group: CursorStateListGroup) -> some View {
        HStack(spacing: 5) {
            Text(L(group.title))
                .font(.caption)
            Text("\(group.items.count)")
                .font(.caption2)
                .foregroundStyle(.tertiary)

            Spacer(minLength: 4)

            Button {
                beginAddingAlternativeState()
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: 20, height: 20)
                    .background(Circle().fill(Color.primary.opacity(0.07)))
            }
            .buttonStyle(.plain)
            .help("添加备选鼠标指针状态")
        }
        .foregroundStyle(.secondary)
    }

    @ViewBuilder
    private func headerLabel(_ group: CursorStateListGroup,
                            showsChevron: Bool,
                            expanded: Bool) -> some View {
        HStack(spacing: 4) {
            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .rotationEffect(.degrees(expanded ? 90 : 0))
            }
            Text(L(group.title))
                .font(.caption)
            Text("\(group.items.count)")
                .font(.caption2)
                .foregroundStyle(.tertiary)
            Spacer()
        }
        .contentShape(Rectangle())
    }

    /// 在集合里 = 用户改过这个组的展开状态。这样默认值与用户操作语义不打架：
    /// 默认折叠的组一开始不在集合里（表现为折叠），点开就进集合。
    private func isGroupExpanded(_ group: CursorStateListGroup) -> Bool {
        guard group.isCollapsible else { return true }
        if expandedStateGroups.contains(group.title) { return true }
        if collapsedStateGroups.contains(group.title) { return false }
        return !group.isCollapsedByDefault
    }

    /// 已有状态：显示缩略图，可点选。
    /// 未添加：淡显并带「+」，点一下写入空白鼠标指针。
    @ViewBuilder
    private func stateRow(_ state: CursorStateListItem) -> some View {
        let item = cursors.first { $0.id == state.id }
        let isAlternative = isAlternativeStateID(state.id)
        HStack(spacing: 10) {
            if let firstFrame = item?.frames.first {
                Image(nsImage: firstFrame)
                    .resizable()
                    .interpolation(.none)
                    .frame(width: 34, height: 34)
                    .clipShape(RoundedRectangle(cornerRadius: 4))
            } else {
                // 还没有内容：虚线框里放一个加号，
                // 「可以放东西」这个提示直接落在缩略图的位置上（而不是挤到行尾）
                RoundedRectangle(cornerRadius: 4)
                    .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
                    .foregroundStyle(.secondary.opacity(0.5))
                    .frame(width: 34, height: 34)
                    .overlay {
                        Image(systemName: "plus")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.secondary.opacity(0.6))
                    }
            }

            VStack(alignment: .leading, spacing: 1) {
                if isAlternative && renamingAlternativeID == state.id {
                    TextField("", text: $renameAlternativeDraft)
                        .textFieldStyle(.roundedBorder)
                        .font(.callout)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .focused($renameAlternativeFocus, equals: state.id)
                        .onAppear { focusRenameField(state.id) }
                        .onSubmit { commitAlternativeRename() }
                        .onExitCommand { cancelAlternativeRename() }
                } else {
                    Text(state.displayName)
                        .font(.callout)
                        .lineLimit(1)
                }
                if let when = CursorStateCatalog.whenAppears(for: state.id) {
                    Text(when)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                } else if isAlternative && !state.hasContent {
                    Text("可选 / 未识别")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

        }
        .padding(.vertical, 2)
        .opacity(state.hasContent ? 1 : 0.55)
        .contentShape(Rectangle())
        // 每一行都必须有**唯一** tag：先前未添加的行统一给 nil，
        // 一个 List 里出现大量重复 tag，选择机制会被破坏（点了没反应）。
        .tag(state.id)
        .help(isAlternative
              ? (state.hasContent
                 ? L("备选鼠标指针；右键可指定替换到上方状态，或删除此状态")
                 : LF("把图片、.cur 或 .ani 拖到这一行即可放入「%@」", state.displayName))
              : (state.hasContent
                 ? LF("编辑「%@」；也可以把图片、.cur 或 .ani 拖到这一行", state.displayName)
                 : LF("把图片、.cur 或 .ani 拖到这一行即可放入「%@」", state.displayName)))
        // 从访达拖到某一行：多文件按文件名自动分配到各自状态；
        // 单个文件（或文件名认不出状态）替换当前这一行。
        .dropDestination(for: URL.self) { urls, _ in
            dropTargetedState = nil
            isSidebarDropTargeted = false
            guard !urls.isEmpty else { return false }
            if urls.count > 1, applyAutoAssignedDrop(urls) { return true }
            handleDroppedImages(urls, state: state.id, append: false)
            return true
        } isTargeted: { targeted in
            // 多文件拖拽会按文件名分配到多个状态：高亮整块列表而不是单行。
            if targeted, isMultiFileDrag {
                isSidebarDropTargeted = true
                if dropTargetedState == state.id { dropTargetedState = nil }
            } else if targeted {
                dropTargetedState = state.id
            } else if dropTargetedState == state.id {
                dropTargetedState = nil
            }
        }
        .overlay {
            if dropTargetedState == state.id {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(Color.accentColor, lineWidth: 2)
            }
        }
        .id("state-\(state.id)")
        .contextMenu {
            if isAlternative {
                Button("重命名…") {
                    beginRenamingAlternativeState(state.id)
                }
                if state.hasContent {
                    Menu("指定替换状态") {
                        ForEach(Array(CURSOR_TYPE_DISPLAY_ORDER.enumerated()), id: \.element) { index, target in
                            if index > 0,
                               !CursorStateListModel.isCommon(target),
                               CursorStateListModel.isCommon(CURSOR_TYPE_DISPLAY_ORDER[index - 1]) {
                                Divider()
                            }
                            Button(cursorDisplayName(for: target)) {
                                replaceStandardState(target, withAlternative: state.id)
                            }
                        }
                    }
                }
                Button("删除此鼠标指针状态", role: .destructive) {
                    deleteAlternativeState(state.id)
                }
            } else if state.hasContent {
                Button("移除内容…", role: .destructive) { removeContent(forState: editorStateName(state.id)) }
            } else {
                Text("还没有内容")
            }
        }
    }

    // MARK: - 项目设置卡片

    private var projectSettingsCard: some View {
        Button {
            projectSheet = ProjectEditorPresentation(mode: .projectInfo)
        } label: {
            HStack(spacing: 10) {
                // 左侧预览图
                Group {
                    if let previewFrame = cursors.first?.frames.first {
                        Image(nsImage: previewFrame)
                            .resizable()
                            .interpolation(.none)
                            .aspectRatio(contentMode: .fit)
                            .frame(width: 64)
                    } else {
                        RoundedRectangle(cornerRadius: 8)
                            .fill(.quaternary)
                            .frame(width: 64, height: 64)
                    }
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text(themeInfo.name)
                        .font(.title2)
                        .fontWeight(.bold)
                        .lineLimit(2)
                        .foregroundColor(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("鼠标指针设置")
                        .foregroundStyle(.secondary)
                        .font(.callout)
                        .fontWeight(.light)
                }

                Spacer()
            }
            .padding() // 内边距，避免内容贴边
            .background(
                RoundedRectangle(cornerRadius: 12)
                    .fill(Color(.systemGray))
                    .opacity(0.25)
            )
        }
        .buttonStyle(.plain)
        .padding(12)
    }

    // MARK: - 中间内容区

    @ViewBuilder
    private var cursorContentCenter: some View {
        Group {
        if let cursor = selectedCursor {
            // 可滚动：窗口变矮时内容不再被压扁，也不会跑出可视区域。
            GeometryReader { outer in
                // 帧序列**始终显示**（单帧时就是一格，之后还要在这个区域做别的设计）；
                // 播放控件（上一帧/播放暂停/下一帧）只有多帧时才有意义。
                let hasPlayback = cursor.frames.count > 1
                let others = EditorLayoutMath.otherContentHeight(
                    // 帧序列所在的容器现在还包含上方的帧操作工具条
                    spriteRowHeight: spriteRowHeight(spriteFrameMax) + frameToolbarHeight,
                    hasPlayback: hasPlayback)

                // 画布边长在这里算：顶部工具条的百分比与实际尺寸也要用它
                let availableForCanvas = outer.size.height - others - contentPadding * 2
                    - previewToolbarHeight
                let canvasSide = EditorLayoutMath.canvasSide(
                    paneWidth: outer.size.width
                        - EditorLayoutMath.horizontalPadding(paneWidth: outer.size.width) * 2,
                    availableHeight: availableForCanvas)

                VStack(spacing: 0) {
                    previewToolbar(cursor, canvasSide: canvasSide)
                    ScrollView(.vertical) {
                    VStack(spacing: contentSpacing) {
                        previewCanvas(cursor,
                                      canvasSide: canvasSide,
                                      availableHeight: availableForCanvas)

                        spriteSheetSection(cursor, paneWidth: outer.size.width)

                        if hasPlayback {
                            playbackControls(cursor)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, EditorLayoutMath.padding(paneHeight: outer.size.height))
                    // 内容不足一屏时垂直居中。
                    // **不能写成 .frame(minHeight: outer.size.height)** ——
                    // 那会让内容的最小高度等于容器高度，分栏的 min/max 尺寸约束陷入循环，
                    // AppKit 抛异常中止（真实崩溃）。
                    // containerRelativeFrame 只是读容器高度来设定自身高度，不产生最小尺寸约束。
                    .containerRelativeFrame(.vertical, alignment: .center) { length, _ in
                        max(length, 0)
                    }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // 从访达把图片拖进中部 → 追加到当前鼠标指针状态的帧序列末尾
            .dropDestination(for: URL.self) { urls, _ in
                guard !urls.isEmpty, let id = selectedID else { return false }
                handleDroppedImages(urls, state: editorStateName(id), append: true)
                isMiddleDropTargeted = false
                return true
            } isTargeted: { isMiddleDropTargeted = $0 }
            .overlay {
                if isMiddleDropTargeted {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.accentColor,
                                      style: StrokeStyle(lineWidth: 2, dash: [7, 5]))
                        .padding(8)
                        .allowsHitTesting(false)
                }
            }
        } else if let state = selectedStateWithoutContent {
            // 选中了一个还没有内容的状态：这里给出唯一有意义的下一步。
            // 状态本来就"在"，所以不叫添加，而是给它放内容。
            VStack(spacing: 12) {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                    .foregroundStyle(.secondary.opacity(0.35))
                    .frame(width: 160, height: 160)
                    .overlay {
                        Image(systemName: "photo.badge.plus")
                            .font(.system(size: 30))
                            .foregroundStyle(.secondary.opacity(0.5))
                    }

                Text(LF("「%@」还没有内容", state))
                    .foregroundColor(.secondary)
                if let when = CursorStateCatalog.whenAppears(for: state) {
                    Text(when)
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }

                Button {
                    importImagesForSelectedState()
                } label: {
                    Label("选择图片…", systemImage: "photo.on.rectangle.angled")
                }
                .buttonStyle(.borderedProminent)
                .padding(.top, 4)

                Text("单张图为静态鼠标指针，多张图为动画；也会自动识别精灵图，拖进来即可")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // 拖图片进来即可给这个状态放内容
            .dropDestination(for: URL.self) { urls, _ in
                guard !urls.isEmpty else { return false }
                handleDroppedImages(urls, state: state, append: false)
                isMiddleDropTargeted = false
                return true
            } isTargeted: { isMiddleDropTargeted = $0 }
            .overlay {
                if isMiddleDropTargeted {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.accentColor,
                                      style: StrokeStyle(lineWidth: 2, dash: [7, 5]))
                        .padding(8)
                        .allowsHitTesting(false)
                }
            }
        } else {
            VStack {
                Image(systemName: "cursorarrow")
                    .font(.system(size: 36))
                    .foregroundColor(.secondary.opacity(0.4))
                Text("从左侧选择一个鼠标指针状态")
                    .foregroundColor(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        }
        .overlay(alignment: .bottom) {
            if let importNotice, !importNotice.isEmpty {
                Text(importNotice)
                    .font(.caption)
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(.regularMaterial, in: Capsule())
                    .overlay(Capsule().stroke(Color.primary.opacity(0.08), lineWidth: 1))
                    .shadow(color: .black.opacity(0.15), radius: 8, y: 3)
                    .padding(.bottom, 14)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: importNotice)
        .task(id: importNotice) {
            guard importNotice != nil else { return }
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            withAnimation { importNotice = nil }
        }
    }

    // MARK: - 鼠标指针预览画布

    /// 画布尺寸范围。随中间栏宽度自适应，但不超过上限，
    /// 避免在大窗口里被拉得过大、像素画失去细节。
    /// 中间栏顶部预览工具条占用的高度（用于高度预算）
    private let previewToolbarHeight: CGFloat = 28

    /// 帧序列上方那行帧操作工具条占用的高度（用于高度预算）。
    /// 含：上内边距 6 + 按钮行约 20 + 与序列的间距 2，再留一点余量。
    private let frameToolbarHeight: CGFloat = 34

    private var previewCanvasMin: CGFloat { EditorLayoutMath.canvasMin }
    private var contentSpacing: CGFloat { EditorLayoutMath.spacing }
    private var contentPadding: CGFloat { EditorLayoutMath.normalPadding }

    private func previewCanvas(_ cursor: CursorDisplayItem,
                               canvasSide: CGFloat,
                               availableHeight: CGFloat) -> some View {
        // 边长由 cursorContentCenter 算好传进来（顶部工具条也要用它算百分比）。
        // 这里只负责摆放：外框高度取「可用高度」而不是固定值，
        // 否则画布居中后留下的空档会让相邻控件贴到一起。
        canvasBody(cursor,
                   displaySize: displaySize(for: cursor, canvasSide: canvasSide))
            .frame(maxWidth: .infinity,
                   minHeight: max(canvasSide, EditorLayoutMath.canvasMin),
                   alignment: .center)
            .frame(height: max(availableHeight.isFinite ? availableHeight : EditorLayoutMath.canvasMax,
                               EditorLayoutMath.canvasMin))
    }

    /// 当前生效的缩放倍数。
    ///
    /// `previewScale` 为 nil 表示"自动适应可用区域"：把鼠标指针放到能放下的最大尺寸，
    /// 但最多放大 12 倍（32×32 放大到 384pt 已经足够看清像素）。
    private func effectiveScale(for cursor: CursorDisplayItem, canvasSide: CGFloat) -> CGFloat {
        if let previewScale { return previewScale }
        let fit = canvasSide / max(naturalSize(of: cursor), 1)
        return min(fit, 12)
    }

    /// 画布显示尺寸 = 鼠标指针分辨率 × 缩放。
    /// 棋盘格也按这个尺寸画，用户就能直接看出这个状态的实际画布大小。
    private func displaySize(for cursor: CursorDisplayItem, canvasSide: CGFloat) -> CGFloat {
        naturalSize(of: cursor) * effectiveScale(for: cursor, canvasSide: canvasSide)
    }

    /// 鼠标指针原始像素宽度（用来算"实际尺寸"）
    private func naturalSize(of cursor: CursorDisplayItem) -> CGFloat {
        if let rep = cursor.frames.first?.representations.first, rep.pixelsWide > 0 {
            return CGFloat(rep.pixelsWide)
        }
        return max(cursor.frames.first?.size.width ?? 32, 1)
    }

    // MARK: - 预览工具条（缩放 / 显示热点）

    /// 缩放按钮：未手动调整时显示「自动」，调整后显示百分比
    @ViewBuilder
    private func zoomButton(percent: Int) -> some View {
        let title = previewScale == nil ? L("自动") : "\(percent)%"
        if #available(macOS 26.0, *) {
            Button { showZoomPopover.toggle() } label: {
                HStack(spacing: 4) {
                    Text(title)
                        .font(.system(size: 13, weight: .medium))
                        .monospacedDigit()
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                }
            }
            .buttonStyle(.glass)
            .buttonBorderShape(.capsule)
            .controlSize(.regular)
            .fixedSize()
        } else {
            Button { showZoomPopover.toggle() } label: {
                HStack(spacing: 4) {
                    Text(title)
                        .font(.system(size: 13, weight: .medium))
                        .monospacedDigit()
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                }
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .controlSize(.regular)
            .fixedSize()
        }
    }

    /// 缩放面板的内容（两种按钮样式共用）。
    ///
    /// 这里用 popover 而不是 Menu：**菜单项只能是按钮，放不下滑块**。
    /// 百分比 = 显示尺寸 ÷ 鼠标指针真实分辨率，所以 100% 就是实际大小。
    @ViewBuilder
    private func zoomPanel(scale: CGFloat, maxScale: CGFloat, percent: Int) -> some View {
        let upper = max(maxScale, 0.3)

        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                Button("自动") { previewScale = nil }
                    .buttonStyle(.bordered)
                Button("实际尺寸") { previewScale = 1.0 }
                    .buttonStyle(.bordered)
                Spacer()
                Text(previewScale == nil ? L("自动") : "\(percent)%")
                    .font(.system(size: 12, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 8) {
                Button {
                    previewScale = max(scale / 1.25, 0.25)
                } label: {
                    Image(systemName: "minus.magnifyingglass")
                }
                .buttonStyle(.borderless)
                .disabled(scale <= 0.26)

                Slider(value: Binding(
                    get: { min(max(scale, 0.25), upper) },
                    set: { previewScale = $0 }
                ), in: 0.25...upper)
                .controlSize(.small)

                Button {
                    previewScale = min(scale * 1.25, upper)
                } label: {
                    Image(systemName: "plus.magnifyingglass")
                }
                .buttonStyle(.borderless)
                .disabled(scale >= upper - 0.01)
            }
        }
        .padding(14)
        .frame(width: 260)
    }

    /// 中间栏顶部右侧的两个按钮：    /// 中间栏顶部右侧的两个按钮：
    /// - 百分比菜单：**临时**改变画布里的显示尺寸，只影响编辑时的观感，不改保存的文件尺寸
    /// - 显示热点：与右侧面板的「显示热点」是同一个开关
    @ViewBuilder
    private func previewToolbar(_ cursor: CursorDisplayItem, canvasSide: CGFloat) -> some View {
        let natural = max(naturalSize(of: cursor), 1)
        let scale = effectiveScale(for: cursor, canvasSide: canvasSide)
        let percent = Int((scale * 100).rounded())
        // 放得下的最大倍数：画布再大也不会超过可用区域
        let maxScale = max(canvasSide / natural, 0.25)

        HStack(spacing: 8) {
            Spacer()

            // 显示热点：与右侧面板同一开关。放在左边。
            // macOS 26 起用 Liquid Glass 按钮样式（与系统工具栏同一套观感）；
            // 旧系统退回普通 bordered 样式。
            if #available(macOS 26.0, *) {
                if showHotspot {
                    Button { showHotspot = false } label: { Image(systemName: "scope") }
                        .buttonStyle(.glassProminent)
                        .buttonBorderShape(.circle)
                        .controlSize(.regular)
                        .help("隐藏热点")
                } else {
                    Button { showHotspot = true } label: { Image(systemName: "scope") }
                        .buttonStyle(.glass)
                        .buttonBorderShape(.circle)
                        .controlSize(.regular)
                        .help("显示热点")
                }
            } else {
                if showHotspot {
                    Button { showHotspot = false } label: { Image(systemName: "scope") }
                        .buttonStyle(.borderedProminent)
                        .buttonBorderShape(.circle)
                        .controlSize(.regular)
                        .help("隐藏热点")
                } else {
                    Button { showHotspot = true } label: { Image(systemName: "scope") }
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.circle)
                        .controlSize(.regular)
                        .help("显示热点")
                }
            }

            // 缩放：放在最右。默认不显示数字（"自动"），用户改过才显示百分比
            zoomButton(percent: percent)
                .help("临时调整预览大小（不影响保存的文件尺寸）")
                .popover(isPresented: $showZoomPopover, arrowEdge: .bottom) {
                    zoomPanel(scale: scale, maxScale: maxScale, percent: percent)
                }
        }
        .padding(.horizontal, EditorLayoutMath.horizontalPadding(paneWidth: canvasSide))
        .padding(.top, 6)
    }

    /// 画布 = 鼠标指针自己的画布。
    ///
    /// 棋盘格的尺寸**就是鼠标指针的分辨率 × 当前缩放**，不是一个固定的大方块 ——
    /// 这样用户能直接看出这个状态的实际画布多大、哪些区域是透明的。
    /// （先前棋盘格固定成大正方形，会让人误以为鼠标指针画布有那么大。）
    @ViewBuilder
    private func canvasBody(_ cursor: CursorDisplayItem,
                            displaySize: CGFloat) -> some View {
        ZStack {
            CheckerboardView()

            if cursor.frames.indices.contains(currentFrameIndex) {
                Image(nsImage: cursor.frames[currentFrameIndex])
                    .resizable()
                    .interpolation(.none)
                    .frame(width: displaySize, height: displaySize)
            }
        }
        .frame(width: displaySize, height: displaySize)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        // 热点浮层必须放在 clipShape **之后**：
        // 热点贴着画布边缘时，十字要能露出画布外面，被圆角裁掉会显示不全。
        // （遮罩与十字本身都在这一层，因此不受裁切影响。）
        .overlay {
            if cursor.frames.indices.contains(currentFrameIndex) {
                hotspotOverlay(for: cursor, displaySize: displaySize)
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.primary.opacity(0.12), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.10), radius: 10, y: 3)
    }

    // MARK: - 热点浮层

    @ViewBuilder
    private func hotspotOverlay(for cursor: CursorDisplayItem,
                                displaySize: CGFloat) -> some View {
        let imageSize = cursor.frames.first?.size ?? .zero
        let scaleX = imageSize.width > 0 ? displaySize / imageSize.width : 1
        let scaleY = imageSize.height > 0 ? displaySize / imageSize.height : 1

        if showHotspot, imageSize.width > 0 {
            // 遮罩只铺在画布范围内，并按画布圆角裁一下 ——
            // 它现在位于 clipShape 之外，不裁会露出直角
            Rectangle()
                .fill(Color.black.opacity(0.3))
                .frame(width: displaySize, height: displaySize)
                .clipShape(RoundedRectangle(cornerRadius: 10))

            hotspotCrosshair
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
                .position(
                    x: CGFloat(cursor.hotspotX) * scaleX,
                    y: CGFloat(cursor.hotspotY) * scaleY
                )
                .gesture(
                    DragGesture(minimumDistance: 1)
                        .onChanged { value in
                            if !isDraggingHotspot {
                                isDraggingHotspot = true
                                dragStartHotspotX = cursor.hotspotX
                                dragStartHotspotY = cursor.hotspotY
                            }
                            let deltaX = Int((value.translation.width / scaleX).rounded())
                            let deltaY = Int((value.translation.height / scaleY).rounded())
                            let maxX = Int(imageSize.width) - 1
                            let maxY = Int(imageSize.height) - 1
                            editedHotspotXText = "\(max(0, min(maxX, dragStartHotspotX + deltaX)))"
                            editedHotspotYText = "\(max(0, min(maxY, dragStartHotspotY + deltaY)))"
                        }
                        .onEnded { _ in
                            isDraggingHotspot = false
                            // 拖拽结束，保存当前鼠标指针到磁盘
                            if let id = selectedID,
                               let idx = cursors.firstIndex(where: { $0.id == id }) {
                                saveCursorToDisk(cursors[idx])
                            }
                        }
                )
        }
    }

    // MARK: - 播放控制

    private func playbackControls(_ cursor: CursorDisplayItem) -> some View {
        HStack(spacing: 16) {
            // 上一帧
            Button {
                selectFrame(max(currentFrameIndex - 1, 0))
            } label: {
                Image(systemName: "backward.frame.fill")
                    .font(.system(size: 15))
                    .frame(width: 34, height: 34)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(currentFrameIndex == 0)
            .help("上一帧")

            // 播放 / 暂停：主操作，做成实心圆
            Button {
                isPlaying.toggle()
            } label: {
                Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 48, height: 48)
                    .background(Circle().fill(Color.accentColor))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.space, modifiers: [])
            .help(isPlaying ? "暂停（空格）" : "播放（空格）")

            // 下一帧
            Button {
                selectFrame(min(currentFrameIndex + 1, cursor.frames.count - 1))
            } label: {
                Image(systemName: "forward.frame.fill")
                    .font(.system(size: 15))
                    .frame(width: 34, height: 34)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(currentFrameIndex == cursor.frames.count - 1)
            .help("下一帧")
        }
        // 左右等宽内边距：三个按钮在胶囊里居中对称
        .padding(.horizontal, 18)
        .padding(.vertical, 7)
        .background(Capsule().fill(Color.primary.opacity(0.05)))
    }

    // MARK: - 热点十字

    private var hotspotCrosshair: some View {
        ZStack {
            Rectangle()
                .fill(Color.orange)
                .frame(width: 22, height: 1.5)
            Rectangle()
                .fill(Color.orange)
                .frame(width: 1.5, height: 22)
        }
    }

    // MARK: - 精灵图区域

    /// 精灵图帧尺寸范围。随可用宽度自适应，帧少时略微放大，帧多时缩小以保证放得下。
    private let spriteFrameMin: CGFloat = 40
    private let spriteFrameMax: CGFloat = 64

    private func spriteRowHeight(_ frameSide: CGFloat) -> CGFloat {
        frameSide + frameBottomHighlightSpace + 8
    }

    private func spriteSheetSection(_ cursor: CursorDisplayItem, paneWidth: CGFloat) -> some View {
        // 容器里从上到下：帧操作工具条、帧序列。
        // 工具条与序列共用一个底板 —— 否则会变成两层卡片，层级太乱。
        VStack(spacing: 2) {
            frameToolbar(cursor)
                .padding(.horizontal, 10)
                .padding(.top, 6)

            // GeometryReader 必然撑满父级宽度，所以由它负责「定位」，
            // 帧序列本身不撑满（帧少时居中，不会两边空一大片）。
            GeometryReader { geo in
                let slots = CGFloat(max(cursor.frames.count, 1))
                let ideal = (geo.size.width - slots * frameSpacing) / slots
                let frameSide = min(max(ideal, spriteFrameMin), spriteFrameMax)
                let totalFullWidth = slots * (frameSide + frameSpacing)
                let isCompact = geo.size.width < totalFullWidth

                Group {
                    if isCompact {
                        // 放不下：整条占满栏宽并可横向滚动
                        ScrollView(.horizontal, showsIndicators: true) {
                            compactSpriteStrip(cursor, width: geo.size.width, frameSide: frameSide)
                                .frame(width: geo.size.width)
                        }
                        .frame(width: geo.size.width)
                    } else {
                        // 放得下：不套 ScrollView（它在滚动轴上总是撑满宽度）
                        fullSpriteFrames(cursor, frameSide: frameSide)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height, alignment: .center)
            }
            .frame(height: spriteRowHeight(spriteFrameMax))
            .padding(.bottom, 6)
        }
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(0.05))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        )
        .padding(.horizontal, EditorLayoutMath.horizontalPadding(paneWidth: paneWidth))
    }

    /// 帧序列上方的工具条：左侧「更多」（替换全部 / 移除全部），右侧「添加帧」
    @ViewBuilder
    private func frameToolbar(_ cursor: CursorDisplayItem) -> some View {
        HStack(spacing: 8) {
            // 更多：替换全部 / 移除全部
            if #available(macOS 26.0, *) {
                frameMoreMenu
                    .menuStyle(.button)
                    .buttonStyle(.glass)
                    .buttonBorderShape(.circle)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("帧操作：替换全部 / 移除全部")
            } else {
                frameMoreMenu
                    .menuStyle(.button)
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.circle)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("帧操作：替换全部 / 移除全部")
            }

            Spacer()

            // 添加帧
            if #available(macOS 26.0, *) {
                appendFrameButton
                    .buttonStyle(.glass)
                    .buttonBorderShape(.capsule)
                    .help("在帧序列末尾追加帧图片")
            } else {
                appendFrameButton
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .help("在帧序列末尾追加帧图片")
            }
        }
        .controlSize(.regular)
    }

    private var frameMoreMenu: some View {
        Menu {
            Button("替换全部…") { replaceAllFrames() }
            Button("移除全部", role: .destructive) { removeAllFrames() }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 13, weight: .semibold))
        }
    }

    private var appendFrameButton: some View {
        Button {
            appendFrameToSelectedState()
        } label: {
            Label("添加帧", systemImage: "plus")
                .font(.system(size: 13))
        }
    }

    // MARK: - 完整帧展示（足够宽时）

    private func fullSpriteFrames(_ cursor: CursorDisplayItem, frameSide: CGFloat) -> some View {
        HStack(spacing: frameSpacing) {
            ForEach(Array(cursor.frames.enumerated()), id: \.offset) { index, _ in
                frameCell(cursor, index: index, width: frameSide, height: frameSide)
            }
        }
    }

    // MARK: - 紧凑精灵条（不够宽时，类似 Final Cut Pro 时间线）

    private func compactSpriteStrip(_ cursor: CursorDisplayItem, width: CGFloat, frameSide: CGFloat) -> some View {
        let stripWidth = width / CGFloat(max(cursor.frames.count, 1))
        return HStack(spacing: 0) {
            ForEach(Array(cursor.frames.enumerated()), id: \.offset) { index, _ in
                frameCell(cursor, index: index, width: stripWidth, height: frameSide)
            }
        }
    }

    /// 帧序列里的单个格子。
    ///
    /// 三级状态：
    /// 1. 非当前帧：什么都不画
    /// 2. 当前帧：底部一条高亮短条（与参考设计一致，比整框描边轻）
    /// 3. 再次点击当前帧 → "激活"：恢复整框高亮，并弹出「复制 / 删除」浮层
    @ViewBuilder
    private func frameCell(_ cursor: CursorDisplayItem,
                           index: Int,
                           width: CGFloat,
                           height: CGFloat) -> some View {
        let isCurrent = index == currentFrameIndex

        // 底部高亮条放进格子自己的布局里，而不是用负数/外偏移画到格子外面。
        // 之前短条用 offset(y: 6) 画在 frame 外，被父级布局裁剪后看起来像"消失"了。
        VStack(spacing: 3) {
            Image(nsImage: cursor.frames[index])
                .resizable()
                .interpolation(.none)
                .aspectRatio(contentMode: .fit)
                .frame(width: width, height: height)
                .clipped()

            Capsule()
                .fill(Color.accentColor)
                .frame(width: max(width * 0.6, 10), height: 3)
                .opacity(isCurrent ? 1 : 0)
        }
        .frame(width: width)
        // 拖拽中：被拖的那格淡出，落点位置画一条插入标记
        .opacity(draggingFrameIndex == index ? 0.4 : 1)
            .overlay(alignment: .leading) {
                if let target = dropTargetFrameIndex,
                   target == index,
                   let from = draggingFrameIndex,
                   from != index {
                    Rectangle()
                        .fill(Color.accentColor)
                        .frame(width: 2)
                        .offset(x: -frameSpacing / 2 - 1)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture {
                handleFrameTap(index)
            }
            // 拖拽移动顺序：横向位移换算成"跨过几个格子"
            .gesture(
                DragGesture(minimumDistance: 8)
                    .onChanged { value in
                        if draggingFrameIndex == nil {
                            draggingFrameIndex = index
                            // 拖拽即暂停，并让底部高亮跟到正在拖的这一帧，
                            // 否则播放继续推进、高亮停在别的帧上，画面很乱
                            selectFrame(index)
                        }
                        let step = width + frameSpacing
                        let crossed = Int((value.translation.width / max(step, 1)).rounded())
                        let target = min(max(index + crossed, 0), cursor.frames.count - 1)
                        dropTargetFrameIndex = target
                    }
                    .onEnded { _ in
                        if let from = draggingFrameIndex,
                           let to = dropTargetFrameIndex,
                           from != to {
                            moveFrame(from: from, to: to)
                        }
                        draggingFrameIndex = nil
                        dropTargetFrameIndex = nil
                    }
            )
            // 右键同样弹出操作浮层
            .contextMenu {
                Button("复制（插入到后面）") { duplicateFrame(index) }
                Button("删除这一帧", role: .destructive) { deleteFrame(index) }
            }
            .popover(isPresented: Binding(
                get: { activeFrameIndex == index },
                set: { if !$0 { activeFrameIndex = nil } }
            ), arrowEdge: .bottom) {
                frameActionPopover(index: index)
            }
            .help(isCurrent ? L("再点一次可复制或删除这一帧") : LF("第 %lld 帧", index + 1))
    }

    /// 点击帧：未选中则选中；已选中则进入"激活"状态（整框高亮 + 浮层）
    private func handleFrameTap(_ index: Int) {
        // 任何点击都先暂停：播放中切帧/弹浮层会互相打断，看着很乱
        isPlaying = false
        if index == currentFrameIndex {
            activeFrameIndex = (activeFrameIndex == index) ? nil : index
        } else {
            activeFrameIndex = nil
            selectFrame(index)
        }
    }

    /// 帧操作浮层：复制 / 删除
    @ViewBuilder
    private func frameActionPopover(index: Int) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            PopoverActionRow(title: "复制", systemImage: "plus.square.on.square",
                             subtitle: "在这一帧后面插入一份相同的内容") {
                duplicateFrame(index)
            }
            Divider()
                .padding(.vertical, 3)
            PopoverActionRow(title: "删除", systemImage: "trash",
                             subtitle: "移除这一帧", isDestructive: true) {
                deleteFrame(index)
            }
        }
        .padding(6)
        .frame(width: 230)
    }

    // MARK: - 右侧 Inspector

    @ViewBuilder
    private var cursorInspectorDetail: some View {
        if let cursor = selectedCursor {
            Form {
                Section("基本信息") {
                    LabeledContent("名称") {
                        Text(cursor.name)
                            .multilineTextAlignment(.trailing)
                    }
                    // 这个状态什么时候会出现 —— 多数状态平时根本见不到，
                    // 没有这行说明用户无法判断它有没有生效
                    if let when = CursorStateCatalog.whenAppears(for: cursor.id) {
                        LabeledContent("出现时机") {
                            Text(when)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.trailing)
                        }
                    }
                    LabeledContent("类型") {
                        Text(L(cursor.isAnimated ? "动态鼠标指针 (ANI)" : "静态鼠标指针 (CUR)"))
                    }
                    LabeledContent("尺寸") {
                        Text(cursor.cursorSize)
                    }

                    // 折叠区：默认收起，点整行都能展开。
                    // 不用 DisclosureGroup —— 它在 Form 里的点击区域不可靠（实测点不动）。
                    Button {
                        showTechDetails.toggle()
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "chevron.right")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .rotationEffect(.degrees(showTechDetails ? 90 : 0))
                            Text("技术细节")
                            Spacer()
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    if showTechDetails {
                        LabeledContent("内部名") {
                            Text(cursor.id)
                                .textSelection(.enabled)
                                .multilineTextAlignment(.trailing)
                        }
                        if let file = cursor.sourceURL?.lastPathComponent, !file.isEmpty {
                            LabeledContent("源文件") {
                                Text(file)
                                    .textSelection(.enabled)
                                    .multilineTextAlignment(.trailing)
                            }
                        }
                        LabeledContent("接管鼠标指针") {
                            let ids = CursorStateCatalog.systemCursorIDs(for: cursor.id)
                            Text(ids.isEmpty ? "无（此状态不会被应用）" : ids.joined(separator: "\n"))
                                .font(.system(.caption, design: .monospaced))
                                .textSelection(.enabled)
                                .multilineTextAlignment(.trailing)
                        }
                    }
                }

                Section("帧信息") {
                    LabeledContent("帧数") {
                        Text("\(cursor.frameCount)")
                    }
                    // 当前正在看第几帧。中间栏虽然也显示，但那个会随滚动移出视野，
                    // 这里给一个稳定的读数。
                    if cursor.frameCount > 1 {
                        LabeledContent("当前帧") {
                            Text("\(currentFrameIndex + 1) / \(cursor.frameCount)")
                                .monospacedDigit()
                        }
                    }
                    // 静态 CUR 没有帧率概念，保存时也不会写回，因此不显示可编辑字段
                    if cursor.isAnimated {
                        inspectorEditableField("帧率", text: $editedFpsText, suffix: "fps")
                            .onChange(of: editedFpsText) { _, _ in applyEditsToCursor() }
                        if let fps = cursor.fps, fps > 0 {
                            LabeledContent("帧间隔") {
                                Text("\(Int(1000.0 / fps)) ms")
                            }
                        }
                    }
                }

                Section("热点") {
                    Toggle(isOn: $showHotspot) {
                        Text("显示热点")
                    }
                    .toggleStyle(.switch)

                    inspectorEditableField("X", text: $editedHotspotXText, suffix: "px")
                        .onChange(of: editedHotspotXText) { _, _ in applyEditsToCursor() }
                    inspectorEditableField("Y", text: $editedHotspotYText, suffix: "px")
                        .onChange(of: editedHotspotYText) { _, _ in applyEditsToCursor() }
                }
            }
            .formStyle(.grouped)
        } else if let state = selectedStateWithoutContent {
            // 状态存在但还没有内容：给出最基本信息，并说明为什么没有可编辑参数
            Form {
                Section("基本信息") {
                    LabeledContent("名称") {
                        Text(state).multilineTextAlignment(.trailing)
                    }
                    if let when = CursorStateCatalog.whenAppears(for: state) {
                        LabeledContent("出现时机") {
                            Text(when)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.trailing)
                        }
                    }
                }
                Section("内容") {
                    Text("这个状态还没有内容，放一张图后就能编辑尺寸、热点与帧率。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button {
                        importImagesForSelectedState()
                    } label: {
                        Label("选择图片…", systemImage: "photo.on.rectangle.angled")
                    }
                }
            }
            .formStyle(.grouped)
        } else {
            VStack {
                Image(systemName: "info.circle")
                    .font(.system(size: 24))
                    .foregroundColor(.secondary.opacity(0.4))
                Text("选择鼠标指针状态后显示参数")
                    .foregroundColor(.secondary)
                    .font(.caption)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: - 备选状态判定

    /// 备选组包含：无法映射到标准状态的项、标准状态的重复项，以及用户自定义的备选状态。
    private func isAlternativeStateID(_ id: String) -> Bool {
        let base = baseCursorTypeName(id)
        return CURSOR_TYPE_ALIASES[base] == nil || id != base
    }

    /// 内容操作使用的状态名：标准状态用规范名，备选/重复项保留完整 ID。
    private func editorStateName(_ id: String) -> String {
        isAlternativeStateID(id) ? id : baseCursorTypeName(id)
    }

    /// 返回与某个状态名对应的现有鼠标指针；标准状态允许带重复后缀，
    /// 备选状态必须精确匹配，避免把 "Normal 2" 错当成 "Normal"。
    private func cursor(forState state: String) -> CursorDisplayItem? {
        if isAlternativeStateID(state) {
            return cursors.first { $0.id == state }
        }
        return cursors.first { baseCursorTypeName($0.id) == state }
    }

    // MARK: - Helpers

    private var editorSubtitle: String {
        let name = themeInfo.name.isEmpty ? themeName : themeInfo.name
        guard let selectedID else { return name }
        return "\(name) · \(selectedID)"
    }

    private var selectedCursor: CursorDisplayItem? {
        cursors.first { $0.id == selectedID }
    }

    /// 选中了某个状态，但主题里还没有它的内容。
    /// 用于中间区域给出"放一张图"的引导 —— 状态本身一直都是在的。
    private var selectedStateWithoutContent: String? {
        guard let id = selectedID, selectedCursor == nil else { return nil }
        return editorStateName(id)
    }

    private func selectFrame(_ index: Int) {
        currentFrameIndex = index
        isPlaying = false
    }

    private func syncInspector(_ cursor: CursorDisplayItem) {
        let fpsText = cursor.fps.map { "\(Int($0))" } ?? ""
        let hotspotXText = "\(cursor.hotspotX)"
        let hotspotYText = "\(cursor.hotspotY)"
        editedFpsText = fpsText
        editedHotspotXText = hotspotXText
        editedHotspotYText = hotspotYText
        baselineFpsText = fpsText
        baselineHotspotXText = hotspotXText
        baselineHotspotYText = hotspotYText
    }

    func startTimer(cursor: CursorDisplayItem) {
        stopTimer()
        guard cursor.frames.count > 1, (cursor.fps ?? 1) > 0 else { return }
        let fallback = 1000.0 / max(cursor.fps ?? 10.0, 1.0)
        let delay = cursor.frameDelaysMs.flatMap { $0.indices.contains(currentFrameIndex) ? $0[currentFrameIndex] : nil }
        let interval = max((delay ?? fallback) / 1000, 1.0 / 120)
        let newTimer = Timer(timeInterval: interval, repeats: false) { _ in
            MainActor.assumeIsolated {
                guard self.isPlaying, let live = self.selectedCursor, live.frames.count > 1 else { return }
                currentFrameIndex = (currentFrameIndex + 1) % live.frames.count
                startTimer(cursor: live)
            }
        }
        // .common mode：窗口 resize / 菜单追踪时动画不暂停
        RunLoop.main.add(newTimer, forMode: .common)
        timer = newTimer
    }

    func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    /// 可编辑字段行：label 在左，TextField + 单位在右（原生 LabeledContent 布局）
    private func inspectorEditableField(_ label: String, text: Binding<String>, suffix: String) -> some View {
        LabeledContent(label) {
            HStack(spacing: 4) {
                TextField("", text: text)
                    .textFieldStyle(.roundedBorder)
                    .font(.callout)
                    .monospacedDigit()
                    .multilineTextAlignment(.trailing)
                    .frame(width: 70)
                    .onChange(of: text.wrappedValue) { _, newValue in
                        let filtered = newValue.filter { $0.isNumber }
                        if filtered != newValue {
                            text.wrappedValue = filtered
                        }
                    }
                Text(suffix)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// 将 Inspector 中的编辑值写回 cursors 数组，并自动保存到磁盘
    private func applyEditsToCursor() {
        guard let id = selectedID,
              let index = cursors.firstIndex(where: { $0.id == id }) else { return }
        // 选中状态或加载页面时会把字段填成当前值；文本没变化就不要当成编辑。
        guard editedFpsText != baselineFpsText
            || editedHotspotXText != baselineHotspotXText
            || editedHotspotYText != baselineHotspotYText else { return }
        let cursor = cursors[index]

        let newFpsInt = editedFpsText == baselineFpsText ? nil : Int(editedFpsText).flatMap { $0 > 0 ? $0 : nil }
        let newFps: Double? = newFpsInt.map { Double($0) }
        let newFrameDurationMs: Double? = if let i = newFpsInt, i > 0 { 1000.0 / Double(i) } else { nil }
        guard let first = cursor.frames.first else { return }
        let size = PoiV2ImageCodec.pixelSize(of: first)
        let newHotspotX = max(0, min(Int(editedHotspotXText) ?? cursor.hotspotX, Int(size.width) - 1))
        let newHotspotY = max(0, min(Int(editedHotspotYText) ?? cursor.hotspotY, Int(size.height) - 1))

        let updated = CursorDisplayItem(
            id: cursor.id,
            name: cursor.name,
            frames: cursor.frames,
            frameCount: cursor.frameCount,
            frameDurationMs: newFrameDurationMs ?? cursor.frameDurationMs,
            fps: newFps ?? cursor.fps,
            cursorSize: cursor.cursorSize,
            hotspotX: newHotspotX,
            hotspotY: newHotspotY,
            isAnimated: cursor.isAnimated,
            image: cursor.image,
            sourceURL: cursor.sourceURL,
            frameDelaysMs: newFps.map { fps in
                fps > 0 ? Array(repeating: 1000.0 / fps, count: cursor.frames.count) : cursor.frameDelaysMs
            } ?? cursor.frameDelaysMs
        )
        cursors[index] = updated
        pendingParameterIDs.insert(updated.id)
        baselineFpsText = editedFpsText
        baselineHotspotXText = editedHotspotXText
        baselineHotspotYText = editedHotspotYText
        hasCursorEdits = true

        // 如果正在播放且 FPS 变更，重启定时器以使用新帧率
        if isPlaying, newFps != nil {
            startTimer(cursor: updated)
        }

        // 自动保存到磁盘（拖拽过程中跳过，拖拽结束再统一保存）
        if !isDraggingHotspot {
            scheduleSave()
        }
    }

    // MARK: - 加载

    private func loadCursors() async {
        await MainActor.run {
            isLoading = true
            cursors = []
        }
        // 先解析出工作目录：旧主题在这里升级为 v2，后续读取与保存都按 v2 路径走。
        // 工坊根只读，不做升级。
        let resolvedFolder = CursorLibraryService.shared.resolveThemeFolder(named: themeName)
        if !CursorLibraryService.shared.isWorkshopTheme(named: themeName) {
            do {
                let result = try PoiV2Migration.upgradeIfNeeded(folder: resolvedFolder, themeName: themeName)
                if result.upgraded { hasCursorEdits = true }
            } catch {
                saveFailedMessage = error.localizedDescription
            }
        }
        // 告知库服务：这个目录正在被编辑，重新打包时不要回收它
        CursorLibraryService.shared.beginUsingWorkingFolder(resolvedFolder)

        let items = await Task.detached(priority: .userInitiated) {
            CursorLibraryService.shared.loadThemeCursors(named: themeName)
        }.value
        await MainActor.run {
            cursors = items
            isLoading = false
            workingFolder = resolvedFolder
            if selectedID == nil, let first = items.first {
                selectedID = first.id
            }
        }
    }
}

// MARK: - 透明棋盘格画布

/// 用于预览画布背景，模拟透明背景（深/浅色模式自适应）
private struct CheckerboardView: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Canvas { context, size in
            let cell: CGFloat = 10
            let light = colorScheme == .dark ? Color(white: 0.16) : Color(white: 0.95)
            let dark = colorScheme == .dark ? Color(white: 0.23) : Color(white: 0.86)
            let cols = Int(ceil(size.width / cell))
            let rows = Int(ceil(size.height / cell))
            for row in 0..<rows {
                for col in 0..<cols {
                    let isLight = (row + col) % 2 == 0
                    context.fill(
                        Path(CGRect(x: CGFloat(col) * cell, y: CGFloat(row) * cell, width: cell, height: cell)),
                        with: .color(isLight ? light : dark)
                    )
                }
            }
        }
    }
}

// MARK: - Preview

#Preview {
    CursorEditorView(themeName: "示例鼠标指针包")
}

// MARK: - 给状态放内容 / 移除内容

extension CursorEditorView {
    /// 给当前选中的状态放图片：单张写静态 CUR，多张写动态 ANI。
    ///
    /// 工作目录优先用编辑器已持有的那个：zip/poi 主题必须写进同一个解压目录，
    /// 否则重新打包时改动会丢（与保存逻辑同样的约束）。
    /// 单张普通图片先做精灵图检测；高置信度时先弹切图编辑器，不直接写入。
    private func beginSpriteSheetImportIfNeeded(_ urls: [URL], state: String, append: Bool) -> Bool {
        guard urls.count == 1,
              let url = urls.first,
              !CursorDropImporter.isCursorFileURL(url),
              let image = try? CursorThemeBuilder.loadImage(at: url),
              let candidate = SpriteSheetDetector.detect(image: image) else {
            return false
        }
        // 检测只是“疑似”，先让用户确认图片类型，避免把单张图误切成多帧。
        spriteSheetQuestion = SpriteSheetQuestion(
            image: image,
            fileName: url.lastPathComponent,
            state: state,
            append: append,
            candidate: candidate
        )
        return true
    }

    private func confirmSpriteSheetQuestion(asSpriteSheet: Bool) {
        guard let question = spriteSheetQuestion else { return }
        spriteSheetQuestion = nil

        let request = SpriteSheetImportRequest(
            image: question.image,
            fileName: question.fileName,
            state: question.state,
            append: question.append,
            candidate: question.candidate
        )
        if asSpriteSheet {
            // 等确认框完成收起后再挂 sheet，避免两个 presentation 抢同一帧。
            DispatchQueue.main.async {
                spriteSheetImport = request
            }
        } else {
            importSpriteSheet(frames: [question.image], request: request, fps: 12,
                              asSpriteSheet: false)
        }
    }

    /// 把切图编辑器的结果写入当前状态。
    private func importSpriteSheet(frames: [NSImage],
                                   request: SpriteSheetImportRequest,
                                   fps: Double,
                                   asSpriteSheet: Bool = true) {
        guard !frames.isEmpty else { return }
        let folder = workingFolder ?? CursorLibraryService.shared.resolveThemeFolder(named: themeName)
        do {
            let existing = cursor(forState: request.state)
            var normalizedFrames = frames
            var hotspotX = existing?.hotspotX ?? 0
            var hotspotY = existing?.hotspotY ?? 0
            if let normalized = SquareCanvasNormalizer.normalize(frames: frames) {
                normalizedFrames = normalized.frames
                if existing == nil {
                    hotspotX += normalized.offsetX
                    hotspotY += normalized.offsetY
                }
            }
            let finalFrames = request.append ? (existing?.frames ?? []) + normalizedFrames : normalizedFrames
            let rate: Int = {
                if fps > 0 { return max(1, Int((60.0 / fps).rounded())) }
                if let existingFPS = existing?.fps, existingFPS > 0 {
                    return max(1, Int((60.0 / existingFPS).rounded()))
                }
                return 6
            }()

            try ThemeContentStore.setContent(finalFrames,
                                              forState: request.state,
                                              in: folder,
                                              hotspotX: hotspotX,
                                              hotspotY: hotspotY,
                                              frameRate: rate,
                                              frameDelaysMs: (request.append ? existing?.editingDelays ?? [] : []) + Array(repeating: fps > 0 ? 1000 / fps : Double(rate) * 1000 / 60, count: normalizedFrames.count))
            markThemeContentChanged(folder: folder)
            refreshStateContent(request.state)
            currentFrameIndex = 0
            isPlaying = finalFrames.count > 1
            importNotice = asSpriteSheet
                ? (request.append
                   ? LF("已追加 %lld 帧（精灵图）", Int64(frames.count))
                   : (frames.count == 1 ? L("已作为单张图片导入") : LF("已按精灵图导入 %lld 帧", Int64(frames.count))))
                : (request.append ? LF("已追加 %lld 帧", Int64(frames.count)) : L("已作为单张图片导入"))
            notifyThemeContentChanged()
        } catch {
            saveFailedMessage = (error as? CursorThemeBuilderError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    func importImagesForSelectedState() {
        // 选中项可能带重复后缀（"Normal 2"），落盘要用规范状态名
        guard let raw = selectedID else { return }
        let state = editorStateName(raw)
        guard ThemeContentStore.isValidStateName(state) else { return }

        pickImageFiles(message: "选择这个鼠标指针状态的图片（多张会组成动画）") { urls in
            guard !urls.isEmpty else { return }
            applyImportedImages(urls, to: state)
        }
    }

    /// 把选中的图片写进某个状态（替换原有内容）
    private func applyImportedImages(_ urls: [URL], to state: String) {
        if beginSpriteSheetImportIfNeeded(urls, state: state, append: false) { return }
        let folder = workingFolder ?? CursorLibraryService.shared.resolveThemeFolder(named: themeName)
        do {
            // 统一解析：图片 / .cur / .ani 都转成帧；鼠标指针文件自带热点与帧率
            let imported = try CursorDropImporter.load(from: urls)
            let images = imported.frames
            let existing = cursor(forState: state)
            let rate: Int = {
                if let fps = imported.fps, fps > 0 { return max(1, Int((60.0 / fps).rounded())) }
                if let fps = existing?.fps, fps > 0 { return max(1, Int((60.0 / fps).rounded())) }
                return 6
            }()

            try ThemeContentStore.setContent(images,
                                              forState: state,
                                              in: folder,
                                              hotspotX: imported.hotspotX ?? existing?.hotspotX ?? 0,
                                              hotspotY: imported.hotspotY ?? existing?.hotspotY ?? 0,
                                              frameRate: rate,
                                              frameDelaysMs: imported.frameDelaysMs)
            markThemeContentChanged(folder: folder)
            refreshStateContent(state)
            // 内容整体替换：回到第一帧；静态图不播放，避免旧帧残留"闪一下"
            currentFrameIndex = 0
            isPlaying = images.count > 1
            importNotice = imported.notice ?? LF("已替换为 %lld 帧", Int64(images.count))
            notifyThemeContentChanged()
        } catch {
            saveFailedMessage = (error as? CursorThemeBuilderError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    /// 把某一帧移动到新的位置（拖拽排序用）。
    ///
    /// 移动后当前帧跟着走到新位置，保存并更新列表。
    func moveFrame(from: Int, to: Int) {
        guard let raw = selectedID,
              let current = cursors.first(where: { $0.id == raw }),
              current.frames.indices.contains(from),
              current.frames.indices.contains(to),
              from != to else { return }

        let state = editorStateName(raw)
        activeFrameIndex = nil

        var frames = current.frames
        let moved = frames.remove(at: from)
        frames.insert(moved, at: to)
        var delays = current.editingDelays
        let duration = delays.remove(at: from)
        delays.insert(duration, at: to)

        let folder = workingFolder ?? CursorLibraryService.shared.resolveThemeFolder(named: themeName)
        do {
            let rate: Int = {
                if let fps = current.fps, fps > 0 { return max(1, Int((60.0 / fps).rounded())) }
                return 6
            }()
            try ThemeContentStore.setContent(frames,
                                              forState: state,
                                              in: folder,
                                              hotspotX: current.hotspotX,
                                              hotspotY: current.hotspotY,
                                              frameRate: rate,
                                              frameDelaysMs: delays)
            markThemeContentChanged(folder: folder)
            refreshStateContent(state)
            // 当前帧跟着被移动的那一帧走
            currentFrameIndex = to
            importNotice = LF("已把第 %lld 帧移到第 %lld 帧", Int64(from + 1), Int64(to + 1))
        } catch {
            saveFailedMessage = (error as? CursorThemeBuilderError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    /// 「复制」= 把这一帧的内容复制一份，**插在它后面**（不涉及剪贴板）。
    /// 复制后当前帧指向新插入的那一帧，方便继续操作。
    func duplicateFrame(_ index: Int) {
        guard let raw = selectedID,
              let current = cursors.first(where: { $0.id == raw }),
              current.frames.indices.contains(index) else { return }
        let state = editorStateName(raw)
        activeFrameIndex = nil

        var frames = current.frames
        frames.insert(frames[index], at: index + 1)
        var delays = current.editingDelays
        delays.insert(delays[index], at: index + 1)

        let folder = workingFolder ?? CursorLibraryService.shared.resolveThemeFolder(named: themeName)
        do {
            let rate: Int = {
                if let fps = current.fps, fps > 0 { return max(1, Int((60.0 / fps).rounded())) }
                return 6
            }()
            try ThemeContentStore.setContent(frames,
                                              forState: state,
                                              in: folder,
                                              hotspotX: current.hotspotX,
                                              hotspotY: current.hotspotY,
                                              frameRate: rate,
                                              frameDelaysMs: delays)
            markThemeContentChanged(folder: folder)
            refreshStateContent(state)
            currentFrameIndex = index + 1
            importNotice = LF("已复制为第 %lld 帧", Int64(index + 2))
        } catch {
            saveFailedMessage = (error as? CursorThemeBuilderError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    /// 删除某一帧。
    /// 删到一帧不剩时，等同于移除这个状态的内容（状态回到占位）。
    func deleteFrame(_ index: Int) {
        guard let raw = selectedID,
              let current = cursors.first(where: { $0.id == raw }),
              current.frames.indices.contains(index) else { return }
        let state = editorStateName(raw)
        activeFrameIndex = nil

        var frames = current.frames
        frames.remove(at: index)
        var delays = current.editingDelays
        delays.remove(at: index)

        guard !frames.isEmpty else {
            removeContent(forState: state)
            return
        }

        let folder = workingFolder ?? CursorLibraryService.shared.resolveThemeFolder(named: themeName)
        do {
            let rate: Int = {
                if let fps = current.fps, fps > 0 { return max(1, Int((60.0 / fps).rounded())) }
                return 6
            }()
            try ThemeContentStore.setContent(frames,
                                              forState: state,
                                              in: folder,
                                              hotspotX: current.hotspotX,
                                              hotspotY: current.hotspotY,
                                              frameRate: rate,
                                              frameDelaysMs: delays)
            markThemeContentChanged(folder: folder)
            refreshStateContent(state)
            currentFrameIndex = min(index, frames.count - 1)
            importNotice = LF("已删除第 %lld 帧", Int64(index + 1))
        } catch {
            saveFailedMessage = (error as? CursorThemeBuilderError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    /// 在帧序列**末尾追加**图片（可多选）。
    ///
    /// 原本是单帧静态鼠标指针时，追加后帧数 > 1，会自动变成动态鼠标指针（写 ANI）。
    /// 追加时沿用当前鼠标指针的热点与帧率，不清空已有帧。
    func appendFrameToSelectedState() {
        guard let raw = selectedID, let current = cursor(forState: raw) ?? cursors.first(where: { $0.id == raw }) else { return }
        let state = editorStateName(raw)

        pickImageFiles(message: "选择要追加到末尾的帧图片（可多选）") { urls in
            guard !urls.isEmpty else { return }
            appendFrames(urls, to: state, current: current)
        }
    }

    /// 把选中的图片追加到当前状态的帧序列末尾
    private func appendFrames(_ urls: [URL], to state: String, current: CursorDisplayItem) {
        let folder = workingFolder ?? CursorLibraryService.shared.resolveThemeFolder(named: themeName)
        do {
            let imported = try CursorDropImporter.load(from: urls)
            let added = imported.frames
            var frames = current.frames
            frames.append(contentsOf: added)
            // 沿用原热点与帧率；原鼠标指针没有帧率时才用文件自带的
            let rate: Int = {
                if let fps = current.fps, fps > 0 { return max(1, Int((60.0 / fps).rounded())) }
                if let fps = imported.fps, fps > 0 { return max(1, Int((60.0 / fps).rounded())) }
                return 6
            }()
            try ThemeContentStore.setContent(frames,
                                              forState: state,
                                              in: folder,
                                              hotspotX: current.hotspotX,
                                              hotspotY: current.hotspotY,
                                              frameRate: rate,
                                              frameDelaysMs: imported.delays(appendingTo: current, fallbackRate: rate))
            markThemeContentChanged(folder: folder)
            refreshStateContent(state)
            importNotice = LF("已在末尾追加 %lld 帧", Int64(added.count))
        } catch {
            saveFailedMessage = (error as? CursorThemeBuilderError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    /// 替换全部帧（等价于重新选择一整套图片）
    func replaceAllFrames() {
        importImagesForSelectedState()
    }

    /// 移除全部帧 —— 即移除该状态的内容，状态回到占位
    func removeAllFrames() {
        guard let raw = selectedID else { return }
        removeContent(forState: editorStateName(raw))
    }

    /// 移除某个状态的内容 —— 状态的存废由"有没有内容"决定，所以这就是"删掉这个鼠标指针"。
    func removeContent(forState state: String) {
        let target = editorStateName(state)
        let alternative = isAlternativeStateID(target)
        let folder = workingFolder ?? CursorLibraryService.shared.resolveThemeFolder(named: themeName)
        do {
            try ThemeContentStore.removeContent(forState: target, in: folder)
            markThemeContentChanged(folder: folder)
            // 只从列表撤掉它的内容，不整表重载（避免滚动位置丢失）
            cursors.removeAll {
                alternative ? $0.id == target : baseCursorTypeName($0.id) == target
            }
            notifyThemeContentChanged()
        } catch {
            saveFailedMessage = (error as? CursorThemeBuilderError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    // MARK: - 备选状态操作

    private var alternativeStateFolder: URL {
        workingFolder ?? CursorLibraryService.shared.resolveThemeFolder(named: themeName)
    }

    private func saveAlternativeMetadata() {
        let folder = alternativeStateFolder
        CursorLibraryService.shared.saveThemeInfo(themeInfo, for: themeName, folder: folder)
        markThemeContentChanged(folder: folder)
        notifyThemeContentChanged()
    }

    /// 保证新名字既不撞标准状态、也不撞已有备选状态；空名回退为「备选鼠标指针」。
    private func uniqueAlternativeStateName(_ raw: String, excluding: String? = nil) -> String {
        var base = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for bad in ["/", "\\", ":", "\n", "\r"] {
            base = base.replacingOccurrences(of: bad, with: "-")
        }
        base = base.trimmingCharacters(in: .whitespacesAndNewlines)
        if base.isEmpty || base.hasPrefix(".") {
            base = "备选鼠标指针"
        }

        let used = Set(
            themeInfo.alternativeStates.filter { $0 != excluding }
            + cursors.map(\.id).filter { $0 != excluding }
            + CURSOR_TYPE_DISPLAY_ORDER
        )
        var candidate = base
        var index = 2
        while used.contains(where: { $0.caseInsensitiveCompare(candidate) == .orderedSame })
            || aliasCursorTypeName(for: normalizeName(candidate)) != nil {
            candidate = "\(base)（\(index)）"
            index += 1
        }
        return candidate
    }

    /// 先往列表里加一条空状态，再让它的名称位置进入内联编辑。
    private func beginAddingAlternativeState() {
        if renamingAlternativeID != nil {
            commitAlternativeRename()
        }

        let name = uniqueAlternativeStateName(L("备选鼠标指针"))
        themeInfo.alternativeStates.append(name)
        selectedID = name
        saveAlternativeMetadata()
        beginRenamingAlternativeState(name)
    }

    private func beginRenamingAlternativeState(_ id: String) {
        selectedID = id
        renamingAlternativeID = id
        renameAlternativeDraft = id
        focusRenameField(id)
    }

    /// 聚焦重命名输入框并全选原名称；列表滚动后重新挂载输入框时也会调用一次。
    private func focusRenameField(_ id: String) {
        DispatchQueue.main.async {
            guard renamingAlternativeID == id else { return }
            renameAlternativeFocus = id
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                guard renameAlternativeFocus == id else { return }
                NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil)
            }
        }
    }

    private func cancelAlternativeRename() {
        renamingAlternativeID = nil
        renameAlternativeFocus = nil
        renameAlternativeDraft = ""
    }

    /// 提交重命名。空状态只改项目元数据；有内容的状态还要移动 v2 状态文件。
    private func commitAlternativeRename() {
        guard let oldID = renamingAlternativeID else { return }
        renamingAlternativeID = nil
        renameAlternativeFocus = nil
        let draft = renameAlternativeDraft
        renameAlternativeDraft = ""

        let newID = uniqueAlternativeStateName(draft, excluding: oldID)
        guard newID != oldID else { return }

        if let oldCursor = cursor(forState: oldID) {
            let folder = alternativeStateFolder
            guard PoiV2Store.isV2Project(folder: folder) else {
                saveFailedMessage = "旧格式项目不支持重命名备选鼠标指针，请先升级项目格式。"
                return
            }
            let updated = CursorDisplayItem(
                id: newID,
                name: newID,
                frames: oldCursor.frames,
                frameCount: oldCursor.frameCount,
                frameDurationMs: oldCursor.frameDurationMs,
                fps: oldCursor.fps,
                cursorSize: oldCursor.cursorSize,
                hotspotX: oldCursor.hotspotX,
                hotspotY: oldCursor.hotspotY,
                isAnimated: oldCursor.isAnimated,
                image: oldCursor.image,
                sourceURL: nil,
                frameDelaysMs: oldCursor.frameDelaysMs
            )
            do {
                try PoiV2Store.writeState(updated, folder: folder)
                try PoiV2Store.removeState(oldID, folder: folder)
            } catch {
                saveFailedMessage = (error as? PoiV2Error)?.errorDescription
                    ?? error.localizedDescription
                return
            }

            cursors.removeAll { $0.id == oldID }
            markThemeContentChanged(folder: folder)
            refreshStateContent(newID)
        } else if selectedID == oldID {
            selectedID = newID
        }

        if let index = themeInfo.alternativeStates.firstIndex(of: oldID) {
            themeInfo.alternativeStates[index] = newID
        }
        if let index = themeInfo.states.firstIndex(of: oldID) {
            themeInfo.states[index] = newID
        }
        saveAlternativeMetadata()
    }

    private func deleteAlternativeState(_ id: String) {
        let folder = alternativeStateFolder
        do {
            _ = try ThemeContentStore.removeContent(forState: id, in: folder)
        } catch {
            saveFailedMessage = (error as? CursorThemeBuilderError)?.errorDescription
                ?? error.localizedDescription
            return
        }

        themeInfo.alternativeStates.removeAll { $0 == id }
        cursors.removeAll { $0.id == id }
        if renamingAlternativeID == id {
            renamingAlternativeID = nil
            renameAlternativeFocus = nil
            renameAlternativeDraft = ""
        }
        if selectedID == id {
            selectedID = nil
        }
        markThemeContentChanged(folder: folder)
        saveAlternativeMetadata()
    }

    /// 把备选鼠标指针的完整内容复制到某个标准状态；备选状态本身保持不变。
    private func replaceStandardState(_ target: String, withAlternative sourceID: String) {
        guard let source = cursor(forState: sourceID), !source.frames.isEmpty else { return }
        let folder = alternativeStateFolder
        do {
            let rate: Int = {
                if let fps = source.fps, fps > 0 { return max(1, Int((60.0 / fps).rounded())) }
                return 6
            }()
            try ThemeContentStore.setContent(source.frames,
                                              forState: target,
                                              in: folder,
                                              hotspotX: source.hotspotX,
                                              hotspotY: source.hotspotY,
                                              frameRate: rate,
                                              frameDelaysMs: source.frameDelaysMs)
            markThemeContentChanged(folder: folder)
            refreshStateContent(target, selectLoaded: false)
            importNotice = LF("已用「%@」的内容替换「%@」", sourceID, cursorDisplayName(for: target))
            notifyThemeContentChanged()
        } catch {
            saveFailedMessage = (error as? CursorThemeBuilderError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    /// 当前拖拽会话里的文件数量。
    /// SwiftUI 的 dropDestination 的 isTargeted 只给 Bool，拿不到个数；
    /// 拖拽进行中可以从拖拽剪贴板读到本次拖拽的条目数。
    private var draggedFileCount: Int {
        NSPasteboard(name: .drag).pasteboardItems?.count ?? 0
    }

    /// 是否多个文件一起拖动（多文件 → 按文件名自动分配，高亮整块列表）
    private var isMultiFileDrag: Bool {
        draggedFileCount > 1
    }

    /// 多文件拖放：按文件名把文件分配到对应状态。
    ///
    /// 返回 true 表示"这批文件已经被消费"（即使有个别文件认不出来——
    /// 认不出的会追加到当前选中的状态，避免丢失，并在提示里说明）。
    /// 返回 false 表示没有任何文件能对应到状态，调用方回退到原来的单目标行为。
    @discardableResult
    private func applyAutoAssignedDrop(_ urls: [URL]) -> Bool {
        let assignment = CursorDropAssigner.assign(urls)
        guard !assignment.groups.isEmpty else { return false }

        let folder = workingFolder ?? CursorLibraryService.shared.resolveThemeFolder(named: themeName)
        let previousSelection = selectedID
        do {
            var frameCount = 0
            for group in assignment.groups {
                let imported = try CursorDropImporter.load(from: group.urls)
                let existing = cursor(forState: group.state)
                let rate: Int = {
                    if let fps = existing?.fps, fps > 0 { return max(1, Int((60.0 / fps).rounded())) }
                    if let fps = imported.fps, fps > 0 { return max(1, Int((60.0 / fps).rounded())) }
                    return 6
                }()
                try ThemeContentStore.setContent(imported.frames,
                                                  forState: group.state,
                                                  in: folder,
                                                  hotspotX: imported.hotspotX ?? existing?.hotspotX ?? 0,
                                                  hotspotY: imported.hotspotY ?? existing?.hotspotY ?? 0,
                                                  frameRate: rate,
                                                  frameDelaysMs: imported.frameDelaysMs)
                frameCount += imported.frames.count
                refreshStateContent(group.state)
            }

            // 认不出状态的文件：追加到当前选中的状态末尾，至少不会丢
            var unmatchedNotice = ""
            if !assignment.unmatched.isEmpty, let id = selectedID {
                let fallbackState = editorStateName(id)
                if ThemeContentStore.isValidStateName(fallbackState) {
                    let imported = try CursorDropImporter.load(from: assignment.unmatched)
                    let existing = cursor(forState: fallbackState)
                    let frames = (existing?.frames ?? []) + imported.frames
                    let rate: Int = {
                        if let fps = existing?.fps, fps > 0 { return max(1, Int((60.0 / fps).rounded())) }
                        if let fps = imported.fps, fps > 0 { return max(1, Int((60.0 / fps).rounded())) }
                        return 6
                    }()
                    try ThemeContentStore.setContent(frames,
                                                      forState: fallbackState,
                                                      in: folder,
                                                      hotspotX: existing?.hotspotX ?? 0,
                                                      hotspotY: existing?.hotspotY ?? 0,
                                                      frameRate: rate,
                                                      frameDelaysMs: imported.delays(appendingTo: existing, fallbackRate: rate))
                    refreshStateContent(fallbackState)
                    unmatchedNotice = LF("；另有 %lld 个文件认不出状态，已追加到当前状态", Int64(assignment.unmatched.count))
                }
            }

            markThemeContentChanged(folder: folder)
            if let previousSelection, cursors.contains(where: { $0.id == previousSelection }) {
                selectedID = previousSelection
            }
            notifyThemeContentChanged()
            importNotice = LF("已按文件名分配 %lld 个状态（%lld 帧）", Int64(assignment.groups.count), Int64(frameCount)) + unmatchedNotice
            return true
        } catch {
            saveFailedMessage = (error as? CursorThemeBuilderError)?.errorDescription
                ?? error.localizedDescription
            return true
        }
    }

    /// 处理从访达拖进来的图片。
    ///
    /// - Parameters:
    ///   - state: 目标状态（规范状态名）
    ///   - append: true 追加到帧序列末尾（中部拖放）；false 替换该状态的内容（左栏拖到状态上）
    func handleDroppedImages(_ urls: [URL], state: String, append: Bool) {
        guard !urls.isEmpty, ThemeContentStore.isValidStateName(state) else { return }
        if beginSpriteSheetImportIfNeeded(urls, state: state, append: append) { return }
        let folder = workingFolder ?? CursorLibraryService.shared.resolveThemeFolder(named: themeName)
        do {
            // 支持把 .cur / .ani 直接拖进来：解析成帧，并沿用文件自带的热点与帧率
            let imported = try CursorDropImporter.load(from: urls)
            let images = imported.frames

            let existing = cursor(forState: state)
            let frames = append ? (existing?.frames ?? []) + images : images
            let hotspotX = append && existing != nil
                ? (existing?.hotspotX ?? 0)
                : (imported.hotspotX ?? existing?.hotspotX ?? 0)
            let hotspotY = append && existing != nil
                ? (existing?.hotspotY ?? 0)
                : (imported.hotspotY ?? existing?.hotspotY ?? 0)
            let rate: Int = {
                if let fps = existing?.fps, fps > 0 { return max(1, Int((60.0 / fps).rounded())) }
                if let fps = imported.fps, fps > 0 { return max(1, Int((60.0 / fps).rounded())) }
                return 6
            }()
            try ThemeContentStore.setContent(frames,
                                              forState: state,
                                              in: folder,
                                              hotspotX: hotspotX,
                                              hotspotY: hotspotY,
                                              frameRate: rate,
                                              frameDelaysMs: imported.delays(appendingTo: append ? existing : nil, fallbackRate: rate))
            markThemeContentChanged(folder: folder)
            refreshStateContent(state)
            importNotice = imported.notice ?? (append ? LF("已追加 %lld 帧", Int64(images.count)) : LF("已放入 %lld 帧", Int64(images.count)))
        } catch {
            saveFailedMessage = (error as? CursorThemeBuilderError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    /// 选图片的统一入口。
    ///
    /// 用「附着在当前窗口上的表单」而不是 runModal：应用级模态关闭时
    /// 会把主窗口带到最前面，编辑器会突然失去焦点。表单关闭后再把焦点还给发起窗口。
    private func pickImageFiles(message: String, completion: @escaping ([URL]) -> Void) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        // 除图片外也允许直接选 .cur / .ani：拖放与「选择…」走同一套解析
        var types: [UTType] = [.png, .jpeg, .tiff, .gif, .bmp]
        if let cur = UTType(filenameExtension: "cur") { types.append(cur) }
        if let ani = UTType(filenameExtension: "ani") { types.append(ani) }
        panel.allowedContentTypes = types
        panel.message = message

        let host = NSApp.keyWindow
        let handle: (NSApplication.ModalResponse) -> Void = { response in
            let urls = response == .OK ? panel.urls : []
            DispatchQueue.main.async {
                if let host, host.isVisible {
                    host.makeKeyAndOrderFront(nil)
                }
                completion(urls)
            }
        }
        if let host {
            panel.beginSheetModal(for: host, completionHandler: handle)
        } else {
            panel.begin(completionHandler: handle)
        }
    }

    /// 内容已写入工作目录：标记主题需要在关窗时回写归档（zip/poi）。
    /// 写文件的地方都要调一次，否则关闭窗口时不会重新打包。
    private func markThemeContentChanged(folder: URL) {
        hasCursorEdits = true
        CursorLibraryService.shared.markWorkingFolderChanged(named: themeName, folder: folder)
    }

    private func refreshStateContent(_ state: String, selectLoaded: Bool = true) {
        let folder = workingFolder ?? CursorLibraryService.shared.resolveThemeFolder(named: themeName)
        let loaded: [CursorDisplayItem]
        if PoiV2Store.isV2Project(folder: folder) {
            do { loaded = [try PoiV2Store.readState(folder: folder, state: state)] }
            catch { saveFailedMessage = error.localizedDescription; return }
        } else {
            loaded = CursorLibraryService.shared.readCursors(in: folder, forStates: nil).filter { $0.id == state }
        }
        pendingParameterIDs.remove(state)
        cursors.removeAll { $0.id == state }
        cursors.append(contentsOf: loaded)
        cursors.sort {
            let l = cursorTypeSortIndex(baseCursorTypeName($0.id))
            let r = cursorTypeSortIndex(baseCursorTypeName($1.id))
            return l == r ? $0.id.localizedStandardCompare($1.id) == .orderedAscending : l < r
        }
        if (selectLoaded || selectedID == state), let first = loaded.first {
            selectedID = first.id
            syncInspector(first)
            // 内容换了、帧数可能变少：把当前帧夹回范围内。
            // 否则画布会引用越界帧而显示空白，必须切一次状态才能恢复。
            let lastIndex = max(first.frames.count - 1, 0)
            if !(0...lastIndex).contains(currentFrameIndex) {
                currentFrameIndex = lastIndex
            }
            if first.frames.count <= 1 { isPlaying = false }
            activeFrameIndex = nil
            // 帧数或帧率都可能变了：按新内容重启播放定时器
            if isPlaying {
                startTimer(cursor: first)
            } else {
                stopTimer()
            }
        }
    }
}

// MARK: - 浮层里的操作行

/// 仿系统菜单的一行：图标 + 标题 + 说明，悬停有高亮。
/// 比直接堆两个 Button 更接近 macOS 原生菜单的观感。
private struct PopoverActionRow: View {
    let title: String
    let systemImage: String
    var subtitle: String? = nil
    var isDestructive = false
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 9) {
                Image(systemName: systemImage)
                    .font(.system(size: 12))
                    .frame(width: 16, height: 16)
                    .foregroundStyle(isDestructive ? Color.red : Color.primary)

                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.callout)
                        .foregroundStyle(isDestructive ? Color.red : Color.primary)
                    if let subtitle {
                        Text(subtitle)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(isHovered ? Color.primary.opacity(0.08) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}
