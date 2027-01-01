//
//  WorkshopItemCard.swift
//  MousePointer
//
//  创意工坊作品卡片。视觉风格对齐 LibraryThemeCard：
//  圆角 12、内边距 10～12、headline 标题、caption 次要信息、hover / 选中用描边区分。
//
//  缩略图异步加载：Steam 预览图走 URLSession（带 URLCache 兜底），
//  解码后的 NSImage 放进会话内缓存，滚动回来不会重复请求。
//

import SwiftUI
import AppKit

// MARK: - 文案与格式化

/// 工坊界面用到的文案工具。放在这里供浏览器视图共用。
nonisolated enum WorkshopText {

    /// 把任意错误转成能直接显示给用户的中文
    static func readable(_ error: Error) -> String {
        if error is CancellationError { return L("操作已取消") }
        if let localized = error as? LocalizedError, let description = localized.errorDescription {
            return L(description)
        }
        return L(error.localizedDescription)
    }

    /// 订阅数：过万折成「1.2 万」，卡片上更省地方
    static func count(_ value: UInt64) -> String {
        if value >= 10_000 {
            if AppLanguage.current.isChinese {
                return String(format: L("%.1f 万"), Double(value) / 10_000)
            }
            return String(format: "%.1fK", Double(value) / 1_000)
        }
        return value.formatted()
    }

    /// 相对时间（昨天 / 3 天前）
    static func relative(_ date: Date?) -> String {
        guard let date else { return L("未知") }
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: AppLanguage.current.localeIdentifier)
        formatter.dateTimeStyle = .named
        formatter.unitsStyle = .short
        return formatter.localizedString(for: date, relativeTo: Date())
    }

    /// 绝对日期（2026年5月1日）
    static func absolute(_ date: Date?) -> String {
        guard let date else { return L("未知") }
        return date.formatted(.dateTime.year().month().day().locale(Locale(identifier: AppLanguage.current.localeIdentifier)))
    }

    /// Steam 的作品介绍是 BBCode，简单剥离常见标签，避免详情里出现一串 [b] [url]
    static func plainText(from raw: String) -> String {
        guard raw.contains("[") else {
            return raw.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        var text = raw
        // [url=https://…]文字[/url] → 文字
        text = text.replacingOccurrences(of: #"\[url=[^\]]*\](.*?)\[/url\]"#,
                                         with: "$1",
                                         options: [.regularExpression])
        // 其余 [b] [/b] [*] [h1] 之类的标签直接去掉
        text = text.replacingOccurrences(of: #"\[/?[a-zA-Z0-9=*][^\]]*\]"#,
                                         with: "",
                                         options: [.regularExpression])
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - 状态配色

/// 作品状态的图标与配色（与 WorkshopItemState.displayName 配套）
enum WorkshopStateStyle {

    static func tint(for state: WorkshopItemState) -> Color {
        switch state {
        case .notSubscribed: return .secondary
        case .subscribedNotDownloaded: return .accentColor
        case .downloading: return .accentColor
        case .installed(let current): return current ? .green : .orange
        }
    }

    static func symbol(for state: WorkshopItemState) -> String {
        switch state {
        case .notSubscribed: return "plus.circle"
        case .subscribedNotDownloaded: return "checkmark.circle"
        case .downloading: return "arrow.down.circle"
        case .installed(let current):
            return current ? "checkmark.seal.fill" : "arrow.triangle.2.circlepath"
        }
    }
}

/// 状态徽章：未订阅 / 已订阅 / 下载中 / 已安装 / 可更新
struct WorkshopStateBadge: View {
    let state: WorkshopItemState
    var compact: Bool = false

    private var tint: Color { WorkshopStateStyle.tint(for: state) }

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: WorkshopStateStyle.symbol(for: state))
                .font(.system(size: compact ? 9 : 10, weight: .semibold))
            Text(state.displayName)
                .font(compact ? .caption2 : .caption)
                .fontWeight(.medium)
        }
        .foregroundStyle(tint)
        .padding(.horizontal, compact ? 7 : 9)
        .padding(.vertical, compact ? 3 : 4)
        .background(Capsule().fill(tint.opacity(0.16)))
        .overlay(Capsule().stroke(tint.opacity(0.22), lineWidth: 0.5))
        .help(state.displayName)
    }
}

// MARK: - 缩略图

