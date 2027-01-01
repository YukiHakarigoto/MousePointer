//
//  SteamWorkshopPublisher.swift
//  MousePointer
//
//  把鼠标指针发布到 Steam 创意工坊。
//
//  流程：校验 Steam → 打包 pointer.poi → 生成预览图 → 创建/更新作品 → 提交
//
//  依据《Steam 创意工坊指南》：
//  - 作品内容固定为 `pointer.poi`（Store 模式 zip，内含 install.inf 与 MousePointer.json）
//  - 预览图自动生成，不让用户操心
//  - 已发布过的作品走「更新」，不重复新建
//

import Foundation
import AppKit
import os

// MARK: - 回调 ID 与偏移（用 Steamworks/tools/gen-offsets.sh 生成，勿手算）

nonisolated private enum PublisherCallback {
    /// SteamUGCQueryCompleted_t
    static let queryCompleted: Int32 = 3401
    /// CreateItemResult_t
    static let createItem: Int32 = 3403
    /// SubmitItemUpdateResult_t
    static let submitItemUpdate: Int32 = 3404
}

nonisolated private enum PublisherOffset {
    /// SteamUGCQueryCompleted_t
    enum QueryCompletedResult {
        static let result = 8
        static let size = 280
    }
    /// CreateItemResult_t：m_eResult(0) / m_nPublishedFileId(4) / m_bUserNeedsToAccept...(12)
    enum CreateItemResult {
        static let result = 0
        static let publishedFileID = 4
        static let needsLegalAgreement = 12
        static let size = 16
    }
    /// SubmitItemUpdateResult_t：m_eResult(0) / m_bUserNeedsToAccept...(4) / m_nPublishedFileId(8)
    enum SubmitItemUpdateResult {
        static let result = 0
        static let needsLegalAgreement = 4
        static let publishedFileID = 8
        static let size = 16
    }
}

// MARK: - 进度

/// 发布过程的阶段。界面据此显示"正在做什么"，而不是一根无意义的进度条。
nonisolated enum WorkshopPublishStage: Equatable, Sendable {
    case validating
    case packing
    case generatingPreview
    case generatingSecondaryPreview
    case creatingItem
    case uploadingConfig
    case uploadingContent
    case uploadingPreview
    case committing
    case finished(publishedFileID: UInt64)

    var localizedDescription: String {
        switch self {
        case .validating:        return L("正在检查 Steam 状态…")
        case .packing:           return L("正在打包鼠标指针…")
        case .generatingPreview: return L("正在生成预览图…")
        case .generatingSecondaryPreview: return L("正在生成状态总览图…")
        case .creatingItem:      return L("正在创建创意工坊作品…")
        case .uploadingConfig:   return L("正在上传标题与描述…")
        case .uploadingContent:  return L("正在上传鼠标指针内容…")
        case .uploadingPreview:  return L("正在上传预览图…")
        case .committing:        return L("正在提交更改…")
        case .finished:          return L("发布完成")
        }
    }
}

nonisolated struct WorkshopPublishProgress: Sendable, Equatable {
    let stage: WorkshopPublishStage
    /// 0...1；nil 表示该阶段无法给出确定进度
    let fraction: Double?

    init(stage: WorkshopPublishStage, fraction: Double? = nil) {
        self.stage = stage
        self.fraction = fraction
    }
}

// MARK: - 待发布内容

nonisolated struct WorkshopPublishRequest: Sendable {
    /// 鼠标指针库里的主题名（用于取内容）
    let themeName: String
    /// 工坊条目标题
    let title: String
    let description: String
    let tags: [String]
    /// 本次更新的变更说明（Steam 会显示在更新历史里）；空字符串表示不写
    let changeNote: String
    /// 要更新的作品；nil 表示新建
    let existingPublishedFileID: UInt64?
    /// 用户自备的主预览图（海报）；nil 则自动生成
    let customPreviewImageURL: URL?
    /// 线上预览图背景设置（nil = 自动取色）
    let posterBackground: PosterBackground?
    /// 用户自备的副预览图（全部状态总览）；nil 则自动生成
    /// 可见性：public / friends / private
    let visibility: String
    /// 本次发布的版本号（用于写入项目记录，不会作为 Steam 字段）
    let version: String

    init(themeName: String,
         title: String,
         description: String,
         tags: [String] = [],
         changeNote: String = "",
         existingPublishedFileID: UInt64? = nil,
         customPreviewImageURL: URL? = nil,
         posterBackground: PosterBackground? = nil,
         visibility: String = "public",
         version: String = "") {
        self.themeName = themeName
        self.title = title
        self.description = description
        self.tags = tags
        self.changeNote = changeNote
        self.existingPublishedFileID = existingPublishedFileID
        self.customPreviewImageURL = customPreviewImageURL
        self.posterBackground = posterBackground
        self.visibility = visibility
        self.version = version
    }
}

nonisolated struct WorkshopPublishResult: Sendable {
    let publishedFileID: UInt64
    let isNewItem: Bool
    let title: String
    /// 工坊页面地址，供界面「打开工坊页面」
    var webURL: URL? {
        URL(string: "https://steamcommunity.com/sharedfiles/filedetails/?id=\(publishedFileID)")
    }
}

// MARK: - 发布错误

nonisolated enum WorkshopPublishError: LocalizedError {
    case steamUnavailable
    case themeNotFound(String)
    case noCursorContent(String)
    case previewGenerationFailed
    case emptyTitle
    /// 需要先同意法律协议。**带上已创建的作品 ID** ——
    /// Steam 在返回这个标志时作品其实已经建出来了，
    /// 不记下来的话：重试会再建一个，工坊里就多一个空白作品。
    case legalAgreementRequired(publishedFileID: UInt64)
    case packingFailed(String)
    case uploadFailed(String)
    /// Steam 会话状态问题（未登录、掉线、超时等）：可稍后重试
    case notLoggedOn
    case connectionProblem(String)
    case rateLimited
    /// 作品已创建但内容没传上去，留下了一个空作品
    case itemCreatedButContentFailed(publishedFileID: UInt64, detail: String)

    var errorDescription: String? {
        switch self {
        case .steamUnavailable:
            return L("创意工坊不可用。请确认已安装并登录 Steam，且使用 Steam 版本。")
        case .themeNotFound(let name):
            return LF("找不到鼠标指针「%@」。", name)
        case .noCursorContent(let name):
            return LF("「%@」中没有鼠标指针文件，无法发布。", name)
        case .previewGenerationFailed:
            return L("无法生成预览图，请手动选择一张图片。")
        case .emptyTitle:
            return L("标题不能为空。")
        case .legalAgreementRequired(let id):
            return LF("首次发布前需要在 Steam 上同意《创意工坊法律协议》。\n作品（ID %llu）已创建但还没有内容。同意协议后重新点「发布」即可把内容补上，不会重复新建。", UInt64(id))
        case .packingFailed(let detail):
            return LF("打包失败：%@", detail)
        case .uploadFailed(let detail):
            return LF("上传失败：%@", detail)
        case .notLoggedOn:
            return L("Steam 显示未登录，无法发布。请在 Steam 客户端确认已正常登录后重试。")
        case .connectionProblem(let detail):
            return LF("与 Steam 的连接不稳定（%@）。请稍后重试。", detail)
        case .rateLimited:
            return L("操作太频繁，被 Steam 暂时限流。请等几分钟后重试。")
        case .itemCreatedButContentFailed(let id, let detail):
            return LF("作品已创建，但内容没能上传成功（%@）。\n作品 ID %llu 已记录，下次点「更新」即可把内容补上，不会重复新建。", detail, UInt64(id))
        }
    }

    /// 由 EResult 映射成可读原因。
    /// 依据 SDK 的 EResult 定义（steam_api.json）：
    ///   21 = k_EResultNotLoggedOn，3 = NoConnection，16 = Timeout，
    ///   20 = ServiceUnavailable，35 = ConnectFailed，84 = RateLimitExceeded
    static func fromEResult(_ result: Int32, operation: String) -> WorkshopPublishError {
        switch result {
        case 21:
            return .notLoggedOn
        case 3, 16, 20, 35:
            return .connectionProblem("EResult=\(result)")
        case 84:
            return .rateLimited
        default:
            return .uploadFailed(LF("%@失败（EResult=%d）", L(operation), result))
        }
    }
}

