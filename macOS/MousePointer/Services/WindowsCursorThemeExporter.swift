//
//  WindowsCursorThemeExporter.swift
//  MousePointer
//
//  .poi v2 的 Windows 派生目录生成器（对应《设计-poi-v2格式》§6.3）。
//
//  产物（directory 就是导出根，与 .poi 里的 Windows/ 一致，文件直接躺在根目录）：
//    Windows/
//    ├── Normal.cur / Busy.ani …   每个状态一个文件：单帧 .cur，多帧 .ani
//    ├── install.inf               复用现有 generateInf（[Scheme.Reg] 17 个位置固定）
//    └── README.txt                中文安装说明（两种安装方式）
//
//  编码本身在 WindowsCursorEncoder 里完成；这里只负责：
//  - 状态 → 文件名（规范状态名 + 非法字符清洗，重名只保留第一个）
//  - 由 CursorDisplayItem 推导逐帧延时（frameDelaysMs → 1000/fps → 100ms）
//  - 目录落盘、install.inf 与 README.txt
//
//  注意：不做"清空目录再写"。按《设计-poi-v2格式》§6.2，调用方应先在临时目录里
//  生成完整的 Windows/，再用整个目录替换旧目录；这样任一步失败都不会破坏旧派生物。
//

import Foundation
import AppKit

// MARK: - 导出错误

nonisolated enum WindowsCursorThemeExporterError: LocalizedError, Equatable {
    /// 某个状态没有任何帧，无法生成鼠标指针文件
    case noFrames(String)
    /// 写入失败
    case writeFailed(String)

    var errorDescription: String? {
        switch self {
        case .noFrames(let state):
            return LF("鼠标指针状态「%@」没有可导出的帧。", state)
        case .writeFailed(let detail):
            return LF("写入 Windows 派生目录失败：%@", detail)
        }
    }
}

// MARK: - 导出器

