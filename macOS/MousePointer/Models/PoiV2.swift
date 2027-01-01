//
//  PoiV2.swift
//  MousePointer
//
//  .poi v2 的数据结构与目录约定。
//
//  v2 容器：
//    MousePointer.json      项目元数据 + 派生物校验信息
//    MousePointer/          唯一数据源：状态精灵图 + 状态 JSON
//    Windows/               精简 Windows 派生物，独立高清导出从项目帧生成
//    Linux/                 与「导出为 Linux 鼠标指针」一致（派生物）
//    README.md              三平台使用说明
//    original/              导入时的原始文件备份
//
//  编辑期间只写 MousePointer/；派生物只在收尾时重建。
//

import Foundation
import AppKit
import CryptoKit
import os

// MARK: - 常量

nonisolated enum PoiV2 {
    /// 数据源目录名（与 App 同名，顺带做品牌露出）
    static let dataDirectoryName = "MousePointer"
    static let projectFileName = ThemeProject.fileName
    static let windowsDirectoryName = "Windows"
    static let linuxDirectoryName = "Linux"
    /// 有背景的工坊预览图（封面 + 详情总览）：放在项目根目录，解压后一眼可见
    static let previewCoverFileName = "Cover.png"
    static let previewOverviewFileName = "Details.png"
    static let readmeFileName = "README.md"
    /// 根目录的纯文本说明（与 README.md 同内容，去 Markdown 符号）
    static let readmeTextFileName = "README.txt"
    static let originalDirectoryName = ThemeProject.originalDirectoryName

    /// 当前转换器版本：派生物规则变化时 +1，触发重建
    /// 派生物生成规则版本号：尚未正式发布，从 1 开始；
    /// 以后发布后改动生成规则时才递增（旧项目会据此自动重建）。
    static let converterVersion = 1
    /// 跨平台内容/派生指纹规范的共享版本号。改动派生输出契约时，macOS/Windows 等所有端同时提升。
    static let derivationSpecVersion = 1
    static let derivationFingerprintVersion = 1
    /// 当前 schema 版本
    static let schemaVersion = 2
}

// MARK: - 错误

nonisolated enum PoiV2Error: LocalizedError, Equatable {
    case notAV2Project
    case missingProjectFile
    case invalidStateMetadata(String)
    case missingSpriteSheet(String)
    case frameSizeMismatch
    case emptyFrames
    case imageEncodingFailed
    case imageDecodingFailed
    case stateNotFound(String)

    var errorDescription: String? {
        switch self {
        case .notAV2Project: return L("这不是 v2 格式的 po.i 项目。")
        case .missingProjectFile: return L("项目里缺少 MousePointer.json。")
        case .invalidStateMetadata(let detail): return LF("状态元数据无效：%@", detail)
        case .missingSpriteSheet(let file): return LF("缺少精灵图：%@", file)
        case .frameSizeMismatch: return L("同一个状态里的帧尺寸不一致。")
        case .emptyFrames: return L("没有可保存的帧。")
        case .imageEncodingFailed: return L("精灵图编码失败。")
        case .imageDecodingFailed: return L("精灵图解码失败。")
        case .stateNotFound(let state): return LF("找不到状态「%@」。", state)
        }
    }
}

// MARK: - 元数据类型

nonisolated enum PoiV2Layout: String, Codable, Sendable {
    case vertical
    case horizontal
}

nonisolated struct PoiV2Size: Codable, Equatable, Sendable {
    var width: Int
    var height: Int
}

nonisolated struct PoiV2Point: Codable, Equatable, Sendable {
    var x: Int
    var y: Int
}

nonisolated struct PoiV2SpriteSheet: Codable, Equatable, Sendable {
    var file: String
    var layout: PoiV2Layout
    var rows: Int
    var columns: Int
}

nonisolated struct PoiV2Source: Codable, Equatable, Sendable {
    var file: String?
    var format: String?
}

/// MousePointer/<State>.json
nonisolated struct PoiV2StateMetadata: Codable, Equatable, Sendable {
    var schemaVersion: Int
    var state: String
    var spriteSheets: [PoiV2SpriteSheet]
    var canvas: PoiV2Size
    var frameWidth: Int
    var frameHeight: Int
    var frameCount: Int
    var frameDelaysMs: [Double]
    var hotspot: PoiV2Point
    var source: PoiV2Source?

    init(state: String,
         spriteSheets: [PoiV2SpriteSheet],
         canvas: PoiV2Size,
         frameWidth: Int,
         frameHeight: Int,
         frameCount: Int,
         frameDelaysMs: [Double],
         hotspot: PoiV2Point,
         source: PoiV2Source? = nil,
         schemaVersion: Int = PoiV2.schemaVersion) {
        self.schemaVersion = schemaVersion
        self.state = state
        self.spriteSheets = spriteSheets
        self.canvas = canvas
        self.frameWidth = frameWidth
        self.frameHeight = frameHeight
        self.frameCount = frameCount
        self.frameDelaysMs = frameDelaysMs
        self.hotspot = hotspot
        self.source = source
    }
}

