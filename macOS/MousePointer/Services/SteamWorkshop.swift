//
//  SteamWorkshop.swift
//  MousePointer
//
//  创意工坊数据层：浏览 / 订阅 / 下载（本文件不做上传）。
//
//  ── 依据 ────────────────────────────────────────────────────────────────
//  《Steam 创意工坊指南》、docs/steam-facts.md、docs/研讨-技术方案.md。
//  结构体偏移与回调 ID 全部来自 C++ 编译器（Steamworks/tools/gen-offsets.sh），
//  不要手算、不要凭记忆改。
//
//  ── 三条铁律（都实际踩过，改坏会静默读出"看起来像真数据"的垃圾）──────
//  1. 异步结果必须检查两处：`IsAPICallCompleted` 的 failed 标志，以及
//     `GetAPICallResult` 的**返回值**。后者才是"缓冲区是否被写入"的依据。
//  2. 结果缓冲区先用哨兵值 0xAA 填充，解读前校验；长度必须等于结构体真实大小
//     （SteamUGCDetails_t 有 9772 字节，给 64 字节会直接失败）。
//  3. `SteamUGCQueryCompleted_t.m_eResult` 在偏移 **8**（偏移 0 是查询句柄）。
//
//  ── 回调 ID 与打包方式（本文件用编译器核实过，与 SDK 头文件一致）────────
//  · macOS 上 steamclientpublic.h 定义 `VALVE_CALLBACK_PACK_SMALL` → `#pragma pack(4)`，
//    所以回调结构是 4 字节对齐：`RemoteStorageSubscribePublishedFileResult_t` 只有
//    **12 字节**，`m_nPublishedFileId` 在偏移 **4** 而不是 8。
//  · 订阅结果 = 1313，取消订阅结果 = 1315（RemoteStorage 段 1300 + 13 / +15）。
//    注意 **3406 是 `DownloadItemResult_t`**，不是订阅结果，别混。
//
//  ── 线程模型 ────────────────────────────────────────────────────────────
//  · 所有 ISteamUGC / ISteamUtils 调用都在本文件私有的串行队列上执行
//    （Steam 接口不是线程安全的，并发调用同一接口会出问题）。
//  · `RunCallbacks` 由 SteamService 在主线程每 100ms 驱动，本文件不调它。
//  · 对外 API 全部 async，不阻塞调用方线程；超时返回可读错误而不是永久挂起。
//  · 已知限制：主线程被模态面板（`NSOpenPanel.runModal` 等）阻塞时回调泵停摆，
//    工坊调用只能一直等到超时。进行工坊操作期间不要弹模态面板。
//
//  ── 为什么不复用 SteamService 里的接口指针 ─────────────────────────────
//  SteamService 把 `ugc` / `utils` 和符号缓存都声明为 private，外部取不到。
//  这里用同一套定位逻辑（`SteamService.locateRuntimeLibrary()`）自行 dlopen + dlsym。
//  dlopen 是引用计数：即使 SteamService.shutdown() 之后 dlclose 了一次，
//  本文件持有的这份引用仍然有效，缓存的函数指针不会失效。
//

import Foundation
import CoreGraphics
import Darwin
import os

// MARK: - 回调 ID

/// ISteamUser::BLoggedOn —— 会话是否真正就绪
private typealias IsLoggedOnFn = @convention(c) (UnsafeMutableRawPointer?) -> Bool
/// SteamAPI_RunCallbacks —— 驱动异步回调与登录握手
private typealias RunCallbacksFn = @convention(c) () -> Void

nonisolated private enum SteamCallback {
    /// DeleteItemResult_t
    static let deleteItem: Int32 = 3417
    /// SteamUGCQueryCompleted_t（280 字节）
    static let ugcQueryCompleted: Int32 = 3401
    /// RemoteStorageSubscribePublishedFileResult_t（12 字节，pack(4)）
    static let subscribePublishedFile: Int32 = 1313
    /// RemoteStorageUnsubscribePublishedFileResult_t（12 字节，pack(4)）
    static let unsubscribePublishedFile: Int32 = 1315
}

// MARK: - 结构体偏移（编译器生成，勿手算）

nonisolated private enum SteamOffset {
    /// SteamUGCQueryCompleted_t，sizeof = 280
    enum QueryCompleted {
        static let handle = 0
        static let result = 8
        static let numResultsReturned = 12
        static let totalMatchingResults = 16
        static let isCachedData = 20
        static let nextCursor = 21
        static let nextCursorCapacity = 256
        static let size = 280
    }

    /// DeleteItemResult_t：m_eResult(0) / m_nPublishedFileId(8)，共 16 字节
    enum DeleteItemResult {
        static let result = 0
        static let size = 16
    }

    /// SteamUGCDetails_t，sizeof = 9772（m_rgchTitle 24 / m_rgchDescription 153 是 8000 字节数组）
    enum Details {
        static let publishedFileID = 0
        static let result = 8
        static let fileType = 12
        static let creatorAppID = 16
        static let consumerAppID = 20
        static let title = 24
        static let titleCapacity = 129
        static let description = 153
        static let descriptionCapacity = 8000
        static let ownerSteamID = 8156
        static let timeCreated = 8164
        static let timeUpdated = 8168
        static let votesUp = 9748
        static let votesDown = 9752
        static let score = 9756
        static let numChildren = 9760
        static let size = 9772
    }

    /// RemoteStorageSubscribe / UnsubscribePublishedFileResult_t，sizeof = 12
    enum PublishedFileResult {
        static let result = 0
        static let publishedFileID = 4
        static let size = 12
    }
}

// MARK: - 枚举常量（SDK 取值，勿凭记忆改）

nonisolated private enum UGCQueryType {
    static let rankedByPublicationDate: UInt32 = 1
    static let rankedByTrend: UInt32 = 3
    static let rankedByVotesUp: UInt32 = 10
    static let rankedByTextSearch: UInt32 = 11
    static let rankedByTotalUniqueSubscriptions: UInt32 = 12
    static let rankedByLastUpdatedDate: UInt32 = 19
}

nonisolated private enum UGCMatchingType {
    /// k_EUGCMatchingUGCType_Items
    static let items: UInt32 = 0
}

nonisolated private enum UserUGCListType {
    /// k_EUserUGCList_Published —— 我发布的
    static let published: UInt32 = 0
    /// k_EUserUGCList_Subscribed —— 顺序赋值，Subscribed 是 6（不是 3，3 是 VotedDown）
    static let subscribed: UInt32 = 6
}

nonisolated private enum UserUGCListSortOrder {
    /// k_EUserUGCListSortOrder_CreationOrderDesc
    static let creationOrderDesc: UInt32 = 0
    /// k_EUserUGCListSortOrder_LastUpdatedDesc
    static let lastUpdatedDesc: UInt32 = 3
    /// k_EUserUGCListSortOrder_SubscriptionDateDesc
    static let subscriptionDateDesc: UInt32 = 4
}

nonisolated private enum ItemStatistic {
    static let numSubscriptions: UInt32 = 0
    static let numComments: UInt32 = 10
}

nonisolated private enum EResultConstant {
    static let ok: Int32 = 1
}

// MARK: - 操作名（错误信息里用，便于用户看懂"是哪一步失败"）

nonisolated private enum WorkshopOperation {
    static let prepare = L("连接 Steam")
    static let browse = L("浏览创意工坊")
    static let search = L("搜索创意工坊")
    static let subscriptions = L("读取我的订阅")
    static let myPublished = L("读取我发布的作品")
    static let authorPublished = L("读取作者作品")
    static let details = L("读取作品详情")
    static let subscribe = L("订阅作品")
    static let unsubscribe = L("取消订阅作品")
    static let deleteItem = L("从创意工坊下架此作品")
    static let state = L("读取作品状态")
    static let subscribedIDs = L("读取已订阅作品")
    static let download = L("下载作品")
    static let installInfo = L("读取安装目录")
}

// MARK: - 错误