/// 预览图缓存与抓取。只在主线程访问（视图层专用），所以不需要额外加锁。
final class WorkshopThumbnailCache {
    static let shared = WorkshopThumbnailCache()

    private let cache = NSCache<NSURL, NSImage>()

    private init() {
        cache.countLimit = 150
    }

    func cached(_ url: URL) -> NSImage? {
        cache.object(forKey: url as NSURL)
    }

    func store(_ image: NSImage, for url: URL) {
        cache.setObject(image, forKey: url as NSURL)
    }
}

/// 预览图抓取：URLSession 挂起期间不会占用主线程，URLRequest 又让 URLCache 帮忙做磁盘缓存。
nonisolated enum WorkshopImageFetch {

    static func data(from url: URL, forceReload: Bool = false) async -> Data? {
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        // 刷新列表时强制绕过本地缓存，否则失败/旧图会一直复用
        request.cachePolicy = forceReload ? .reloadIgnoringLocalCacheData
                                          : .returnCacheDataElseLoad
        guard let (data, response) = try? await URLSession.shared.data(for: request) else { return nil }
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            return nil
        }
        guard !data.isEmpty else { return nil }
        return data
    }
}

/// 预览图，加载中显示占位，失败显示可读提示。
///
/// 默认用法是模式 A 的 16:10 主预览图；模式 B 的鼠标指针格子多传两个参数：
/// `cropRect`（从副预览图网格上按比例取一格）与 `contentAspect`（格子的宽高比）。
/// 两种模式共用同一套加载与缓存，滚动回来不重复请求。
struct WorkshopThumbnail: View {
    let url: URL?
    var cornerRadius: CGFloat = 10
    /// 容器宽高比。工坊列表统一用**正方形**，
    /// 与 Steam 的展示习惯一致，也避免"暂无预览图"的卡片显得又扁又空。
    var contentAspect: CGFloat = 1.0
    /// 图片填充方式：用 `.fit` 完整显示鼠标指针，避免裁切
    var imageContentMode: ContentMode = .fill
    /// 只显示原图的这一块（0...1 归一化坐标）。用于把副预览图网格切成单格。
    /// 给了它就按"整格都在框里"的 contain 方式显示，不会切掉鼠标指针。
    var cropRect: CGRect? = nil
    /// 格子这种小尺寸下塞不下文案，占位只留一个图标
    var compactPlaceholder: Bool = false
    /// 是否描一圈细边。满了 6 格的状态条不描边，免得空格子看起来像"空框"
    var showsBorder: Bool = true
    /// 刷新令牌：点「刷新」时自增，让加载失败的图和旧缓存重新请求
    var reloadToken: Int = 0

    @State private var image: NSImage?
    @State private var didFail = false
    @State private var loadedToken = -1