/// 派生物生成信息（根 MousePointer.json 的 derived 段）
nonisolated struct PoiV2DerivedTarget: Codable, Equatable, Sendable {
    var sizes: [Int]
    var generatedAt: String?
}

nonisolated struct PoiV2Derived: Codable, Equatable, Sendable {
    var sourceHash: String
    var converterVersion: Int
    var generatedAt: String?
    var windows: PoiV2DerivedTarget?
    var linux: PoiV2DerivedTarget?
    /// 预览图（Previews/）的生成时间；nil 表示从未生成
    var previewsGeneratedAt: String?
    /// 跨平台内容/派生指纹算法版本；nil 视为旧算法
    var fingerprintVersion: Int? = nil
}

// MARK: - 目录约定

nonisolated enum PoiV2Paths {
    static func dataDirectory(in folder: URL) -> URL {
        folder.appendingPathComponent(PoiV2.dataDirectoryName, isDirectory: true)
    }
    static func windowsDirectory(in folder: URL) -> URL {
        folder.appendingPathComponent(PoiV2.windowsDirectoryName, isDirectory: true)
    }
    static func linuxDirectory(in folder: URL) -> URL {
        folder.appendingPathComponent(PoiV2.linuxDirectoryName, isDirectory: true)
    }
    static func projectFile(in folder: URL) -> URL {
        folder.appendingPathComponent(PoiV2.projectFileName)
    }
    static func readmeFile(in folder: URL) -> URL {
        folder.appendingPathComponent(PoiV2.readmeFileName)
    }
    static func readmeTextFile(in folder: URL) -> URL {
        folder.appendingPathComponent(PoiV2.readmeTextFileName)
    }
    static func originalDirectory(in folder: URL) -> URL {
        folder.appendingPathComponent(PoiV2.originalDirectoryName, isDirectory: true)
    }
    static func previewCoverFile(in folder: URL) -> URL {
        folder.appendingPathComponent(PoiV2.previewCoverFileName)
    }
    static func previewOverviewFile(in folder: URL) -> URL {
        folder.appendingPathComponent(PoiV2.previewOverviewFileName)
    }
    static func stateMetadata(in folder: URL, state: String) -> URL {
        dataDirectory(in: folder).appendingPathComponent("\(state).json")
    }
    static func spriteSheet(in folder: URL, file: String) -> URL {
        dataDirectory(in: folder).appendingPathComponent(file)
    }
}

// MARK: - 读取 / 写入

