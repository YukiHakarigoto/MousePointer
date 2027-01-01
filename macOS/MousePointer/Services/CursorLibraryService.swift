//
//  CursorLibraryService.swift
//  MousePointer
//
//  主题库管理：支持文件夹、zip、poi 三种存储格式
//

import Foundation
import os
import AppKit

// MARK: - 通知

nonisolated extension Notification.Name {
    /// 某个主题的内容被编辑器改动（保存鼠标指针 / 放图 / 移除内容 / 重新打包）。
    ///
    /// 编辑器和库是两个窗口，库只在出现时加载一次；
    /// 没有这个通知的话，改完内容库页面还是旧的，必须手动点刷新。
    static let themeContentDidChange = Notification.Name("MousePointerThemeContentDidChange")
    /// 鼠标指针库位置变化（切换用户根后界面需要重新加载）
    static let libraryLocationDidChange = Notification.Name("MousePointerLibraryLocationDidChange")
    /// 主题被自动改名（工坊作品跟随线上标题）
    static let themeDidRename = Notification.Name("MousePointerThemeDidRename")
    /// App 即将退出：编辑器需要同步落盘并回写归档（崩溃/强退时靠磁盘标记兜底）
    static let appWillTerminate = Notification.Name("MousePointerAppWillTerminate")
}

// MARK: - 主题存储格式

nonisolated enum ThemeFormat: String, Codable, Sendable {
    case folder = ""
    case zip = "zip"
    case poi = "poi"
}

// MARK: - 批量导入结果

nonisolated struct ImportReport {
    var imported: [String] = []
    var skipped: [String] = []
    var failed: [(name: String, reason: String)] = []

    /// 跳过项（不含鼠标指针文件）在 UI 上统一提示，失败项单独列出原因
    var failureSummary: String? {
        guard !failed.isEmpty else { return nil }
        return failed.map { "\($0.name)（\($0.reason)）" }.joined(separator: "、")
    }
}

// MARK: - Service