    var body: some View {
        Color.clear
            .aspectRatio(contentAspect, contentMode: .fit)
            .overlay {
                if let image {
                    if let cropRect {
                        GeometryReader { proxy in
                            croppedImage(image, unitRect: cropRect, in: proxy.size)
                        }
                    } else {
                        Image(nsImage: image)
                            .resizable()
                            .aspectRatio(contentMode: imageContentMode)
                    }
                } else {
                    placeholder
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay {
                if showsBorder {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                }
            }
            .task(id: "\(url?.absoluteString ?? "none")#\(reloadToken)") { await load() }
    }

    // MARK: 网格切片

    /// 按比例显示原图的一格。
    ///
    /// 先用"整格装进框里"（contain）算出缩放，再把整张图挪到让这一格对齐左上角，
    /// 然后**裁掉这一格以外的所有像素** —— 否则格子比框窄时，框边上会露出隔壁格子的内容。
    /// 最后把裁好的这一格在框里居中：宁可边上留一点透明，也不切掉或压变形鼠标指针。
    @ViewBuilder
    private func croppedImage(_ image: NSImage, unitRect: CGRect, in size: CGSize) -> some View {
        let imageAspect = Self.pixelAspect(of: image)
        let cellWidth = max(unitRect.width, 0.0001)
        let cellHeight = max(unitRect.height, 0.0001)
        let fullWidth = min(size.width / cellWidth, size.height * imageAspect / cellHeight)
        let fullHeight = fullWidth / imageAspect

        Image(nsImage: image)
            .resizable()
            .frame(width: fullWidth, height: fullHeight)
            .offset(x: -unitRect.minX * fullWidth, y: -unitRect.minY * fullHeight)
            .frame(width: cellWidth * fullWidth,
                   height: cellHeight * fullHeight,
                   alignment: .topLeading)
            .clipped()
            .frame(width: size.width, height: size.height)
    }

    /// 位图的像素宽高比。NSImage.size 是点尺寸、位图又常带透明边距，用像素更准。
    private static func pixelAspect(of image: NSImage) -> CGFloat {
        if let rep = image.representations.first, rep.pixelsWide > 0, rep.pixelsHigh > 0 {
            return CGFloat(rep.pixelsWide) / CGFloat(rep.pixelsHigh)
        }
        guard image.size.width > 0, image.size.height > 0 else { return 1 }
        return image.size.width / image.size.height
    }

    // MARK: 占位

    @ViewBuilder
    private var placeholder: some View {
        ZStack {
            Rectangle().fill(Color.primary.opacity(0.06))
            if url == nil {
                placeholderLabel(symbol: "photo", text: "暂无预览图")
            } else if didFail {
                placeholderLabel(symbol: "photo.badge.exclamationmark", text: "预览图加载失败")
            } else {
                ProgressView().controlSize(compactPlaceholder ? .mini : .small)
            }
        }
    }

    @ViewBuilder
    private func placeholderLabel(symbol: String, text: String) -> some View {
        if compactPlaceholder {
            Image(systemName: symbol)
                .font(.system(size: 11))
                .foregroundStyle(.secondary.opacity(0.45))
        } else {
            VStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 20))
                    .foregroundStyle(.secondary.opacity(0.45))
                Text(text)
                    .font(.caption2)
                    .foregroundStyle(.secondary.opacity(0.6))
            }
        }
    }

    private func load() async {
        let forceReload = reloadToken != loadedToken
        loadedToken = reloadToken

        guard let url else {
            image = nil
            didFail = false
            return
        }
        if !forceReload, let cached = WorkshopThumbnailCache.shared.cached(url) {
            image = cached
            didFail = false
            return
        }
        image = nil
        didFail = false
        guard let data = await WorkshopImageFetch.data(from: url, forceReload: forceReload) else {
            guard !Task.isCancelled else { return }
            didFail = true
            return
        }
        guard !Task.isCancelled, let decoded = NSImage(data: data) else { return }
        WorkshopThumbnailCache.shared.store(decoded, for: url)
        image = decoded
    }
}

// MARK: - 模式 B：一行鼠标指针状态

/// 模式 B 一行里的一个格子。**纯展示数据**：由列表从数据层翻译好传进来。
///
/// 主流的来源是副预览图（3 行 × 6 列的正方形网格图）：界面按 `unitRect` 只显示其中一格，
/// 不需要下载、切分或重编码图片。若数据层以后改成"每格一个图片地址"，
/// 把 `unitRect` 留 nil 即可，界面不用改。
nonisolated struct WorkshopCursorSlot: Identifiable, Equatable, Sendable {
    /// 格子在网格里的序号（从 0 开始，行优先），同时用作列表 id
    let id: Int
    /// 图片来源
    let sourceURL: URL
    /// 归一化裁剪区域（0...1）。nil = 这张图本身就是一格
    let unitRect: CGRect?
    /// 格子的宽高比（宽 / 高）。正方形网格图 6 列 × 3 行 → 每格 0.5（竖长）
    let aspect: CGFloat
}

/// 模式 B 的一行鼠标指针状态小图。
///
/// **纯展示组件**：只负责加载、占位与排版，图片怎么来、切哪几格由列表决定。
/// 固定格数排布，状态不满时空位留白 —— 不画空框、不放"暂无"图标。
/// 一格都没有时整条为空，此时卡片仍保持同样的矮高度（模式 B 下卡片高度统一）。
struct WorkshopCursorStrip: View {
    /// 按顺序排开的格子（最多显示 `slotCount` 个）
    var slots: [WorkshopCursorSlot] = []
    var slotCount: Int = 3
    var spacing: CGFloat = 6
    var cornerRadius: CGFloat = 6
    /// 单格边长上限；实际边长由布局按可用宽度换算
    var maxCellSize: CGFloat = 96
    /// 刷新令牌，透传给每个格子里的缩略图
    var reloadToken: Int = 0

