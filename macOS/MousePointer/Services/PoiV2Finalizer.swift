//
//  PoiV2Finalizer.swift
//  MousePointer
//
//  收尾流程：把 MousePointer/ 数据源生成为 Windows/ 与 Linux/ 派生物，
//  并更新根 MousePointer.json 的 derived 段与 README。
//
//  触发时机：点「完成」、关窗、App 退出、导出前、发布前。
//  只有数据源哈希变化（或转换器版本变化）时才重建，避免无谓开销。
//

import Foundation
import os

nonisolated enum PoiV2Finalizer {

    struct Result {
        let regenerated: Bool
        let windowsBytes: Int
        let linuxBytes: Int
    }

    private static func usageTemplateContext(themeName: String, project: ThemeProject) -> UsageTemplateContext {
        UsageTemplateContext(
            themeName: themeName,
            author: project.displayAuthor,
            description: project.description,
            version: project.version,
            tags: project.tags,
            authorURL: project.authorURL,
            projectURL: project.projectURL,
            workshopURL: project.workshop?.workshopURL ?? "",
            licenseTitle: project.license.title,
            licenseURL: project.license.url?.absoluteString ?? ""
        )
    }

    /// 独立 Windows 导出直接读取项目帧，避免复制精简档位或改写项目。
    static func exportWindows(folder: URL, themeName: String, to destination: URL) throws {
        let states = PoiV2Store.readStates(folder: folder)
        guard !states.isEmpty else { throw MousePointerError.noCursorFiles(themeName) }
        guard states.count == PoiV2Store.stateMetadataFiles(folder: folder).count else {
            throw PoiV2Error.invalidStateMetadata(themeName)
        }
        let project = loadProject(folder: folder, fallbackName: themeName)
        try WindowsCursorThemeExporter.export(states: states, themeName: themeName, to: destination,
                                               sizes: WindowsCursorThemeExporter.standaloneSizes,
                                               includeNumberedVariants: true,
                                               context: usageTemplateContext(themeName: themeName, project: project))
    }

    /// 确保派生物是最新的。
    /// - Parameters:
    ///   - folder: 主题工作目录（已解压的 v2 项目）
    ///   - themeName: 主题名（用于 install.inf / index.theme / README）
    ///   - force: 强制重建
    ///   - markChanged: 是否标记主题需要回写归档（导入临时目录传 false）
    @discardableResult
    static func ensureDerived(folder: URL,
                              themeName: String,
                              force: Bool = false,
                              markChanged: Bool = true) throws -> Result {
        guard PoiV2Store.isV2Project(folder: folder) else {
            throw PoiV2Error.notAV2Project
        }

        let states = PoiV2Store.readStates(folder: folder)
        guard states.count == PoiV2Store.stateMetadataFiles(folder: folder).count else {
            throw PoiV2Error.invalidStateMetadata(themeName)
        }
        let stateNames = states.map(\.id)
        let sourceHash = try PoiV2Store.derivationHash(folder: folder)
        var project = loadProject(folder: folder, fallbackName: themeName)

        let windowsURL = PoiV2Paths.windowsDirectory(in: folder)
        let linuxURL = PoiV2Paths.linuxDirectory(in: folder)
        let fm = FileManager.default

        let usageContext = usageTemplateContext(themeName: themeName, project: project)

        let previewsCover = PoiV2Paths.previewCoverFile(in: folder)
        let previewsOverview = PoiV2Paths.previewOverviewFile(in: folder)
        let previewsFresh = states.isEmpty
            ? true
            : (fm.fileExists(atPath: previewsCover.path)
               && fm.fileExists(atPath: previewsOverview.path)
               && project.derived?.previewsGeneratedAt != nil)
        let isUpToDate = !force
            && project.derived?.sourceHash == sourceHash
            && project.derived?.converterVersion == PoiV2.converterVersion
            && fm.fileExists(atPath: windowsURL.path)
            && fm.fileExists(atPath: linuxURL.path)
            && fm.fileExists(atPath: PoiV2Paths.readmeFile(in: folder).path)
            && previewsFresh
        if isUpToDate {
            return Result(regenerated: false,
                          windowsBytes: directorySize(windowsURL),
                          linuxBytes: directorySize(linuxURL))
        }

        let tempRoot = fm.temporaryDirectory
            .appendingPathComponent("MousePointer_derived_\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempRoot) }
        try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)

        var windowsBytes = 0
        var linuxBytes = 0
        let windowsTemp = tempRoot.appendingPathComponent(PoiV2.windowsDirectoryName, isDirectory: true)
        let linuxTemp = tempRoot.appendingPathComponent(PoiV2.linuxDirectoryName, isDirectory: true)

        if states.isEmpty {
            // 空项目也保留目录结构与说明，等用户添加状态后重新生成
            try fm.createDirectory(at: windowsTemp, withIntermediateDirectories: true)
            try fm.createDirectory(at: linuxTemp, withIntermediateDirectories: true)
            try UsageTemplateStore.shared.windowsReadme(context: usageContext)
                .write(to: windowsTemp.appendingPathComponent("README.txt"),
                       atomically: true, encoding: .utf8)
            try PoiV2Readme.linuxInstallShell(themeDirectoryName: PoiV2Readme.sanitizedThemeDirectoryName(themeName))
                .write(to: linuxTemp.appendingPathComponent("install.sh"),
                       atomically: true, encoding: .utf8)
            try UsageTemplateStore.shared.linuxInstructions(context: usageContext)
                .write(to: linuxTemp.appendingPathComponent("安装说明.txt"),
                       atomically: true, encoding: .utf8)
        } else {
            let windowsSummary = try WindowsCursorThemeExporter.export(states: states,
                                                                       themeName: themeName,
                                                                       to: windowsTemp,
                                                                       context: usageContext)
            let linuxSummary = try LinuxCursorExporter.export(states: states,
                                                              themeName: themeName,
                                                              to: linuxTemp,
                                                              context: usageContext)
            windowsBytes = windowsSummary.totalBytes
            linuxBytes = linuxSummary.totalBytes
        }

        // 工坊预览图（有背景的封面 + 详情总览）放在项目根目录，解压后一眼可见；
        // 上传工坊时仍走预览图上传通道，不把它们塞进 pointer.poi。
        let tempCover = tempRoot.appendingPathComponent(PoiV2.previewCoverFileName)
        let tempOverview = tempRoot.appendingPathComponent(PoiV2.previewOverviewFileName)
        var previewsGeneratedAt: String?
        if !states.isEmpty {
            let generated = try generatePreviewImages(states: states,
                                                      project: project,
                                                      folder: folder,
                                                      coverURL: tempCover,
                                                      overviewURL: tempOverview)
            if generated {
                previewsGeneratedAt = ISO8601DateFormatter().string(from: Date())
            }
        }

        // 原子替换派生物目录
        try replaceDirectory(at: windowsURL, with: windowsTemp)
        try replaceDirectory(at: linuxURL, with: linuxTemp)
        // 旧结构的残留：Previews/ 目录与中文名预览图
        try? fm.removeItem(at: folder.appendingPathComponent("Previews", isDirectory: true))
        try? fm.removeItem(at: folder.appendingPathComponent("封面.png"))
        try? fm.removeItem(at: folder.appendingPathComponent("详情图.png"))
        if previewsGeneratedAt != nil {
            try replaceFile(at: previewsCover, with: tempCover)
            try replaceFile(at: previewsOverview, with: tempOverview)
        } else {
            try? fm.removeItem(at: previewsCover)
            try? fm.removeItem(at: previewsOverview)
        }

        // 根 README：.md 保留 Markdown，.txt 为去符号的纯文本（方便没装 Markdown 阅读器的人）
        let readmeMarkdown = UsageTemplateStore.shared.rootReadme(context: usageContext)
        try readmeMarkdown.write(to: PoiV2Paths.readmeFile(in: folder), atomically: true, encoding: .utf8)
        try PlainTextRenderer.plainText(from: readmeMarkdown)
            .write(to: folder.appendingPathComponent(PoiV2.readmeTextFileName),
                   atomically: true, encoding: .utf8)

        // 更新根元数据
        project.schemaVersion = PoiV2.schemaVersion
        project.states = stateNames
        project.derived = PoiV2Derived(
            sourceHash: sourceHash,
            converterVersion: PoiV2.converterVersion,
            generatedAt: ISO8601DateFormatter().string(from: Date()),
            windows: PoiV2DerivedTarget(sizes: WindowsCursorThemeExporter.defaultSizes,
                                        generatedAt: ISO8601DateFormatter().string(from: Date())),
            linux: PoiV2DerivedTarget(sizes: LinuxCursorExporter.nominalSizes,
                                      generatedAt: ISO8601DateFormatter().string(from: Date())),
            previewsGeneratedAt: previewsGeneratedAt,
            fingerprintVersion: PoiV2.derivationFingerprintVersion
        )
        try writeProject(project, folder: folder)

        if markChanged {
            CursorLibraryService.shared.markWorkingFolderChanged(named: themeName, folder: folder)
        }
        AppLog.library.info("已重建派生物：\(themeName, privacy: .public)（\(stateNames.count) 个状态）")
        return Result(regenerated: true, windowsBytes: windowsBytes, linuxBytes: linuxBytes)
    }

    // MARK: - 私有

    /// 生成有背景的工坊预览图：封面（用户自选优先，否则自动排版）+ 详情总览。
    /// - Returns: 两张图是否都成功写出
    @discardableResult
    private static func generatePreviewImages(states: [CursorDisplayItem],
                                              project: ThemeProject,
                                              folder: URL,
                                              coverURL: URL,
                                              overviewURL: URL) throws -> Bool {
        // 封面：用户自选优先；压缩到 Steam 允许的大小
        if let coverFile = project.workshop?.customPosterFile,
           ThemeContentStore.isValidStateName(coverFile),
           let data = SteamWorkshopPublisher.compressPreviewImage(
               at: folder.appendingPathComponent(coverFile)) {
            try data.write(to: coverURL, options: .atomic)
        } else if let poster = SteamWorkshopPublisher.makePosterImage(
            from: states, opaque: true, background: project.posterBackground) {
            try PoiV2ImageCodec.writePNG(poster, to: coverURL)
        }

        if let overview = SteamWorkshopPublisher.makeOverviewImage(
            from: states, opaque: true, background: project.posterBackground) {
            try PoiV2ImageCodec.writePNG(overview, to: overviewURL)
        }

        return FileManager.default.fileExists(atPath: coverURL.path)
            && FileManager.default.fileExists(atPath: overviewURL.path)
    }

    /// 单文件原子替换
    private static func replaceFile(at target: URL, with staged: URL) throws {
        let fm = FileManager.default
        let backup = target.deletingLastPathComponent()
            .appendingPathComponent(".\(target.lastPathComponent).old-\(UUID().uuidString)")
        if fm.fileExists(atPath: target.path) {
            try fm.moveItem(at: target, to: backup)
        }
        do {
            try fm.moveItem(at: staged, to: target)
            if fm.fileExists(atPath: backup.path) { try? fm.removeItem(at: backup) }
        } catch {
            if fm.fileExists(atPath: backup.path), !fm.fileExists(atPath: target.path) {
                try? fm.moveItem(at: backup, to: target)
            }
            throw error
        }
    }

    private static func loadProject(folder: URL, fallbackName: String) -> ThemeProject {
        if let data = try? Data(contentsOf: PoiV2Paths.projectFile(in: folder)),
           let project = ThemeProject.decode(from: data) {
            return project
        }
        return ThemeProject(name: fallbackName, schemaVersion: PoiV2.schemaVersion)
    }

    private static func writeProject(_ project: ThemeProject, folder: URL) throws {
        guard let data = project.encoded() else {
            throw PoiV2Error.invalidStateMetadata("项目元数据编码失败")
        }
        try data.write(to: PoiV2Paths.projectFile(in: folder), options: .atomic)
    }

    private static func replaceDirectory(at target: URL, with staged: URL) throws {
        let fm = FileManager.default
        let backup = target.deletingLastPathComponent()
            .appendingPathComponent("\(target.lastPathComponent).old-\(UUID().uuidString)")
        if fm.fileExists(atPath: target.path) {
            try fm.moveItem(at: target, to: backup)
        }
        do {
            try fm.moveItem(at: staged, to: target)
            if fm.fileExists(atPath: backup.path) {
                try? fm.removeItem(at: backup)
            }
        } catch {
            // 失败回滚
            if fm.fileExists(atPath: backup.path), !fm.fileExists(atPath: target.path) {
                try? fm.moveItem(at: backup, to: target)
            }
            throw error
        }
    }

    private static func directorySize(_ url: URL) -> Int {
        guard let enumerator = FileManager.default.enumerator(at: url,
                                                              includingPropertiesForKeys: [.fileSizeKey]) else {
            return 0
        }
        var total = 0
        for case let fileURL as URL in enumerator {
            if let values = try? fileURL.resourceValues(forKeys: [.fileSizeKey]),
               let size = values.fileSize {
                total += size
            }
        }
        return total
    }
}

/// Linux install.sh 与主题目录名清洗（说明文案见 UsageTemplates / 开发 → 使用说明）
nonisolated enum PoiV2Readme {

    static func sanitizedThemeDirectoryName(_ raw: String) -> String {
        var name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let illegal = CharacterSet(charactersIn: "/:\\\n\r\t")
        name = name.components(separatedBy: illegal).joined(separator: "-")
        while name.hasPrefix(".") { name.removeFirst() }
        while name.hasSuffix(".") || name.hasSuffix(" ") { name.removeLast() }
        if name.isEmpty { name = "MousePointer" }
        return name
    }

    static func linuxInstallShell(themeDirectoryName: String) -> String {
        """
        #!/bin/bash
        set -euo pipefail
        here="$(cd "$(dirname "$0")" && pwd)"
        target="${XDG_DATA_HOME:-$HOME/.local/share}/icons"
        theme="\(themeDirectoryName)"
        mkdir -p "$target"
        rm -rf "$target/$theme"
        cp -R "$here/$theme" "$target/$theme"
        echo "已安装到：$target/$theme"
        command -v xdg-open >/dev/null 2>&1 && xdg-open "$target" || true
        """
    }
}