nonisolated enum SteamWorkshopError: LocalizedError {
    /// Steam 不可用（未初始化 / 没运行 / 账号没有该应用）
    case steamUnavailable(SteamUnavailableReason)
    /// 找不到或加载不了运行时库
    case runtimeLibraryUnavailable(String)
    /// 运行时库缺少本文件需要的导出符号
    case missingSymbols([String])
    /// 尚未登录 Steam（拿不到账号）
    case notLoggedIn
    /// 会话还没就绪（登录握手未完成）
    case sessionNotReady(seconds: TimeInterval)
    /// 查询句柄无效
    case queryHandleInvalid(operation: String)
    /// Steam 没有受理这次调用（SteamAPICall_t == 0）
    case callRejected(operation: String)
    /// Steam 内部报告调用失败（IsAPICallCompleted 的 failed 标志为 true）
    case callFailed(operation: String)
    /// GetAPICallResult 返回 false：结果没取回来
    case resultUnavailable(operation: String)
    /// 缓冲区仍是哨兵值：说明它没被写入，读到的会是垃圾
    case resultNotWritten(operation: String)
    /// 业务失败，带 EResult
    case apiFailed(operation: String, result: Int32)
    /// 超时（不会是永久挂起）
    case timedOut(operation: String, seconds: TimeInterval)
    /// 查不到该作品
    case itemNotFound(UInt64)
    /// 下载请求被拒绝（未订阅或内容不可下载）
    case downloadRejected(id: UInt64)
    /// Steam 报告已安装，但拿不到安装目录
    case installFolderUnavailable(id: UInt64)

    var errorDescription: String? {
        switch self {
        case .steamUnavailable(let reason):
            return reason.message
        case .runtimeLibraryUnavailable(let detail):
            return LF("Steam 运行时库不可用：%@", detail)
        case .missingSymbols(let names):
            return LF("Steam 运行时库缺少创意工坊接口：%@", names.joined(separator: "、"))
        case .notLoggedIn:
            return L("尚未登录 Steam，无法访问创意工坊。")
        case .sessionNotReady(let seconds):
            return LF("正在连接 Steam，请稍候再试。\n首次启动时 Steam 需要十几秒完成登录，之后即可正常浏览。\n（已等待 %lld 秒）", Int64(seconds))
        case .queryHandleInvalid(let operation):
            return LF("Steam 拒绝了「%@」的查询请求（查询句柄无效）。", operation)
        case .callRejected(let operation):
            return LF("Steam 没有受理「%@」（调用句柄为 0），请确认 Steam 已登录。", operation)
        case .callFailed(let operation):
            return LF("「%@」在 Steam 内部执行失败，请稍后重试。", operation)
        case .resultUnavailable(let operation):
            return LF("没能取回「%@」的结果（Steam 未写入缓冲区），请重试。", operation)
        case .resultNotWritten(let operation):
            return LF("「%@」的结果缓冲区没有被写入，已丢弃这次数据以免显示错误内容。", operation)
        case .apiFailed(let operation, let result):
            return LF("「%@」失败：%@", operation, Self.describe(result: result))
        case .timedOut(let operation, let seconds):
            return LF("「%@」超时（%lld 秒），请检查网络后重试。", operation, Int64(seconds))
        case .itemNotFound(let id):
            return LF("找不到创意工坊作品 %llu，它可能已被作者删除。", id)
        case .downloadRejected(let id):
            return LF("Steam 拒绝下载作品 %llu，请确认已订阅且内容仍然可用。", id)
        case .installFolderUnavailable(let id):
            return LF("作品 %llu 已下载，但 Steam 没有给出安装目录，请稍后重试。", id)
        }
    }

    /// EResult → 可读文案。集中在这里，避免各处散写 `if result == 1`。
    static func describe(result: Int32) -> String {
        switch result {
        case 0: return L("Steam 没有返回有效结果（EResult=None）")
        case 1: return L("成功")
        case 2: return L("Steam 通用失败（EResult=Fail），通常是服务端或网络问题")
        case 3: return L("网络不可用（EResult=NoConnection）")
        case 5: return L("未以有效用户身份登录 Steam（EResult=InvalidPassword）")
        case 6: return L("当前登录的账号不匹配（EResult=LoggedInElsewhere）")
        case 8: return L("查询参数不合法（EResult=InvalidParam）")
        case 9: return L("文件不存在（EResult=FileNotFound）")
        case 15: return L("没有权限（EResult=AccessDenied）")
        case 16: return L("操作超时（EResult=Timeout）")
        case 21: return L("内容尚未就绪（EResult=Expired）")
        case 25: return L("调用过于频繁，已被 Steam 限流（EResult=LimitExceeded）")
        case 29: return L("Steam 服务暂时不可用（EResult=ServiceUnavailable）")
        case 34: return L("账号被限制（EResult=AccountLockedDown）")
        default: return LF("Steam 返回错误码 %d", result)
        }
    }
}

// MARK: - 作品状态位（EItemState：独立位标志，必须按位判断，不能当序号比较）

nonisolated struct WorkshopItemFlags: OptionSet, Sendable, Equatable {
    let rawValue: UInt32

    static let legacyItem = WorkshopItemFlags(rawValue: 2)
    static let subscribed = WorkshopItemFlags(rawValue: 1)
    static let installed = WorkshopItemFlags(rawValue: 4)
    static let needsUpdate = WorkshopItemFlags(rawValue: 8)
    static let downloading = WorkshopItemFlags(rawValue: 16)
    static let downloadPending = WorkshopItemFlags(rawValue: 32)
    static let disabledLocally = WorkshopItemFlags(rawValue: 64)

    /// 当前用户已订阅（本地禁用的不算）
    var isSubscribed: Bool { contains(.subscribed) && !contains(.disabledLocally) }
    /// 已下载且不是旧版本
    var isInstalledAndCurrent: Bool { contains(.installed) && !contains(.needsUpdate) }
    /// 正在下载或已排队
    var isDownloading: Bool { contains(.downloading) || contains(.downloadPending) }
}

// MARK: - 收敛后的作品状态（给界面直接用）

nonisolated enum WorkshopItemState: Equatable, Sendable {
    case notSubscribed
    case subscribedNotDownloaded
    case downloading
    /// current = false 表示本地有内容但作者已更新（NeedsUpdate）
    case installed(current: Bool)

    init(flags: WorkshopItemFlags) {
        guard flags.isSubscribed else {
            self = .notSubscribed
            return
        }
        if flags.isDownloading {
            self = .downloading
            return
        }
        if flags.contains(.installed) {
            self = .installed(current: !flags.contains(.needsUpdate))
            return
        }
        self = .subscribedNotDownloaded
    }

    var displayName: String {
        switch self {
        case .notSubscribed: return L("未订阅")
        case .subscribedNotDownloaded: return L("已订阅")
        case .downloading: return L("下载中")
        case .installed(let current): return current ? L("已安装") : L("可更新")
        }
    }
}

// MARK: - 排序

nonisolated enum WorkshopSort: String, CaseIterable, Sendable {
    case trend
    case newest
    case mostSubscribed
    case lastUpdated
    case votesUp

    var displayName: String {
        switch self {
        case .trend: return L("热门")
        case .newest: return L("最新")
        case .mostSubscribed: return L("订阅最多")
        case .lastUpdated: return L("最近更新")
        case .votesUp: return L("好评最多")
        }
    }

    /// 对应 EUGCQuery
    fileprivate var queryType: UInt32 {
        switch self {
        case .trend: return UGCQueryType.rankedByTrend
        case .newest: return UGCQueryType.rankedByPublicationDate
        case .mostSubscribed: return UGCQueryType.rankedByTotalUniqueSubscriptions
        case .lastUpdated: return UGCQueryType.rankedByLastUpdatedDate
        case .votesUp: return UGCQueryType.rankedByVotesUp
        }
    }
}

// MARK: - 数据模型

nonisolated struct WorkshopItem: Identifiable, Equatable, Sendable {
    let id: UInt64
    let title: String
    let description: String
    let ownerSteamID: UInt64
    let creatorAppID: UInt32
    let consumerAppID: UInt32
    let fileType: UInt32
    /// SteamUGCDetails_t.m_eResult（单条结果的状态，1 = OK）
    let result: Int32
    let createdAt: Date?
    let updatedAt: Date?
    let votesUp: UInt32
    let votesDown: UInt32
    let score: Float
    let numChildren: UInt32
    let subscriptions: UInt64
    let comments: UInt64
    let previewURL: URL?
    /// 附加预览图（画廊）。若查询时未开启返回开关，这里会是空的。
    let additionalPreviews: [WorkshopPreview]
    let tags: [String]
    /// 线上 key-value 标签（用于读取发布时写入的 version 等自定义字段）
    var keyValueTags: [String: String] = [:]
    let flags: WorkshopItemFlags
    /// 是否由当前登录账号发布
    let isPublishedByCurrentUser: Bool

    var state: WorkshopItemState { WorkshopItemState(flags: flags) }

    /// 从线上标签解析出的品类；旧作品没有品类标签时按鼠标指针处理
    var category: ThemeCategory { ThemeCategory.fromWorkshopTags(tags) }

    /// 用外部浏览器打开的工坊页面（指南规定不走 Overlay）
    var webPageURL: URL { SteamWorkshop.webPageURL(for: id) }

    var authorName: String {
        if ownerSteamID == 0 { return L("未知") }
        return isPublishedByCurrentUser ? "我" : "Steam 用户 \(ownerSteamID)"
    }
}

nonisolated struct WorkshopPage: Sendable, Equatable {
    let items: [WorkshopItem]
    let page: Int
    let pageSize: Int
    let totalMatching: UInt32
    func publishedItem(id: UInt64, fetch: (UInt64) async throws -> WorkshopItem) async throws -> WorkshopItem {
        if let existing = items.first(where: { $0.id == id }) { return existing }
        let detail = try await fetch(id)
        guard detail.id == id, detail.isPublishedByCurrentUser, detail.result == 1 else {
            throw SteamWorkshopError.itemNotFound(id)
        }
        return detail
    }

    /// m_rgchNextCursor：非空表示 Steam 认为还有下一页
    let nextCursor: String

    var hasMore: Bool {
        if !nextCursor.isEmpty { return true }
        return page * pageSize < Int(totalMatching)
    }
}

/// 下载进度（同步读取，不经过 Steam 回调）
nonisolated struct WorkshopDownloadProgress: Sendable, Equatable {
    let publishedFileID: UInt64
    let downloadedBytes: UInt64
    let totalBytes: UInt64
    let state: WorkshopItemState

    var fraction: Double? {
        guard totalBytes > 0 else { return nil }
        return min(1, Double(downloadedBytes) / Double(totalBytes))
    }
}

/// 预览图类型（EItemPreviewType）
nonisolated enum WorkshopPreviewType: Int32, Sendable, Equatable {
    case image = 0
    case youTubeVideo = 1
    case sketchfab = 2
    case environmentMapHorizontalCross = 3
    case environmentMapLatLong = 4
    case clip = 5

    var isImage: Bool {
        self == .image || self == .environmentMapHorizontalCross || self == .environmentMapLatLong
    }
}

/// 附加预览图。`url` 对图片是图片地址，对视频是视频 ID。
nonisolated struct WorkshopPreview: Sendable, Equatable, Identifiable {
    let urlOrVideoID: String
    let originalFileName: String
    let type: WorkshopPreviewType
    /// 视频类的可点击地址
    var externalURL: URL? {
        switch type {
        case .youTubeVideo: return URL(string: "https://www.youtube.com/watch?v=\(urlOrVideoID)")
        case .sketchfab:    return URL(string: "https://sketchfab.com/3d-models/\(urlOrVideoID)")
        default:            return nil
        }
    }
    var imageURL: URL? { type.isImage ? URL(string: urlOrVideoID) : nil }
    var id: String { "\(type.rawValue)-\(urlOrVideoID)" }
}