    private var visibleSlots: [WorkshopCursorSlot] {
        Array(slots.prefix(slotCount))
    }

    var body: some View {
        CursorStripLayout(spacing: spacing, slotCount: slotCount, maxCellSize: maxCellSize) {
            ForEach(visibleSlots) { entry in
                WorkshopThumbnail(url: entry.sourceURL,
                                  cornerRadius: cornerRadius,
                                  contentAspect: 1.0,
                                  cropRect: entry.unitRect,
                                  compactPlaceholder: true,
                                  showsBorder: false,
                                  reloadToken: reloadToken)
            }
            // 状态不满 slotCount 个：补透明占位，保持三列宽度一致
            ForEach(visibleSlots.count..<slotCount, id: \.self) { _ in
                Color.clear
            }
        }
        .padding(.vertical, 6)
        .overlay {
            if visibleSlots.isEmpty {
                placeholderBox
            }
        }
    }

    private var placeholderBox: some View {
        ZStack {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(Color.primary.opacity(0.06))
            VStack(spacing: 4) {
                Image(systemName: "photo")
                    .font(.system(size: 16))
                Text("暂无预览图")
                    .font(.caption2)
            }
            .foregroundStyle(.secondary.opacity(0.5))
        }
    }
}

/// 鼠标指针状态条布局：按**父级给的可用宽度**算每格边长，
/// 保证 3 格 + 间距永远放得下，卡片缩小时不会溢出压到相邻卡片。
private struct CursorStripLayout: Layout {
    var spacing: CGFloat
    var slotCount: Int
    var maxCellSize: CGFloat

    private func cellSize(for width: CGFloat) -> CGFloat {
        let available = max(0, width - spacing * CGFloat(slotCount - 1))
        let raw = min(maxCellSize, available / CGFloat(slotCount))
        // 向下取到 0.5，避免浮点误差导致刚好超出可用宽度
        return max(12, (raw * 2).rounded(.down) / 2)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? (maxCellSize * CGFloat(slotCount)
                                       + spacing * CGFloat(slotCount - 1))
        return CGSize(width: width, height: cellSize(for: width))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize,
                       subviews: Subviews, cache: inout ()) {
        let cell = cellSize(for: bounds.width)
        for (index, subview) in subviews.enumerated() where index < slotCount {
            subview.place(at: CGPoint(x: bounds.minX + CGFloat(index) * (cell + spacing),
                                      y: bounds.minY),
                          anchor: .topLeading,
                          proposal: ProposedViewSize(width: cell, height: cell))
        }
    }
}

// MARK: - 单件作品的进行中状态

/// 一张卡片 / 一条详情当前正在做什么。所有 Steam 操作都很慢，必须有独立状态，
/// 否则用户会以为点击没生效而重复点。
nonisolated enum WorkshopActionPhase: Equatable, Sendable {
    case idle
    case subscribing
    case downloading(fraction: Double?)
    case importing
    case unsubscribing
    case failed(String)

    var isBusy: Bool {
        switch self {
        case .idle, .failed: return false
        case .subscribing, .downloading, .importing, .unsubscribing: return true
        }
    }

    var fraction: Double? {
        if case .downloading(let fraction) = self { return fraction }
        return nil
    }

    var statusText: String? {
        switch self {
        case .idle: return nil
        case .subscribing: return L("正在订阅…")
        case .downloading(let fraction):
            guard let fraction else { return L("正在准备下载…") }
            return LF("正在下载 %lld%%", Int64((fraction * 100).rounded()))
        case .importing: return L("正在导入到鼠标指针库…")
        case .unsubscribing: return L("正在取消订阅…")
        case .failed(let message): return message
        }
    }
}