nonisolated enum PoiV2Store {

    /// 单张精灵图的尺寸/像素上限；超过后按帧分片
    static let maxSheetSide = 16384
    static let maxSheetPixels = 64_000_000

    private static let decoder = JSONDecoder()
    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }()

    // MARK: 项目判定

    /// 是否为 v2 项目：根 json 的 schemaVersion >= 2，或存在 MousePointer/ 数据目录
    static func isV2Project(folder: URL) -> Bool {
        let fm = FileManager.default
        if fm.fileExists(atPath: PoiV2Paths.dataDirectory(in: folder).path) { return true }
        guard let data = try? Data(contentsOf: PoiV2Paths.projectFile(in: folder)),
              let project = ThemeProject.decode(from: data) else { return false }
        return project.schemaVersion >= PoiV2.schemaVersion
    }

    // MARK: 状态列表

    static func stateMetadataFiles(folder: URL) -> [URL] {
        let dir = PoiV2Paths.dataDirectory(in: folder)
        let files = (try? FileManager.default.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        return files
            .filter { $0.pathExtension.lowercased() == "json" }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    static func stateNames(folder: URL) -> [String] {
        stateMetadataFiles(folder: folder).compactMap { url in
            (try? readMetadata(at: url))?.state
        }
    }

    static func readMetadata(at url: URL) throws -> PoiV2StateMetadata {
        guard let data = try? Data(contentsOf: url) else {
            throw PoiV2Error.invalidStateMetadata(LF("无法读取 %@", url.lastPathComponent))
        }
        do {
            let meta = try decoder.decode(PoiV2StateMetadata.self, from: data)
            guard ThemeContentStore.isValidStateName(meta.state),
                  meta.state == url.deletingPathExtension().lastPathComponent,
                  meta.frameCount > 0, meta.frameWidth > 0, meta.frameHeight > 0,
                  meta.spriteSheets.allSatisfy({ ThemeContentStore.isValidStateName($0.file)
                      && $0.file.lowercased().hasSuffix(".png") }) else {
                throw PoiV2Error.invalidStateMetadata(url.lastPathComponent)
            }
            return meta
        } catch {
            throw PoiV2Error.invalidStateMetadata(error.localizedDescription)
        }
    }

    /// 读取全部状态（按展示顺序）
    static func readStates(folder: URL) -> [CursorDisplayItem] {
        let items = stateMetadataFiles(folder: folder).compactMap { url -> CursorDisplayItem? in
            guard let metadata = try? readMetadata(at: url) else {
                AppLog.library.error("读取 v2 状态元数据失败 \(url.lastPathComponent, privacy: .public)")
                return nil
            }
            return try? displayItem(from: metadata, folder: folder, sourceURL: url)
        }
        return items.sorted { cursorTypeSortIndex(baseCursorTypeName($0.id)) < cursorTypeSortIndex(baseCursorTypeName($1.id)) }
    }

    /// 读取单个状态
    static func readState(folder: URL, state: String) throws -> CursorDisplayItem {
        guard ThemeContentStore.isValidStateName(state) else { throw PoiV2Error.invalidStateMetadata(state) }
        let url = PoiV2Paths.stateMetadata(in: folder, state: state)
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw PoiV2Error.stateNotFound(state)
        }
        let metadata = try readMetadata(at: url)
        return try displayItem(from: metadata, folder: folder, sourceURL: url)
    }

    static func displayItem(from metadata: PoiV2StateMetadata,
                            folder: URL,
                            sourceURL: URL?) throws -> CursorDisplayItem {
        guard metadata.frameCount > 0 else { throw PoiV2Error.emptyFrames }
        var frames: [NSImage] = []
        for sheet in metadata.spriteSheets {
            let url = PoiV2Paths.spriteSheet(in: folder, file: sheet.file)
            guard let data = try? Data(contentsOf: url) else {
                throw PoiV2Error.missingSpriteSheet(sheet.file)
            }
            let sheetFrames = try PoiV2ImageCodec.sliceFrames(
                pngData: data,
                layout: sheet.layout,
                rows: sheet.rows,
                columns: sheet.columns,
                frameWidth: metadata.frameWidth,
                frameHeight: metadata.frameHeight
            )
            frames.append(contentsOf: sheetFrames)
        }
        guard frames.count >= metadata.frameCount else { throw PoiV2Error.frameSizeMismatch }
        if frames.count > metadata.frameCount {
            frames = Array(frames.prefix(metadata.frameCount))
        }

        let delays = normalizedDelays(metadata.frameDelaysMs, count: frames.count)
        let averageDelay = delays.reduce(0, +) / Double(delays.count)
        let fps = averageDelay > 0 ? 1000.0 / averageDelay : nil
        let canvas = "\(metadata.canvas.width)x\(metadata.canvas.height)"

        return CursorDisplayItem(
            id: metadata.state,
            name: cursorDisplayName(for: baseCursorTypeName(metadata.state)),
            frames: frames,
            frameCount: frames.count,
            frameDurationMs: averageDelay,
            fps: fps,
            cursorSize: canvas,
            hotspotX: metadata.hotspot.x,
            hotspotY: metadata.hotspot.y,
            isAnimated: frames.count > 1,
            image: frames.first,
            sourceURL: sourceURL,
            frameDelaysMs: delays.count == frames.count ? delays : nil
        )
    }

    // MARK: 写入状态

    /// 写入/覆盖一个状态。保留原有 `source` 信息（迁移后的来源记录）。
    @discardableResult
    static func writeState(_ item: CursorDisplayItem, folder: URL) throws -> URL {
        let state = item.id
        guard ThemeContentStore.isValidStateName(state) else { throw PoiV2Error.invalidStateMetadata(state) }
        let dataDir = PoiV2Paths.dataDirectory(in: folder)
        try FileManager.default.createDirectory(at: dataDir, withIntermediateDirectories: true)

        guard !item.frames.isEmpty else { throw PoiV2Error.emptyFrames }

        // 保留旧的 source（如果有）
        let existingMetadata = try? readMetadata(at: PoiV2Paths.stateMetadata(in: folder, state: state))
        let existingSource = existingMetadata?.source

        let delays = normalizedDelays(item.frameDelaysMs, count: item.frames.count,
                                      fallbackFPS: item.fps, fallbackDurationMs: item.frameDurationMs)
        let pixels = PoiV2ImageCodec.pixelSize(of: item.frames[0])
        let ranges = plannedSheetRanges(frameCount: item.frames.count,
                                        frameWidth: Int(pixels.width),
                                        frameHeight: Int(pixels.height))
        guard !ranges.isEmpty else { throw PoiV2Error.imageDecodingFailed }
        var sheetRefs: [PoiV2SpriteSheet] = []
        var frameWidth = 0
        var frameHeight = 0

        // 所有分片编码完成后再替换。目录和原件在同一卷，单文件提交用原子重命名。
        let fm = FileManager.default
        let staging = dataDir.appendingPathComponent(".write-" + UUID().uuidString)
        try fm.createDirectory(at: staging, withIntermediateDirectories: false)
        var keepBackup = false
        defer { if !keepBackup { try? fm.removeItem(at: staging) } }
        let reserved = otherSheets(in: folder, excluding: state)

        for (index, range) in ranges.enumerated() {
            let sheetFrames = Array(item.frames[range])
            let sheet = try PoiV2ImageCodec.makeVerticalSheet(frames: sheetFrames)
            guard index == 0 || (frameWidth == sheet.frameWidth && frameHeight == sheet.frameHeight)
                else { throw PoiV2Error.frameSizeMismatch }
            frameWidth = sheet.frameWidth
            frameHeight = sheet.frameHeight
            let fileName = ranges.count == 1 ? "\(state).png" : "\(state)-\(index + 1).png"
            guard !reserved.contains(fileName.lowercased()) else {
                throw PoiV2Error.invalidStateMetadata(fileName)
            }
            try PoiV2ImageCodec.writePNG(sheet.image, to: staging.appendingPathComponent(fileName))
            sheetRefs.append(PoiV2SpriteSheet(file: fileName,
                                              layout: .vertical,
                                              rows: sheet.frameCount,
                                              columns: 1))
        }

        let metadata = PoiV2StateMetadata(
            state: state,
            spriteSheets: sheetRefs,
            canvas: PoiV2Size(width: frameWidth, height: frameHeight),
            frameWidth: frameWidth,
            frameHeight: frameHeight,
            frameCount: item.frames.count,
            frameDelaysMs: delays,
            hotspot: PoiV2Point(x: item.hotspotX, y: item.hotspotY),
            source: existingSource
        )
        let jsonURL = PoiV2Paths.stateMetadata(in: folder, state: state)
        let data = try encoder.encode(metadata)
        try data.write(to: staging.appendingPathComponent(jsonURL.lastPathComponent))
        let names = sheetRefs.map(\.file)
        var committed: [(URL, URL?)] = []
        do {
            for name in names + [jsonURL.lastPathComponent] {
                let target = dataDir.appendingPathComponent(name)
                let backup = staging.appendingPathComponent(UUID().uuidString)
                let exists = fm.fileExists(atPath: target.path)
                if exists {
                    guard try target.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true
                        else { throw PoiV2Error.invalidStateMetadata(name) }
                    try fm.copyItem(at: target, to: backup)
                }
                if rename(staging.appendingPathComponent(name).path, target.path) != 0 {
                    throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
                }
                committed.append((target, exists ? backup : nil))
            }
        } catch {
            for (target, backup) in committed.reversed() {
                if let backup {
                    if rename(backup.path, target.path) != 0 {
                        keepBackup = true
                        AppLog.library.error("恢复原始素材失败，已保留备份目录：\(staging.path, privacy: .public)")
                    }
                } else { try? fm.removeItem(at: target) }
            }
            throw error
        }
        let protected = reserved.union(names.map { $0.lowercased() })
        for old in existingMetadata?.spriteSheets ?? [] where !protected.contains(old.file.lowercased()) {
            let sheet = dataDir.appendingPathComponent(old.file)
            if (try? sheet.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
                try? fm.removeItem(at: sheet)
            }
        }
        return jsonURL
    }

    /// 只改检查器参数，不重编码图片，不丢弃扩展字段。
    static func updateParameters(_ item: CursorDisplayItem, folder: URL) throws {
        guard ThemeContentStore.isValidStateName(item.id) else { throw PoiV2Error.invalidStateMetadata(item.id) }
        let url = PoiV2Paths.stateMetadata(in: folder, state: item.id)
        let meta = try readMetadata(at: url)
        guard meta.frameCount == item.frames.count,
              var json = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        else { throw PoiV2Error.invalidStateMetadata(item.id) }
        var point = json["hotspot"] as? [String: Any] ?? [:]
        point["x"] = max(0, min(item.hotspotX, meta.frameWidth - 1))
        point["y"] = max(0, min(item.hotspotY, meta.frameHeight - 1))
        json["hotspot"] = point
        if let delays = item.frameDelaysMs, delays.count == meta.frameCount { json["frameDelaysMs"] = delays }
        try JSONSerialization.data(withJSONObject: json, options: [.sortedKeys, .prettyPrinted])
            .write(to: url, options: .atomic)
    }

    // 备选名称可能与另一状态的分片名重合，不能按名称前缀清理。
    private static func otherSheets(in folder: URL, excluding state: String) -> Set<String> {
        var names = Set<String>()
        for url in stateMetadataFiles(folder: folder) where url.deletingPathExtension().lastPathComponent != state {
            if let meta = try? readMetadata(at: url) {
                for ref in meta.spriteSheets { names.insert(ref.file.lowercased()) }
            }
        }
        return names
    }

    static func removeState(_ state: String, folder: URL) throws {
        guard ThemeContentStore.isValidStateName(state) else { throw PoiV2Error.invalidStateMetadata(state) }
        let url = PoiV2Paths.stateMetadata(in: folder, state: state)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        let metadata = try readMetadata(at: url)
        try FileManager.default.removeItem(at: url)
        let protected = otherSheets(in: folder, excluding: state)
        for ref in metadata.spriteSheets where !protected.contains(ref.file.lowercased()) {
            let sheet = PoiV2Paths.spriteSheet(in: folder, file: ref.file)
            if (try? sheet.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
                try? FileManager.default.removeItem(at: sheet)
            }
        }
    }

    // MARK: 哈希

    /// 数据源内容哈希：状态名 + 精灵图字节 + 元数据字节
    static func sourceHash(folder: URL) -> String {
        var hasher = SHA256()
        for url in stateMetadataFiles(folder: folder) {
            let json = (try? Data(contentsOf: url)) ?? Data()
            hasher.update(data: Data(url.lastPathComponent.utf8))
            hasher.update(data: json)
            if let metadata = try? readMetadata(at: url) {
                for sheet in metadata.spriteSheets {
                    let sheetURL = PoiV2Paths.spriteSheet(in: folder, file: sheet.file)
                    hasher.update(data: Data(sheet.file.utf8))
                    hasher.update(data: (try? Data(contentsOf: sheetURL)) ?? Data())
                }
            }
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    // MARK: 规划辅助（可单测的纯函数）

    /// 根据帧数与单帧尺寸决定分几张 sheet、每张包含哪些帧。
    static func plannedSheetRanges(frameCount: Int,
                                   frameWidth: Int,
                                   frameHeight: Int,
                                   maxSide: Int = maxSheetSide,
                                   maxPixels: Int = maxSheetPixels) -> [Range<Int>] {
        guard frameCount > 0, frameWidth > 0, frameHeight > 0 else { return [] }
        let singleSheetPixels = frameWidth * frameHeight * frameCount
        let singleSheetHeight = frameHeight * frameCount
        if singleSheetPixels <= maxPixels && singleSheetHeight <= maxSide && frameWidth <= maxSide {
            return [0..<frameCount]
        }
        let byHeight = (singleSheetHeight + maxSide - 1) / maxSide
        let byPixels = (singleSheetPixels + maxPixels - 1) / maxPixels
        let sheetCount = max(2, max(byHeight, byPixels))
        let perSheet = (frameCount + sheetCount - 1) / sheetCount
        var ranges: [Range<Int>] = []
        var start = 0
        while start < frameCount {
            let end = min(start + perSheet, frameCount)
            ranges.append(start..<end)
            start = end
        }
        return ranges
    }

    // MARK: 私有

    private static func normalizedDelays(_ delays: [Double]?,
                                         count: Int,
                                         fallbackFPS: Double? = nil,
                                         fallbackDurationMs: Double? = nil) -> [Double] {
        guard count > 0 else { return [] }
        if let delays, delays.count == count {
            return delays.map { max($0, 1.0) }
        }
        let fallback: Double = {
            if let ms = fallbackDurationMs, ms > 0 { return ms }
            if let fps = fallbackFPS, fps > 0 { return 1000.0 / fps }
            return 100.0
        }()
        return Array(repeating: max(fallback, 1.0), count: count)
    }
}
