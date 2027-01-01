//
//  CursorEditorSaving.swift
//  MousePointer
//
//  编辑器写盘逻辑：热点/帧率保存、按指南重命名、zip/poi 重新打包。
//

import SwiftUI
import os

// MARK: - 保存鼠标指针到磁盘

extension CursorEditorView {

    /// 延迟保存到磁盘（debounce），避免每次按键/拖拽都写盘
    func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            flushPendingParameters()
        }
    }

    /// 将鼠标指针修改写回 CUR/ANI 源文件。
    /// 优先只修补原文件里的热点/帧率元数据，不重编码像素，
    /// 避免 32bpp 半透明、调色板、rate/seq 等信息丢失；
    /// 原文件结构异常时回退到整体重编码。
    func saveCursorToDisk(_ cursor: CursorDisplayItem) {
        guard let sourceURL = cursor.sourceURL else { return }
        hasCursorEdits = true

        // 帧操作已经写入数据源，检查器只需要更新 JSON。
        if let folder = v2ThemeFolder(for: cursor) {
            do {
                try PoiV2Store.updateParameters(cursor, folder: folder)
                pendingParameterIDs.remove(cursor.id)
                CursorLibraryService.shared.markWorkingFolderChanged(named: themeName, folder: folder)
            } catch {
                reportSaveFailure(sourceURL, error: error)
            }
            return
        }

        var writtenURL = sourceURL

        do {
            try writeCursorData(cursor, to: sourceURL)
        } catch {
            // 写入失败最常见的原因是**父目录已经不存在**：
            // 解压缓存被回收，或主题被重新解压到了新目录。底层错误形如
            // "Creating a temporary file via mktemp failed … errno 2"。
            // 这时不该每次操作都弹错，而是自愈：重新解析工作目录、重映射所有文件路径，
            // 再重试一次。仍失败才报给用户。
            guard recoverWorkingFolderIfNeeded(),
                  let index = cursors.firstIndex(where: { $0.id == cursor.id }),
                  let freshURL = cursors[index].sourceURL else {
                reportSaveFailure(sourceURL, error: error)
                return
            }
            do {
                try writeCursorData(cursor, to: freshURL)
                writtenURL = freshURL
            } catch {
                reportSaveFailure(sourceURL, error: error)
                return
            }
        }

        pendingParameterIDs.remove(cursor.id)
        // 写盘成功：标记主题需要在关窗时回写归档（zip/poi）。
        // 漏掉这一步，改动只会留在解压缓存里，下次启动清理后被丢掉。
        CursorLibraryService.shared.markWorkingFolderChanged(
            named: themeName,
            folder: writtenURL.deletingLastPathComponent()
        )

        NotificationCenter.default.post(name: .themeContentDidChange,
                                        object: nil,
                                        userInfo: ["themeName": themeName])
    }

    /// 把鼠标指针编码成数据并写入指定路径
    private func writeCursorData(_ cursor: CursorDisplayItem, to url: URL) throws {
        let originalData = try? Data(contentsOf: url)
        let sourceSize = cursor.frames.first.map { PoiV2ImageCodec.pixelSize(of: $0) }
        let data: Data
        if cursor.isAnimated {
            let jifRate: Int = {
                if let fps = cursor.fps, fps > 0 {
                    return max(1, Int((60.0 / fps).rounded()))
                }
                return 6 // 默认约 10 fps
            }()

            if let originalData,
               let patched = patchAniMetadata(data: originalData,
                                              hotspotX: cursor.hotspotX,
                                              hotspotY: cursor.hotspotY,
                                              jifRate: jifRate, sourceSize: sourceSize) {
                data = patched
            } else {
                data = try imagesToAni(
                    frames: cursor.frames,
                    hotspotX: cursor.hotspotX,
                    hotspotY: cursor.hotspotY,
                    frameRate: jifRate
                )
            }
        } else {
            if let originalData,
               let patched = patchCurHotspot(data: originalData,
                                             hotspotX: cursor.hotspotX,
                                             hotspotY: cursor.hotspotY, sourceSize: sourceSize) {
                data = patched
            } else {
                guard let frame = cursor.frames.first else { return }
                data = try imageToCur(
                    image: frame,
                    hotspotX: cursor.hotspotX,
                    hotspotY: cursor.hotspotY
                )
            }
        }
        try data.write(to: url, options: .atomic)
    }

    private func reportSaveFailure(_ url: URL, error: Error) {
        // 记完整路径：这个错误的根因通常是"父目录不存在"，
        // 只记文件名根本看不出是哪个目录没了
        AppLog.error(AppLog.parser, "保存鼠标指针失败 \(url.path)", error: error)
        saveFailedMessage = LF("保存「%@」失败：%@", url.lastPathComponent, error.localizedDescription)
    }

    /// 工作目录消失时自愈：重新解析主题目录，并把所有鼠标指针文件的 sourceURL 指过去。
    ///
    /// 场景：解压缓存被回收，或主题被重新解压到了新目录。
    /// 若不处理，编辑器会一直拿着已经不存在的路径，之后每次保存都失败。
    /// - Returns: 是否做了恢复
    @discardableResult
    func recoverWorkingFolderIfNeeded() -> Bool {
        let fm = FileManager.default
        guard let old = workingFolder, !fm.fileExists(atPath: old.path) else { return false }

        CursorLibraryService.shared.endUsingWorkingFolder(old)
        let fresh = CursorLibraryService.shared.resolveThemeFolder(named: themeName)
        guard fm.fileExists(atPath: fresh.path) else { return false }

        workingFolder = fresh
        CursorLibraryService.shared.beginUsingWorkingFolder(fresh)

        // 把所有指向旧目录的 sourceURL 改到新目录（文件名不变）
        cursors = WorkingFolderRecovery.remap(cursors, from: old, to: fresh)
        AppLog.library.info("工作目录已不存在，已重新解析：\(fresh.lastPathComponent, privacy: .public)")
        return true
    }

    /// 连续切换状态时合并写入。以最新列表为准，避免旧快照覆盖新帧或复活已删除的状态。
    func flushPendingParameters() {
        pendingParameterIDs.formIntersection(cursors.map(\.id))
        for cursor in cursors where pendingParameterIDs.contains(cursor.id) {
            saveCursorToDisk(cursor)
        }
    }

    // MARK: - 按保存指南重命名

    /// 依据《鼠标指针新建内容保存指南》把鼠标指针源文件改成标准名称。
    ///
    /// 只在「当前文件名能唯一映射回自己」时才重命名：
    /// 带重复序号的状态（id 为 "Normal 2"）保留原名，避免生成
    /// "Normal 2.cur" 这种解析回去就丢掉映射的废名；
    /// 同时处理文件互换（Normal ⇄ Normal select）不会互相覆盖。
    @discardableResult
    func renameCursorFilesToSaveGuide() -> Bool {
        // v2 的源文件由状态名决定，不需要按展示名重命名
        if cursors.contains(where: { $0.sourceURL?.pathExtension.lowercased() == "json" }) {
            return false
        }
        struct PendingRename {
            let index: Int
            let from: URL
            let to: URL
        }

        var planned: [PendingRename] = []
        for (index, cursor) in cursors.enumerated() {
            guard let sourceURL = cursor.sourceURL else { continue }
            // 重复序号状态：保留原名，只记录在日志里
            guard !hasDuplicateSuffix(cursor.id) else {
                AppLog.ui.debug("重命名跳过 \(cursor.id, privacy: .public)：状态名带重复序号，保留原名")
                continue
            }

            let ext = sourceURL.pathExtension.lowercased()
            // 已有映射用规范展示名，没有映射保持原名
            let baseName = CURSOR_DISPLAY_NAMES[cursor.id] ?? cursor.id
            let newFilename = "\(baseName).\(ext)"
            guard sourceURL.lastPathComponent != newFilename else { continue }

            let newURL = sourceURL.deletingLastPathComponent().appendingPathComponent(newFilename)

            // 该文件必须能唯一映射回自己，否则重命名会破坏 INF 映射
            let mappedType = cursorTypeName(for: baseName, infMap: nil)
            guard mappedType == cursor.id else {
                AppLog.ui.debug("重命名跳过 \(sourceURL.lastPathComponent, privacy: .public)：目标名已归属其他状态")
                continue
            }
            // 目标被「不会移动的文件」占用时不重命名
            if FileManager.default.fileExists(atPath: newURL.path),
               !willMoveAway(newURL) {
                AppLog.ui.debug("重命名跳过 \(sourceURL.lastPathComponent, privacy: .public)：目标已存在")
                continue
            }

            planned.append(PendingRename(index: index, from: sourceURL, to: newURL))
        }

        guard !planned.isEmpty else { return false }

        // 第一步：先搬到临时名，避免互换式重命名互相覆盖
        var staged: [(index: Int, tmp: URL, to: URL)] = []
        let fm = FileManager.default
        for item in planned {
            let tmp = item.from.deletingLastPathComponent()
                .appendingPathComponent(".mp-rename-\(UUID().uuidString)")
            do {
                try fm.moveItem(at: item.from, to: tmp)
                staged.append((item.index, tmp, item.to))
            } catch {
                AppLog.error(AppLog.ui, "重命名暂存失败 \(item.from.lastPathComponent)", error: error)
            }
        }

        // 第二步：落位到目标名
        for item in staged {
            do {
                try fm.moveItem(at: item.tmp, to: item.to)
                updateCursorSourceURL(at: item.index, to: item.to)
                AppLog.ui.info("已重命名鼠标指针文件 \((item.to.lastPathComponent), privacy: .public)")
            } catch {
                AppLog.error(AppLog.ui, "重命名失败 \(item.to.lastPathComponent)", error: error)
                // 目标被占用等情况下回退到原名，保证文件还在文件夹里
                let fallback = item.to.deletingLastPathComponent()
                    .appendingPathComponent(".mp-fallback-\(UUID().uuidString)")
                if (try? fm.moveItem(at: item.tmp, to: fallback)) != nil {
                    updateCursorSourceURL(at: item.index, to: fallback)
                }
            }
        }

        // 文件改名同样改变了主题内容：也要回写归档
        if let first = planned.first {
            CursorLibraryService.shared.markWorkingFolderChanged(
                named: themeName,
                folder: first.to.deletingLastPathComponent()
            )
        }
        return true
    }

    /// 该路径上的文件是否属于本次要重命名的文件（即它会被搬走）
    private func willMoveAway(_ url: URL) -> Bool {
        cursors.contains { $0.sourceURL?.standardizedFileURL == url.standardizedFileURL }
    }

    private func updateCursorSourceURL(at index: Int, to newURL: URL) {
        guard cursors.indices.contains(index) else { return }
        let cursor = cursors[index]
        cursors[index] = CursorDisplayItem(
            id: cursor.id,
            name: cursor.name,
            frames: cursor.frames,
            frameCount: cursor.frameCount,
            frameDurationMs: cursor.frameDurationMs,
            fps: cursor.fps,
            cursorSize: cursor.cursorSize,
            hotspotX: cursor.hotspotX,
            hotspotY: cursor.hotspotY,
            isAnimated: cursor.isAnimated,
            image: cursor.image,
            sourceURL: newURL,
            frameDelaysMs: cursor.frameDelaysMs
        )
    }

    /// v2 数据源的 sourceURL 形如 <主题目录>/MousePointer/Normal.json
    private func v2ThemeFolder(for cursor: CursorDisplayItem) -> URL? {
        guard let url = cursor.sourceURL, url.pathExtension.lowercased() == "json" else { return nil }
        let dataDir = url.deletingLastPathComponent()
        guard dataDir.lastPathComponent == PoiV2.dataDirectoryName else { return nil }
        return dataDir.deletingLastPathComponent()
    }

    // MARK: - 收尾（关窗 / App 退出）

    /// 把当前编辑器的所有改动写入磁盘并回写归档。
    /// 关闭窗口与 App 退出都走这里，重复调用是安全的。
    func flushAndFinalizeOnClose() {
        stopTimer()
        saveTask?.cancel()
        saveTask = nil
        let metadataChanged = loadedThemeInfo.map { $0 != themeInfo } ?? false
        let shouldFinalize = hasCursorEdits || metadataChanged
        if shouldFinalize {
            // 只有确实改过才需要把内存里的修改兜底写入磁盘。
            if hasCursorEdits { flushPendingParameters() }
            // v2：重建 Windows/、Linux/ 派生物（只在数据源变化时）
            finalizeDerivedIfNeeded()
            // zip/poi 主题：把编辑后的工作目录重新打包回原文件
            finalizeThemePackingIfNeeded()
            // 兜底刷新放在**所有写入之后**：
            // 提前发的话，库带着防抖去读时可能还没写完。
            notifyThemeContentChanged()
        }
        // 必须在打包之后才解除保护：打包会触发缓存失效，
        // 提前解除会让目录被删掉，导致回写失败
        if let workingFolder {
            CursorLibraryService.shared.endUsingWorkingFolder(workingFolder)
        }
        hasCursorEdits = false
        loadedThemeInfo = themeInfo
    }

    /// v2 主题收尾：把 MousePointer/ 数据源生成为 Windows/、Linux/ 派生物。
    private func finalizeDerivedIfNeeded() {
        guard let folder = workingFolder,
              PoiV2Store.isV2Project(folder: folder) else { return }
        do {
            _ = try PoiV2Finalizer.ensureDerived(folder: folder, themeName: themeName)
        } catch {
            AppLog.error(AppLog.library, "生成派生物失败 \(themeName)", error: error)
            saveFailedMessage = (error as? PoiV2Error)?.errorDescription ?? error.localizedDescription
        }
    }

    // MARK: - 重新打包 zip/poi

    /// 若主题是 zip/poi 格式，把编辑后的工作目录重新打包回原文件。
    /// 由 CursorLibraryService 统一实现：先写临时文件再原子替换，失败不丢原文件；
    /// 只有真的改过内容（元数据或鼠标指针文件）才会触发。
    func finalizeThemePackingIfNeeded() {
        guard CursorLibraryService.shared.themeFormat(named: themeName) != .folder else { return }
        do {
            try CursorLibraryService.shared.repackThemeIfNeeded(named: themeName)
            NotificationCenter.default.post(name: .themeContentDidChange,
                                            object: nil,
                                            userInfo: ["themeName": themeName])
        } catch {
            AppLog.error(AppLog.library, "重新打包主题失败 \(themeName)", error: error)
            repackFailedMessage = error.localizedDescription
        }
    }
}