/// 下载进度中转：数据层的进度回调跑在 Steam 自己的串行队列上，
/// 用一个 Sendable 的小盒子接住，再由主线程定时取，避免跨线程碰 SwiftUI 状态。
nonisolated final class WorkshopProgressRelay: @unchecked Sendable {
    private let lock = NSLock()
    private var value: WorkshopDownloadProgress?

    func update(_ progress: WorkshopDownloadProgress) {
        lock.lock()
        value = progress
        lock.unlock()
    }

    var latest: WorkshopDownloadProgress? {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
}

// MARK: - 作品卡片

/// 工坊作品卡片：预览图 + 标题 + 作者 / 订阅数 + 状态徽章，点击后右侧看详情。
///
/// 三种显示模式（由列表统一决定并持久化）：
/// - `.appCover`：无背景封面（App 专用透明图，衬在卡片背景上）；
/// - `.backgroundCover`：有背景封面（Steam 线上主预览图）；
/// - `.cursorStates`：无背景的 3 个鼠标指针状态小图。格子数据由列表传进来，
///   拿不到（空数组）时显示占位条。
struct WorkshopItemCard: View {
    let item: WorkshopItem
    /// 由父视图算好（可能是本地覆盖过的状态）
    let state: WorkshopItemState
    let phase: WorkshopActionPhase
    let isSelected: Bool
    /// 列表当前的显示模式
    var displayMode: WorkshopListDisplayMode = .appCover
    /// 模式 C 的一行 3 个格子（列表从数据层翻译好传入）。空数组 = 拿不到 → 显示占位
    var cursorSlots: [WorkshopCursorSlot] = []
    /// 刷新令牌：点「刷新」时自增，让缩略图重新加载
    var reloadToken: Int = 0
    let onSelect: () -> Void

    @State private var isHovered = false

    private let cornerRadius: CGFloat = 12

    /// 至少要两格才值得排成一行；不足就优雅退回模式 A

    /// 模式 B 且拿得到格子时才换成小图行
    /// 是否用「一行状态小图」替代主预览图。
    ///
    /// 只要处于「鼠标指针状态」模式就成立 —— **包括一格都拿不到的作品**。
    /// 先前要求至少 2 格，导致没有预览图的作品退回方形主图，
    /// 在同为模式 B 的列表里高度与其它卡片不一致。
    private var showsCursorStrip: Bool {
        displayMode == .cursorStates
    }

    private var displayTitle: String {
        item.title.isEmpty ? "未命名作品" : item.title
    }

    /// 5 星制评分：按赞/踩比例换算，没有任何票时显示占位。
    private var ratingValue: Double? {
        let up = Double(item.votesUp)
        let down = Double(item.votesDown)
        let total = up + down
        guard total > 0 else { return nil }
        return up / total * 5.0
    }

    private var ratingCount: UInt64 {
        UInt64(item.votesUp) + UInt64(item.votesDown)
    }

    private var ratingHelp: String {
        let up = item.votesUp
        let down = item.votesDown
        let total = up + down
        guard total > 0 else { return L("暂无评分") }
        let percent = Int((Double(up) / Double(total) * 100).rounded())
        return LF("好评率 %lld%% · %u 赞 / %u 踩", Int64(percent), up, down)
    }

    private var failureMessage: String? {
        if case .failed(let message) = phase { return message }
        return nil
    }

    /// 统一卡片白度由 AppCardBackground 提供，这里只叠选中/悬停色
    private var cardTint: Color? {
        if isSelected { return Color.accentColor.opacity(0.10) }
        if isHovered { return Color.primary.opacity(0.05) }
        return nil
    }

    private var strokeColor: Color {
        if isSelected { return Color.accentColor.opacity(0.75) }
        return Color.primary.opacity(isHovered ? 0.14 : 0.07)
    }

    /// 状态不再压在预览图上：
    /// 「未订阅」不显示；其它状态收成标题右侧的小图标，悬停可看说明。
    private var titleStatusSymbol: String {
        if case .installed(let current) = state, current {
            return "arrow.down.circle.fill"
        }
        return WorkshopStateStyle.symbol(for: state)
    }

    private var titleStatusTint: Color {
        if case .installed(let current) = state, current {
            return .secondary
        }
        return WorkshopStateStyle.tint(for: state)
    }

    @ViewBuilder
    private var titleStatusIcon: some View {
        if state != .notSubscribed {
            Image(systemName: titleStatusSymbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(titleStatusTint)
                .help(state.displayName)
                .accessibilityLabel(state.displayName)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            thumbnailArea
                .frame(maxWidth: .infinity)

            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(displayTitle)
                    .font(.headline)
                    .fontWeight(.bold)
                    .lineLimit(1)
                    .multilineTextAlignment(.leading)
                    .foregroundColor(.primary)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 4)

                titleStatusIcon
            }

            HStack(spacing: 5) {
                SteamAuthorAvatarView(steamID: item.ownerSteamID, size: 14)
                Text(item.displayAuthorName)
                    .font(.caption)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 0)
            }
            .foregroundColor(.secondary)

            HStack(spacing: 5) {
                WorkshopStarRatingView(rating: ratingValue ?? 0)

                Spacer(minLength: 6)

                Image(systemName: "person.2")
                    .font(.caption2)
                Text(WorkshopText.count(item.subscriptions))
                    .font(.caption)
                    .monospacedDigit()
                    .lineLimit(1)
                    .fixedSize()
            }
            .foregroundColor(.secondary)
            .help(ratingHelp)

            if let failureMessage {
                Text(failureMessage)
                    .font(.caption2)
                    .foregroundStyle(.red)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            AppCardBackground(cornerRadius: cornerRadius, tint: cardTint)
        }
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(strokeColor, lineWidth: isSelected ? 1.5 : 1)
        )
        .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) { isHovered = hovering }
        }
        .onTapGesture(perform: onSelect)
        .help(displayTitle)
    }

    // MARK: 预览图区域

    /// 模式 A：一张正方形主预览图。
    /// 模式 B：一行 6 个鼠标指针状态小图；拿不到小图的作品自动退回模式 A，不留空框。
    private var thumbnailArea: some View {
        previewContent
            // 两种模式**只等宽、不等高**：
            // 封面模式的主图是正方形（高度=卡片内宽），
            // 鼠标指针状态模式的状态条本来就矮，让它按自身高度走。
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    @ViewBuilder
    private var previewContent: some View {
        if showsCursorStrip {
            VStack(spacing: 6) {
                WorkshopCursorStrip(slots: cursorSlots,
                                    reloadToken: reloadToken)
                // 模式 B 的图很矮，进度条压上去会把小图全挡住，改放在下面
                if phase.isBusy {
                    progressStrip
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
            }
        } else {
            ZStack(alignment: .bottom) {
                WorkshopThumbnail(url: displayMode == .backgroundCover
                                  ? item.previewURL
                                  : item.appCoverURL,
                                  reloadToken: reloadToken)
                if phase.isBusy {
                    progressStrip
                }
            }
        }
    }



    private var progressStrip: some View {
        VStack(spacing: 4) {
            if let fraction = phase.fraction {
                ProgressView(value: fraction)
                    .progressViewStyle(.linear)
                    .controlSize(.small)
            } else {
                ProgressView()
                    .progressViewStyle(.linear)
                    .controlSize(.small)
            }
            Text(phase.statusText ?? "处理中…")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity)
        .background(.regularMaterial)
        .transition(.opacity)
    }
}

/// 工坊封面展示策略。
/// 自动生成的主预览图是 4×4 网格，详情顶部只取左上角 3×3 的英雄格；
/// 作者自定义封面则完整展示。
nonisolated enum WorkshopCoverLayout {
    static let keyValueKey = "cover"

    /// 归一化裁剪区域（左上角 3×3 大图）。
    static let generatedHeroRect: CGRect = {
        let margin: CGFloat = 0.02
        let gap: CGFloat = 0.008
        let cells: CGFloat = 4
        let heroCells: CGFloat = 3
        let cell = (1 - margin * 2 - gap * (cells - 1)) / cells
        let hero = cell * heroCells + gap * (heroCells - 1)
        return CGRect(x: margin, y: margin, width: hero, height: hero)
    }()

    static func isCustomCover(keyValue: String?, hasLocalCustomPoster: Bool) -> Bool {
        switch keyValue?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "custom": return true
        case "auto": return false
        default: return hasLocalCustomPoster
        }
    }
}

/// 老版 App Store 风格的五颗星：满星 / 半星 / 空星。
private struct WorkshopStarRatingView: View {
    let rating: Double

    var body: some View {
        HStack(spacing: 1) {
            ForEach(1...5, id: \.self) { index in
                let symbol = symbol(for: index)
                Image(systemName: symbol.name)
                    .font(.system(size: 10, weight: .regular))
                    .foregroundStyle(symbol.tint)
            }
        }
        .accessibilityLabel(LF("评分 %@ / 5", String(format: "%.1f", rating)))
    }

    private func symbol(for index: Int) -> (name: String, tint: Color) {
        let value = rating - Double(index - 1)
        if value >= 0.75 {
            return ("star.fill", .orange)
        }
        if value >= 0.25 {
            return ("star.leadinghalf.filled", .orange)
        }
        return ("star", Color.orange.opacity(0.32))
    }
}