// MARK: - 发布器

/// 创意工坊上传器。
///
/// 与 `SteamWorkshop`（浏览/订阅/下载）分开：上传会写线上数据，
/// 出错影响面更大，单独一个文件便于审查。
nonisolated final class SteamWorkshopPublisher: @unchecked Sendable {

    static let shared = SteamWorkshopPublisher()

    /// 内容文件名固定为 pointer.poi（见《Steam 创意工坊指南》）
    static let contentFileName = "pointer.poi"

    private let queue = DispatchQueue(label: "com.mousepointer.workshop.publisher", qos: .userInitiated)
    private let pollInterval: TimeInterval = 0.1

    /// 提交更新的默认超时。内容上传可能慢，给足时间。
    private let submitTimeout: TimeInterval = 600

    private init() {}

    // MARK: - 对外入口

    /// 发布主题到创意工坊。
    /// - Parameters:
    ///   - request: 要发布的内容与元数据
    ///   - progress: 阶段与进度回调（在任意线程调用，界面自行切主线程）
    @discardableResult
    func publish(_ request: WorkshopPublishRequest,
                 progress: @escaping (WorkshopPublishProgress) -> Void) async throws -> WorkshopPublishResult {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                do {
                    let result = try self.publishSync(request, progress: progress)
                    continuation.resume(returning: result)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    // MARK: - 主流程（在 queue 上执行）

    private func publishSync(_ request: WorkshopPublishRequest,
                             progress: @escaping (WorkshopPublishProgress) -> Void) throws -> WorkshopPublishResult {

        // 1. 校验 Steam 与内容
        progress(WorkshopPublishProgress(stage: .validating))
        guard let interfaces = SteamService.shared.interfaces(),
              SteamService.shared.currentStatus().isInitialized else {
            throw WorkshopPublishError.steamUnavailable
        }
        let title = request.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { throw WorkshopPublishError.emptyTitle }

        let service = CursorLibraryService.shared
        guard service.themeExists(named: request.themeName) else {
            throw WorkshopPublishError.themeNotFound(request.themeName)
        }

        // 2. 准备临时工作目录：内容 + 预览图
        let workDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MousePointer_publish_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: workDir) }

        let contentDir = workDir.appendingPathComponent("content")
        try FileManager.default.createDirectory(at: contentDir, withIntermediateDirectories: true)

        progress(WorkshopPublishProgress(stage: .packing))
        // 打包产物必须是 pointer.poi；stageContent 内部已确保
        _ = try stageContent(themeName: request.themeName, into: contentDir)

        progress(WorkshopPublishProgress(stage: .generatingPreview))
        let stagedPreviews = try stagePreviews(request: request, themeName: request.themeName, into: workDir)

        // 3. 取得或创建作品 ID
        let publishedFileID: UInt64
        let isNewItem: Bool
        if let existing = request.existingPublishedFileID {
            publishedFileID = existing
            isNewItem = false
        } else {
            progress(WorkshopPublishProgress(stage: .creatingItem))
            do {
                publishedFileID = try createItem(interfaces: interfaces)
                isNewItem = true
            } catch let error as WorkshopPublishError {
                // 法律协议未同意：作品已建出但没内容。
                // 记下 ID，这样同意协议后再点发布就走「更新」而不是再建一个。
                if case .legalAgreementRequired(let id) = error, id != 0 {
                    recordPublication(themeName: request.themeName,
                                      title: title,
                                      publishedFileID: id)
                }
                throw error
            }
        }

        // 4. 新建的作品**立刻**记录 ID。
        //    若之后提交失败，用户重试时会走「更新」而不是再建一个，
        //    否则每次失败都会在工坊留下一个空作品。
        if isNewItem {
            recordPublication(themeName: request.themeName,
                              title: title,
                              publishedFileID: publishedFileID)
        }

        do {
            try upload(request, interfaces: interfaces, publishedFileID: publishedFileID, isNewItem: isNewItem,
                       title: title, contentDir: contentDir, stagedPreviews: stagedPreviews, progress: progress)
        } catch let error as WorkshopPublishError {
            guard isNewItem else { throw error }
            if case .legalAgreementRequired = error { throw error }
            throw WorkshopPublishError.itemCreatedButContentFailed(
                publishedFileID: publishedFileID, detail: error.localizedDescription
            )
        }

        let result = WorkshopPublishResult(publishedFileID: publishedFileID,
                                           isNewItem: isNewItem,
                                           title: title)
        progress(WorkshopPublishProgress(stage: .finished(publishedFileID: publishedFileID), fraction: 1))
        AppLog.steam.info("已发布到创意工坊：\(publishedFileID)（新建=\(isNewItem)）")
        recordPublication(themeName: request.themeName, title: title,
                          publishedFileID: publishedFileID, request: request)
        return result
    }

    private func upload(_ request: WorkshopPublishRequest, interfaces: SteamInterfaces, publishedFileID: UInt64,
                        isNewItem: Bool, title: String, contentDir: URL, stagedPreviews: StagedPreviews,
                        progress: @escaping (WorkshopPublishProgress) -> Void) throws {
        // 5. 填充配置并提交。
        //    先取更新句柄：后续的「移除旧副图」与「添加新副图」必须在**同一个句柄**上，
        //    否则移除会被丢弃，更新一次就多一张副图。
        progress(WorkshopPublishProgress(stage: .uploadingConfig))
        let updateHandle = try startItemUpdate(interfaces: interfaces, publishedFileID: publishedFileID)

        if !isNewItem {
            let existingPreviews = try countAdditionalPreviews(interfaces: interfaces,
                                                              publishedFileID: publishedFileID)
            removeAdditionalPreviews(interfaces: interfaces,
                                     handle: updateHandle,
                                     count: existingPreviews)
        }
        try setTitle(interfaces: interfaces, handle: updateHandle, title: title)
        try setDescription(interfaces: interfaces, handle: updateHandle, description: request.description)
        try setTags(interfaces: interfaces, handle: updateHandle, tags: request.tags)
        // 版本号同时写入线上 key-value 标签：Steam 没有版本字段，
        // 这样「更新已有作品」时可以直接从查询结果里读到线上版本。
        if !request.version.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            addItemKeyValueTag(interfaces: interfaces,
                               handle: updateHandle,
                               key: "version",
                               value: request.version)
        }
        // 标签也备份进 key-value：详情查询在部分情况下拿不到 Workshop tags
        // （尤其应用尚未上架 / 刚发布时），用本地与 KVT 兜底展示。
        removeItemKeyValueTag(interfaces: interfaces, handle: updateHandle, key: "tags")
        let userTags = ThemeCategory.userTags(from: request.tags)
        if !userTags.isEmpty {
            addItemKeyValueTag(interfaces: interfaces,
                               handle: updateHandle,
                               key: "tags",
                               value: userTags.joined(separator: ","))
        }
        // 标记主预览图是自动生成还是作者自定义，详情页据此决定是否裁切。
        removeItemKeyValueTag(interfaces: interfaces, handle: updateHandle, key: "cover")
        addItemKeyValueTag(interfaces: interfaces,
                           handle: updateHandle,
                           key: "cover",
                           value: request.customPreviewImageURL == nil ? "auto" : "custom")
        // SteamUGCDetails_t 不返回更新说明；把它额外存进 key-value 标签，
        // 让 App 内的作品详情能显示作者本次写的更新说明。
        // 每次更新先清掉上一次的，避免这次没写说明却继续显示旧说明。
        removeItemKeyValueTag(interfaces: interfaces, handle: updateHandle, key: "changenote")
        let changeNote = request.changeNote.trimmingCharacters(in: .whitespacesAndNewlines)
        if !changeNote.isEmpty {
            addItemKeyValueTag(interfaces: interfaces,
                               handle: updateHandle,
                               key: "changenote",
                               value: String(changeNote.prefix(500)))
        }
        setVisibility(interfaces: interfaces, handle: updateHandle, visibility: request.visibility)
        try setContent(interfaces: interfaces, handle: updateHandle, folder: contentDir)
        try setPreview(interfaces: interfaces, handle: updateHandle, file: stagedPreviews.main)
        for previewURL in stagedPreviews.additional {
            try addAdditionalPreview(interfaces: interfaces,
                                     handle: updateHandle,
                                     file: previewURL)
        }

        progress(WorkshopPublishProgress(stage: .uploadingContent))
        try submitUpdate(interfaces: interfaces,
                         handle: updateHandle,
                         publishedFileID: publishedFileID,
                         changeNote: request.changeNote,
                         progress: progress)
    }

    // MARK: - 内容打包

    /// 把主题打成**精简版** `pointer.poi`：只含 MousePointer.json + MousePointer/。
    ///
    /// 工坊下载者都会用 App，不需要内嵌 Windows/Linux 分发包；精简版体积更小。
    /// 发布时现场生成，不修改本地项目文件。
    private func stageContent(themeName: String, into contentDir: URL) throws -> URL {
        let service = CursorLibraryService.shared
        let folder = service.resolveThemeFolder(named: themeName)

        // 本地旧主题先升级为 v2；工坊只读主题不会走到发布
        if !service.isWorkshopTheme(named: themeName), !PoiV2Store.isV2Project(folder: folder) {
            _ = try PoiV2Migration.upgradeIfNeeded(folder: folder, themeName: themeName)
        }
        let dataDir = PoiV2Paths.dataDirectory(in: folder)
        guard PoiV2Store.isV2Project(folder: folder),
              FileManager.default.fileExists(atPath: dataDir.path) else {
            throw WorkshopPublishError.noCursorContent(themeName)
        }
        let states = PoiV2Store.stateNames(folder: folder)
        guard !states.isEmpty else { throw WorkshopPublishError.noCursorContent(themeName) }

        // 1. 精简版根元数据：清掉派生物校验信息
        var info = service.loadThemeInfo(named: themeName, workingFolder: folder)
        info.schemaVersion = PoiV2.schemaVersion
        info.states = states
        info.derived = nil
        guard let data = info.encoded() else {
            throw WorkshopPublishError.packingFailed("元数据编码失败")
        }

        // 2. 组装临时快照
        let snapshot = FileManager.default.temporaryDirectory
            .appendingPathComponent("MousePointer_publish_content_\(UUID().uuidString)",
                                    isDirectory: true)
        defer { try? FileManager.default.removeItem(at: snapshot) }
        try FileManager.default.createDirectory(at: snapshot, withIntermediateDirectories: true)
        try data.write(to: snapshot.appendingPathComponent(ThemeProject.fileName), options: .atomic)
        try FileManager.default.copyItem(at: dataDir,
                                         to: snapshot.appendingPathComponent(PoiV2.dataDirectoryName))

        // 3. 打成 pointer.poi（store 模式）
        let poiURL = contentDir.appendingPathComponent(Self.contentFileName)
        do {
            try ZipUtils.storeContents(folder: snapshot, to: poiURL)
        } catch {
            throw WorkshopPublishError.packingFailed(error.localizedDescription)
        }
        return poiURL
    }

    /// 一次准备 Steam 展示与应用内展示所需的全部预览图：
    /// - 主图：用户自备优先，否则用**不透明**的主图（背景取自鼠标指针主色）
    /// - 附加图 1：不透明状态总览（Steam 画廊）
    /// - 附加图 2：透明主图（App 内卡片）
    /// - 附加图 3：透明状态总览（App 内状态列表裁切）
    /// 透明图在 Steam 网页上会显示黑底，所以只作为「App 专用图」上传，靠文件名区分。
    private struct StagedPreviews {
        let main: URL
        let additional: [URL]
    }

    private func stagePreviews(request: WorkshopPublishRequest,
                               themeName: String,
                               into workDir: URL) throws -> StagedPreviews {
        let items = CursorLibraryService.shared.loadThemeCursors(named: themeName)
        guard !items.isEmpty else { throw WorkshopPublishError.previewGenerationFailed }

        let mainURL = workDir.appendingPathComponent("preview.png")
        if let custom = request.customPreviewImageURL,
           let data = Self.compressPreviewImage(at: custom) {
            do {
                try data.write(to: mainURL)
                AppLog.steam.info("自定义主图已压缩到 \(data.count / 1024) KB")
            } catch {
                AppLog.error(AppLog.steam, "写入自定义主图失败，改为自动生成", error: error)
            }
        }
        if !FileManager.default.fileExists(atPath: mainURL.path) {
            guard let poster = Self.makePosterImage(from: items, opaque: true,
                                                    background: request.posterBackground) else {
                throw WorkshopPublishError.previewGenerationFailed
            }
            try Self.writePNG(poster, to: mainURL)
        }

        var additional: [URL] = []
        if let overview = Self.makeOverviewImage(from: items, opaque: true,
                                                 background: request.posterBackground) {
            let url = workDir.appendingPathComponent(WorkshopPreviewFiles.galleryOverview)
            try Self.writePNG(overview, to: url)
            additional.append(url)
        }
        if let appCover = Self.makePosterImage(from: items, opaque: false) {
            let url = workDir.appendingPathComponent(WorkshopPreviewFiles.appCover)
            try Self.writePNG(appCover, to: url)
            additional.append(url)
        }
        if let appStates = Self.makeOverviewImage(from: items, opaque: false) {
            let url = workDir.appendingPathComponent(WorkshopPreviewFiles.appStates)
            try Self.writePNG(appStates, to: url)
            additional.append(url)
        }
        return StagedPreviews(main: mainURL, additional: additional)
    }

    /// Steam 对预览图的硬限制：小于 1 MB
    static let previewByteLimit = 1_000_000

    /// 把用户自备的图片**压缩**到 Steam 允许的大小，而不是直接拒绝。
    ///
    /// 策略：先试 PNG（保留透明通道）；仍超限就改用 JPEG 并逐步降质量；
    /// 最后还超就按比例缩小像素尺寸。返回压缩后的图片数据。
    static func compressPreviewImage(at source: URL) -> Data? {
        guard let original = NSImage(contentsOf: source) else { return nil }

        guard let tiff = original.tiffRepresentation,
              let srcRep = NSBitmapImageRep(data: tiff) else { return nil }

        // ① 原尺寸直接编码 PNG（不损失质量，且保留透明通道）
        if let png = encode(srcRep, as: .png, quality: 1.0), png.count < previewByteLimit {
            return png
        }

        // ② 逐步缩小像素尺寸；每档先试 PNG，再试 JPEG
        var scale: CGFloat = 0.8
        while scale >= 0.2 {
            if let resized = resizeRep(original, scale: scale) {
                if let png = encode(resized, as: .png, quality: 1.0),
                   png.count < previewByteLimit {
                    return png
                }
                for quality in [0.9, 0.75, 0.6, 0.45] {
                    if let jpeg = encode(resized, as: .jpeg, quality: quality),
                       jpeg.count < previewByteLimit {
                        return jpeg
                    }
                }
            }
            scale -= 0.15
        }

        // ③ 兜底：取最后一个能编码出来的结果（总比没有强）
        return resizeRep(original, scale: 0.2).flatMap { encode($0, as: .jpeg, quality: 0.4) }
    }

    private static func encode(_ rep: NSBitmapImageRep, as type: NSBitmapImageRep.FileType,
                               quality: Double) -> Data? {
        let props: [NSBitmapImageRep.PropertyKey: Any] = [.compressionFactor: quality]
        return rep.representation(using: type, properties: props)
    }

    /// 把图片按比例重绘到目标像素尺寸的新位图。
    ///
    /// 不能走 `NSImage(size:)` + `lockFocus()`：那只改"点尺寸"，
    /// `tiffRepresentation` 拿到的仍是原始像素，压缩会失效（实测压完还有 3.7 MB）。
    private static func resizeRep(_ source: NSImage, scale: CGFloat) -> NSBitmapImageRep? {
        guard let tiff = source.tiffRepresentation,
              let srcRep = NSBitmapImageRep(data: tiff) else { return nil }
        let width = max(1, Int((CGFloat(srcRep.pixelsWide) * scale).rounded()))
        let height = max(1, Int((CGFloat(srcRep.pixelsHigh) * scale).rounded()))
        guard let target = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ) else { return nil }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: target)
        NSGraphicsContext.current?.imageInterpolation = .none
        srcRep.draw(in: NSRect(x: 0, y: 0, width: width, height: height))
        NSGraphicsContext.restoreGraphicsState()
        return target
    }

    /// 把用户自备的图片复制到工作目录

    private static func writePNG(_ image: NSImage, to url: URL) throws {
        // NSImage 没有 representation(using:)，要经 NSBitmapImageRep
        guard let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let data = rep.representation(using: .png, properties: [:]) else {
            throw WorkshopPublishError.previewGenerationFailed
        }
        try data.write(to: url)
    }

    // MARK: 预览图绘制

    /// 主预览图边长。
    ///
    /// 1024 而不是 512：实测从工坊下载回来的预览图是 1024×1024，
    /// 说明 Steam 按这个尺寸存储，传 512 会被放大造成质量损失。
    static let previewPixelSize = 1024

    /// 副预览图的**格子边长**。画布尺寸由行数/列数推导，
    /// 这样每个格子天然是正方形 —— 列表里的「鼠标指针状态」模式就能直接切成正方形小图。
    static let overviewCellSize = 320

    /// 副预览图的网格：3 行 × 6 列，最多容纳 18 个状态。
    /// 状态不够时空着，不改变格子规格。
    static let overviewRows = 3
    static let overviewColumns = 6

    /// 副预览图画布尺寸（由格子边长推导，保证格子是正方形）
    static var overviewCanvasSize: CGSize {
        CGSize(width: CGFloat(overviewColumns * overviewCellSize),
               height: CGFloat(overviewRows * overviewCellSize))
    }

    /// 画布完全透明，格子也不填底色 —— 预览图只原样展示鼠标指针本身。
    private static let posterMarginRatio: CGFloat = 0.02
    private static let posterGapRatio: CGFloat = 0.008

    // MARK: 主预览图（默认布局）

    /// 主图的网格：4×4 个等大小格。
    ///
    /// 大图占左上 **3×3**（9 格），其余 7 格各放一个小状态（1×1）——
    /// 大图面积是小图的 9 倍，主体明确。
    static let posterGridSize = 4
    /// 大图占的格数（边长按格数算）
    static let posterHeroCells = 3
    /// 大图内容的留白比例（越大鼠标指针越小）
    static let posterHeroInsetRatio: CGFloat = 0.10
    /// 小图内容的留白比例（越大鼠标指针越小，避免预览图显得太密）
    static let posterSmallInsetRatio: CGFloat = 0.16

    /// 主图能容纳的状态数：大图 1 个 + 小图 7 个
    static var posterCapacity: Int {
        posterGridSize * posterGridSize - posterHeroCells * posterHeroCells + 1
    }

    /// 默认主预览图：左上一个大状态，其余格子各放一个小状态。
    ///
    /// 布局要点：
    /// - 所有小格**边长相同**，因此每个小状态显示尺寸一致
    /// - 整体铺满画布，四边都紧贴（右下角也有图）
    /// - 状态不足时空着，不改变格子规格
    /// 主预览图小格固定取的状态，最后一项对应右下角（移动）
    static let posterSmallStateOrder = [
        "Text", "Link", "Busy", "Precision", "Alternate", "Unavailable", "Move"
    ]

    /// 按固定状态顺序挑选小图；缺的状态用其余状态补空位（不重复同一项）。
    /// 返回的数组与 posterSmallStateOrder 一一对应，nil 表示该格留空。
    static func posterSmallItems(from items: [CursorDisplayItem]) -> [CursorDisplayItem?] {
        guard !items.isEmpty else { return [] }

        var result: [CursorDisplayItem?] = Array(repeating: nil,
                                                 count: posterSmallStateOrder.count)
        for (index, state) in posterSmallStateOrder.enumerated() {
            result[index] = items.first {
                baseCursorTypeName($0.id) == state && !$0.frames.isEmpty
            }
        }

        // 大图与已选中的都排除，剩下的按主题顺序补空位
        var used = Set<String>()
        if let hero = items.first { used.insert(hero.id) }
        for item in result.compactMap({ $0 }) { used.insert(item.id) }

        let spare = items.dropFirst().filter { !used.contains($0.id) && !$0.frames.isEmpty }
        var spareIndex = 0
        for index in result.indices where result[index] == nil {
            guard spareIndex < spare.count else { break }
            result[index] = spare[spareIndex]
            spareIndex += 1
        }
        return result
    }

    static func makePosterImage(from items: [CursorDisplayItem],
                                opaque: Bool = false,
                                background: PosterBackground? = nil) -> NSImage? {
        guard !items.isEmpty else { return nil }

        let side = CGFloat(previewPixelSize)
        let margin = side * posterMarginRatio
        let gap = side * posterGapRatio
        let inner = side - margin * 2
        let n = CGFloat(posterGridSize)
        let cell = (inner - gap * (n - 1)) / n
        let heroSize = cell * CGFloat(posterHeroCells) + gap * CGFloat(posterHeroCells - 1)

        let image = NSImage(size: NSSize(width: side, height: side))
        image.lockFocus()
        defer { image.unlockFocus() }
        NSGraphicsContext.current?.imageInterpolation = .none

        // Steam 线上展示用不透明背景（取自鼠标指针主色）；App 内用透明背景
        let canvas = NSRect(x: 0, y: 0, width: side, height: side)
        if opaque {
            drawBackground(in: canvas,
                           palette: ThemeColorPalette.palette(from: items, background: background))
        } else {
            // 画布透明：状态不满时留白处也是透明的
            NSColor.clear.setFill()
            canvas.fill()
        }

        func origin(col: Int, row: Int) -> CGPoint {
            // AppKit 原点在左下，所以行号从顶部往下算
            CGPoint(x: margin + CGFloat(col) * (cell + gap),
                    y: side - margin - CGFloat(row + 1) * cell - CGFloat(row) * gap)
        }

        // ① 左上大图
        if let heroItem = items.first, let frame = heroItem.frames.first {
            let point = origin(col: 0, row: 0)
            drawThumb(frame, in: NSRect(x: point.x, y: point.y - (heroSize - cell),
                                        width: heroSize, height: heroSize),
                      inset: posterHeroInsetRatio)
        }

        // ② 其余格子按固定顺序填小图（跳过被大图占掉的 3×3）：
        //    文本选择、链接选择、忙碌、精度选择、备用选择、不可用，右下角是移动
        let smallItems = posterSmallItems(from: items)
        var slotIndex = 0
        for row in 0..<posterGridSize {
            for col in 0..<posterGridSize {
                let inHero = row < posterHeroCells && col < posterHeroCells
                if inHero { continue }
                defer { slotIndex += 1 }
                guard slotIndex < smallItems.count,
                      let item = smallItems[slotIndex],
                      let frame = item.frames.first else { continue }
                let point = origin(col: col, row: row)
                drawThumb(frame, in: NSRect(x: point.x, y: point.y, width: cell, height: cell),
                          inset: posterSmallInsetRatio)
            }
        }

        return image
    }

    // MARK: 副预览图（状态总览）

    /// 副预览图：3 行 × 6 列均匀网格，只放鼠标指针本身。
    ///
    /// 刻意**不加文字、不加底色**：这张图的用途是"原样列出所有状态"，
    /// 加装饰反而会干扰阅读，也让列表里的取图切片变得不干净。
    /// 画布按格子边长推导，所以每格都是正方形。
    static func makeOverviewImage(from items: [CursorDisplayItem],
                                  opaque: Bool = false,
                                  background: PosterBackground? = nil) -> NSImage? {
        guard !items.isEmpty else { return nil }

        let canvas = overviewCanvasSize
        let cellSide = CGFloat(overviewCellSize)
        let capacity = overviewRows * overviewColumns

        let image = NSImage(size: canvas)
        image.lockFocus()
        defer { image.unlockFocus() }
        NSGraphicsContext.current?.imageInterpolation = .none

        let canvasRect = NSRect(origin: .zero, size: canvas)
        if opaque {
            drawBackground(in: canvasRect,
                           palette: ThemeColorPalette.palette(from: items, background: background))
        } else {
            NSColor.clear.setFill()
            canvasRect.fill()
        }

        for (index, item) in items.prefix(capacity).enumerated() {
            guard let frame = item.frames.first else { continue }
            let col = index % overviewColumns
            let row = index / overviewColumns
            // AppKit 原点在左下：第 0 行在最上方
            let x = CGFloat(col) * cellSide
            let y = canvas.height - CGFloat(row + 1) * cellSide
            let rect = NSRect(x: x, y: y, width: cellSide, height: cellSide)
            drawThumb(frame, in: rect)
        }
        return image
    }

    // MARK: 背景

    /// 竖直渐变背景（上亮下暗）。颜色来自 ThemeColorPalette。
    private static func drawBackground(in rect: NSRect, palette: ThemeColorPalette) {
        palette.backgroundTop.nsColor.setFill()
        rect.fill()
        if let gradient = NSGradient(starting: palette.backgroundTop.nsColor,
                                     ending: palette.backgroundBottom.nsColor) {
            // 90° = 从上往下
            gradient.draw(in: rect, angle: -90)
        }
    }

    // MARK: 绘制工具

    /// 取位图的实际像素尺寸（回退到 NSImage.size）
    private static func pixelSize(of image: NSImage) -> NSSize {
        if let rep = image.representations.first, rep.pixelsWide > 0, rep.pixelsHigh > 0 {
            return NSSize(width: rep.pixelsWide, height: rep.pixelsHigh)
        }
        return image.size
    }

    /// 绘制一个小格里的鼠标指针。
    /// 统一用同一个内边距比例，所以每个小图的观感尺寸一致。
    private static func drawThumb(_ frame: NSImage, in rect: NSRect, inset: CGFloat = 0.10) {
        drawCursor(frame, in: rect.insetBy(dx: rect.width * inset, dy: rect.height * inset))
    }

    /// 保持比例居中绘制一帧鼠标指针。
    ///
    /// 注意：宽图形的鼠标指针（如带沙漏的 Busy）按宽度缩放后可能高于格子，
    /// 因此绘制时裁剪到 box 内，避免画到相邻格子上。
    private static func drawCursor(_ frame: NSImage, in box: NSRect) {
        // 用位图的**像素**尺寸而不是 NSImage.size：
        // .cur/.ani 解析出来的 size 是点尺寸，而位图里常带透明边距，
        // 直接按 size 缩放会算出错误比例，导致内容被裁掉。
        let size = pixelSize(of: frame)
        guard size.width > 0, size.height > 0 else { return }
        let scale = min(box.width / size.width, box.height / size.height)
        let drawSize = NSSize(width: size.width * scale, height: size.height * scale)
        let drawRect = NSRect(x: box.midX - drawSize.width / 2,
                              y: box.midY - drawSize.height / 2,
                              width: drawSize.width, height: drawSize.height)

        // 裁剪到格子内：鼠标指针位图本身可能带透明边距、宽高比与格子不一致
        NSGraphicsContext.saveGraphicsState()
        // **必须用最近邻**：像素画按平滑插值放大会糊成一团，
        // 表现为"分辨率很低"。这正是一开始预览图发虚的原因。
        NSGraphicsContext.current?.imageInterpolation = .none
        NSBezierPath(rect: box).addClip()
        frame.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 1.0)
        NSGraphicsContext.restoreGraphicsState()
    }

    // MARK: - 元数据回写    // MARK: - 元数据回写

    private func recordPublication(themeName: String,
                                   title: String,
                                   publishedFileID: UInt64,
                                   request: WorkshopPublishRequest? = nil) {
        let service = CursorLibraryService.shared
        let folder = service.resolveThemeFolder(named: themeName)
        var info = service.loadThemeInfo(named: themeName, workingFolder: folder)

        let status = SteamService.shared.currentStatus()
        info.recordWorkshopPublish(publishedFileId: String(publishedFileID),
                                   steamId: status.steamID != 0 ? String(status.steamID) : nil,
                                   title: title,
                                   authorName: status.steamName.isEmpty ? nil : status.steamName,
                                   remoteDescription: request?.description,
                                   remoteTags: request?.tags,
                                   visibility: request?.visibility,
                                   publishedVersion: request?.version)

        service.saveThemeInfo(info, for: themeName, folder: folder)
        // zip/poi 主题需要重新打包才能把 json 写回去
        try? service.repackThemeIfNeeded(named: themeName)
    }

    // MARK: - Steam 调用

    /// 查询 Steam 是否报告"已登录"。
    ///
    /// ⚠️ 实测注意：在 `steam_appid.txt` 的本地调试方式下，
    /// `InitSafe` 会成功、`GetSteamID` 能取到 ID，但 `BLoggedOn` **仍返回 false**。
    /// 因此这个结果**只能当提示**，不能用来拦截发布 —— 否则在本地调试时会把
    /// 本来能成功的发布挡掉。
    static func isLoggedOn(interfaces: SteamInterfaces) -> Bool {
        guard let user = interfaces.user else { return false }
        typealias Fn = @convention(c) (UnsafeMutableRawPointer?) -> Bool
        guard let fn: Fn = interfaces.symbol("SteamAPI_ISteamUser_BLoggedOn", as: Fn.self) else {
            return true   // 拿不到就放行，让 CreateItem 自己报错
        }
        return fn(user)
    }

    private func createItem(interfaces: SteamInterfaces) throws -> UInt64 {
        guard let ugc = interfaces.ugc else { throw WorkshopPublishError.steamUnavailable }
        typealias Fn = @convention(c) (UnsafeMutableRawPointer?, UInt32, UInt32) -> UInt64
        guard let create = interfaces.symbol("SteamAPI_ISteamUGC_CreateItem", as: Fn.self) else {
            throw WorkshopPublishError.uploadFailed("运行时库缺少 CreateItem")
        }
        // k_EWorkshopFileTypeCommunity = 0，k_ERemoteStoragePublishedFileVisibilityPublic = 0
        let call = create(ugc, 4855690, 0)
        guard call != 0 else { throw WorkshopPublishError.uploadFailed("Steam 未受理创建请求") }

        let buffer = try awaitResult(interfaces: interfaces,
                                     call: call,
                                     callbackID: PublisherCallback.createItem,
                                     size: PublisherOffset.CreateItemResult.size,
                                     operation: "创建作品")
        try verifyWritten(buffer, size: PublisherOffset.CreateItemResult.size, operation: "创建作品")

        let result = loadI32(buffer, at: PublisherOffset.CreateItemResult.result)
        // 先把 ID 取出来：无论后续走哪条错误分支，它都已经在 Steam 上存在了
        let id = loadU64(buffer, at: PublisherOffset.CreateItemResult.publishedFileID)

        if loadBool(buffer, at: PublisherOffset.CreateItemResult.needsLegalAgreement) {
            throw WorkshopPublishError.legalAgreementRequired(publishedFileID: id)
        }
        guard result == 1 else {
            throw WorkshopPublishError.fromEResult(result, operation: "创建作品")
        }
        guard id != 0 else { throw WorkshopPublishError.uploadFailed("创建成功但未返回作品 ID") }
        return id
    }

    private func startItemUpdate(interfaces: SteamInterfaces, publishedFileID: UInt64) throws -> UInt64 {
        guard let ugc = interfaces.ugc else { throw WorkshopPublishError.steamUnavailable }
        typealias Fn = @convention(c) (UnsafeMutableRawPointer?, UInt32, UInt64) -> UInt64
        guard let start = interfaces.symbol("SteamAPI_ISteamUGC_StartItemUpdate", as: Fn.self) else {
            throw WorkshopPublishError.uploadFailed("运行时库缺少 StartItemUpdate")
        }
        let handle = start(ugc, 4855690, publishedFileID)
        guard handle != 0, handle != 0xFFFF_FFFF_FFFF_FFFF else {
            throw WorkshopPublishError.uploadFailed("无法开始更新作品")
        }
        return handle
    }

    private func setTitle(interfaces: SteamInterfaces, handle: UInt64, title: String) throws {
        try setText(interfaces: interfaces, handle: handle, value: title,
                    symbol: "SteamAPI_ISteamUGC_SetItemTitle", operation: "设置标题")
    }

    private func setDescription(interfaces: SteamInterfaces, handle: UInt64, description: String) throws {
        try setText(interfaces: interfaces, handle: handle, value: description,
                    symbol: "SteamAPI_ISteamUGC_SetItemDescription", operation: "设置描述")
    }

    private func setText(interfaces: SteamInterfaces, handle: UInt64,
                         value: String, symbol: String, operation: String) throws {
        guard let ugc = interfaces.ugc else { throw WorkshopPublishError.steamUnavailable }
        typealias Fn = @convention(c) (UnsafeMutableRawPointer?, UInt64, UnsafePointer<CChar>?) -> Bool
        guard let fn = interfaces.symbol(symbol, as: Fn.self) else {
            throw WorkshopPublishError.uploadFailed("运行时库缺少 \(symbol)")
        }
        let ok = value.withCString { fn(ugc, handle, $0) }
        guard ok else { throw WorkshopPublishError.uploadFailed(operation) }
    }

    /// 设置标签。
    ///
    /// `SteamParamStringArray_t` 是 `{ const char **m_ppStrings; int32 m_nNumStrings; }`，
    /// 含有二级指针，Swift 的 `@convention(c)` 无法直接表达该结构，因此手工构造内存布局。
    /// 字符串必须在调用期间保持有效，故用逐层嵌套的 withCString 保证生命周期。
    private func setTags(interfaces: SteamInterfaces, handle: UInt64, tags: [String]) throws {
        let cleaned = tags.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard !cleaned.isEmpty else { return }   // 没有标签就跳过，不传空数组
        guard let ugc = interfaces.ugc else { throw WorkshopPublishError.steamUnavailable }

        // 第 4 个参数 bAllowAdminTags，普通开发者传 false
        typealias Fn = @convention(c) (UnsafeMutableRawPointer?, UInt64,
                                       UnsafeMutableRawPointer?, Bool) -> Bool
        guard let fn = interfaces.symbol("SteamAPI_ISteamUGC_SetItemTags", as: Fn.self) else {
            throw WorkshopPublishError.uploadFailed("运行时库缺少 SetItemTags")
        }

        // 逐层嵌套，保证每个 C 字符串在整个调用期间都有效
        func withTagPointers(_ body: ([UnsafePointer<CChar>]) -> Bool) -> Bool {
            var pointers: [UnsafePointer<CChar>] = []
            func nest(_ index: Int) -> Bool {
                if index == cleaned.count { return body(pointers) }
                return cleaned[index].withCString { ptr in
                    pointers.append(ptr)
                    defer { pointers.removeLast() }
                    return nest(index + 1)
                }
            }
            return nest(0)
        }

        let ok = withTagPointers { pointers in
            pointers.withUnsafeBufferPointer { buffer in
                // SteamParamStringArray_t: 指针(8) + int32(4) + 对齐填充(4) = 16 字节
                let raw = UnsafeMutableRawPointer.allocate(byteCount: 16, alignment: 8)
                defer { raw.deallocate() }
                // 用 UnsafeMutableRawPointer 中转，避免类型推断把二级指针判成一级
                let stringsBase: UnsafeMutableRawPointer? = buffer.baseAddress
                    .map { UnsafeMutableRawPointer(mutating: $0) }
                raw.storeBytes(of: stringsBase, as: UnsafeMutableRawPointer?.self)
                raw.storeBytes(of: Int32(buffer.count), toByteOffset: 8, as: Int32.self)
                return fn(ugc, handle, raw, false)
            }
        }
        guard ok else { throw WorkshopPublishError.uploadFailed("设置标签") }
    }

    /// 写入 key-value 标签（失败只记日志，不阻断发布；旧运行时可能没有此符号）。
    private func addItemKeyValueTag(interfaces: SteamInterfaces,
                                    handle: UInt64,
                                    key: String,
                                    value: String) {
        guard let ugc = interfaces.ugc else { return }
        typealias Fn = @convention(c) (UnsafeMutableRawPointer?,
                                       UInt64,
                                       UnsafePointer<CChar>?,
                                       UnsafePointer<CChar>?) -> Bool
        guard let fn = interfaces.symbol("SteamAPI_ISteamUGC_AddItemKeyValueTag", as: Fn.self) else {
            AppLog.steam.info("运行时库缺少 AddItemKeyValueTag，跳过版本标签写入")
            return
        }
        let ok = key.withCString { keyPtr in
            value.withCString { valuePtr in
                fn(ugc, handle, keyPtr, valuePtr)
            }
        }
        if !ok {
            AppLog.steam.error("写入版本 key-value 标签失败：\(key, privacy: .public)")
        }
    }

    /// 删除某个 key-value 标签（失败只记日志，不阻断发布）。
    private func removeItemKeyValueTag(interfaces: SteamInterfaces,
                                       handle: UInt64,
                                       key: String) {
        guard let ugc = interfaces.ugc else { return }
        typealias Fn = @convention(c) (UnsafeMutableRawPointer?,
                                       UInt64,
                                       UnsafePointer<CChar>?) -> Bool
        guard let fn = interfaces.symbol("SteamAPI_ISteamUGC_RemoveItemKeyValueTags", as: Fn.self) else {
            AppLog.steam.info("运行时库缺少 RemoveItemKeyValueTags，跳过旧更新说明清理")
            return
        }
        _ = key.withCString { fn(ugc, handle, $0) }
    }

    /// 设置作品可见性。失败只记日志，不影响发布本身（旧运行时可能没有这个符号）。
    private func setVisibility(interfaces: SteamInterfaces, handle: UInt64, visibility: String) {
        guard let ugc = interfaces.ugc else { return }
        typealias Fn = @convention(c) (UnsafeMutableRawPointer?, UInt64, UInt32) -> Bool
        guard let fn = interfaces.symbol("SteamAPI_ISteamUGC_SetItemVisibility", as: Fn.self) else {
            AppLog.steam.info("运行时库缺少 SetItemVisibility，跳过可见性设置")
            return
        }
        // ERemoteStoragePublishedFileVisibility: Public=0 / FriendsOnly=1 / Private=2
        let value: UInt32
        switch visibility {
        case "private": value = 2
        case "friends": value = 1
        default: value = 0
        }
        if !fn(ugc, handle, value) {
            AppLog.steam.error("设置可见性失败：\(visibility, privacy: .public)")
        }
    }

    private func setContent(interfaces: SteamInterfaces, handle: UInt64, folder: URL) throws {
        try setPath(interfaces: interfaces, handle: handle, path: folder.path,
                    symbol: "SteamAPI_ISteamUGC_SetItemContent", operation: "设置内容目录")
    }

    /// 清除作品上已有的全部附加预览图。
    ///
    /// 必须做这件事：`AddItemPreviewFile` 是**追加**语义，SDK 里没有「清除全部」，
    /// 只能先查出数量再逐个 `RemoveItemPreview`。
    /// 不做的话每次更新都会再堆一张，作品页很快就被重复图淹没。
    private func countAdditionalPreviews(interfaces: SteamInterfaces,
                                         publishedFileID: UInt64) throws -> UInt32 {
        guard let ugc = interfaces.ugc else { throw WorkshopPublishError.steamUnavailable }

        typealias CreateDetailsFn = @convention(c) (UnsafeMutableRawPointer?,
                                                    UnsafePointer<UInt64>?, UInt32) -> UInt64
        typealias SendFn = @convention(c) (UnsafeMutableRawPointer?, UInt64) -> UInt64
        typealias NumFn = @convention(c) (UnsafeMutableRawPointer?, UInt64, UInt32) -> UInt32
        guard let createDetails: CreateDetailsFn = interfaces.symbol(
                  "SteamAPI_ISteamUGC_CreateQueryUGCDetailsRequest", as: CreateDetailsFn.self),
              let send: SendFn = interfaces.symbol(
                  "SteamAPI_ISteamUGC_SendQueryUGCRequest", as: SendFn.self),
              let numPreviews: NumFn = interfaces.symbol(
                  "SteamAPI_ISteamUGC_GetQueryUGCNumAdditionalPreviews", as: NumFn.self)
        else { return 0 }

        var id = publishedFileID
        let query = createDetails(ugc, &id, 1)
        guard query != 0xFFFF_FFFF_FFFF_FFFF else { return 0 }

        // **必须打开这个开关**，否则 GetQueryUGCNumAdditionalPreviews 恒返回 0，
        // 后面就会因为"没有旧副图"而跳过移除 —— 表现正是"每次更新都多一张"。
        typealias SetReturnFn = @convention(c) (UnsafeMutableRawPointer?, UInt64, Bool) -> Bool
        if let setReturn: SetReturnFn = interfaces.symbol(
            "SteamAPI_ISteamUGC_SetReturnAdditionalPreviews", as: SetReturnFn.self) {
            _ = setReturn(ugc, query, true)
        }

        defer {
            typealias ReleaseFn = @convention(c) (UnsafeMutableRawPointer?, UInt64) -> Int32
            if let release: ReleaseFn = interfaces.symbol(
                "SteamAPI_ISteamUGC_ReleaseQueryUGCRequest", as: ReleaseFn.self) {
                _ = release(ugc, query)
            }
        }

        let call = send(ugc, query)
        guard call != 0 else { return 0 }
        _ = try awaitResult(interfaces: interfaces,
                            call: call,
                            callbackID: PublisherCallback.queryCompleted,
                            size: PublisherOffset.QueryCompletedResult.size,
                            operation: "读取作品信息")
        let found = numPreviews(ugc, query, 0)
        AppLog.steam.info("作品 \(publishedFileID) 当前有 \(found) 张附加预览图")
        return found
    }

    /// 在给定的更新句柄上移除已有的附加预览图。
    ///
    /// **必须与添加预览图用同一个句柄**：`startItemUpdate` 每次返回的是独立的暂存区，
    /// 在句柄 A 上移除、却用句柄 B 提交 —— 移除会被静默丢弃，
    /// 表现就是"每次更新都多出一张副图"。
    private func removeAdditionalPreviews(interfaces: SteamInterfaces,
                                         handle: UInt64,
                                         count: UInt32) {
        guard count > 0, let ugc = interfaces.ugc else { return }
        typealias RemoveFn = @convention(c) (UnsafeMutableRawPointer?, UInt64, UInt32) -> Bool
        guard let remove: RemoveFn = interfaces.symbol(
            "SteamAPI_ISteamUGC_RemoveItemPreview", as: RemoveFn.self) else { return }
        // 自后向前移除，避免索引位移。
        // 多清 2 个索引（对不存在的索引调用是无害的）：万一数量读少了也不会残留。
        var succeeded = 0
        let upper = Int(count) + 2
        for index in stride(from: upper - 1, through: 0, by: -1) {
            if remove(ugc, handle, UInt32(index)) { succeeded += 1 }
        }
        AppLog.steam.info("移除附加预览图：已知 \(count) 张，清理 \(upper) 个索引，Steam 受理 \(succeeded) 个")
    }

    /// 添加附加预览图（详情页画廊）。
    ///
    /// 与 `SetItemPreview`（主预览图，只能一张）不同，这个可以多次调用追加多张。
    /// `EItemPreviewType` 传 0 表示普通图片。
    private func addAdditionalPreview(interfaces: SteamInterfaces, handle: UInt64, file: URL) throws {
        guard let ugc = interfaces.ugc else { throw WorkshopPublishError.steamUnavailable }
        typealias Fn = @convention(c) (UnsafeMutableRawPointer?, UInt64,
                                       UnsafePointer<CChar>?, Int32) -> Bool
        guard let fn: Fn = interfaces.symbol("SteamAPI_ISteamUGC_AddItemPreviewFile", as: Fn.self) else {
            throw WorkshopPublishError.uploadFailed("运行时库缺少 AddItemPreviewFile")
        }
        // k_EItemPreviewType_Image = 0
        let ok = file.path.withCString { fn(ugc, handle, $0, 0) }
        guard ok else { throw WorkshopPublishError.uploadFailed("添加副预览图") }
    }

    private func setPreview(interfaces: SteamInterfaces, handle: UInt64, file: URL) throws {
        try setPath(interfaces: interfaces, handle: handle, path: file.path,
                    symbol: "SteamAPI_ISteamUGC_SetItemPreview", operation: "设置预览图")
    }

    private func setPath(interfaces: SteamInterfaces, handle: UInt64,
                         path: String, symbol: String, operation: String) throws {
        guard let ugc = interfaces.ugc else { throw WorkshopPublishError.steamUnavailable }
        typealias Fn = @convention(c) (UnsafeMutableRawPointer?, UInt64, UnsafePointer<CChar>?) -> Bool
        guard let fn = interfaces.symbol(symbol, as: Fn.self) else {
            throw WorkshopPublishError.uploadFailed("运行时库缺少 \(symbol)")
        }
        let ok = path.withCString { fn(ugc, handle, $0) }
        guard ok else { throw WorkshopPublishError.uploadFailed(operation) }
    }

    /// 提交更新，并把 Steam 的上传阶段映射成我们的进度。
    private func submitUpdate(interfaces: SteamInterfaces,
                              handle: UInt64,
                              publishedFileID: UInt64,
                              changeNote: String,
                              progress: @escaping (WorkshopPublishProgress) -> Void) throws {
        guard let ugc = interfaces.ugc else { throw WorkshopPublishError.steamUnavailable }
        typealias SubmitFn = @convention(c) (UnsafeMutableRawPointer?, UInt64, UnsafePointer<CChar>?) -> UInt64
        guard let submit = interfaces.symbol("SteamAPI_ISteamUGC_SubmitItemUpdate", as: SubmitFn.self) else {
            throw WorkshopPublishError.uploadFailed("运行时库缺少 SubmitItemUpdate")
        }
        // 变更说明为空时传 nil，避免 Steam 里出现一条空更新记录
        let note = changeNote.trimmingCharacters(in: .whitespacesAndNewlines)
        let call = note.isEmpty
            ? submit(ugc, handle, nil)
            : note.withCString { submit(ugc, handle, $0) }
        guard call != 0 else { throw WorkshopPublishError.uploadFailed("Steam 未受理提交请求") }

        try awaitSubmitProgress(interfaces: interfaces, handle: handle, call: call, progress: progress)

        let buffer = try awaitResult(interfaces: interfaces,
                                     call: call,
                                     callbackID: PublisherCallback.submitItemUpdate,
                                     size: PublisherOffset.SubmitItemUpdateResult.size,
                                     operation: "提交更新")
        try verifyWritten(buffer, size: PublisherOffset.SubmitItemUpdateResult.size, operation: "提交更新")

        let result = loadI32(buffer, at: PublisherOffset.SubmitItemUpdateResult.result)
        if loadBool(buffer, at: PublisherOffset.SubmitItemUpdateResult.needsLegalAgreement) {
            // 同样带上 ID：作品已存在，记下来下次走「更新」
            throw WorkshopPublishError.legalAgreementRequired(publishedFileID: publishedFileID)
        }
        guard result == 1 else {
            throw WorkshopPublishError.fromEResult(result, operation: "提交更新")
        }
    }

    // MARK: - 进度轮询

    private func awaitSubmitProgress(interfaces: SteamInterfaces,
                                     handle: UInt64,
                                     call: UInt64,
                                     progress: @escaping (WorkshopPublishProgress) -> Void) throws {
        guard let ugc = interfaces.ugc, let utils = interfaces.utils else {
            throw WorkshopPublishError.steamUnavailable
        }
        typealias ProgressFn = @convention(c) (UnsafeMutableRawPointer?, UInt64,
                                               UnsafeMutablePointer<UInt64>,
                                               UnsafeMutablePointer<UInt64>) -> Int32
        guard let getProgress = interfaces.symbol("SteamAPI_ISteamUGC_GetItemUpdateProgress", as: ProgressFn.self) else {
            return   // 拿不到进度就退化为"没有确定进度"，不影响上传
        }

        var lastStage: WorkshopPublishStage?
        let deadline = Date().addingTimeInterval(submitTimeout)
        while true {
            var processed: UInt64 = 0
            var total: UInt64 = 0
            let status = getProgress(ugc, handle, &processed, &total)

            if let stage = Self.stage(for: status) {
                let fraction = total > 0 ? min(1, Double(processed) / Double(total)) : nil
                if stage != lastStage || fraction != nil {
                    progress(WorkshopPublishProgress(stage: stage, fraction: fraction))
                    lastStage = stage
                }
            }

            // 完成后 GetItemUpdateProgress 返回 Invalid，真正结果走回调
            if status == 0 { return }

            if Date() >= deadline {
                throw WorkshopPublishError.uploadFailed("上传超时（超过 \(Int(submitTimeout)) 秒）")
            }
            Thread.sleep(forTimeInterval: pollInterval)
            _ = utils
        }
    }

    /// EItemUpdateStatus → 界面阶段
    private static func stage(for status: Int32) -> WorkshopPublishStage? {
        switch status {
        case 1: return .uploadingConfig    // PreparingConfig
        case 2: return .packing            // PreparingContent
        case 3: return .uploadingContent   // UploadingContent
        case 4: return .uploadingPreview   // UploadingPreviewFile
        case 5: return .committing         // CommittingChanges
        default: return nil                // 0 = Invalid（已完成）
        }
    }

    // MARK: - 异步结果轮询（与 SteamWorkshop 相同的三条铁律）

    private static let sentinelByte: UInt8 = 0xAA

    private func awaitResult(interfaces: SteamInterfaces,
                             call: UInt64,
                             callbackID: Int32,
                             size: Int,
                             operation: String) throws -> [UInt8] {
        guard let utils = interfaces.utils else { throw WorkshopPublishError.steamUnavailable }

        typealias IsDoneFn = @convention(c) (UnsafeMutableRawPointer?, UInt64, UnsafeMutablePointer<Bool>) -> Bool
        typealias GetResFn = @convention(c) (UnsafeMutableRawPointer?, UInt64,
                                             UnsafeMutableRawPointer?, Int32, Int32,
                                             UnsafeMutablePointer<Bool>) -> Bool
        guard let isDone = interfaces.symbol("SteamAPI_ISteamUtils_IsAPICallCompleted", as: IsDoneFn.self),
              let getRes = interfaces.symbol("SteamAPI_ISteamUtils_GetAPICallResult", as: GetResFn.self) else {
            throw WorkshopPublishError.uploadFailed("运行时库缺少 Utils 轮询接口")
        }

        var buffer = [UInt8](repeating: Self.sentinelByte, count: size)
        let deadline = Date().addingTimeInterval(60)

        while true {
            var callFailed = false
            if isDone(utils, call, &callFailed) {
                guard !callFailed else {
                    throw WorkshopPublishError.uploadFailed("「\(operation)」Steam 内部失败")
                }
                var ioFailed = false
                let ok = buffer.withUnsafeMutableBytes { raw in
                    getRes(utils, call, raw.baseAddress, Int32(size), callbackID, &ioFailed)
                }
                // ok 才是"缓冲区是否被写入"的依据
                guard ok, !ioFailed else {
                    throw WorkshopPublishError.uploadFailed("「\(operation)」结果未能取回")
                }
                return buffer
            }
            if Date() >= deadline {
                throw WorkshopPublishError.uploadFailed("「\(operation)」超时")
            }
            Thread.sleep(forTimeInterval: pollInterval)
        }
    }

    /// 缓冲区仍是哨兵值 → 说明没被写入，读到的是垃圾
    private func verifyWritten(_ buffer: [UInt8], size: Int, operation: String) throws {
        if buffer.allSatisfy({ $0 == Self.sentinelByte }) && size > 0 {
            throw WorkshopPublishError.uploadFailed("「\(operation)」未写入结果（读到的是空数据）")
        }
    }

    // MARK: - 字节解码

    private func loadI32(_ buffer: [UInt8], at offset: Int) -> Int32 {
        guard offset + 4 <= buffer.count else { return 0 }
        return buffer.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: Int32.self) }
    }

    private func loadU64(_ buffer: [UInt8], at offset: Int) -> UInt64 {
        guard offset + 8 <= buffer.count else { return 0 }
        return buffer.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: UInt64.self) }
    }

    private func loadBool(_ buffer: [UInt8], at offset: Int) -> Bool {
        guard offset < buffer.count else { return false }
        return buffer[offset] != 0
    }
}