nonisolated enum WindowsCursorThemeExporter {

    /// 默认尺寸档。Windows 系统鼠标指针常用 32/48/64；更大的档位会让未压缩的
    /// CUR/ANI 迅速膨胀（见《设计-poi-v2格式》§6.3 的体积提醒），因此不默认生成。
    static let defaultSizes: [Int] = [32, 48, 64]

    /// 仅用于独立导出，不写入 .poi 内部派生目录。
    static let standaloneSizes = defaultSizes + [96, 128, 192, 256]

    /// 一次导出的结果。
    struct Summary: Equatable {
        /// 导出根目录（即传入的 directory）
        let directory: URL
        /// 实际写出的 .cur/.ani 文件数
        let cursorFileCount: Int
        /// 所有 .cur/.ani 的字节数之和（不含 install.inf 与 README.txt）
        let totalBytes: Int
    }

    /// 生成完整的 Windows 派生目录。
    ///
    /// - Parameters:
    ///   - states: 要导出的鼠标指针状态（通常来自 v2 数据源；可以有重复，重名会去重）
    ///   - themeName: 主题名，同时写进 install.inf；非法字符会被清洗
    ///   - directory: 导出根目录（不存在会自动创建）
    ///   - sizes: 候选尺寸档，实际档位由画布尺寸过滤（规则见 WindowsCursorEncoder.resolvedSides）
    /// - Returns: 文件数与总字节数
    @discardableResult
    static func export(states: [CursorDisplayItem],
                       themeName: String,
                       to directory: URL,
                       sizes: [Int] = defaultSizes,
                       includeNumberedVariants: Bool = false,
                       context: UsageTemplateContext? = nil) throws -> Summary {
        let fileManager = FileManager.default
        do {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            throw WindowsCursorThemeExporterError.writeFailed(error.localizedDescription)
        }

        let safeThemeName = sanitizedThemeName(themeName)

        // 状态顺序固定：先按规范状态的展示顺序，再按名字、id 兜底。
        // 这样重复文件名的取舍（保留规范名那个）与传入顺序无关，输出可复现。
        let orderedStates = states.sorted(by: stateSortComparator)

        // 去重按"文件名主干"而不是完整文件名：同一个状态的 .cur 与 .ani 是互斥的，
        // 若按完整文件名去重，"Normal" 单帧与 "Normal 2" 多帧会同时写出
        // Normal.cur 和 Normal.ani，加载器又会把它们当成两个状态。
        var writtenStateKeys: Set<String> = []
        var writtenFileNames: Set<String> = []
        var cursorFileCount = 0
        var totalBytes = 0

        for item in orderedStates {
            guard !item.frames.isEmpty else {
                throw WindowsCursorThemeExporterError.noFrames(item.id)
            }
            // 单帧写 .cur，多帧写 .ani —— 以真实帧数为准，不信任 isAnimated 标记
            let isAnimated = item.frames.count > 1
            // 独立导出保留同一角色的静态/动画备选文件，安装方案仍优先使用规范名。
            var fileBaseName = cursorFileBaseName(forState: item.id)
            if includeNumberedVariants && hasDuplicateSuffix(item.id) && writtenStateKeys.contains(fileBaseName.lowercased()) {
                fileBaseName = sanitizedFileComponent(item.id)
            }
            let stateKey = fileBaseName.lowercased()
            // 多个状态清洗后可能落到同一个文件名主干（如 "Normal" 与 "Normal 2"）：
            // 保留排序最靠前的那个，与 install.inf 的"规范名优先"规则一致。
            guard writtenStateKeys.insert(stateKey).inserted else { continue }
            let fileName = fileBaseName + (isAnimated ? ".ani" : ".cur")

            let data: Data
            if isAnimated {
                let delays = resolvedDelays(for: item)
                data = try WindowsCursorEncoder.aniFile(
                    frames: item.frames,
                    hotspotX: item.hotspotX,
                    hotspotY: item.hotspotY,
                    sizes: sizes,
                    delaysMs: delays
                )
            } else {
                data = try WindowsCursorEncoder.curFile(
                    image: item.frames[0],
                    hotspotX: item.hotspotX,
                    hotspotY: item.hotspotY,
                    sizes: sizes
                )
            }

            let fileURL = directory.appendingPathComponent(fileName, isDirectory: false)
            do {
                try data.write(to: fileURL, options: .atomic)
            } catch {
                throw WindowsCursorThemeExporterError.writeFailed(error.localizedDescription)
            }
            writtenFileNames.insert(fileName)
            cursorFileCount += 1
            totalBytes += data.count
        }

        // install.inf：复用现有生成器，保证 [Scheme.Reg] 17 个位置与变量名规则不漂移。
        try generateInf(cursors: writtenFileNames, schemeName: safeThemeName, outputDir: directory)

        // README.txt：两种安装方式（右键 inf 需管理员 / 设置里逐个浏览不需要）。
        let readmeURL = directory.appendingPathComponent("README.txt", isDirectory: false)
        do {
            try Data(readmeText(themeName: safeThemeName, context: context).utf8)
                .write(to: readmeURL, options: .atomic)
        } catch {
            throw WindowsCursorThemeExporterError.writeFailed(error.localizedDescription)
        }

        return Summary(directory: directory,
                       cursorFileCount: cursorFileCount,
                       totalBytes: totalBytes)
    }

    // MARK: 文件名

    /// 状态 → 文件名主干（不含 .cur/.ani 扩展名）。
    ///
    /// 用规范状态名对应的 Windows 文件别名（如 Normal → "Normal"、Diagonal1 → "Diagonal 1"）；
    /// `CURSOR_TYPE_ALIASES` 的首个别名同时是现有加载器与 install.inf 生成器都
    /// 能识别回来的名字，优先用它保持兼容。末尾带重复序号的状态（"Normal 2"）
    /// 先剥回规范名，避免写出 "Normal 2.cur" 这类无法再映射回状态的文件。
    static func cursorFileBaseName(forState state: String) -> String {
        let canonical = baseCursorTypeName(state)
        let base = CURSOR_TYPE_ALIASES[canonical]?.first ?? canonical
        let safeBase = sanitizedFileComponent(base)
        return safeBase.isEmpty ? "Cursor" : safeBase
    }

    /// 状态 → 文件名（带扩展名）。
    static func cursorFileName(forState state: String, isAnimated: Bool) -> String {
        cursorFileBaseName(forState: state) + (isAnimated ? ".ani" : ".cur")
    }

    /// 清洗出一个可安全用于 Windows 文件夹 / 文件名的片段。
    ///
    /// 去掉 Windows 不允许的 `\ / : * ? " < > |`、控制字符与换行；
    /// 连续非法字符合并成一个 `-`；去掉结尾的空格与点（Windows 会悄悄截断）；
    /// 避开 CON、PRN、AUX、NUL、COM1-9、LPT1-9 这些设备保留名。
    static func sanitizedFileComponent(_ raw: String) -> String {
        var cleaned = ""
        var lastInsertedReplacement = false
        for character in raw {
            let isIllegal = character == "\\" || character == "/" || character == ":"
                || character == "*" || character == "?" || character == "\""
                || character == "<" || character == ">" || character == "|"
                || character.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
                || character == "\n" || character == "\r"
            if isIllegal {
                if !lastInsertedReplacement {
                    cleaned.append("-")
                    lastInsertedReplacement = true
                }
            } else {
                cleaned.append(character)
                lastInsertedReplacement = false
            }
        }
        cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        while cleaned.hasSuffix(".") || cleaned.hasSuffix(" ") {
            cleaned.removeLast()
        }
        // 设备保留名（不区分大小写，带不带扩展名都不行）：加下划线规避。
        if isWindowsReservedName(cleaned) {
            cleaned += "_"
        }
        return cleaned
    }

    /// 清洗主题名：文件名清洗之外再兜底空名。
    /// 主题名会写进 install.inf 的 `[Strings]` 与注册表方案名，引号/反斜杠必须去掉。
    static func sanitizedThemeName(_ raw: String) -> String {
        let cleaned = sanitizedFileComponent(raw)
        return cleaned.isEmpty ? "MousePointer" : cleaned
    }

    private static func isWindowsReservedName(_ name: String) -> Bool {
        guard !name.isEmpty else { return false }
        let upper = name.uppercased()
        if ["CON", "PRN", "AUX", "NUL"].contains(upper) { return true }
        let prefixes = ["COM", "LPT"]
        for prefix in prefixes {
            if upper.hasPrefix(prefix), upper.count == 4,
               let digit = upper.last, ("1"..."9").contains(digit) {
                return true
            }
        }
        return false
    }

    /// 状态排序：展示顺序优先，其次规范名，最后 id —— 保证结果与传入顺序无关。
    private static func stateSortComparator(_ lhs: CursorDisplayItem, _ rhs: CursorDisplayItem) -> Bool {
        let lName = baseCursorTypeName(lhs.id)
        let rName = baseCursorTypeName(rhs.id)
        let lIndex = cursorTypeSortIndex(lName)
        let rIndex = cursorTypeSortIndex(rName)
        if lIndex != rIndex { return lIndex < rIndex }
        if lName != rName { return lName < rName }
        return lhs.id < rhs.id
    }

    // MARK: 帧延时

    /// 由 CursorDisplayItem 推导逐帧延时（毫秒）。
    ///
    /// 优先级（对应任务规则与 §6.3）：`frameDelaysMs` → `1000/fps` → 100ms。
    /// 显式数组长度与帧数不符、或含非法值时视为没有，继续往下回退。
    static func resolvedDelays(for item: CursorDisplayItem) -> [Double] {
        let count = item.frames.count
        guard count > 0 else { return [] }
        if let delays = item.frameDelaysMs, delays.count == count,
           delays.allSatisfy({ $0.isFinite }) {
            return delays
        }
        if let fps = item.fps, fps.isFinite, fps > 0 {
            return Array(repeating: 1000.0 / fps, count: count)
        }
        return Array(repeating: WindowsCursorEncoder.fallbackDelayMs, count: count)
    }

    // MARK: README

    /// Windows/README.txt 的正文。
    ///
    /// 文案来自「开发 → 使用说明」里的模板；这里只负责转成 CRLF（Windows 记事本最稳妥）。
    static func readmeText(themeName: String,
                           context: UsageTemplateContext? = nil) -> String {
        let resolved = context ?? UsageTemplateContext(themeName: themeName)
        let markdown = UsageTemplateStore.shared.windowsReadme(context: resolved)
        return PlainTextRenderer.plainText(from: markdown)
            .replacingOccurrences(of: "\n", with: "\r\n")
    }

}