// MARK: - 工作目录恢复

nonisolated enum WorkingFolderRecovery {
    /// 把指向 `old` 目录的鼠标指针文件路径改到 `fresh` 目录（文件名不变）。
    ///
    /// 解压缓存被回收、主题被重新解压时，编辑器手上的路径会全部失效；
    /// 换到新目录后这些鼠标指针才能继续保存。不属于旧目录的条目原样保留。
    static func remap(_ cursors: [CursorDisplayItem],
                      from old: URL,
                      to fresh: URL) -> [CursorDisplayItem] {
        let oldPath = old.standardizedFileURL.path
        return cursors.map { cursor in
            guard let url = cursor.sourceURL,
                  url.deletingLastPathComponent().standardizedFileURL.path == oldPath else {
                return cursor
            }
            return replacingSourceURL(cursor, with: fresh.appendingPathComponent(url.lastPathComponent))
        }
    }

    private static func replacingSourceURL(_ cursor: CursorDisplayItem, with url: URL) -> CursorDisplayItem {
        CursorDisplayItem(
            id: cursor.id,
            name: cursor.name,
            frames: cursor.frames,
            frameCount: cursor.frameCount,
            frameDurationMs: cursor.frameDurationMs,
            fps: cursor.fps,
            cursorSize: cursor.cursorSize,
            hotspotX: cursor.hotspotX,
            hotspotY: cursor.hotspotY,
            isAnimated: cursor.isAnimated,
            image: cursor.image,
            sourceURL: url,
            frameDelaysMs: cursor.frameDelaysMs
        )
    }
}