nonisolated class CursorLibraryService {

    static let shared = CursorLibraryService()

    /// 覆盖库根目录（仅测试使用；生产环境为 nil，走 Application Support）
    private let themesDirectoryOverride: URL?

    init(themesDirectoryOverride: URL? = nil) {
        self.themesDirectoryOverride = themesDirectoryOverride
    }

    // MARK: 目录

    /// 用户自定义的库位置（只影响用户根；工坊根固定）
    static let userThemesDirectoryKey = "UserThemesDirectoryPath"

    private var appSupportDirectory: URL {
        if themesDirectoryOverride != nil {
            // 测试时 override 指向库目录本身，缓存等放在它的上一级
            return themesDirectoryOverride!.deletingLastPathComponent()
        }
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return appSupport.appendingPathComponent("MousePointer")
    }

    /// Steam 云同步目录：固定路径，不允许在界面里更改。
    /// Auto-Cloud 只同步这里的 `*.poi` 文件。
    var steamCloudDirectory: URL {
        let dir = appSupportDirectory.appendingPathComponent("SteamCloud")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// 用户主题根（主库）：Steam 版与非 Steam 版统一使用 SteamCloud。
    /// - Steam 版：Steam 客户端通过 Auto-Cloud 同步这里的 `*.poi`
    /// - 非 Steam 版：同样的本地目录，只是不参与 Steam 云同步
    /// - 这样非 Steam 用户以后换到 Steam 版时，同一份主库可以直接接上云同步。
    var userThemesDirectory: URL {
        if let themesDirectoryOverride {
            try? FileManager.default.createDirectory(at: themesDirectoryOverride, withIntermediateDirectories: true)
            return themesDirectoryOverride
        }
        return steamCloudDirectory
    }

    // MARK: 额外库文件夹

    /// 用户额外添加的库文件夹（只读/读写都由所在目录权限决定）
    static let additionalThemesDirectoriesKey = "AdditionalThemesDirectories"

    var additionalThemesDirectories: [URL] {
        let paths = UserDefaults.standard.stringArray(forKey: Self.additionalThemesDirectoriesKey) ?? []
        return paths.compactMap { raw in
            let url = URL(fileURLWithPath: raw, isDirectory: true).standardizedFileURL
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory),
                  isDirectory.boolValue else { return nil }
            return url
        }
    }

    func addAdditionalThemesDirectory(_ url: URL) throws {
        let standardized = url.standardizedFileURL
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: standardized.path, isDirectory: &isDirectory),
              isDirectory.boolValue else {
            throw MousePointerError.exportFailed("所选位置不是文件夹")
        }
        let primary = userThemesDirectory.standardizedFileURL
        let workshop = workshopThemesDirectory.standardizedFileURL
        let path = standardized.path
        let builtInPaths = [primary.path, workshop.path]
        // 不允许选内置库本身，也不允许选它们的子目录/父目录，避免重复扫描和云同步混乱
        guard !builtInPaths.contains(where: { path == $0 || path.hasPrefix($0 + "/") || $0.hasPrefix(path + "/") }) else {
            throw MousePointerError.exportFailed("这个文件夹与内置库位置重叠")
        }
        var paths = UserDefaults.standard.stringArray(forKey: Self.additionalThemesDirectoriesKey) ?? []
        let normalized = paths.map { URL(fileURLWithPath: $0).standardizedFileURL.path }
        guard !normalized.contains(standardized.path) else { return }
        paths.append(standardized.path)
        UserDefaults.standard.set(paths, forKey: Self.additionalThemesDirectoriesKey)
        clearAllUnpackCache()
        NotificationCenter.default.post(name: .libraryLocationDidChange, object: nil)
    }

    func removeAdditionalThemesDirectory(_ url: URL) {
        let standardized = url.standardizedFileURL
        var paths = UserDefaults.standard.stringArray(forKey: Self.additionalThemesDirectoriesKey) ?? []
        paths.removeAll { URL(fileURLWithPath: $0).standardizedFileURL.path == standardized.path }
        UserDefaults.standard.set(paths, forKey: Self.additionalThemesDirectoriesKey)
        clearAllUnpackCache()
        NotificationCenter.default.post(name: .libraryLocationDidChange, object: nil)
    }

    /// 工坊主题根：从 Steam 订阅下载的副本。位置固定，不随设置变化。
    var workshopThemesDirectory: URL {
        let dir = appSupportDirectory.appendingPathComponent("WorkshopThemes")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// 兼容旧调用名：默认指向用户根
    var themesDirectory: URL { userThemesDirectory }

    /// 所有主题根（主库 → 额外文件夹 → 工坊根；同名时主库优先）
    private var themeDirectories: [URL] {
        var directories: [URL] = []
        var seen = Set<String>()
        for directory in [userThemesDirectory] + additionalThemesDirectories + [workshopThemesDirectory] {
            let path = directory.standardizedFileURL.path
            if seen.insert(path).inserted {
                directories.append(directory)
            }
        }
        return directories
    }

    /// 主题所在根；不存在时返回 nil
    func themeLocation(named name: String) -> ThemeLocation? {
        let fm = FileManager.default
        for dir in themeDirectories {
            let candidates = [
                dir.appendingPathComponent(name),
                dir.appendingPathComponent("\(name).zip"),
                dir.appendingPathComponent("\(name).poi"),
            ]
            if candidates.contains(where: { fm.fileExists(atPath: $0.path) }) {
                return dir.standardizedFileURL.path == workshopThemesDirectory.standardizedFileURL.path
                    ? .workshop : .user
            }
        }
        return nil
    }

    /// 是否来自工坊根（只读）
    func isWorkshopTheme(named name: String) -> Bool {
        themeLocation(named: name) == .workshop
    }

    // 旧的「切换用户库位置」已移除：主库固定为 SteamCloud。
    // UserThemesDirectoryPath 仅用于迁移旧数据。

    /// 清空全部解压缓存（切换库位置后旧缓存不再可靠）
    private func clearAllUnpackCache() {
        cacheLock.lock()
        let folders = unpackCache.values.map(\.folder)
        unpackCache.removeAll()
        unpackCacheOrder.removeAll()
        cacheLock.unlock()
        for folder in folders {
            try? FileManager.default.removeItem(at: folder)
        }
    }

    /// zip/poi 解压后的工作目录缓存。集中放在这里，
    /// 每次启动清理一次，避免历史版本遗留在系统临时目录里的解压目录无限堆积。
    private var unpackCacheDirectory: URL {
        let dir = appSupportDirectory.appendingPathComponent("UnpackedThemes")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// 旧版元数据目录（Application Support/MousePointer/ThemeMetadata）
    private var legacyMetadataDirectory: URL {
        appSupportDirectory.appendingPathComponent("ThemeMetadata")
    }

    // MARK: 解压缓存

    private struct UnpackCacheEntry {
        let folder: URL
        let modifiedAt: Date
    }

    private let cacheLock = NSLock()
    private var unpackCache: [String: UnpackCacheEntry] = [:]
    private var unpackCacheOrder: [String] = []
    /// 正在被编辑器使用的工作目录（标准化路径），不参与缓存回收
    private var activeWorkingFolders: Set<String> = []
    /// 同时保留的解压目录数量上限（库页 hover 遍历时不会反复解压）
    private let maxUnpackCacheCount = 8

    /// 需要重新打包回 zip/poi 的主题工作目录（编辑器写入元数据/鼠标指针后标记）
    /// 同时持久化到磁盘：崩溃、强退、断电后下次启动仍能补回写。
    private var dirtyFolders: [String: URL] = [:]

    /// 待回写标记的磁盘文件（放在解压缓存目录之外，启动清理不会删到）
    private var pendingRepacksURL: URL {
        appSupportDirectory.appendingPathComponent("PendingThemeRepacks.json")
    }

    // MARK: 库索引

    /// 库页面用的一条主题摘要（缓存在 library-index-v2.json，可随时重建）
    nonisolated struct ThemeLibraryEntry: Codable, Sendable {
        var name: String
        var location: ThemeLocation
        var format: ThemeFormat
        /// 指纹：文件夹取内容最新修改时间，压缩包取文件修改时间
        var fingerprint: Double
        var title: String?
        var authorName: String?
        var ownerSteamID: String?
        var hasWorkshopInfo: Bool
        /// 作者主页 / 项目发布页（空格即没有）
        var authorURL: String?
        var projectURL: String?
        /// 工坊作品 ID（删除时用于取消订阅，避免主线程再读盘）
        var publishedFileID: String?
        /// 界面展示名：工坊作品用线上标题，否则用项目名，再退回目录名
        var displayName: String
        /// 最近导入时间（Unix 时间戳），用于「最近导入」排序
        var importedAt: Double?
    }

    private var libraryIndexURL: URL {
        appSupportDirectory.appendingPathComponent("library-index-v2.json")
    }

    /// 读取库摘要：命中的条目直接用索引，变化的条目重新读取后回写。
    /// 索引只是缓存：丢失或损坏会自动重建，不影响任何功能。
    func librarySnapshot() -> [ThemeLibraryEntry] {
        let names = listThemes()
        let cached = loadLibraryIndex()
        var index = cached
        var didChange = false
        var result: [ThemeLibraryEntry] = []

        for name in names {
            let fingerprint = themeFingerprint(named: name)
            if let entry = cached[name], entry.fingerprint == fingerprint {
                result.append(entry)
                continue
            }
            // 已存在但内容变化：保留首次记录的导入时间；新主题用文件创建时间
            let importedAt = cached[name]?.importedAt
                ?? themeCreationDate(named: name)
                ?? Date().timeIntervalSince1970
            let entry = makeLibraryEntry(named: name,
                                         fingerprint: fingerprint,
                                         importedAt: importedAt)
            index[name] = entry
            didChange = true
            result.append(entry)
        }

        // 已删除的主题从索引里清掉
        let alive = Set(names)
        for key in index.keys where !alive.contains(key) {
            index.removeValue(forKey: key)
            didChange = true
        }
        if didChange { saveLibraryIndex(index) }
        return result
    }

    private func themeFingerprint(named name: String) -> Double {
        let url = themeURL(named: name)
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { return 0 }

        func date(_ target: URL) -> Double {
            (try? target.resourceValues(forKeys: [.contentModificationDateKey]))?
                .contentModificationDate?.timeIntervalSince1970 ?? 0
        }

        if !url.hasDirectoryPath { return date(url) }

        var newest = date(url)
        if let items = try? fm.contentsOfDirectory(
            at: url,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]) {
            for item in items {
                newest = max(newest, date(item))
            }
        }
        return newest
    }

    private func themeCreationDate(named name: String) -> Double? {
        let url = themeURL(named: name)
        return (try? url.resourceValues(forKeys: [.creationDateKey]))?
            .creationDate?.timeIntervalSince1970
    }

    private func makeLibraryEntry(named name: String,
                                  fingerprint: Double,
                                  importedAt: Double) -> ThemeLibraryEntry {
        let info = loadThemeInfo(named: name)   // 压缩包只读单个条目
        let workshop = info.workshop
        let hasWorkshopInfo = workshop?.isPublished == true

        let displayName: String
        if hasWorkshopInfo, let title = workshop?.title, !title.isEmpty {
            displayName = title
        } else if !info.name.isEmpty {
            displayName = info.name
        } else {
            displayName = name
        }

        return ThemeLibraryEntry(name: name,
                                 location: themeLocation(named: name) ?? .user,
                                 format: themeFormat(named: name),
                                 fingerprint: fingerprint,
                                 title: workshop?.title,
                                 authorName: workshop?.authorName ?? info.author,
                                 ownerSteamID: workshop?.steamId,
                                 hasWorkshopInfo: hasWorkshopInfo,
                                 authorURL: info.authorURL,
                                 projectURL: info.projectURL,
                                 publishedFileID: workshop?.publishedFileId,
                                 displayName: displayName,
                                 importedAt: importedAt)
    }

    private func loadLibraryIndex() -> [String: ThemeLibraryEntry] {
        guard let data = try? Data(contentsOf: libraryIndexURL),
              let entries = try? JSONDecoder().decode([String: ThemeLibraryEntry].self, from: data) else {
            return [:]
        }
        return entries
    }

    private func saveLibraryIndex(_ entries: [String: ThemeLibraryEntry]) {
        guard let data = try? JSONEncoder().encode(entries) else { return }
        try? data.write(to: libraryIndexURL, options: .atomic)
    }

    // MARK: 生命周期

    /// App 启动时清理上一次运行遗留的解压目录
    func prepareOnLaunch() {
        migrateLegacyThemesIntoSteamCloudIfNeeded()

        // 清掉旧版遗留在系统临时目录里的解压目录
        cleanLegacyTemporaryFolders()

        // 先补回上次崩溃/强退没写完的归档，再清理解压目录
        recoverPendingRepacks()

        let cacheDir = unpackCacheDirectory
        let fm = FileManager.default
        let contents = (try? fm.contentsOfDirectory(at: cacheDir, includingPropertiesForKeys: nil, options: [])) ?? []

        // 正在被编辑器使用的目录不能删：
        // 窗口恢复可能早于本方法执行，那时编辑器已经解压并持有文件路径，
        // 删掉目录会让它之后每次保存都失败（errno 2：父目录不存在）。
        cacheLock.lock()
        var protectedPaths = activeWorkingFolders
        // 待回写的目录不能删：删了就没法把改动写回归档
        protectedPaths.formUnion(dirtyFolders.values.map { $0.standardizedFileURL.path })
        cacheLock.unlock()

        var removed = 0
        var kept = 0
        for url in contents {
            if protectedPaths.contains(url.standardizedFileURL.path)
                || protectedPaths.contains(where: { $0.hasPrefix(url.standardizedFileURL.path + "/") }) {
                kept += 1
                continue
            }
            try? fm.removeItem(at: url)
            removed += 1
        }
        AppLog.library.info("启动清理解压目录：删除 \(removed) 个，跳过在用 \(kept) 个")

        cacheLock.lock()
        unpackCache.removeAll()
        unpackCacheOrder.removeAll()
        // dirtyFolders 不清：还没成功回写的标记要继续保留（磁盘上也有）
        cacheLock.unlock()
    }


    /// 首次启动（Steam 版和非 Steam 版都做）：把旧用户库里的 .poi 复制进统一主库；
    /// 旧库里如果还有文件夹/zip 主题，就把旧目录作为额外库文件夹保留，避免内容看不到。
    private func migrateLegacyThemesIntoSteamCloudIfNeeded() {
        let key = "SteamCloudLegacyMigrationDone"
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: key) else { return }

        let fm = FileManager.default
        var legacyRoots = [appSupportDirectory.appendingPathComponent("CursorThemes", isDirectory: true)]
        // 旧版本允许改用户库位置；Steam 版第一次迁移时也把它算进来
        if let customPath = UserDefaults.standard.string(forKey: Self.userThemesDirectoryKey),
           !customPath.isEmpty {
            let custom = URL(fileURLWithPath: customPath, isDirectory: true)
            if !legacyRoots.contains(where: { $0.standardizedFileURL.path == custom.standardizedFileURL.path }) {
                legacyRoots.append(custom)
            }
        }
        legacyRoots = legacyRoots.filter { fm.fileExists(atPath: $0.path) }
        guard !legacyRoots.isEmpty else {
            defaults.set(true, forKey: key)
            return
        }

        var allCopied = true
        for legacy in legacyRoots {
            let contents = (try? fm.contentsOfDirectory(at: legacy,
                                                        includingPropertiesForKeys: [.isDirectoryKey],
                                                        options: [.skipsHiddenFiles])) ?? []
            var hasNonPoi = false

            for url in contents {
                let ext = url.pathExtension.lowercased()
                if ext != "poi" {
                    hasNonPoi = true
                    continue
                }
                let destination = steamCloudDirectory.appendingPathComponent(url.lastPathComponent)
                guard !fm.fileExists(atPath: destination.path) else { continue }
                do {
                    try fm.copyItem(at: url, to: destination)
                } catch {
                    allCopied = false
                    AppLog.error(AppLog.library, "迁移主题到 Steam 云目录失败 \(url.lastPathComponent)", error: error)
                }
            }

            if hasNonPoi,
               !additionalThemesDirectories.contains(where: { $0.standardizedFileURL.path == legacy.standardizedFileURL.path }) {
                try? addAdditionalThemesDirectory(legacy)
            }
        }

        if allCopied {
            defaults.set(true, forKey: key)
        }
    }

    /// 清理早期版本写在 /tmp 下且从不回收的 MousePointer_<UUID> 目录
    private func cleanLegacyTemporaryFolders() {
        let fm = FileManager.default
        let tmpRoot = fm.temporaryDirectory
        let contents = (try? fm.contentsOfDirectory(at: tmpRoot, includingPropertiesForKeys: [.contentModificationDateKey], options: [])) ?? []
        for url in contents where url.lastPathComponent.hasPrefix("MousePointer_") {
            try? fm.removeItem(at: url)
        }
    }

    // MARK: - 查询

    /// 列出所有主题名（不含扩展名）
    func listThemes() -> [String] {
        var names = Set<String>()
        for directory in themeDirectories {
            guard let contents = try? FileManager.default.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: nil, options: .skipsHiddenFiles
            ) else { continue }
            for url in contents {
                if url.hasDirectoryPath {
                    names.insert(url.lastPathComponent)
                } else if ["zip", "poi"].contains(url.pathExtension.lowercased()) {
                    names.insert(url.deletingPathExtension().lastPathComponent)
                }
            }
        }
        return names.sorted()
    }

    /// 主题是否存在于库中
    func themeExists(named name: String) -> Bool {
        themeLocation(named: name) != nil
    }

    /// 获取主题的物理路径（用户根优先，再查工坊根）
    func themeURL(named name: String) -> URL {
        let fm = FileManager.default
        for dir in themeDirectories {
            let folderURL = dir.appendingPathComponent(name)
            if fm.fileExists(atPath: folderURL.path) { return folderURL }
            let zipURL = dir.appendingPathComponent("\(name).zip")
            if fm.fileExists(atPath: zipURL.path) { return zipURL }
            let poiURL = dir.appendingPathComponent("\(name).poi")
            if fm.fileExists(atPath: poiURL.path) { return poiURL }
        }
        // 默认返回用户根下的文件夹路径（新建主题时用它）
        return themeFolderURL(named: name)
    }

    /// 获取主题存储格式
    func themeFormat(named name: String) -> ThemeFormat {
        let url = themeURL(named: name)
        if url.hasDirectoryPath || !FileManager.default.fileExists(atPath: url.path) {
            return .folder
        }
        switch url.pathExtension.lowercased() {
        case "zip": return .zip
        case "poi": return .poi
        default: return .folder
        }
    }

    /// 将主题解析为文件夹（zip/poi 自动解压到缓存目录，按修改时间复用）
    func resolveThemeFolder(named name: String) -> URL {
        let url = themeURL(named: name)
        if url.hasDirectoryPath {
            return url
        }

        let modifiedAt = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast

        cacheLock.lock()
        if let cached = unpackCache[name], cached.modifiedAt == modifiedAt,
           FileManager.default.fileExists(atPath: cached.folder.path) {
            touchCacheLocked(name)
            cacheLock.unlock()
            return cached.folder
        }
        cacheLock.unlock()

        // 缓存未命中：解压到新的缓存目录
        let tmpDir = unpackCacheDirectory.appendingPathComponent("\(name)-\(UUID().uuidString)")
        do {
            try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
            try ZipUtils.unzip(file: url, to: tmpDir)
        } catch {
            AppLog.error(AppLog.library, "解压主题失败 \(name)", error: error)
            try? FileManager.default.removeItem(at: tmpDir)
            return tmpDir
        }

        let resolved = Self.unwrapSingleFolderIfNeeded(in: tmpDir)
        // 把解压出来的文件时间对齐到「归档时间 − 2 秒」：
        // 未修改时不会比归档"新"，这样"工作目录较新"才能可靠地表示确实有改动
        // （见 workingFolderIsNewer）。留 2 秒余量是因为时间戳精度不一致
        // （归档读出来是整秒，文件可能带小数），差一点点就会被误判成有改动。
        if modifiedAt != .distantPast {
            Self.alignModificationDates(in: resolved,
                                        to: modifiedAt.addingTimeInterval(-2))
        }

        cacheLock.lock()
        // 同名主题可能被并发解压多次，保留先到的那个并清掉后来的
        if let existing = unpackCache[name], FileManager.default.fileExists(atPath: existing.folder.path) {
            cacheLock.unlock()
            try? FileManager.default.removeItem(at: tmpDir)
            return existing.folder
        }
        unpackCache[name] = UnpackCacheEntry(folder: resolved, modifiedAt: modifiedAt)
        touchCacheLocked(name)
        let evicted = evictOverflowLocked()
        cacheLock.unlock()

        for folder in evicted {
            try? FileManager.default.removeItem(at: folder)
        }
        return resolved
    }

    /// 把目录内所有条目的修改时间设为指定值
    private static func alignModificationDates(in folder: URL, to date: Date) {
        let fileManager = FileManager.default
        guard let enumerator = fileManager.enumerator(
            at: folder,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]) else { return }
        for case let item as URL in enumerator {
            try? fileManager.setAttributes([.modificationDate: date], ofItemAtPath: item.path)
        }
    }

    /// 若压缩包内还套了一层文件夹，返回那一层
    private static func unwrapSingleFolderIfNeeded(in tmpDir: URL) -> URL {
        let tmpContents = (try? FileManager.default.contentsOfDirectory(at: tmpDir, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
        let cursorFiles = tmpContents.filter { ["cur", "ani"].contains($0.pathExtension.lowercased()) }
        let infFiles = tmpContents.filter { $0.pathExtension.lowercased() == "inf" }
        // 根目录已有项目文件（v2 或规范化后的 poi）时，说明内容就在这一层，不能再拆
        let hasProjectFile = tmpContents.contains {
            $0.lastPathComponent == ThemeProject.fileName
        }

        if hasProjectFile { return tmpDir }
        if !cursorFiles.isEmpty || !infFiles.isEmpty {
            return tmpDir
        } else if let singleSubDir = tmpContents.first(where: { $0.hasDirectoryPath }) {
            return singleSubDir
        }
        return tmpDir
    }

    /// 必须在 cacheLock 内调用
    private func touchCacheLocked(_ name: String) {
        unpackCacheOrder.removeAll { $0 == name }
        unpackCacheOrder.append(name)
    }

    /// 必须在 cacheLock 内调用；返回被淘汰的目录。
    /// 正在被编辑器使用的工作目录不参与淘汰，否则会重演"保存失败：文件夹不存在"。
    private func evictOverflowLocked() -> [URL] {
        var evicted: [URL] = []
        var protected: [String] = []
        while unpackCacheOrder.count > maxUnpackCacheCount {
            let oldest = unpackCacheOrder.removeFirst()
            guard let entry = unpackCache.removeValue(forKey: oldest) else { continue }
            if activeWorkingFolders.contains(entry.folder.standardizedFileURL.path) {
                protected.append(oldest)
            } else {
                evicted.append(entry.folder)
            }
        }
        // 受保护的放回队尾，等编辑器关闭后再淘汰
        for name in protected { touchCacheLocked(name) }
        return evicted
    }

    /// 标记某个工作目录正在被编辑器使用；此期间不会被解压缓存回收。
    ///
    /// 背景（曾导致"保存失败：文件夹不存在"）：主题重新打包后缓存会失效，
    /// 若此时直接删掉解压目录，编辑器正在写的文件就会全部失败 ——
    /// 用户看到的是点「完成」时弹出报错。
    func beginUsingWorkingFolder(_ folder: URL) {
        cacheLock.lock()
        activeWorkingFolders.insert(folder.standardizedFileURL.path)
        cacheLock.unlock()
    }

    /// 编辑器关闭后调用，允许回收该工作目录
    func endUsingWorkingFolder(_ folder: URL) {
        cacheLock.lock()
        activeWorkingFolders.remove(folder.standardizedFileURL.path)
        cacheLock.unlock()
    }

    /// 该工作目录是否正在被使用
    private func isWorkingFolderInUse(_ folder: URL) -> Bool {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        return activeWorkingFolders.contains(folder.standardizedFileURL.path)
    }

    /// 丢弃某主题的解压缓存（主题内容被整体替换后调用）。
    ///
    /// 若该目录正被编辑器使用，则**不删除**：只从缓存索引移除并刷新时间戳，
    /// 让它继续可用；等编辑器关闭（`endUsingWorkingFolder`）后由容量回收自然清理。
    func invalidateUnpackCache(named name: String) {
        cacheLock.lock()
        let entry = unpackCache.removeValue(forKey: name)
        unpackCacheOrder.removeAll { $0 == name }
        let inUse = entry.map { activeWorkingFolders.contains($0.folder.standardizedFileURL.path) } ?? false
        if inUse, let entry {
            // 仍在编辑：放回索引并刷到最新，避免被容量淘汰，也避免被下面删掉
            unpackCache[name] = entry
            touchCacheLocked(name)
        }
        cacheLock.unlock()

        guard let entry, !inUse else { return }
        // 只删解压根目录，避免误删主题目录本身
        let root = entry.folder.deletingLastPathComponent()
        if root.path.hasPrefix(unpackCacheDirectory.path) {
            try? FileManager.default.removeItem(at: root)
        }
    }

    // MARK: 重新打包标记

    /// 标记主题工作目录需要重新打包回 zip/poi
    func markThemeNeedsRepack(named name: String, folder: URL) {
        cacheLock.lock()
        dirtyFolders[name] = folder
        let snapshot = dirtyFolders
        cacheLock.unlock()
        persistPendingRepacks(snapshot)
    }

    /// 工作目录里的内容变了：标记需要在关闭窗口时回写归档。
    ///
    /// 编辑器每次写鼠标指针文件都应该调用这里。漏掉会导致 zip/poi 主题的改动
    /// 只停留在解压缓存里，下次启动清理缓存时丢失。
    func markWorkingFolderChanged(named name: String, folder: URL? = nil) {
        markThemeNeedsRepack(named: name, folder: folder ?? resolveThemeFolder(named: name))
    }

    /// 取出并清除重新打包标记
    func consumeRepackRequest(named name: String) -> URL? {
        cacheLock.lock()
        let removed = dirtyFolders.removeValue(forKey: name)
        let snapshot = dirtyFolders
        cacheLock.unlock()
        if removed != nil { persistPendingRepacks(snapshot) }
        return removed
    }

    /// 把待回写标记写到磁盘（空列表时删除文件）
    private func persistPendingRepacks(_ pending: [String: URL]) {
        guard !pending.isEmpty else {
            try? FileManager.default.removeItem(at: pendingRepacksURL)
            return
        }
        let paths = pending.mapValues { $0.path }
        guard let data = try? JSONEncoder().encode(paths) else { return }
        try? data.write(to: pendingRepacksURL, options: .atomic)
    }

    /// 读取上次运行留下的待回写标记
    private func loadPersistedPendingRepacks() -> [String: URL] {
        guard let data = try? Data(contentsOf: pendingRepacksURL),
              let raw = try? JSONDecoder().decode([String: String].self, from: data) else {
            return [:]
        }
        return raw.mapValues { URL(fileURLWithPath: $0) }
    }

    /// 启动时补回上次没来得及写回的 zip/poi 改动。
    ///
    /// 覆盖的场景：编辑中 App 崩溃 / 强退 / 断电 / 关机，
    /// 改动已经写进解压工作目录，但归档还没来得及重新打包。
    private func recoverPendingRepacks() {
        let pending = loadPersistedPendingRepacks()
        guard !pending.isEmpty else { return }
        cacheLock.lock()
        dirtyFolders = pending
        cacheLock.unlock()

        let fm = FileManager.default
        for (name, folder) in pending {
            // 工作目录或归档已经不在：标记作废，避免每次启动都重试
            guard fm.fileExists(atPath: folder.path),
                  fm.fileExists(atPath: resolveThemeFolder(named: name).path),
                  themeFormat(named: name) != .folder else {
                _ = consumeRepackRequest(named: name)
                continue
            }
            do {
                try repackThemeIfNeeded(named: name)
                AppLog.library.info("启动时补回写主题 \(name, privacy: .public) 成功")
            } catch {
                AppLog.error(AppLog.library, "启动时补回写主题失败 \(name)", error: error)
                markThemeNeedsRepack(named: name, folder: folder)
            }
        }
    }

    /// 重新打包 zip/poi 主题；先写临时文件再原子替换，避免打包失败丢原文件。
    ///
    /// 两种触发方式：
    /// 1. 修改标记（正常路径：写盘时标记，关窗时打包）
    /// 2. 工作目录里有文件比归档新（兜底：漏标记或上次打包被中断时也能补上）
    ///
    /// 失败时**保留标记**，让下次关闭窗口还能重试；否则这次的改动会在
    /// 下次启动清理解压目录时彻底丢失。
    func repackThemeIfNeeded(named name: String) throws {
        let format = themeFormat(named: name)
        let targetURL: URL
        switch format {
        case .zip: targetURL = themeZipURL(named: name)
        case .poi: targetURL = themePoiURL(named: name)
        case .folder:
            _ = consumeRepackRequest(named: name)
            return
        }

        let markedFolder = consumeRepackRequest(named: name)
        let folder = markedFolder ?? resolveThemeFolder(named: name)
        guard markedFolder != nil || workingFolderIsNewer(folder, than: targetURL) else { return }

        let tmpURL = targetURL.deletingLastPathComponent()
            .appendingPathComponent("\(targetURL.lastPathComponent).tmp-\(UUID().uuidString)")
        do {
            try ZipUtils.storeContents(folder: folder, to: tmpURL)
            try Self.replaceItem(at: targetURL, with: tmpURL)
            invalidateUnpackCache(named: name)
            AppLog.library.info("已重新打包主题 \(name, privacy: .public)")
        } catch {
            try? FileManager.default.removeItem(at: tmpURL)
            markThemeNeedsRepack(named: name, folder: folder)
            AppLog.error(AppLog.library, "重新打包主题失败 \(name)", error: error)
            throw error
        }
    }

    /// 工作目录里是否有比归档更新的文件。
    /// 解压时会把这些文件的时间对齐到归档时间，所以未修改的目录不会误判为"较新"。
    private func workingFolderIsNewer(_ folder: URL, than archive: URL) -> Bool {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: archive.path),
              let archiveDate = attributes[.modificationDate] as? Date else {
            // 归档不存在：需要生成
            return true
        }
        guard let items = try? FileManager.default.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]) else { return false }
        for item in items {
            guard let date = try? item.resourceValues(
                forKeys: [.contentModificationDateKey]).contentModificationDate else { continue }
            if date > archiveDate { return true }
        }
        return false
    }

    /// 原子替换目标文件（不存在则直接移动）
    static func replaceItem(at targetURL: URL, with tmpURL: URL) throws {
        if FileManager.default.fileExists(atPath: targetURL.path) {
            _ = try FileManager.default.replaceItemAt(targetURL, withItemAt: tmpURL)
        } else {
            try FileManager.default.createDirectory(at: targetURL.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: tmpURL, to: targetURL)
        }
    }

    /// 获取主题在 themes 目录下的文件夹路径（仅文件夹格式）
    func themeFolderURL(named name: String) -> URL {
        themesDirectory.appendingPathComponent(name)
    }

    /// 获取主题的 zip 文件路径
    func themeZipURL(named name: String) -> URL {
        themesDirectory.appendingPathComponent("\(name).zip")
    }

    /// 获取主题的 poi 文件路径
    func themePoiURL(named name: String) -> URL {
        themesDirectory.appendingPathComponent("\(name).poi")
    }

    // MARK: - 项目元数据（MousePointer.json）

    /// 读取主题元数据；不存在时返回以主题名初始化的默认值。
    /// workingFolder 为编辑器已持有的解压目录，传入可保证读取位置与写入/重打包位置一致。
    func loadThemeInfo(named themeName: String, workingFolder: URL? = nil) -> ThemeProject {
        // 编辑器已持有工作目录时直接读文件
        if let workingFolder {
            return loadThemeInfoFromFolder(workingFolder, themeName: themeName)
        }

        // 有未回写的改动时优先读工作目录，否则会读到归档里的旧内容
        if let dirtyFolder = pendingRepackFolder(named: themeName) {
            return loadThemeInfoFromFolder(dirtyFolder, themeName: themeName)
        }

        // 压缩包：只读压缩包里的那一个条目，不解压整个主题
        let themeURL = themeURL(named: themeName)
        if !themeURL.hasDirectoryPath,
           FileManager.default.fileExists(atPath: themeURL.path),
           let data = try? ZipUtils.readEntry(named: ThemeProject.fileName, from: themeURL),
           let info = ThemeProject.decode(from: data) {
            return info
        }

        // 文件夹主题：直接读文件
        if themeURL.hasDirectoryPath, FileManager.default.fileExists(atPath: themeURL.path) {
            return loadThemeInfoFromFolder(themeURL, themeName: themeName)
        }

        return ThemeProject(name: themeName)
    }

    /// 尚未回写到归档的工作目录（写盘后、关窗前）
    private func pendingRepackFolder(named name: String) -> URL? {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        return dirtyFolders[name]
    }

    private func loadThemeInfoFromFolder(_ folder: URL, themeName: String) -> ThemeProject {
        let url = folder.appendingPathComponent(ThemeProject.fileName)
        if let data = try? Data(contentsOf: url), let info = ThemeProject.decode(from: data) {
            return info
        }
        // 兼容旧版存在 Application Support 的主题元数据，读取后迁入主题内
        if let migrated = legacyThemeInfo(named: themeName) {
            saveThemeInfo(migrated, for: themeName, folder: folder)
            return migrated
        }
        return ThemeProject(name: themeName)
    }

    /// 写入主题元数据到主题项目内（zip/poi 会在窗口关闭时重新打包回压缩包）
    func saveThemeInfo(_ info: ThemeProject, for themeName: String) {
        saveThemeInfo(info, for: themeName, folder: resolveThemeFolder(named: themeName))
    }

    /// 写入主题元数据到指定工作目录。
    /// 编辑器必须走这个重载：它已持有解压出来的工作目录，
    /// 再次 resolveThemeFolder 可能得到另一个缓存目录，导致写入位置与重新打包位置不一致。
    func saveThemeInfo(_ info: ThemeProject, for themeName: String, folder: URL) {
        guard let data = info.encoded() else { return }
        let url = folder.appendingPathComponent(ThemeProject.fileName)
        do {
            try data.write(to: url, options: .atomic)
            if themeFormat(named: themeName) != .folder {
                markThemeNeedsRepack(named: themeName, folder: folder)
            }
        } catch {
            AppLog.error(AppLog.library, "保存主题元数据失败 \(themeName)", error: error)
        }
    }

    private func legacyThemeInfo(named themeName: String) -> ThemeProject? {
        let url = legacyMetadataDirectory.appendingPathComponent("\(themeName).json")
        guard let data = try? Data(contentsOf: url) else { return nil }
        struct LegacyThemeInfo: Codable {
            var name: String
            var author: String
            var description: String
            var version: String
        }
        guard let legacy = try? JSONDecoder().decode(LegacyThemeInfo.self, from: data) else { return nil }
        return ThemeProject(name: legacy.name, author: legacy.author,
                            description: legacy.description, version: legacy.version)
    }

    // MARK: - 导入

    /// 同一目录可能有多个安装方案。直接选择 INF 时用选中的方案。
    func importTheme(byInf infURL: URL) throws -> String? {
        try importTheme(from: infURL.deletingLastPathComponent(), selectedInf: infURL.lastPathComponent)
    }

    /// 导入单个或多个 CUR/ANI 文件，保存为 poi 格式
    func importTheme(fromCursorFiles fileURLs: [URL]) throws -> String? {
        guard let firstURL = fileURLs.first else { return nil }

        let baseName = firstURL.deletingLastPathComponent().lastPathComponent
        let themeName = resolveUniqueThemeName(baseName)

        // 临时工作区：raw 存用户原始文件（用于备份），payload 存规范化后的内容
        let workDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MousePointer_import_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: workDir) }
        let rawDir = workDir.appendingPathComponent("raw", isDirectory: true)
        let payload = workDir.appendingPathComponent("payload", isDirectory: true)
        try FileManager.default.createDirectory(at: rawDir, withIntermediateDirectories: true)

        for fileURL in fileURLs {
            let accessing = fileURL.startAccessingSecurityScopedResource()
            let dest = rawDir.appendingPathComponent(fileURL.lastPathComponent)
            try FileManager.default.copyItem(at: fileURL, to: dest)
            if accessing { fileURL.stopAccessingSecurityScopedResource() }
        }
        try FileManager.default.copyItem(at: rawDir, to: payload)
        try attachOriginalZip(ofFolder: rawDir, name: baseName, to: payload)
        try prepareImportedTheme(at: payload, themeName: themeName)
        try convertImportedPayloadToV2(payload, themeName: themeName)
        return try storeProject(payload: payload, themeName: themeName)
    }

    /// 导入鼠标指针文件夹：规范化后转成 poi 项目，
    /// 原始文件夹压成 `original/<文件夹名>.zip` 作为备份（不参与应用）。
    func importTheme(from sourceFolder: URL, format: ThemeFormat = .folder,
                     selectedInf: String? = nil) throws -> String? {
        let accessing = sourceFolder.startAccessingSecurityScopedResource()
        defer { if accessing { sourceFolder.stopAccessingSecurityScopedResource() } }

        let baseName = sourceFolder.lastPathComponent
        let themeName = resolveUniqueThemeName(baseName)

        let staging = FileManager.default.temporaryDirectory
            .appendingPathComponent("MousePointer_import_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: staging) }
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)

        let payload = staging.appendingPathComponent("payload", isDirectory: true)
        try FileManager.default.copyItem(at: sourceFolder, to: payload)
        try attachOriginalZip(ofFolder: sourceFolder, name: baseName, to: payload)
        try prepareImportedTheme(at: payload, themeName: themeName)
        try convertImportedPayloadToV2(payload, themeName: themeName, selectedInf: selectedInf)
        return try storeProject(payload: payload, themeName: themeName)
    }

    /// 导入 zip 压缩包：规范化后转成 poi，原压缩包放进 original/
    func importTheme(fromZip zipURL: URL) throws -> String? {
        try importArchive(at: zipURL, format: .zip)
    }

    /// 导入 poi 文件，直接保存为 poi 格式
    func importTheme(fromPoi poiURL: URL) throws -> String? {
        try importArchive(at: poiURL, format: .poi)
    }

    /// zip / poi 的统一导入流程。
    ///
    /// - `.poi`：直接作为项目保存，不嵌套、不加 original
    /// - `.zip`：解包 → 规范化 → 打包为 poi，原始 zip 放进 `original/` 作为备份
    private func importArchive(at sourceURL: URL, format: ThemeFormat) throws -> String? {
        let accessing = sourceURL.startAccessingSecurityScopedResource()
        defer { if accessing { sourceURL.stopAccessingSecurityScopedResource() } }

        let baseName = sourceURL.deletingPathExtension().lastPathComponent
        let themeName = resolveUniqueThemeName(baseName)

        switch format {
        case .folder:
            return nil
        case .poi:
            let targetURL = themePoiURL(named: themeName)
            let tmpTarget = targetURL.deletingLastPathComponent()
                .appendingPathComponent("\(targetURL.lastPathComponent).tmp-\(UUID().uuidString)")
            do {
                try FileManager.default.copyItem(at: sourceURL, to: tmpTarget)
                try Self.replaceItem(at: targetURL, with: tmpTarget)
            } catch {
                try? FileManager.default.removeItem(at: tmpTarget)
                throw error
            }
            return themeName
        case .zip:
            let tmpDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("MousePointer_import_\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: tmpDir) }
            try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
            try ZipUtils.unzip(file: sourceURL, to: tmpDir)

            let payload = Self.unwrapSingleFolderIfNeeded(in: tmpDir)
            try attachOriginalCopy(of: sourceURL, to: payload)
            try prepareImportedTheme(at: payload, themeName: themeName)
            try convertImportedPayloadToV2(payload, themeName: themeName)
            return try storeProject(payload: payload, themeName: themeName)
        }
    }

    /// 导入内容统一转成 v2 数据源（MousePointer/）。
    ///
    /// 旧的 .cur/.ani 与 install.inf 会被移除；Windows/、Linux/ 派生物在首次收尾时生成。
    private func convertImportedPayloadToV2(_ payload: URL, themeName: String, selectedInf: String? = nil) throws {
        guard !PoiV2Store.isV2Project(folder: payload) else { return }

        _ = try PoiV2Migration.convertLegacySources(in: payload, themeName: themeName, selectedInf: selectedInf)

        // 生成 Windows/、Linux/，让本地项目成为完整版；失败不阻塞导入（首次收尾会补）
        _ = try? PoiV2Finalizer.ensureDerived(folder: payload,
                                              themeName: themeName,
                                              force: true,
                                              markChanged: false)

        // 根目录只保留 .poi 规范内容：
        // MousePointer.json / MousePointer/ / Windows/ / Linux/ / Cover.png / Details.png /
        // README.md / original/
        // 其它来源内容（说明文本、安装图、作者文件等）一律清掉——它们已经在 original/ 备份里。
        let allowedRoot: Set<String> = [
            ThemeProject.fileName,
            PoiV2.dataDirectoryName,
            PoiV2.windowsDirectoryName,
            PoiV2.linuxDirectoryName,
            PoiV2.previewCoverFileName,
            PoiV2.previewOverviewFileName,
            PoiV2.readmeFileName,
            PoiV2.readmeTextFileName,
            PoiV2.originalDirectoryName,
        ]
        let files = (try? FileManager.default.contentsOfDirectory(
            at: payload, includingPropertiesForKeys: nil, options: [])) ?? []
        for url in files where !allowedRoot.contains(url.lastPathComponent) {
            try? FileManager.default.removeItem(at: url)
        }
    }

    // MARK: - 项目打包与原始备份

    /// 把处理好的内容目录打包成 poi，原子落到用户根
    private func storeProject(payload: URL, themeName: String) throws -> String {
        let poiURL = themePoiURL(named: themeName)
        let tmpPoi = poiURL.deletingLastPathComponent()
            .appendingPathComponent("\(poiURL.lastPathComponent).tmp-\(UUID().uuidString)")
        do {
            try ZipUtils.storeContents(folder: payload, to: tmpPoi)
            try Self.replaceItem(at: poiURL, with: tmpPoi)
        } catch {
            try? FileManager.default.removeItem(at: tmpPoi)
            throw error
        }
        return themeName
    }

    /// 原始文件夹 → `original/<名称>.zip`（只作备份，不参与应用与发布）
    private func attachOriginalZip(ofFolder folder: URL, name: String, to payload: URL) throws {
        let originalDir = payload.appendingPathComponent(ThemeProject.originalDirectoryName,
                                                         isDirectory: true)
        try FileManager.default.createDirectory(at: originalDir, withIntermediateDirectories: true)
        let zipName = "\(Self.sanitizedFileStem(name)).zip"
        try ZipUtils.storeContents(folder: folder, to: originalDir.appendingPathComponent(zipName))
    }

    /// 原始压缩包 → `original/<原文件名>`（保留大小写）
    private func attachOriginalCopy(of file: URL, to payload: URL) throws {
        let originalDir = payload.appendingPathComponent(ThemeProject.originalDirectoryName,
                                                         isDirectory: true)
        try FileManager.default.createDirectory(at: originalDir, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: file,
                                         to: originalDir.appendingPathComponent(file.lastPathComponent))
    }

    // MARK: - 统一导入

    /// 批量导入：逐项容错，单项失败不影响其余项目。
    /// `progress` 在每一项开始前回调（已完成数、总数、当前项显示名），用于界面显示进度。
    func importThemes(from urls: [URL],
                      progress: (@Sendable (Int, Int, String) -> Void)? = nil) -> ImportReport {
        var report = ImportReport()

        let infFiles = urls.filter { $0.pathExtension.lowercased() == "inf" }
        let folders = urls.filter { $0.hasDirectoryPath && !infFiles.contains($0) }
        let zipFiles = urls.filter { $0.pathExtension.lowercased() == "zip" }
        let poiFiles = urls.filter { $0.pathExtension.lowercased() == "poi" }
        let cursorFiles = urls.filter { ["cur", "ani"].contains($0.pathExtension.lowercased()) }

        func attempt(_ displayName: String, _ work: () throws -> String?) {
            let done = report.imported.count + report.skipped.count + report.failed.count
            progress?(done, urls.count, displayName)
            do {
                if let name = try work() {
                    report.imported.append(name)
                } else {
                    report.skipped.append(displayName)
                }
            } catch {
                AppLog.error(AppLog.library, "导入失败 \(displayName)", error: error)
                report.failed.append((displayName, error.localizedDescription))
            }
        }

        for infURL in infFiles {
            let folder = infURL.deletingLastPathComponent()
            guard folderContainsCursorFiles(folder) else {
                report.skipped.append(folder.lastPathComponent)
                continue
            }
            attempt(folder.lastPathComponent) { try importTheme(byInf: infURL) }
        }

        for folderURL in folders {
            guard folderContainsCursorFiles(folderURL) else {
                report.skipped.append(folderURL.lastPathComponent)
                continue
            }
            attempt(folderURL.lastPathComponent) { try importTheme(from: folderURL) }
        }

        for zipURL in zipFiles {
            guard zipContainsCursorFiles(zipURL) else {
                report.skipped.append(zipURL.lastPathComponent)
                continue
            }
            attempt(zipURL.lastPathComponent) { try importTheme(fromZip: zipURL) }
        }

        for poiURL in poiFiles {
            guard zipContainsCursorFiles(poiURL) else {
                report.skipped.append(poiURL.lastPathComponent)
                continue
            }
            attempt(poiURL.lastPathComponent) { try importTheme(fromPoi: poiURL) }
        }

        if !cursorFiles.isEmpty {
            let label = cursorFiles.first?.deletingLastPathComponent().lastPathComponent ?? "unknown"
            attempt(label) { try importTheme(fromCursorFiles: cursorFiles) }
        }

        return report
    }

    // MARK: - 加载鼠标指针

    /// 加载主题内全部鼠标指针状态。
    /// 文件按《鼠标指针状态展示指南》的规范顺序排列，未知状态排在最后（按名称）。
    func loadThemeCursors(named themeName: String) -> [CursorDisplayItem] {
        readCursors(in: resolveThemeFolder(named: themeName),
                    forStates: nil,
                    preferredIDOverrides: [:])
    }

    /// 读取指定主题目录里的鼠标指针。
    ///
    /// - Parameters:
    ///   - states: 只读这些规范状态名；传 nil 表示全部。
    ///   - preferredIDOverrides: 文件名 → 期望的 id。编辑器刚添加状态后用它锁定 id，
    ///     避免因为目录里已存在同名文件而拿到 "Normal 2" 之类的后缀。
    ///
    /// 单独提供这个入口是为了让编辑器**增量**读取：
    /// 添加一个状态时只解析那一个文件，不必把整个主题重读一遍
    /// （重读会让列表重建、滚动位置丢失）。
    func readCursors(in folder: URL,
                     forStates states: [String]?,
                     preferredIDOverrides: [String: String] = [:],
                     selectedInf: String? = nil) -> [CursorDisplayItem] {
        // v2：数据源是 MousePointer/*.png + *.json
        if PoiV2Store.isV2Project(folder: folder) {
            var items = PoiV2Store.readStates(folder: folder)
            if let states {
                let wanted = Set(states.map { baseCursorTypeName($0) })
                items = items.filter { wanted.contains(baseCursorTypeName($0.id)) }
            }
            return items
        }

        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
        let cursorFiles = files.filter { ["cur", "ani"].contains($0.pathExtension.lowercased()) }
        let infFiles = files.filter { $0.pathExtension.lowercased() == "inf" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        let infURL = infFiles.first { $0.lastPathComponent == selectedInf }
            ?? infFiles.first { $0.lastPathComponent.lowercased() == "install.inf" }
            ?? infFiles.first
        let infMap = infURL.flatMap { try? parseInfFile($0, includeExtensions: true) } ?? [:]
        let wanted = states.map { Set($0.map(baseCursorTypeName)) }

        // 同一状态有多个来源时优先保留 INF 指定的主文件，再选完整别名，最后选推断结果。
        let entries: [(url: URL, typeName: String, priority: Int)] = cursorFiles.compactMap { fileURL in
            let stem = fileURL.deletingPathExtension().lastPathComponent
            let specified = infMap[normalizeName(fileURL.lastPathComponent)] ?? infMap[normalizeName(stem)]
            let exact = CursorFilenameMatcher.exactState(for: stem)
            let type = specified ?? exact ?? CursorFilenameMatcher.inferredState(for: stem) ?? stem
            if let wanted, !wanted.contains(baseCursorTypeName(type)) { return nil }
            return (fileURL, type, specified != nil ? 0 : (exact != nil ? 1 : 2))
        }

        var seen = Set<String>()
        return entries
            .sorted { lhs, rhs in
                let l = cursorTypeSortIndex(lhs.typeName)
                let r = cursorTypeSortIndex(rhs.typeName)
                if l != r { return l < r }
                if lhs.typeName != rhs.typeName { return lhs.typeName < rhs.typeName }
                if lhs.priority != rhs.priority { return lhs.priority < rhs.priority }
                return lhs.url.lastPathComponent < rhs.url.lastPathComponent
            }
            .compactMap { entry in
                // 调用方对某个文件名指定了期望 id 时以它为准（用于"刚添加的状态"）
                var id = preferredIDOverrides[entry.url.lastPathComponent] ?? entry.typeName
                // 多个文件可能映射到同一类型名：给重复项追加后缀，保证 id 唯一（List selection 依赖）
                if seen.contains(id) {
                    var suffix = 2
                    while seen.contains("\(id) \(suffix)") { suffix += 1 }
                    id = "\(id) \(suffix)"
                }
                seen.insert(id)
                do {
                    let isAni = entry.url.pathExtension.lowercased() == "ani"
                    let parsed = isAni
                        ? try parseAniFile(url: entry.url, name: entry.typeName)
                        : try parseCurFile(url: entry.url, name: entry.typeName)
                    return cursorDisplayItem(from: parsed, sourceURL: entry.url, idOverride: id)
                } catch {
                    AppLog.error(AppLog.library, "解析鼠标指针失败 \(entry.url.lastPathComponent)", error: error)
                    return nil
                }
            }
    }

    /// 主题是否为 v2 格式（仅用户根可写主题才有意义；工坊根同样适用）
    func isV2Theme(named name: String) -> Bool {
        PoiV2Store.isV2Project(folder: resolveThemeFolder(named: name))
    }

    func loadNormalCursor(themeName: String) -> CursorDisplayItem? {
        let folder = resolveThemeFolder(named: themeName)
        // 库页卡片只需要一个预览：只解析 Normal 那个文件，
        // 不把整个主题的所有鼠标指针都解码一遍（大主题下这是主要的加载开销）。
        if let normal = readCursors(in: folder, forStates: ["Normal"]).first {
            return normal
        }
        // 主题里没有 Normal：回退到整主题读取，取第一个作为预览
        return readCursors(in: folder, forStates: nil).first
    }

    // MARK: - 工坊自定义主图（存在主题目录内，随 .poi 一起走）

    /// 提交草稿时才写入封面。元数据提交之前保留原件，取消或保存失败均可继续使用旧图。
    func saveProjectDraft(_ draft: ThemeProject, for name: String, folder: URL,
                          posterChanged: Bool, posterURL: URL?) throws -> ThemeProject {
        var info = draft
        let previous = info.workshop?.customPosterFile
        var staged: URL?
        if posterChanged {
            if let posterURL {
                let ext = posterURL.pathExtension.isEmpty ? "png" : posterURL.pathExtension.lowercased()
                let file = "workshop-poster.\(UUID().uuidString).\(ext)"
                let destination = folder.appendingPathComponent(file)
                try Data(contentsOf: posterURL).write(to: destination, options: .atomic)
                staged = destination
                var workshop = info.workshop ?? WorkshopInfo()
                workshop.customPosterFile = file
                info.workshop = workshop
            } else {
                info.workshop?.customPosterFile = nil
            }
        }
        do {
            guard let data = info.encoded() else { throw PoiV2Error.invalidStateMetadata(name) }
            try data.write(to: PoiV2Paths.projectFile(in: folder), options: .atomic)
        } catch {
            if let staged { try? FileManager.default.removeItem(at: staged) }
            throw error
        }
        if posterChanged, let previous, previous.hasPrefix("workshop-poster."),
           ThemeContentStore.isValidStateName(previous) {
            let old = folder.appendingPathComponent(previous)
            if (try? old.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
                try? FileManager.default.removeItem(at: old)
            }
        }
        if themeFormat(named: name) != .folder { markThemeNeedsRepack(named: name, folder: folder) }
        return info
    }

    static func workshopPosterURL(info: ThemeProject, folder: URL) -> URL? {
        guard let file = info.workshop?.customPosterFile, ThemeContentStore.isValidStateName(file) else { return nil }
        let url = folder.appendingPathComponent(file)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    // MARK: - 创意工坊导入

    /// 本地主题名前缀：用来一眼区分"来自创意工坊"与"自己导入的"
    static let workshopNamePrefix = "工坊 · "

    /// 文件/文件夹名清洗：去掉路径分隔符与控制字符，压缩空白，限长
    static func sanitizedFileStem(_ raw: String, limit: Int = 60) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let illegal = CharacterSet(charactersIn: "/:\\\n\r\t")
        text = text.components(separatedBy: illegal).joined(separator: "-")
        text = text.replacingOccurrences(of: "  ", with: " ")
        while text.hasPrefix(".") { text.removeFirst() }
        while text.hasSuffix(".") || text.hasSuffix(" ") { text.removeLast() }
        if text.count > limit { text = String(text.prefix(limit)).trimmingCharacters(in: .whitespaces) }
        return text
    }

    /// 工坊作品在工坊根里的文件夹名：`标题-作者-<作品ID>`
    /// 缺作者时用 `标题-<ID>`，连标题都没有时退回 `工坊-<ID>`。
    static func workshopThemeName(title: String?, author: String?, publishedFileID: UInt64) -> String {
        let t = sanitizedFileStem(title ?? "")
        let a = sanitizedFileStem(author ?? "")
        let id = String(publishedFileID)
        if !t.isEmpty, !a.isEmpty { return "\(t)-\(a)-\(id)" }
        if !t.isEmpty { return "\(t)-\(id)" }
        return "工坊-\(id)"
    }

    /// 把已下载的创意工坊作品导入为本地鼠标指针项目。
    ///
    /// 命名规则（依据《Steam 创意工坊指南》）：
    /// - 对外可读的名字是 `<标题>-<作者>`，用于生成 `pointer.poi` 等分享产物的文件名
    /// - **本地身份用作品 ID 定位**，因为作者改名或改标题后，靠名字就找不到原来那条了，
    ///   更新与退订都会失效
    ///
    /// - Returns: 导入后的本地主题名
    @discardableResult
    func importWorkshopItem(publishedFileID: UInt64,
                            title: String,
                            ownerSteamID: UInt64,
                            authorName: String?,
                            contentURL: URL) throws -> String {

        // 1. 已经导入过就返回原名，不重复导入
        if let existing = existingWorkshopThemeName(publishedFileID: publishedFileID) {
            return existing
        }

        let fm = FileManager.default
        let source = fm.temporaryDirectory
            .appendingPathComponent("MousePointer_ws_import_\(UUID().uuidString)")
        try fm.createDirectory(at: source, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: source) }

        // 2. 作品内容固定是 pointer.poi，解压出鼠标指针文件
        try ZipUtils.unzip(file: contentURL, to: source)
        let inner = Self.unwrapSingleFolderIfNeeded(in: source)

        // 3. 命名
        let displayTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let author = (authorName?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
        // 稳定索引：作品 ID 保证同一作品永远落到同一个本地主题
        let baseName = Self.workshopThemeName(title: displayTitle, author: author, publishedFileID: publishedFileID)
        let themeName = resolveUniqueThemeName(baseName)

        // 工坊作品固定落在工坊根，不跟随用户库位置
        let destFolder = workshopThemesDirectory.appendingPathComponent(themeName)
        try fm.copyItem(at: inner, to: destFolder)

        // 4. 依据《鼠标指针导入指南》：工坊内容也必须走普通导入流程，缺 install.inf 要补上
        //    （作者上传时理应已带，但不能假定；缺了会导致应用到系统时找不到映射）
        try prepareImportedTheme(at: destFolder, themeName: themeName)

        // 5. 记录工坊信息（标题与作者名用于展示与文件名，作品 ID 用于定位）
        var info = loadThemeInfo(named: themeName, workingFolder: destFolder)
        info.name = themeName
        if info.author.isEmpty, let author { info.author = author }
        if info.description.isEmpty { info.description = displayTitle }
        info.recordWorkshopImport(publishedFileId: String(publishedFileID),
                                  ownerSteamId: String(ownerSteamID),
                                  title: displayTitle.isEmpty ? nil : displayTitle,
                                  authorName: author)
        saveThemeInfo(info, for: themeName, folder: destFolder)
        invalidateUnpackCache(named: themeName)

        AppLog.library.info("已导入创意工坊作品 \(publishedFileID, privacy: .public) → \(themeName, privacy: .public)")
        return themeName
    }

    /// 某个工坊作品是否已导入过；返回本地主题名。
    ///
    /// 直接按命名规则推导，**不遍历全库** ——
    /// `loadThemeInfo` 对 zip/poi 主题会触发解压，库大时逐个扫描非常慢。
    /// 命名规则见 `importWorkshopItem`：本地名固定为「工坊 · <作品ID>」+ 可选序号。
    func existingWorkshopThemeName(publishedFileID: UInt64) -> String? {
        let target = String(publishedFileID)
        // 先按元数据找：目录名可能随线上标题变化，不能靠名字前缀
        for name in listThemes() where isWorkshopTheme(named: name) {
            if loadThemeInfo(named: name).workshop?.publishedFileId == target {
                return name
            }
        }
        // 兼容旧版本用「工坊 · <ID>」命名的主题
        let legacy = Self.workshopNamePrefix + target
        if themeExists(named: legacy) { return legacy }
        for suffix in 2...9 {
            let candidate = "\(legacy) \(suffix)"
            if themeExists(named: candidate) { return candidate }
        }
        return nil
    }

    /// 查本地库里某个线上作品记录的「最近发布版本」。
    /// 用于发布表单「更新已有作品」时判断线上版本（Steam 本身不保存应用版本号）。
    func publishedVersion(forPublishedFileID id: UInt64) -> String? {
        let target = String(id)
        var versions: [String] = []
        for name in listThemes() {
            let info = loadThemeInfo(named: name)
            guard info.workshop?.publishedFileId == target,
                  let version = info.workshop?.lastPublishedVersion,
                  !version.isEmpty else { continue }
            versions.append(version)
        }
        return versions.max { AppVersion.compare($0, $1) < 0 }
    }

    /// 用最新的线上信息同步工坊主题：更新元数据，并让目录名跟随「标题-作者-作品ID」。
    /// - Returns: 同步后的主题名；没有本地副本时返回 nil。
    @discardableResult
    func syncWorkshopTheme(publishedFileID: UInt64,
                           title: String,
                           authorName: String?,
                           remoteUpdatedAt: String? = nil) -> String? {
        guard let currentName = existingWorkshopThemeName(publishedFileID: publishedFileID) else {
            return nil
        }
        guard var workshop = loadThemeInfo(named: currentName).workshop, workshop.isPublished else {
            return nil
        }

        let oldTitle = workshop.title
        let oldAuthor = workshop.authorName

        var info = loadThemeInfo(named: currentName)
        if !title.isEmpty { workshop.title = title }
        if let authorName, !authorName.isEmpty { workshop.authorName = authorName }
        if let remoteUpdatedAt { workshop.remoteUpdatedAt = remoteUpdatedAt }
        info.workshop = workshop
        if info.authorMode == .steam, let authorName, !authorName.isEmpty {
            info.author = authorName
        }
        let metaChanged = oldTitle != workshop.title || oldAuthor != workshop.authorName
        if metaChanged || remoteUpdatedAt != nil {
            saveThemeInfo(info, for: currentName)
        }

        // 目录名：只在工坊根、文件夹格式时改名
        guard isWorkshopTheme(named: currentName), themeFormat(named: currentName) == .folder else {
            return currentName
        }
        let target = Self.workshopThemeName(title: workshop.title,
                                            author: workshop.authorName,
                                            publishedFileID: publishedFileID)
        guard target != currentName else { return currentName }
        guard !themeExists(named: target) else { return currentName }

        let sourceFolder = workshopThemesDirectory.appendingPathComponent(currentName)
        let targetFolder = workshopThemesDirectory.appendingPathComponent(target)
        cacheLock.lock()
        let isInUse = activeWorkingFolders.contains(sourceFolder.standardizedFileURL.path)
        cacheLock.unlock()
        guard !isInUse else { return currentName }

        do {
            try FileManager.default.moveItem(at: sourceFolder, to: targetFolder)
        } catch {
            AppLog.error(AppLog.library, "工坊主题自动改名失败 \(currentName) → \(target)", error: error)
            return currentName
        }

        var moved = loadThemeInfo(named: target)
        moved.name = target
        saveThemeInfo(moved, for: target)

        if SystemCursorInstaller.appliedThemeName == currentName {
            SystemCursorInstaller.appliedThemeName = target
        }
        ThemeRecencyStore.shared.rename(from: currentName, to: target)
        NotificationCenter.default.post(name: .themeDidRename,
                                        object: nil,
                                        userInfo: ["old": currentName, "new": target])
        NotificationCenter.default.post(name: .themeContentDidChange,
                                        object: nil,
                                        userInfo: ["themeName": target])
        AppLog.library.info("工坊主题已改名 \(currentName, privacy: .public) → \(target, privacy: .public)")
        return target
    }

    /// 展示用的「<标题>-<作者>」；没有工坊信息时退回主题名
    func workshopDisplayName(forTheme themeName: String) -> String {
        guard let workshop = loadThemeInfo(named: themeName).workshop, workshop.isPublished else {
            return themeName
        }
        return workshop.identityName
    }

    /// 删除某工坊作品对应的本地主题（取消订阅时用）
    func removeWorkshopTheme(publishedFileID: UInt64) throws -> Bool {
        guard let name = existingWorkshopThemeName(publishedFileID: publishedFileID) else { return false }
        try deleteTheme(named: name)
        return true
    }

    // MARK: - 重命名 / 复制 / 删除

    /// 重命名主题（保持原存储格式，元数据与最近使用记录一并迁移）
    func renameTheme(named oldName: String, to newName: String) throws {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains("/"), !trimmed.hasPrefix(".") else {
            throw MousePointerError.invalidThemeName
        }
        guard trimmed != oldName else { return }
        guard !themeExists(named: trimmed) else {
            throw MousePointerError.nameAlreadyExists(trimmed)
        }
        if isWorkshopTheme(named: oldName) {
            throw MousePointerError.themeReadOnly(oldName)
        }

        // 先把尚未打回归档的改动落盘，否则改名/复制会丢掉元数据
        try? repackThemeIfNeeded(named: oldName)

        let sourceURL = themeURL(named: oldName)
        guard FileManager.default.fileExists(atPath: sourceURL.path) else {
            throw MousePointerError.themeNotFound(oldName)
        }

        let ext = sourceURL.pathExtension
        // 原地重命名：额外文件夹里的主题仍然留在原来的文件夹里
        let destDirectory = sourceURL.deletingLastPathComponent()
        let destURL = ext.isEmpty
            ? destDirectory.appendingPathComponent(trimmed, isDirectory: true)
            : destDirectory.appendingPathComponent("\(trimmed).\(ext)")

        try FileManager.default.moveItem(at: sourceURL, to: destURL)

        // 项目名同步到主题内的 MousePointer.json
        var info = loadThemeInfo(named: trimmed)
        info.name = trimmed
        saveThemeInfo(info, for: trimmed)

        ThemeRecencyStore.shared.rename(from: oldName, to: trimmed)

        cacheLock.lock()
        unpackCache.removeValue(forKey: oldName)
        unpackCacheOrder.removeAll { $0 == oldName }
        cacheLock.unlock()
    }

    /// 复制主题为新项目（新项目带独立元数据，不与原主题共享）
    func duplicateTheme(named sourceName: String) throws -> String {
        // 先落盘未回写的改动，保证副本内容是最新的
        try? repackThemeIfNeeded(named: sourceName)

        let sourceURL = themeURL(named: sourceName)
        guard FileManager.default.fileExists(atPath: sourceURL.path) else {
            throw MousePointerError.themeNotFound(sourceName)
        }

        let copySuffix = L("副本")
        let suggestions = ["\(sourceName) \(copySuffix)", "\(sourceName) \(copySuffix) 2", "\(sourceName) \(copySuffix) 3"]
        var newName = suggestions.first ?? "\(sourceName) \(copySuffix)"
        var index = 4
        while themeExists(named: newName) {
            newName = "\(sourceName) \(copySuffix) \(index)"
            index += 1
        }

        let ext = sourceURL.pathExtension
        let destURL = ext.isEmpty
            ? themeFolderURL(named: newName)
            : themesDirectory.appendingPathComponent("\(newName).\(ext)")
        try FileManager.default.copyItem(at: sourceURL, to: destURL)

        // 复制后更新项目内元数据的名称，并**清掉工坊关联**：
        // 副本是一份新的本地主题，不应继续指向原作者的作品。
        var info = loadThemeInfo(named: newName)
        info.name = newName
        info.workshop = nil
        saveThemeInfo(info, for: newName)
        // 压缩主题的元数据先写在解压目录里；复制是一个完整操作，
        // 必须立刻写回归档，否则库页仍会读到旧名称。
        try? repackThemeIfNeeded(named: newName)

        return newName
    }

    func deleteTheme(named name: String) throws {
        let url = themeURL(named: name)
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
        invalidateUnpackCache(named: name)
        ThemeRecencyStore.shared.remove(name)
    }

    // MARK: - Finder

    /// 在 Finder 中打开主题目录（UI 操作，需在主线程）
    @MainActor
    func openThemesDirectory() {
        NSWorkspace.shared.activateFileViewerSelecting([themesDirectory])
    }

    // MARK: - 内部

    private func resolveUniqueThemeName(_ baseName: String) -> String {
        let fm = FileManager.default
        func exists(_ name: String) -> Bool {
            for directory in themeDirectories {
                if fm.fileExists(atPath: directory.appendingPathComponent(name, isDirectory: true).path) { return true }
                if fm.fileExists(atPath: directory.appendingPathComponent("\(name).zip").path) { return true }
                if fm.fileExists(atPath: directory.appendingPathComponent("\(name).poi").path) { return true }
            }
            return false
        }

        guard exists(baseName) else { return baseName }

        var index = 2
        while true {
            let candidate = "\(baseName) \(index)"
            if !exists(candidate) { return candidate }
            index += 1
        }
    }

    /// 检查文件夹内是否含有 CUR/ANI 鼠标指针文件
    private func folderContainsCursorFiles(_ folder: URL) -> Bool {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
        return files.contains { ["cur", "ani"].contains($0.pathExtension.lowercased()) }
    }

    /// 检查 zip/poi 压缩包内是否含有 CUR/ANI 鼠标指针文件
    private func zipContainsCursorFiles(_ zipURL: URL) -> Bool {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("MousePointer_probe_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        guard (try? FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)) != nil,
              (try? ZipUtils.unzip(file: zipURL, to: tmpDir)) != nil else { return false }

        return folderOrSubfolderContainsCursorFiles(tmpDir)
    }

    /// 递归检查文件夹及其子文件夹是否含有 CUR/ANI（适配 zip 内包文件夹的情况）
    private func folderOrSubfolderContainsCursorFiles(_ folder: URL) -> Bool {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
        for file in files {
            if ["cur", "ani"].contains(file.pathExtension.lowercased()) { return true }
            if file.hasDirectoryPath, folderOrSubfolderContainsCursorFiles(file) { return true }
        }
        return false
    }

    private func prepareImportedTheme(at destFolder: URL, themeName: String) throws {
        let destFiles = (try? FileManager.default.contentsOfDirectory(at: destFolder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
        let hasInfFile = destFiles.contains { $0.pathExtension.lowercased() == "inf" }

        if !hasInfFile {
            try generateInfForFolder(at: destFolder, themeName: themeName)
        }
    }

    private func generateInfForFolder(at folder: URL, themeName: String) throws {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
        let cursorFilenames = Set(files.filter { ["cur", "ani"].contains($0.pathExtension.lowercased()) }.map { $0.lastPathComponent })
        if !cursorFilenames.isEmpty {
            try generateInf(cursors: cursorFilenames, schemeName: themeName, outputDir: folder)
        }
    }
}

// MARK: - ParsedCursor → CursorDisplayItem

nonisolated private func cursorDisplayItem(from parsed: ParsedCursor, sourceURL: URL? = nil, idOverride: String? = nil) -> CursorDisplayItem {
    let frames = splitFrames(from: parsed.image, frameCount: parsed.frameCount)
    return CursorDisplayItem(
        id: idOverride ?? parsed.name,
        name: cursorDisplayName(for: parsed.name),
        frames: frames,
        frameCount: parsed.frameCount,
        frameDurationMs: parsed.frameDurationMs,
        fps: parsed.fps,
        cursorSize: parsed.cursorSize,
        hotspotX: parsed.hotspotX,
        hotspotY: parsed.hotspotY,
        isAnimated: parsed.isAnimated,
        image: parsed.image,
        sourceURL: sourceURL,
        frameDelaysMs: parsed.frameDelaysMs
    )
}
