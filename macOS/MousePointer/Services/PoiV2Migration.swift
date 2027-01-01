//
//  PoiV2Migration.swift
//  MousePointer
//
//  v1（根目录放 .cur/.ani）→ v2（MousePointer/ 数据源）升级。
//
//  触发时机：编辑器打开旧主题时；旧 .poi/.zip/文件夹首次被编辑前。
//  升级只负责数据源与根元数据；Windows/、Linux/ 派生物由收尾流程生成
//  （见 PoiV2Finalizer），升级后会标记主题需要回写。
//

import Foundation
import os

nonisolated enum PoiV2Migration {

    struct Result {
        /// 是否真的做了升级
        let upgraded: Bool
        /// 升级后读到的状态数
        let stateCount: Int
    }

    /// 若目录不是 v2，把旧的 CUR/ANI 内容升级为 v2。
    /// - Returns: 升级结果（已是 v2 时 upgraded = false）
    @discardableResult
    static func upgradeIfNeeded(folder: URL, themeName: String) throws -> Result {
        if PoiV2Store.isV2Project(folder: folder) {
            return Result(upgraded: false, stateCount: PoiV2Store.stateNames(folder: folder).count)
        }

        let count = try convertLegacySources(in: folder, themeName: themeName)
        CursorLibraryService.shared.markWorkingFolderChanged(named: themeName, folder: folder)

        AppLog.library.info("已升级主题为 v2：\(themeName, privacy: .public)（\(count) 个状态）")
        return Result(upgraded: true, stateCount: count)
    }

    /// 先在独立目录中完成转换。半成品不能让下次打开误判为已经升级。
    static func convertLegacySources(in folder: URL, themeName: String, selectedInf: String? = nil) throws -> Int {
        let fm = FileManager.default
        let files = try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isRegularFileKey], options: .skipsHiddenFiles)
            .filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
        let sources = files.filter { ["cur", "ani"].contains($0.pathExtension.lowercased()) }
        let items = CursorLibraryService.shared.readCursors(in: folder, forStates: nil, selectedInf: selectedInf)
        let decoded = Set(items.compactMap { $0.sourceURL?.lastPathComponent })
        if let missing = sources.first(where: { !decoded.contains($0.lastPathComponent) }) {
            throw PoiV2Error.invalidStateMetadata(missing.lastPathComponent)
        }

        let staging = folder.appendingPathComponent(".migration-" + UUID().uuidString)
        try fm.createDirectory(at: staging, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: staging) }
        let stagedData = PoiV2Paths.dataDirectory(in: staging)
        try fm.createDirectory(at: stagedData, withIntermediateDirectories: false)
        for item in items {
            try PoiV2Store.writeState(item, folder: staging)
        }
        var info = CursorLibraryService.shared.loadThemeInfo(named: themeName, workingFolder: folder)
        info.schemaVersion = PoiV2.schemaVersion
        info.states = PoiV2Store.stateNames(folder: staging)
        info.derived = nil
        guard info.states.count == items.count, let data = info.encoded() else {
            throw PoiV2Error.invalidStateMetadata(themeName)
        }
        let target = PoiV2Paths.dataDirectory(in: folder)
        try fm.moveItem(at: stagedData, to: target)
        do {
            try data.write(to: PoiV2Paths.projectFile(in: folder), options: .atomic)
        } catch {
            try? fm.removeItem(at: target)
            throw error
        }
        for url in sources + files.filter({ $0.pathExtension.lowercased() == "inf" }) {
            try? fm.removeItem(at: url)
        }
        return items.count
    }
}