/// 从作品的副预览图里取出「靠前的若干个鼠标指针状态」所需的坐标。
///
/// 副预览图是 3 行 × 6 列的均匀网格，所以不需要联网切图 ——
/// 只要知道网格规格，界面按比例裁剪即可。
nonisolated struct WorkshopCursorThumbnails: Sendable, Equatable {
    /// 副预览图地址
    let sourceURL: URL
    let rows: Int
    let columns: Int
    /// 要展示的格子序号（从 0 开始，按行优先）
    let indices: [Int]

    /// 某个格子在 0...1 归一化坐标下的裁剪区域
    func unitRect(for index: Int) -> CGRect {
        let col = index % columns
        let row = index / columns
        return CGRect(x: CGFloat(col) / CGFloat(columns),
                      y: CGFloat(row) / CGFloat(rows),
                      width: 1.0 / CGFloat(columns),
                      height: 1.0 / CGFloat(rows))
    }
}

nonisolated extension WorkshopItem {
    /// 发布时上传的某张附加预览图（按原始文件名找）
    private func additionalPreview(named fileName: String) -> WorkshopPreview? {
        additionalPreviews.first {
            $0.imageURL != nil && $0.originalFileName == fileName
        }
    }

    /// App 内卡片/详情用图：优先透明主图（App 自己配背景），退回 Steam 主图
    var appCoverURL: URL? {
        additionalPreview(named: WorkshopPreviewFiles.appCover)?.imageURL ?? previewURL
    }

    /// App 内「鼠标指针状态」模式用图：优先透明状态总览，退回任意一张附加图
    var appStatesURL: URL? {
        additionalPreview(named: WorkshopPreviewFiles.appStates)?.imageURL
            ?? additionalPreviews.first(where: { $0.imageURL != nil })?.imageURL
    }

    /// 列表「鼠标指针状态」显示模式所需的缩略图信息。
    ///
    /// 返回 nil 表示拿不到副预览图（老作品没有副图），界面应退回显示主图。
    /// - Parameter limit: 取靠前的几个状态，默认 3（列表里一行显示 3 个）
    func cursorStateThumbnails(limit: Int = 3) -> WorkshopCursorThumbnails? {
        guard let source = appStatesURL else {
            return nil
        }
        // 与 SteamWorkshopPublisher 的副图网格保持一致（3×6，格子为正方形）
        let rows = 3, columns = 6
        let count = min(limit, rows * columns)
        guard count > 0 else { return nil }
        return WorkshopCursorThumbnails(sourceURL: source,
                                        rows: rows,
                                        columns: columns,
                                        indices: Array(0..<count))
    }
}

/// 已下载作品在本地磁盘上的位置
nonisolated struct WorkshopInstall: Sendable, Equatable {
    let publishedFileID: UInt64
    /// Steam 管理的安装目录（…/steamapps/workshop/content/<AppID>/<作品ID>）
    let folder: URL
    let sizeOnDisk: UInt64
    /// Steam 给的内容时间戳（RTime32）
    let contentTimestamp: UInt32
    /// 目录内的 pointer.poi，或旧版 cursor.poi；不存在时为 nil（调用方据此提示"内容缺失"）
    let contentURL: URL?

    var hasContent: Bool { contentURL != nil }
}

// MARK: - 串行队列与取消

/// 协作式取消标志。轮询跑在串行队列上，任务取消时靠它尽快退出并释放查询句柄。
nonisolated private final class CancellationBox: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }
}

// MARK: - C 函数指针类型（签名逐条对照 steam_api_flat.h）

private typealias GetInterfaceFn = @convention(c) () -> UnsafeMutableRawPointer?
private typealias IsAPICallCompletedFn =
    @convention(c) (UnsafeMutableRawPointer?, UInt64, UnsafeMutablePointer<Bool>) -> Bool
private typealias GetAPICallResultFn =
    @convention(c) (UnsafeMutableRawPointer?, UInt64, UnsafeMutableRawPointer?, Int32, Int32,
                    UnsafeMutablePointer<Bool>) -> Bool
private typealias CreateQueryAllFn =
    @convention(c) (UnsafeMutableRawPointer?, UInt32, UInt32, UInt32, UInt32, UInt32) -> UInt64
private typealias CreateQueryDetailsFn =
    @convention(c) (UnsafeMutableRawPointer?, UnsafeMutablePointer<UInt64>?, UInt32) -> UInt64
private typealias CreateQueryUserFn =
    @convention(c) (UnsafeMutableRawPointer?, UInt32, UInt32, UInt32, UInt32, UInt32, UInt32,
                    UInt32) -> UInt64
private typealias SendQueryFn = @convention(c) (UnsafeMutableRawPointer?, UInt64) -> UInt64
private typealias GetQueryUGCResultFn =
    @convention(c) (UnsafeMutableRawPointer?, UInt64, UInt32, UnsafeMutableRawPointer?) -> Bool
private typealias GetQueryPreviewURLFn =
    @convention(c) (UnsafeMutableRawPointer?, UInt64, UInt32, UnsafeMutablePointer<CChar>?,
                    UInt32) -> Bool
private typealias GetQueryNumAdditionalPreviewsFn =
    @convention(c) (UnsafeMutableRawPointer?, UInt64, UInt32) -> UInt32
private typealias GetQueryAdditionalPreviewFn =
    @convention(c) (UnsafeMutableRawPointer?, UInt64, UInt32, UInt32,
                    UnsafeMutablePointer<CChar>?, UInt32,
                    UnsafeMutablePointer<CChar>?, UInt32,
                    UnsafeMutablePointer<Int32>?) -> Bool
private typealias GetQueryTagFn =
    @convention(c) (UnsafeMutableRawPointer?, UInt64, UInt32, UInt32, UnsafeMutablePointer<CChar>?,
                    UInt32) -> Bool
private typealias GetQueryKeyValueTagFn = @convention(c) (UnsafeMutableRawPointer?, UInt64, UInt32,
                                                          UInt32, UnsafeMutablePointer<CChar>?, UInt32,
                                                          UnsafeMutablePointer<CChar>?, UInt32) -> Bool
private typealias GetQueryCountFn =
    @convention(c) (UnsafeMutableRawPointer?, UInt64, UInt32) -> UInt32
private typealias GetQueryStatisticFn =
    @convention(c) (UnsafeMutableRawPointer?, UInt64, UInt32, UInt32,
                    UnsafeMutablePointer<UInt64>?) -> Bool
private typealias HandleU64BoolFn =
    @convention(c) (UnsafeMutableRawPointer?, UInt64, Bool) -> Bool
private typealias HandleU64TextFn =
    @convention(c) (UnsafeMutableRawPointer?, UInt64, UnsafePointer<CChar>?) -> Bool
private typealias HandleU64Fn = @convention(c) (UnsafeMutableRawPointer?, UInt64) -> Bool
private typealias PublishedFileCallFn =
    @convention(c) (UnsafeMutableRawPointer?, UInt64) -> UInt64
private typealias GetItemStateFn =
    @convention(c) (UnsafeMutableRawPointer?, UInt64) -> UInt32
private typealias GetItemInstallInfoFn =
    @convention(c) (UnsafeMutableRawPointer?, UInt64, UnsafeMutablePointer<UInt64>?,
                    UnsafeMutablePointer<CChar>?, UInt32, UnsafeMutablePointer<UInt32>?) -> Bool
private typealias GetItemDownloadInfoFn =
    @convention(c) (UnsafeMutableRawPointer?, UInt64, UnsafeMutablePointer<UInt64>?,
                    UnsafeMutablePointer<UInt64>?) -> Bool
private typealias GetNumSubscribedItemsFn =
    @convention(c) (UnsafeMutableRawPointer?, Bool) -> UInt32
private typealias GetSubscribedItemsFn =
    @convention(c) (UnsafeMutableRawPointer?, UnsafeMutablePointer<UInt64>?, UInt32,
                    Bool) -> UInt32

// MARK: - 符号表快照

/// 一次性解析好的接口指针与函数指针。构建后不可变，可安全跨线程使用。
nonisolated private struct WorkshopRuntime {
    /// 本文件自己持有的 dlopen 引用（故意不 dlclose，保证函数指针长期有效）
    let libraryHandle: UnsafeMutableRawPointer
    let ugc: UnsafeMutableRawPointer
    let utils: UnsafeMutableRawPointer
    let user: UnsafeMutableRawPointer

    let isLoggedOn: IsLoggedOnFn
    let runCallbacks: RunCallbacksFn

    let isAPICallCompleted: IsAPICallCompletedFn
    let getAPICallResult: GetAPICallResultFn
    let createQueryAll: CreateQueryAllFn
    let createQueryDetails: CreateQueryDetailsFn
    let createQueryUser: CreateQueryUserFn
    let sendQuery: SendQueryFn
    let getQueryUGCResult: GetQueryUGCResultFn
    let getQueryPreviewURL: GetQueryPreviewURLFn
    let getQueryNumAdditionalPreviews: GetQueryNumAdditionalPreviewsFn
    let getQueryAdditionalPreview: GetQueryAdditionalPreviewFn
    let getQueryTag: GetQueryTagFn
    let getQueryNumTags: GetQueryCountFn
    let getQueryKeyValueTag: GetQueryKeyValueTagFn
    let getQueryNumKeyValueTags: GetQueryCountFn
    let getQueryStatistic: GetQueryStatisticFn
    let setReturnAdditionalPreviews: HandleU64BoolFn
    let setReturnKeyValueTags: HandleU64BoolFn
    let setReturnLongDescription: HandleU64BoolFn
    let addRequiredTag: HandleU64TextFn
    let setSearchText: HandleU64TextFn
    let releaseQuery: HandleU64Fn
    let subscribeItem: PublishedFileCallFn
    let deleteItem: PublishedFileCallFn
    let unsubscribeItem: PublishedFileCallFn
    let downloadItem: HandleU64BoolFn
    let getItemState: GetItemStateFn
    let getItemInstallInfo: GetItemInstallInfoFn
    let getItemDownloadInfo: GetItemDownloadInfoFn
    let getNumSubscribedItems: GetNumSubscribedItemsFn
    let getSubscribedItems: GetSubscribedItemsFn
}

/// 一次查询的原始产出（还差分页信息拼装成 WorkshopPage）
nonisolated private struct QueryOutcome: Sendable {
    let items: [WorkshopItem]
    let totalMatching: UInt32
    let nextCursor: String
    let isCached: Bool
}

/// GetItemDownloadInfo 的两个出参
nonisolated private struct DownloadBytes: Sendable {
    let downloaded: UInt64
    let total: UInt64
}

// MARK: - 服务

/// 创意工坊数据层（浏览 / 订阅 / 下载）。
///
/// 用法：
/// ```swift
/// let page = try await SteamWorkshop.shared.listItems(page: 1, sort: .trend)
/// try await SteamWorkshop.shared.subscribe(id: page.items[0].id)
/// let install = try await SteamWorkshop.shared.download(id: page.items[0].id) { progress in
///     print(progress.fraction ?? 0)
/// }
/// ```
nonisolated final class SteamWorkshop: @unchecked Sendable {

    static let shared = SteamWorkshop()

    /// Steam 单页最多返回 50 条（分页查询按此计算 hasMore）
    static let pageSize = 50
    /// 作品内容文件名（约定见《Steam 创意工坊指南》）
    static let contentFileName = "pointer.poi"
    /// 旧版作品内容文件名；读取端继续兼容
    static let legacyContentFileName = "cursor.poi"

    private static let queryTimeout: TimeInterval = 20
    private static let actionTimeout: TimeInterval = 30
    private static let subscribeSettleTimeout: TimeInterval = 10
    private static let pollInterval: TimeInterval = 0.02
    /// 等待 Steam 会话就绪的上限。实测登录握手约 19 秒，留足余量。
    private static let sessionReadyTimeout: TimeInterval = 45
    private static let downloadPollNanoseconds: UInt64 = 300_000_000
    private static let invalidQueryHandle: UInt64 = 0xFFFF_FFFF_FFFF_FFFF
    private static let sentinelByte: UInt8 = 0xAA
    /// 预览图 URL 缓冲（Steam 返回的是完整 https 地址）
    private static let urlBufferSize = 1024
    /// 预览图原始文件名缓冲
    private static let fileNameBufferSize = 256
    /// 0xAAAAAAAA 不可能是合法的 EResult，用它识别"缓冲区根本没被写入"
    private static let sentinelResult = Int32(bitPattern: 0xAAAA_AAAA)
    private static let maxTagsPerItem: UInt32 = 32
    private static let textBufferSize = 1024

    private static let queue = DispatchQueue(label: "com.mousepointer.steam.workshop",
                                            qos: .userInitiated)

    private static let requiredSymbols: [String] = [
        "SteamAPI_SteamUGC_v021",
        "SteamAPI_SteamUtils_v010",
        "SteamAPI_ISteamUtils_IsAPICallCompleted",
        "SteamAPI_ISteamUtils_GetAPICallResult",
        "SteamAPI_ISteamUGC_CreateQueryAllUGCRequestPage",
        "SteamAPI_ISteamUGC_CreateQueryUGCDetailsRequest",
        "SteamAPI_ISteamUGC_CreateQueryUserUGCRequest",
        "SteamAPI_ISteamUGC_SendQueryUGCRequest",
        "SteamAPI_ISteamUGC_GetQueryUGCResult",
        "SteamAPI_ISteamUGC_GetQueryUGCPreviewURL",
        "SteamAPI_ISteamUGC_GetQueryUGCNumAdditionalPreviews",
        "SteamAPI_ISteamUGC_GetQueryUGCAdditionalPreview",
        "SteamAPI_ISteamUGC_SetReturnAdditionalPreviews",
        "SteamAPI_ISteamUGC_GetQueryUGCNumTags",
        "SteamAPI_ISteamUGC_GetQueryUGCTag",
        "SteamAPI_ISteamUGC_GetQueryUGCStatistic",
        "SteamAPI_ISteamUGC_SetReturnKeyValueTags",
        "SteamAPI_ISteamUGC_SetReturnLongDescription",
        "SteamAPI_ISteamUGC_AddRequiredTag",
        "SteamAPI_ISteamUGC_SetSearchText",
        "SteamAPI_ISteamUGC_ReleaseQueryUGCRequest",
        "SteamAPI_ISteamUGC_DeleteItem",
        "SteamAPI_ISteamUGC_SubscribeItem",
        "SteamAPI_ISteamUGC_UnsubscribeItem",
        "SteamAPI_ISteamUGC_DownloadItem",
        "SteamAPI_ISteamUGC_GetItemState",
        "SteamAPI_ISteamUGC_GetItemInstallInfo",
        "SteamAPI_ISteamUGC_GetItemDownloadInfo",
        "SteamAPI_ISteamUGC_GetNumSubscribedItems",
        "SteamAPI_ISteamUGC_GetSubscribedItems",
    ]

    private let lock = NSLock()
    private var cachedRuntime: WorkshopRuntime?

    private init() {}

    // MARK: - 可用性

    /// Steam 是否已初始化（界面用它决定工坊入口是否可用，不做任何 IO）
    static var isSteamInitialized: Bool {
        SteamService.shared.currentStatus().isInitialized
    }

    /// 工坊页面 URL（指南规定用外部浏览器打开，不用 Overlay）
    static func webPageURL(for id: UInt64) -> URL {
        // 字面量拼接，不可能失败
        URL(string: "https://steamcommunity.com/sharedfiles/filedetails/?id=\(id)")!
    }

    /// 提前握手：让界面能在进入工坊页时一次性拿到"为什么不可用"。
    func prepare() async throws {
        try await awaitSessionReady()
    }

    /// 等待 Steam 会话真正就绪。
    ///
    /// **为什么必须等**（实测）：`InitSafe` 成功、`GetSteamID` 能取到 ID，
    /// 都不代表会话可用。登录握手需要约 **19 秒**才完成，
    /// 在此之前所有「用户维度」的查询（我发布的 / 我订阅的）都会返回
    /// `EResult=3 (NoConnection)`，而**公开查询在同一时刻是正常的** ——
    /// 界面上会误报成"网络不可用"。
    ///
    /// 就绪判据：`ISteamUser::BLoggedOn` 为 true。
    func awaitSessionReady(timeout: TimeInterval? = nil) async throws {
        let limit = timeout ?? Self.sessionReadyTimeout

        // 第一步：快速探一次当前状态（短暂占用队列）
        let alreadyReady = try await perform { _ in
            let runtime = try self.runtimeOrThrow()
            return runtime.isLoggedOn(runtime.user)
        }
        AppLog.steam.info("创意工坊：等待 Steam 会话就绪（BLoggedOn=\(alreadyReady)）")
        if alreadyReady { return }

        // 第二步：等待。
        // 这里**不长时间占用串行队列** —— 登录握手由常驻回调泵驱动
        // （SteamService 每 100ms 调一次 RunCallbacks），
        // 我们只需轮询状态，否则会把队列堵住 45 秒，其它工坊操作全被卡住。
        let deadline = Date().addingTimeInterval(limit)
        while Date() < deadline {
            if Task.isCancelled { throw CancellationError() }
            try await Task.sleep(for: .milliseconds(200))
            let ready = try await perform { _ in
                let runtime = try self.runtimeOrThrow()
                return runtime.isLoggedOn(runtime.user)
            }
            if ready {
                AppLog.steam.info("创意工坊：会话已就绪")
                return
            }
        }
        AppLog.error(AppLog.steam, "创意工坊：等待会话就绪超时（\(Int(limit)) 秒）")
        throw SteamWorkshopError.sessionNotReady(seconds: limit)
    }

    // MARK: - 浏览

    /// 列出创意工坊作品（分页 + 排序 + 关键词搜索）
    /// - Parameters:
    ///   - page: 从 1 开始
    ///   - sort: 排序方式；`searchText` 非空时 Steam 要求用文本相关性排序，会自动覆盖
    ///   - searchText: 关键词，nil 或空串表示不搜索
    func listItems(page: Int = 1,
                   sort: WorkshopSort = .trend,
                   searchText: String? = nil,
                   tag: String? = nil) async throws -> WorkshopPage {
        let safePage = max(1, page)
        let keyword = searchText?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let tagName = tag?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let isTagSearching = !tagName.isEmpty
        let isSearching = !keyword.isEmpty && !isTagSearching
        // SetSearchText 只在 RankedByTextSearch 下生效，否则关键词会被忽略；
        // 标签查询走 AddRequiredTag，保持正常的排序方式。
        let queryType = isTagSearching
            ? sort.queryType
            : (isSearching ? UGCQueryType.rankedByTextSearch : sort.queryType)
        let operation = (isSearching || isTagSearching) ? WorkshopOperation.search : WorkshopOperation.browse

        let steamID = SteamService.shared.currentStatus().steamID
        let outcome = try await perform { box in
            let runtime = try self.runtimeOrThrow()
            return try self.runQuery(
                runtime: runtime,
                operation: operation,
                timeout: Self.queryTimeout,
                box: box,
                currentUserSteamID: steamID,
                makeHandle: { $0.createQueryAll($0.ugc, queryType, UGCMatchingType.items,
                                               SteamService.appID, SteamService.appID,
                                               UInt32(safePage)) },
                configure: { runtime, handle in
                    // 标签要靠 GetQueryUGCNumTags/GetQueryUGCTag 读，需先打开 key-value 回传
                    // 同时打开两项返回开关：
                    // - 键值标签
                    // - 附加预览图（不开的话列表结果里 additionalPreviews 恒为空）
                    _ = runtime.setReturnKeyValueTags(runtime.ugc, handle, true)
                    _ = runtime.setReturnAdditionalPreviews(runtime.ugc, handle, true)
                    _ = runtime.setReturnLongDescription(runtime.ugc, handle, true)
                    if isTagSearching {
                        _ = runtime.addRequiredTag(runtime.ugc, handle, tagName)
                    } else if isSearching {
                        _ = runtime.setSearchText(runtime.ugc, handle, keyword)
                    }
                }
            )
        }

        return WorkshopPage(items: outcome.items,
                            page: safePage,
                            pageSize: Self.pageSize,
                            totalMatching: outcome.totalMatching,
                            nextCursor: outcome.nextCursor)
    }

    /// 我订阅的作品（EUserUGCList_Subscribed = 6，按订阅时间倒序）
    func mySubscriptions(page: Int = 1) async throws -> WorkshopPage {
        let safePage = max(1, page)
        // 未初始化时先握手一次，好把"Steam 没运行 / 账号没有该应用"的可读原因抛出去
        try await prepare()
        let status = SteamService.shared.currentStatus()
        guard status.steamID != 0 else {
            throw SteamWorkshopError.notLoggedIn
        }
        // AccountID 是 SteamID64 的低 32 位
        let accountID = UInt32(truncatingIfNeeded: status.steamID)

        let outcome = try await perform { box in
            let runtime = try self.runtimeOrThrow()
            return try self.runQuery(
                runtime: runtime,
                operation: WorkshopOperation.subscriptions,
                timeout: Self.queryTimeout,
                box: box,
                currentUserSteamID: status.steamID,
                makeHandle: { $0.createQueryUser($0.ugc, accountID, UserUGCListType.subscribed,
                                                 UGCMatchingType.items,
                                                 UserUGCListSortOrder.subscriptionDateDesc,
                                                 SteamService.appID, SteamService.appID,
                                                 UInt32(safePage)) },
                configure: { runtime, handle in
                    // 同时打开两项返回开关：
                    // - 键值标签
                    // - 附加预览图（不开的话列表结果里 additionalPreviews 恒为空）
                    _ = runtime.setReturnKeyValueTags(runtime.ugc, handle, true)
                    _ = runtime.setReturnAdditionalPreviews(runtime.ugc, handle, true)
                    _ = runtime.setReturnLongDescription(runtime.ugc, handle, true)
                }
            )
        }

        return WorkshopPage(items: outcome.items,
                            page: safePage,
                            pageSize: Self.pageSize,
                            totalMatching: outcome.totalMatching,
                            nextCursor: outcome.nextCursor)
    }

    /// 某个作者公开发布的作品（EUserUGCList_Published = 0，按创建时间倒序）。
    ///
    /// 用于点击作品详情里的作者后，在 App 内查看该作者的作品页。
    /// AccountID 是 SteamID64 的低 32 位。
    func publishedItems(ownerSteamID: UInt64, page: Int = 1) async throws -> WorkshopPage {
        let safePage = max(1, page)
        guard ownerSteamID != 0 else { throw SteamWorkshopError.notLoggedIn }
        try await prepare()
        let status = SteamService.shared.currentStatus()
        guard status.steamID != 0 else {
            throw SteamWorkshopError.notLoggedIn
        }
        let accountID = UInt32(truncatingIfNeeded: ownerSteamID)

        let outcome = try await perform { box in
            let runtime = try self.runtimeOrThrow()
            return try self.runQuery(
                runtime: runtime,
                operation: WorkshopOperation.authorPublished,
                timeout: Self.queryTimeout,
                box: box,
                currentUserSteamID: status.steamID,
                makeHandle: { $0.createQueryUser($0.ugc, accountID, UserUGCListType.published,
                                                 UGCMatchingType.items,
                                                 UserUGCListSortOrder.creationOrderDesc,
                                                 SteamService.appID, SteamService.appID,
                                                 UInt32(safePage)) },
                configure: { runtime, handle in
                    _ = runtime.setReturnKeyValueTags(runtime.ugc, handle, true)
                    _ = runtime.setReturnAdditionalPreviews(runtime.ugc, handle, true)
                    _ = runtime.setReturnLongDescription(runtime.ugc, handle, true)
                }
            )
        }

        return WorkshopPage(items: outcome.items,
                            page: safePage,
                            pageSize: Self.pageSize,
                            totalMatching: outcome.totalMatching,
                            nextCursor: outcome.nextCursor)
    }

    /// 我发布到工坊的作品（EUserUGCList_Published = 0，按创建时间倒序）。
    ///
    /// 为什么需要单独一条：**应用商店页发布之前，工坊作品对公开查询是不可见的**
    /// （Steam 会把它们标为"隐藏"，仅作者、管理员和创作者可见）。
    /// 因此「全部作品」列表在开发期必然是空的，作者只能靠这条看到自己的东西。
    func myPublishedItems(page: Int = 1) async throws -> WorkshopPage {
        let safePage = max(1, page)
        try await prepare()
        let status = SteamService.shared.currentStatus()
        guard status.steamID != 0 else {
            throw SteamWorkshopError.notLoggedIn
        }
        let accountID = UInt32(truncatingIfNeeded: status.steamID)

        let outcome = try await perform { box in
            let runtime = try self.runtimeOrThrow()
            return try self.runQuery(
                runtime: runtime,
                operation: WorkshopOperation.myPublished,
                timeout: Self.queryTimeout,
                box: box,
                currentUserSteamID: status.steamID,
                makeHandle: { $0.createQueryUser($0.ugc, accountID, UserUGCListType.published,
                                                 UGCMatchingType.items,
                                                 UserUGCListSortOrder.creationOrderDesc,
                                                 SteamService.appID, SteamService.appID,
                                                 UInt32(safePage)) },
                configure: { runtime, handle in
                    // 同时打开两项返回开关：
                    // - 键值标签
                    // - 附加预览图（不开的话列表结果里 additionalPreviews 恒为空）
                    _ = runtime.setReturnKeyValueTags(runtime.ugc, handle, true)
                    _ = runtime.setReturnAdditionalPreviews(runtime.ugc, handle, true)
                    _ = runtime.setReturnLongDescription(runtime.ugc, handle, true)
                }
            )
        }

        return WorkshopPage(items: outcome.items,
                            page: safePage,
                            pageSize: Self.pageSize,
                            totalMatching: outcome.totalMatching,
                            nextCursor: outcome.nextCursor)
    }

    /// 永久删除创意工坊作品。
    ///
    /// **不可撤销** —— 界面必须先让用户二次确认。
    /// 只能删自己发布的作品；不是作者时 Steam 会返回失败。
    func deleteItem(id: UInt64) async throws {
        let status = SteamService.shared.currentStatus()
        guard status.steamID != 0 else { throw SteamWorkshopError.notLoggedIn }

        try await perform { box in
            let runtime = try self.runtimeOrThrow()
            let op = WorkshopOperation.deleteItem
            let call = runtime.deleteItem(runtime.ugc, id)
            guard call != 0 else {
                throw SteamWorkshopError.callRejected(operation: op)
            }

            let buffer = try self.awaitCall(runtime: runtime,
                                            call: call,
                                            callbackID: SteamCallback.deleteItem,
                                            size: SteamOffset.DeleteItemResult.size,
                                            operation: op,
                                            timeout: Self.actionTimeout,
                                            box: box)
            try self.verifyWritten(buffer, resultOffset: SteamOffset.DeleteItemResult.result,
                                   operation: op)
            let result = self.loadI32(buffer, at: SteamOffset.DeleteItemResult.result)
            guard result == 1 else {
                throw SteamWorkshopError.apiFailed(operation: op, result: result)
            }
            AppLog.steam.info("已删除创意工坊作品 \(id)")
        }
    }

    /// 按 ID 批量取详情（超过一页上限会自动分批）
    func fetchItems(ids: [UInt64]) async throws -> [WorkshopItem] {
        var seen = Set<UInt64>()
        let unique = ids.filter { seen.insert($0).inserted }
        guard !unique.isEmpty else { return [] }

        var result: [WorkshopItem] = []
        var start = 0
        while start < unique.count {
            let end = min(start + Self.pageSize, unique.count)
            result.append(contentsOf: try await fetchDetailsChunk(Array(unique[start..<end])))
            start = end
        }
        return result
    }

    /// 取单个作品详情
    func fetchItem(id: UInt64) async throws -> WorkshopItem {
        let items = try await fetchDetailsChunk([id])
        guard let item = items.first(where: { $0.id == id }) else {
            throw SteamWorkshopError.itemNotFound(id)
        }
        return item
    }

    private func fetchDetailsChunk(_ ids: [UInt64]) async throws -> [WorkshopItem] {
        let steamID = SteamService.shared.currentStatus().steamID
        return try await perform { box in
            let runtime = try self.runtimeOrThrow()
            let outcome = try self.runQuery(
                runtime: runtime,
                operation: WorkshopOperation.details,
                timeout: Self.queryTimeout,
                box: box,
                currentUserSteamID: steamID,
                makeHandle: { runtime in
                    var mutableIDs = ids
                    return mutableIDs.withUnsafeMutableBufferPointer { buffer in
                        runtime.createQueryDetails(runtime.ugc, buffer.baseAddress,
                                                   UInt32(buffer.count))
                    }
                },
                configure: { runtime, handle in
                    // 同时打开两项返回开关：
                    // - 键值标签
                    // - 附加预览图（不开的话列表结果里 additionalPreviews 恒为空）
                    _ = runtime.setReturnKeyValueTags(runtime.ugc, handle, true)
                    _ = runtime.setReturnAdditionalPreviews(runtime.ugc, handle, true)
                    _ = runtime.setReturnLongDescription(runtime.ugc, handle, true)
                }
            )
            return outcome.items
        }
    }

    // MARK: - 订阅

    /// 订阅作品（等 Steam 确认结果，失败给出可读原因）
    func subscribe(id: UInt64) async throws {
        try await perform { box in
            let runtime = try self.runtimeOrThrow()
            let call = runtime.subscribeItem(runtime.ugc, id)
            let result = try self.awaitPublishedFileResult(
                runtime: runtime,
                call: call,
                callbackID: SteamCallback.subscribePublishedFile,
                operation: WorkshopOperation.subscribe,
                box: box
            )
            guard result == EResultConstant.ok else {
                throw SteamWorkshopError.apiFailed(operation: WorkshopOperation.subscribe,
                                                   result: result)
            }
        }
    }

    /// 取消订阅
    func unsubscribe(id: UInt64) async throws {
        try await perform { box in
            let runtime = try self.runtimeOrThrow()
            let call = runtime.unsubscribeItem(runtime.ugc, id)
            let result = try self.awaitPublishedFileResult(
                runtime: runtime,
                call: call,
                callbackID: SteamCallback.unsubscribePublishedFile,
                operation: WorkshopOperation.unsubscribe,
                box: box
            )
            guard result == EResultConstant.ok else {
                throw SteamWorkshopError.apiFailed(operation: WorkshopOperation.unsubscribe,
                                                   result: result)
            }
        }
    }

    // MARK: - 状态

    /// 原始状态位（EItemState 的按位或）
    func itemFlags(id: UInt64) async throws -> WorkshopItemFlags {
        try await perform { _ in
            let runtime = try self.runtimeOrThrow()
            return WorkshopItemFlags(rawValue: runtime.getItemState(runtime.ugc, id))
        }
    }

    /// 收敛后的状态（界面直接用）
    func itemState(id: UInt64) async throws -> WorkshopItemState {
        WorkshopItemState(flags: try await itemFlags(id: id))
    }

    /// 已订阅作品 ID 列表
    func subscribedItemIDs() async throws -> [UInt64] {
        try await perform { _ in
            let runtime = try self.runtimeOrThrow()
            // 注意签名是 (self, bool bIncludeLocallyDisabled)，少传参数会读到寄存器垃圾值
            let count = runtime.getNumSubscribedItems(runtime.ugc, false)
            guard count > 0 else { return [] }
            var ids = [UInt64](repeating: 0, count: Int(count))
            let written = ids.withUnsafeMutableBufferPointer { buffer in
                runtime.getSubscribedItems(runtime.ugc, buffer.baseAddress, count, false)
            }
            return Array(ids.prefix(Int(written)))
        }
    }

    // MARK: - 下载

    /// 订阅（如需要）并下载作品，等到本地内容可用后返回安装信息。
    ///
    /// - Parameters:
    ///   - id: 作品 ID
    ///   - timeout: 等待下载完成的总时限（超过就抛 `timedOut`，不会永久挂起）
    ///   - progress: 进度回调，回调在没有新信息时也会按轮询间隔触发
    func download(id: UInt64,
                  timeout: TimeInterval = 300,
                  progress: ((WorkshopDownloadProgress) -> Void)? = nil) async throws -> WorkshopInstall {
        var flags = try await itemFlags(id: id)

        // 已下载且是最新版本：直接返回本地目录
        if flags.isInstalledAndCurrent, let install = try await installInfo(id: id), install.hasContent {
            return install
        }

        // 未订阅（或被本地禁用）先订阅，等 Steam 标记订阅生效
        if !flags.isSubscribed {
            try await subscribe(id: id)
            flags = try await waitForFlags(id: id, timeout: Self.subscribeSettleTimeout) {
                $0.isSubscribed
            }
        }

        // 请求下载；返回 false 不一定失败（可能已经在队列里），后面按状态判断
        let requested = try await perform { _ in
            let runtime = try self.runtimeOrThrow()
            return runtime.downloadItem(runtime.ugc, id, true)
        }

        let deadline = Date().addingTimeInterval(timeout)
        var attempts = 0
        while true {
            if Task.isCancelled { throw CancellationError() }
            flags = try await itemFlags(id: id)
            let bytes = try await downloadBytes(id: id)
            progress?(WorkshopDownloadProgress(publishedFileID: id,
                                               downloadedBytes: bytes?.downloaded ?? 0,
                                               totalBytes: bytes?.total ?? 0,
                                               state: WorkshopItemState(flags: flags)))

            if flags.isInstalledAndCurrent {
                guard let install = try await installInfo(id: id) else {
                    throw SteamWorkshopError.installFolderUnavailable(id: id)
                }
                return install
            }

            // 给 Steam 两三拍的宽限，避免刚请求完就误判
            attempts += 1
            if attempts >= 3, !requested, !flags.isDownloading, !flags.contains(.installed) {
                throw SteamWorkshopError.downloadRejected(id: id)
            }
            if Date() >= deadline {
                throw SteamWorkshopError.timedOut(operation: "\(WorkshopOperation.download) \(id)",
                                                  seconds: timeout)
            }
            try await Task.sleep(nanoseconds: Self.downloadPollNanoseconds)
        }
    }

    /// 已下载作品的安装信息；没下载过返回 nil
    func installInfo(id: UInt64) async throws -> WorkshopInstall? {
        try await perform { _ in
            let runtime = try self.runtimeOrThrow()
            var sizeOnDisk: UInt64 = 0
            var timestamp: UInt32 = 0
            var folder = [CChar](repeating: 0, count: Self.textBufferSize)
            let ok = folder.withUnsafeMutableBufferPointer { buffer in
                runtime.getItemInstallInfo(runtime.ugc, id, &sizeOnDisk, buffer.baseAddress,
                                           UInt32(buffer.count), &timestamp)
            }
            guard ok else { return nil }
            let path = String(cString: folder)
            guard !path.isEmpty else { return nil }
            let url = URL(fileURLWithPath: path, isDirectory: true)
            return WorkshopInstall(publishedFileID: id,
                                   folder: url,
                                   sizeOnDisk: sizeOnDisk,
                                   contentTimestamp: timestamp,
                                   contentURL: Self.contentURL(in: url))
        }
    }

    /// 目录内的作品内容文件。
    /// 优先约定的 pointer.poi，其次兼容旧版 cursor.poi；
    /// 都不是时再接受目录里唯一的一个 .poi 文件，便于未来改文件名或别的工具打包。
    static func contentURL(in folder: URL) -> URL? {
        let fm = FileManager.default
        for name in [contentFileName, legacyContentFileName] {
            let candidate = folder.appendingPathComponent(name, isDirectory: false)
            if fm.fileExists(atPath: candidate.path) { return candidate }
        }

        let contents = (try? fm.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles])) ?? []
        let poiFiles = contents.filter {
            $0.pathExtension.lowercased() == "poi"
                && (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
        }
        return poiFiles.count == 1 ? poiFiles[0] : nil
    }

    private func downloadBytes(id: UInt64) async throws -> DownloadBytes? {
        try await perform { _ in
            let runtime = try self.runtimeOrThrow()
            var downloaded: UInt64 = 0
            var total: UInt64 = 0
            guard runtime.getItemDownloadInfo(runtime.ugc, id, &downloaded, &total) else {
                return nil
            }
            return DownloadBytes(downloaded: downloaded, total: total)
        }
    }

    /// 轮询等待状态位满足条件；超时返回最后一次的状态（由调用方决定是否报错）
    private func waitForFlags(id: UInt64,
                              timeout: TimeInterval,
                              _ predicate: (WorkshopItemFlags) -> Bool) async throws -> WorkshopItemFlags {
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            let flags = try await itemFlags(id: id)
            if predicate(flags) || Date() >= deadline { return flags }
            try await Task.sleep(nanoseconds: Self.downloadPollNanoseconds)
        }
    }

    // MARK: - 查询编排

    private func runQuery(runtime: WorkshopRuntime,
                          operation: String,
                          timeout: TimeInterval,
                          box: CancellationBox,
                          currentUserSteamID: UInt64,
                          makeHandle: (WorkshopRuntime) throws -> UInt64,
                          configure: (WorkshopRuntime, UInt64) -> Void) throws -> QueryOutcome {
        let handle = try makeHandle(runtime)
        guard handle != Self.invalidQueryHandle else {
            throw SteamWorkshopError.queryHandleInvalid(operation: operation)
        }
        // 无论成功、失败还是超时，查询句柄都必须释放
        defer { _ = runtime.releaseQuery(runtime.ugc, handle) }

        configure(runtime, handle)

        let call = runtime.sendQuery(runtime.ugc, handle)
        let buffer = try awaitCall(runtime: runtime,
                                   call: call,
                                   callbackID: SteamCallback.ugcQueryCompleted,
                                   size: SteamOffset.QueryCompleted.size,
                                   operation: operation,
                                   timeout: timeout,
                                   box: box)

        try verifyWritten(buffer, resultOffset: SteamOffset.QueryCompleted.result,
                          operation: operation)
        let result = loadI32(buffer, at: SteamOffset.QueryCompleted.result)
        guard result == EResultConstant.ok else {
            throw SteamWorkshopError.apiFailed(operation: operation, result: result)
        }

        let returned = loadU32(buffer, at: SteamOffset.QueryCompleted.numResultsReturned)
        let total = loadU32(buffer, at: SteamOffset.QueryCompleted.totalMatchingResults)
        let echoedHandle = loadU64(buffer, at: SteamOffset.QueryCompleted.handle)
        let isCached = buffer[SteamOffset.QueryCompleted.isCachedData] != 0
        let cursor = readString(buffer,
                                offset: SteamOffset.QueryCompleted.nextCursor,
                                capacity: SteamOffset.QueryCompleted.nextCursorCapacity)

        if echoedHandle != handle {
            // 只是诊断信息：仍按我们请求的句柄继续解读（真读错会由后面的解码检查暴露）
            AppLog.steam.warning(
                "查询完成回调携带的句柄 \(echoedHandle, privacy: .public) 与请求句柄 \(handle, privacy: .public) 不一致"
            )
        }

        var items: [WorkshopItem] = []
        items.reserveCapacity(Int(returned))
        for index in 0..<returned {
            if box.isCancelled { throw CancellationError() }
            items.append(try decodeItem(runtime: runtime,
                                        handle: handle,
                                        index: index,
                                        currentUserSteamID: currentUserSteamID,
                                        operation: operation))
        }

        return QueryOutcome(items: items,
                            totalMatching: total,
                            nextCursor: cursor,
                            isCached: isCached)
    }

    /// 读取一条 SteamUGCDetails_t（9772 字节，按已验证偏移解码）
    private func decodeItem(runtime: WorkshopRuntime,
                            handle: UInt64,
                            index: UInt32,
                            currentUserSteamID: UInt64,
                            operation: String) throws -> WorkshopItem {
        var buffer = [UInt8](repeating: Self.sentinelByte, count: SteamOffset.Details.size)
        let written = buffer.withUnsafeMutableBytes { raw -> Bool in
            runtime.getQueryUGCResult(runtime.ugc, handle, index, raw.baseAddress)
        }
        guard written else {
            throw SteamWorkshopError.resultUnavailable(
                operation: "\(operation)（第 \(index + 1) 条）"
            )
        }
        try verifyWritten(buffer, resultOffset: SteamOffset.Details.result,
                          operation: "\(operation)（第 \(index + 1) 条）")

        let id = loadU64(buffer, at: SteamOffset.Details.publishedFileID)
        let ownerSteamID = loadU64(buffer, at: SteamOffset.Details.ownerSteamID)
        let created = loadU32(buffer, at: SteamOffset.Details.timeCreated)
        let updated = loadU32(buffer, at: SteamOffset.Details.timeUpdated)

        let preview = queryString(runtime: runtime, handle: handle, index: index)
        var tags: [String] = []
        let tagCount = runtime.getQueryNumTags(runtime.ugc, handle, index)
        if tagCount > 0 {
            for tagIndex in 0..<min(tagCount, Self.maxTagsPerItem) {
                let tag = queryTag(runtime: runtime, handle: handle, index: index,
                                   tagIndex: tagIndex)
                if !tag.isEmpty { tags.append(tag) }
            }
        }

        var keyValueTags: [String: String] = [:]
        let kvCount = runtime.getQueryNumKeyValueTags(runtime.ugc, handle, index)
        if kvCount > 0 {
            for kvIndex in 0..<min(kvCount, 32) {
                var keyBuffer = [CChar](repeating: 0, count: 128)
                var valueBuffer = [CChar](repeating: 0, count: 512)
                let ok = keyBuffer.withUnsafeMutableBufferPointer { keyRaw in
                    valueBuffer.withUnsafeMutableBufferPointer { valueRaw in
                        runtime.getQueryKeyValueTag(runtime.ugc, handle, index, kvIndex,
                                                    keyRaw.baseAddress, UInt32(keyRaw.count),
                                                    valueRaw.baseAddress, UInt32(valueRaw.count))
                    }
                }
                guard ok else { continue }
                let key = String(cString: keyBuffer)
                if !key.isEmpty {
                    keyValueTags[key] = String(cString: valueBuffer)
                }
            }
        }

        return WorkshopItem(
            id: id,
            title: readString(buffer, offset: SteamOffset.Details.title,
                              capacity: SteamOffset.Details.titleCapacity),
            description: readString(buffer, offset: SteamOffset.Details.description,
                                    capacity: SteamOffset.Details.descriptionCapacity),
            ownerSteamID: ownerSteamID,
            creatorAppID: loadU32(buffer, at: SteamOffset.Details.creatorAppID),
            consumerAppID: loadU32(buffer, at: SteamOffset.Details.consumerAppID),
            fileType: loadU32(buffer, at: SteamOffset.Details.fileType),
            result: loadI32(buffer, at: SteamOffset.Details.result),
            createdAt: created > 0 ? Date(timeIntervalSince1970: TimeInterval(created)) : nil,
            updatedAt: updated > 0 ? Date(timeIntervalSince1970: TimeInterval(updated)) : nil,
            votesUp: loadU32(buffer, at: SteamOffset.Details.votesUp),
            votesDown: loadU32(buffer, at: SteamOffset.Details.votesDown),
            score: loadF32(buffer, at: SteamOffset.Details.score),
            numChildren: loadU32(buffer, at: SteamOffset.Details.numChildren),
            subscriptions: queryStatistic(runtime: runtime, handle: handle, index: index,
                                          statistic: ItemStatistic.numSubscriptions),
            comments: queryStatistic(runtime: runtime, handle: handle, index: index,
                                     statistic: ItemStatistic.numComments),
            previewURL: preview.isEmpty ? nil : URL(string: preview),
            additionalPreviews: queryAdditionalPreviews(runtime: runtime, handle: handle,
                                                         index: index),
            tags: tags,
            keyValueTags: keyValueTags,
            flags: WorkshopItemFlags(rawValue: runtime.getItemState(runtime.ugc, id)),
            isPublishedByCurrentUser: currentUserSteamID != 0 && ownerSteamID == currentUserSteamID
        )
    }

    /// 读取附加预览图（画廊）。
    ///
    /// **关键**：只有当查询句柄上调用过 `SetReturnAdditionalPreviews(true)` 时，
    /// Steam 才会把这一并放进列表结果里；否则这里恒为空数组。
    private func queryAdditionalPreviews(runtime: WorkshopRuntime,
                                         handle: UInt64,
                                         index: UInt32) -> [WorkshopPreview] {
        let count = runtime.getQueryNumAdditionalPreviews(runtime.ugc, handle, index)
        guard count > 0 else { return [] }

        var result: [WorkshopPreview] = []
        for i in 0..<count {
            var urlBuffer = [CChar](repeating: 0, count: Self.urlBufferSize)
            var nameBuffer = [CChar](repeating: 0, count: Self.fileNameBufferSize)
            var rawType: Int32 = 0
            let ok = urlBuffer.withUnsafeMutableBufferPointer { urlRaw in
                nameBuffer.withUnsafeMutableBufferPointer { nameRaw in
                    runtime.getQueryAdditionalPreview(
                        runtime.ugc, handle, index, i,
                        urlRaw.baseAddress, UInt32(urlRaw.count),
                        nameRaw.baseAddress, UInt32(nameRaw.count),
                        &rawType
                    )
                }
            }
            guard ok else { continue }
            let url = String(cString: urlBuffer)
            guard !url.isEmpty else { continue }
            result.append(WorkshopPreview(
                urlOrVideoID: url,
                originalFileName: String(cString: nameBuffer),
                type: WorkshopPreviewType(rawValue: rawType) ?? .image
            ))
        }
        return result
    }

    private func queryString(runtime: WorkshopRuntime, handle: UInt64, index: UInt32) -> String {
        var buffer = [CChar](repeating: 0, count: Self.textBufferSize)
        let ok = buffer.withUnsafeMutableBufferPointer { raw in
            runtime.getQueryPreviewURL(runtime.ugc, handle, index, raw.baseAddress,
                                       UInt32(raw.count))
        }
        guard ok else { return "" }
        return String(cString: buffer)
    }

    private func queryTag(runtime: WorkshopRuntime, handle: UInt64, index: UInt32,
                          tagIndex: UInt32) -> String {
        var buffer = [CChar](repeating: 0, count: 256)
        let ok = buffer.withUnsafeMutableBufferPointer { raw in
            runtime.getQueryTag(runtime.ugc, handle, index, tagIndex, raw.baseAddress,
                                UInt32(raw.count))
        }
        guard ok else { return "" }
        return String(cString: buffer)
    }

    private func queryStatistic(runtime: WorkshopRuntime, handle: UInt64, index: UInt32,
                                statistic: UInt32) -> UInt64 {
        var value: UInt64 = 0
        let ok = runtime.getQueryStatistic(runtime.ugc, handle, index, statistic, &value)
        return ok ? value : 0
    }

    // MARK: - 异步结果轮询（三条铁律的唯一落点）

    /// 等一个 SteamAPICall_t 完成并取回结果缓冲区。
    ///
    /// 三重校验，缺一不可：
    /// 1. `IsAPICallCompleted` 的 failed 标志为 true → 调用失败，缓冲区不会被写入；
    /// 2. `GetAPICallResult` 的**返回值**为 false → 结果没取回来，同样不能解读；
    /// 3. 缓冲区开头是哨兵值 → 说明没被写入（防"忘记检查"的兜底）。
    private func awaitCall(runtime: WorkshopRuntime,
                           call: UInt64,
                           callbackID: Int32,
                           size: Int,
                           operation: String,
                           timeout: TimeInterval,
                           box: CancellationBox) throws -> [UInt8] {
        guard call != 0 else {
            throw SteamWorkshopError.callRejected(operation: operation)
        }

        var buffer = [UInt8](repeating: Self.sentinelByte, count: size)
        let deadline = Date().addingTimeInterval(timeout)

        while true {
            if box.isCancelled { throw CancellationError() }

            var callFailed = false
            if runtime.isAPICallCompleted(runtime.utils, call, &callFailed) {
                if callFailed {
                    throw SteamWorkshopError.callFailed(operation: operation)
                }
                var ioFailed = false
                let ok = buffer.withUnsafeMutableBytes { raw -> Bool in
                    runtime.getAPICallResult(runtime.utils, call, raw.baseAddress, Int32(size),
                                             callbackID, &ioFailed)
                }
                // ok 才是"缓冲区是否被写入"的依据
                guard ok, !ioFailed else {
                    throw SteamWorkshopError.resultUnavailable(operation: operation)
                }
                return buffer
            }

            if Date() >= deadline {
                throw SteamWorkshopError.timedOut(operation: operation, seconds: timeout)
            }
            Thread.sleep(forTimeInterval: Self.pollInterval)
        }
    }

    /// 订阅 / 取消订阅的结果（RemoteStorage*PublishedFileResult_t，12 字节）
    private func awaitPublishedFileResult(runtime: WorkshopRuntime,
                                          call: UInt64,
                                          callbackID: Int32,
                                          operation: String,
                                          box: CancellationBox) throws -> Int32 {
        let buffer = try awaitCall(runtime: runtime,
                                   call: call,
                                   callbackID: callbackID,
                                   size: SteamOffset.PublishedFileResult.size,
                                   operation: operation,
                                   timeout: Self.actionTimeout,
                                   box: box)
        try verifyWritten(buffer, resultOffset: SteamOffset.PublishedFileResult.result,
                          operation: operation)
        return loadI32(buffer, at: SteamOffset.PublishedFileResult.result)
    }

    /// 缓冲区是否真被写入过（哨兵值还在就说明没有）
    private func verifyWritten(_ buffer: [UInt8], resultOffset: Int,
                               operation: String) throws {
        guard resultOffset + 4 <= buffer.count else {
            throw SteamWorkshopError.resultUnavailable(operation: operation)
        }
        guard loadI32(buffer, at: resultOffset) != Self.sentinelResult else {
            throw SteamWorkshopError.resultNotWritten(operation: operation)
        }
    }

    // MARK: - 字节解码工具（全部用 loadUnaligned，避免对齐假设）

    private func loadU32(_ buffer: [UInt8], at offset: Int) -> UInt32 {
        buffer.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self) }
    }

    private func loadI32(_ buffer: [UInt8], at offset: Int) -> Int32 {
        buffer.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: Int32.self) }
    }

    private func loadU64(_ buffer: [UInt8], at offset: Int) -> UInt64 {
        buffer.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: UInt64.self) }
    }

    private func loadF32(_ buffer: [UInt8], at offset: Int) -> Float {
        buffer.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: Float.self) }
    }

    /// 读取结构体里的定长 char 数组（到 NUL 为止，非法 UTF-8 用替换字符兜底）
    private func readString(_ buffer: [UInt8], offset: Int, capacity: Int) -> String {
        guard capacity > 0, offset >= 0, offset + capacity <= buffer.count else { return "" }
        return buffer.withUnsafeBytes { raw -> String in
            guard let base = raw.baseAddress else { return "" }
            let start = base.advanced(by: offset).assumingMemoryBound(to: CChar.self)
            let length = strnlen(start, capacity)
            guard length > 0 else { return "" }
            return String(decoding: UnsafeRawBufferPointer(start: start, count: length),
                          as: UTF8.self)
        }
    }

    // MARK: - 运行时构建

    /// 在串行队列上取运行时；Steam 未初始化时先尝试初始化一次
    private func runtimeOrThrow() throws -> WorkshopRuntime {
        let status = SteamService.shared.currentStatus()
        if !status.isInitialized {
            // 之前缓存过的接口指针在 Steam 关闭后已经失效，必须丢弃
            storeRuntime(nil)
            let effective = SteamService.shared.initialize()
            guard effective.isInitialized else {
                throw SteamWorkshopError.steamUnavailable(effective.unavailableReason)
            }
        }
        if let cached = loadRuntime() { return cached }
        let runtime = try makeRuntime()
        storeRuntime(runtime)
        return runtime
    }

    private func loadRuntime() -> WorkshopRuntime? {
        lock.lock()
        defer { lock.unlock() }
        return cachedRuntime
    }

    private func storeRuntime(_ runtime: WorkshopRuntime?) {
        lock.lock()
        cachedRuntime = runtime
        lock.unlock()
    }

    private func makeRuntime() throws -> WorkshopRuntime {
        // 复用 SteamService 的定位逻辑，保证和已初始化的那份是同一个库
        guard let url = SteamService.locateRuntimeLibrary() else {
            throw SteamWorkshopError.runtimeLibraryUnavailable("找不到 libsteam_api.dylib")
        }
        guard let handle = dlopen(url.path, RTLD_NOW | RTLD_LOCAL) else {
            let detail = dlerror().map { String(cString: $0) } ?? L("未知错误")
            throw SteamWorkshopError.runtimeLibraryUnavailable(detail)
        }
        // 故意不 dlclose：本文件长期持有这份引用，缓存的函数指针才不会失效

        let missing = Self.requiredSymbols.filter { dlsym(handle, $0) == nil }
        guard missing.isEmpty else {
            throw SteamWorkshopError.missingSymbols(missing)
        }

        func symbol<T>(_ name: String, _ type: T.Type) -> T {
            guard let pointer = dlsym(handle, name) else {
                // 上面已经逐个校验过，走到这里说明符号表被并发破坏了
                preconditionFailure("Steam 符号 \(name) 缺失")
            }
            return unsafeBitCast(pointer, to: T.self)
        }

        let getUGC = symbol("SteamAPI_SteamUGC_v021", GetInterfaceFn.self)
        let getUtils = symbol("SteamAPI_SteamUtils_v010", GetInterfaceFn.self)
        let getUser = symbol("SteamAPI_SteamUser_v023", GetInterfaceFn.self)
        guard let ugc = getUGC(), let utils = getUtils(), let user = getUser() else {
            throw SteamWorkshopError.runtimeLibraryUnavailable(
                "Steam 接口指针为空（Steam 可能已关闭）"
            )
        }

        return WorkshopRuntime(
            libraryHandle: handle,
            ugc: ugc,
            utils: utils,
            user: user,
            isLoggedOn: symbol("SteamAPI_ISteamUser_BLoggedOn", IsLoggedOnFn.self),
            runCallbacks: symbol("SteamAPI_RunCallbacks", RunCallbacksFn.self),
            isAPICallCompleted: symbol("SteamAPI_ISteamUtils_IsAPICallCompleted",
                                       IsAPICallCompletedFn.self),
            getAPICallResult: symbol("SteamAPI_ISteamUtils_GetAPICallResult",
                                     GetAPICallResultFn.self),
            createQueryAll: symbol("SteamAPI_ISteamUGC_CreateQueryAllUGCRequestPage",
                                   CreateQueryAllFn.self),
            createQueryDetails: symbol("SteamAPI_ISteamUGC_CreateQueryUGCDetailsRequest",
                                       CreateQueryDetailsFn.self),
            createQueryUser: symbol("SteamAPI_ISteamUGC_CreateQueryUserUGCRequest",
                                    CreateQueryUserFn.self),
            sendQuery: symbol("SteamAPI_ISteamUGC_SendQueryUGCRequest", SendQueryFn.self),
            getQueryUGCResult: symbol("SteamAPI_ISteamUGC_GetQueryUGCResult",
                                      GetQueryUGCResultFn.self),
            getQueryPreviewURL: symbol("SteamAPI_ISteamUGC_GetQueryUGCPreviewURL",
                                       GetQueryPreviewURLFn.self),
            getQueryNumAdditionalPreviews:
                symbol("SteamAPI_ISteamUGC_GetQueryUGCNumAdditionalPreviews",
                       GetQueryNumAdditionalPreviewsFn.self),
            getQueryAdditionalPreview:
                symbol("SteamAPI_ISteamUGC_GetQueryUGCAdditionalPreview",
                       GetQueryAdditionalPreviewFn.self),
            getQueryTag: symbol("SteamAPI_ISteamUGC_GetQueryUGCTag", GetQueryTagFn.self),
            getQueryNumTags: symbol("SteamAPI_ISteamUGC_GetQueryUGCNumTags",
                                    GetQueryCountFn.self),
            getQueryKeyValueTag:
                symbol("SteamAPI_ISteamUGC_GetQueryUGCKeyValueTag", GetQueryKeyValueTagFn.self),
            getQueryNumKeyValueTags:
                symbol("SteamAPI_ISteamUGC_GetQueryUGCNumKeyValueTags", GetQueryCountFn.self),
            getQueryStatistic: symbol("SteamAPI_ISteamUGC_GetQueryUGCStatistic",
                                      GetQueryStatisticFn.self),
            setReturnAdditionalPreviews:
                symbol("SteamAPI_ISteamUGC_SetReturnAdditionalPreviews", HandleU64BoolFn.self),
            setReturnKeyValueTags: symbol("SteamAPI_ISteamUGC_SetReturnKeyValueTags",
                                          HandleU64BoolFn.self),
            setReturnLongDescription: symbol("SteamAPI_ISteamUGC_SetReturnLongDescription",
                                             HandleU64BoolFn.self),
            addRequiredTag: symbol("SteamAPI_ISteamUGC_AddRequiredTag",
                                   HandleU64TextFn.self),
            setSearchText: symbol("SteamAPI_ISteamUGC_SetSearchText", HandleU64TextFn.self),
            releaseQuery: symbol("SteamAPI_ISteamUGC_ReleaseQueryUGCRequest", HandleU64Fn.self),
            subscribeItem: symbol("SteamAPI_ISteamUGC_SubscribeItem", PublishedFileCallFn.self),
            deleteItem: symbol("SteamAPI_ISteamUGC_DeleteItem", PublishedFileCallFn.self),
            unsubscribeItem: symbol("SteamAPI_ISteamUGC_UnsubscribeItem",
                                    PublishedFileCallFn.self),
            downloadItem: symbol("SteamAPI_ISteamUGC_DownloadItem", HandleU64BoolFn.self),
            getItemState: symbol("SteamAPI_ISteamUGC_GetItemState", GetItemStateFn.self),
            getItemInstallInfo: symbol("SteamAPI_ISteamUGC_GetItemInstallInfo",
                                       GetItemInstallInfoFn.self),
            getItemDownloadInfo: symbol("SteamAPI_ISteamUGC_GetItemDownloadInfo",
                                        GetItemDownloadInfoFn.self),
            getNumSubscribedItems: symbol("SteamAPI_ISteamUGC_GetNumSubscribedItems",
                                          GetNumSubscribedItemsFn.self),
            getSubscribedItems: symbol("SteamAPI_ISteamUGC_GetSubscribedItems",
                                       GetSubscribedItemsFn.self)
        )
    }

    // MARK: - 队列桥接

    /// 把一次同步的 Steam 交互放到私有串行队列上执行
    private func perform<T: Sendable>(
        _ body: @escaping @Sendable (CancellationBox) throws -> T
    ) async throws -> T {
        let box = CancellationBox()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                Self.queue.async {
                    do {
                        continuation.resume(returning: try body(box))
                    } catch {
                        continuation.resume(throwing: error)
                    }
                }
            }
        } onCancel: {
            box.cancel()
        }
    }
}
