//
//  LinuxXcursorExporter.swift
//  MousePointer
//
//  Linux 派生物：把鼠标指针状态编码成 Xcursor 主题。
//
//  产物目录（与 .poi 里的 Linux/ 逐字节一致）：
//    Linux/
//    ├── 安装说明.txt
//    ├── install.sh
//    └── <清洗后的主题名>/
//        ├── index.theme
//        └── cursors/<角色名>      // 主名 + 关键别名同内容硬拷贝
//
//  Xcursor 二进制（依据《Shared/Format/POI-v2.md》）：
//  - 文件头 16B：magic "Xcur" + headerSize=16 + version=0x00010000 + tocCount
//  - TOC 每项 12B：chunkType=0xFFFD0002 + chunkSubtype=nominal + position（chunk 绝对偏移）
//  - image chunk：headerSize=36 + type/subtype/version + width/height + xhot/yhot + delay
//                 之后是 width*height 个 BGRA 像素（预乘 alpha、小端、首行为图像顶部）
//  - 一个文件里写全部 nominal 尺寸；同一 nominal 下的多张 image = 动画帧
//
//  输出无时间戳、无随机数、不依赖字典遍历顺序：同样的输入两次导出字节一致。
//

import Foundation
import AppKit
import CoreGraphics

// MARK: - 错误

nonisolated enum LinuxXcursorExportError: LocalizedError, Equatable {
    /// 没有任何可编码的帧
    case emptyFrames
    /// nominal 尺寸不合法
    case invalidNominalSize(Int)
    /// 同一状态各帧的像素尺寸不一致（Xcursor 一个角色的所有帧必须同画布）
    case frameSizeMismatch
    /// 无法取得/编码某一帧的像素数据
    case imageEncodingFailed
    /// 写文件失败
    case writeFailed(String)

    var errorDescription: String? {
        switch self {
        case .emptyFrames:
            return L("没有可导出的鼠标指针帧。")
        case .invalidNominalSize(let size):
            return LF("无效的 Xcursor 尺寸档：%lld。", Int64(size))
        case .frameSizeMismatch:
            return L("同一个鼠标指针状态里的帧尺寸不一致。")
        case .imageEncodingFailed:
            return L("无法编码鼠标指针图像。")
        case .writeFailed(let reason):
            return LF("写入 Linux 鼠标指针失败：%@", reason)
        }
    }
}

// MARK: - 导出器

nonisolated enum LinuxCursorExporter {

    // MARK: 常量

    /// GNOME 的五档 nominal 尺寸，全部生成（§6.4）
    static let nominalSizes: [Int] = LinuxCursorTheme.nominalSizes

    /// 既没有逐帧延时、也没有 fps 时的兜底延时（100ms = 10fps）
    static let fallbackDelayMs = 100.0

    /// 导出结果摘要
    nonisolated struct Summary: Equatable {
        /// 主题目录：`<导出根>/<清洗后的主题名>`
        let themeDirectory: URL
        /// 成功写出的鼠标指针数量。一个状态对应一个角色（主名 + 别名是同一个鼠标指针的多份硬拷贝）。
        let cursorCount: Int
        /// 所有鼠标指针文件的字节数之和（含别名硬拷贝；不含 index.theme / install.sh / 安装说明.txt）
        let totalBytes: Int
    }

    // MARK: - 对外入口

    /// 把鼠标指针状态导出成完整的 Linux 目录树。
    ///
    /// - Parameters:
    ///   - states: 编辑器里的鼠标指针状态；没有 Xcursor 角色或没有帧的状态会被跳过
    ///   - themeName: 用户输入的主题名；目录名会清洗，index.theme 的 `Name` 保留原名
    ///   - directory: 导出根目录（语义等同于 `.poi` 里的 `Linux/`）
    static func export(states: [CursorDisplayItem],
                       themeName: String,
                       to directory: URL,
                       context: UsageTemplateContext? = nil) throws -> Summary {
        let fileManager = FileManager.default
        let directoryName = LinuxCursorTheme.sanitizedThemeDirectoryName(themeName)
        let themeDirectory = directory.appendingPathComponent(directoryName, isDirectory: true)
        let cursorsDirectory = themeDirectory.appendingPathComponent(LinuxCursorTheme.cursorsDirectoryName,
                                                                     isDirectory: true)

        // 调用方把 directory 当作派生物目录（重建时整目录替换）；
        // 这里先清掉同名旧主题，避免状态被删掉后旧角色文件残留。
        if fileManager.fileExists(atPath: themeDirectory.path) {
            do {
                try fileManager.removeItem(at: themeDirectory)
            } catch {
                throw LinuxXcursorExportError.writeFailed("清理旧主题目录失败：\(error.localizedDescription)")
            }
        }
        do {
            try fileManager.createDirectory(at: cursorsDirectory, withIntermediateDirectories: true)
        } catch {
            throw LinuxXcursorExportError.writeFailed("创建主题目录失败：\(error.localizedDescription)")
        }

        var totalBytes = 0
        var writtenRoles: Set<String> = []

        // 状态顺序固定（展示顺序 → 规范名 → id），保证输出与传入顺序无关；
        // 两个状态映射到同一个主名时保留排序靠前的那个。
        for state in states.sorted(by: stateSortComparator) {
            // 没有对应 Xcursor 角色的状态跳过（§9）；没有帧的状态也没有可写内容
            guard let role = LinuxCursorTheme.role(forState: state.id), !state.frames.isEmpty else {
                continue
            }
            // 同一角色只写一次（"Normal" 与 "Normal 2" 这类重复状态）
            guard writtenRoles.insert(role.primary).inserted else { continue }

            let delays = delaysMs(for: state)
            // 同一角色的所有 nominal 尺寸打进同一个 Xcursor 文件
            let data = try xcursorFileData(frames: state.frames,
                                           nominalSizes: nominalSizes,
                                           hotspotX: state.hotspotX,
                                           hotspotY: state.hotspotY,
                                           delaysMs: delays)
            // 主名与所有别名都写同样的真实字节（硬拷贝，不用符号链接）。
            // 与 Windows 导出器及跨平台 Linux 主题包保持完全一致；不依赖 zip/解压工具保留链接。
            do {
                let primaryURL = cursorsDirectory.appendingPathComponent(role.primary, isDirectory: false)
                try data.write(to: primaryURL, options: .atomic)
                totalBytes += data.count

                for alias in role.aliases {
                    let aliasURL = cursorsDirectory.appendingPathComponent(alias, isDirectory: false)
                    try? fileManager.removeItem(at: aliasURL)
                    try data.write(to: aliasURL, options: .atomic)
                    totalBytes += data.count
                }
            } catch {
                throw LinuxXcursorExportError.writeFailed(
                    "写入 \(role.primary) 失败：\(error.localizedDescription)")
            }
        }
        let cursorCount = writtenRoles.count

        // 主题文本文件（不计入 Summary.totalBytes，与 Windows 导出器的口径一致）
        let indexThemeName = LinuxCursorTheme.indexThemeName(themeName, fallback: directoryName)
        _ = try writeText(LinuxCursorTheme.indexThemeContents(displayName: indexThemeName),
                          to: themeDirectory.appendingPathComponent(LinuxCursorTheme.indexThemeFileName))

        let installScriptURL = directory.appendingPathComponent(LinuxCursorTheme.installScriptFileName)
        _ = try writeText(LinuxCursorTheme.installScriptContents(themeDirectoryName: directoryName),
                          to: installScriptURL)
        // 解压工具不一定保留可执行位，但本地导出时带上更方便
        try? fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: installScriptURL.path)

        // 安装说明来自「开发 → 使用说明」模板（公共说明 + Linux 专属部分）
        let instructionMarkdown = UsageTemplateRenderer.render(
            kind: .linux,
            templates: UsageTemplateStore.shared.templates,
            context: context ?? UsageTemplateContext(themeName: indexThemeName),
            linuxDirectoryName: directoryName
        )
        let instructionText = PlainTextRenderer.plainText(from: instructionMarkdown)
        _ = try writeText(instructionText,
                          to: directory.appendingPathComponent(LinuxCursorTheme.installInstructionsFileName))

        return Summary(themeDirectory: themeDirectory, cursorCount: cursorCount, totalBytes: totalBytes)
    }

    /// 状态排序：展示顺序优先，其次规范名，最后 id —— 保证重复角色文件的取舍与传入顺序无关。
    private static func stateSortComparator(_ lhs: CursorDisplayItem, _ rhs: CursorDisplayItem) -> Bool {
        let leftName = baseCursorTypeName(lhs.id)
        let rightName = baseCursorTypeName(rhs.id)
        let leftIndex = cursorTypeSortIndex(leftName)
        let rightIndex = cursorTypeSortIndex(rightName)
        if leftIndex != rightIndex { return leftIndex < rightIndex }
        if leftName != rightName { return leftName < rightName }
        return lhs.id < rhs.id
    }

    /// 编码单个 nominal 尺寸的 Xcursor 文件。
    ///
    /// 参数里的热点是**画布像素坐标**（与 `CursorDisplayItem.hotspotX/Y` 一致），
    /// 会按 画布→nominal 的比例换算并夹取。
    /// - Parameters:
    ///   - frames: 同一画布的帧序列；像素尺寸取自各自图像的真实像素
    ///   - nominalSize: 目标 nominal 尺寸（正方形边长）
    ///   - hotspotX: 画布坐标下的热点 x（可越界，会被夹取）
    ///   - hotspotY: 画布坐标下的热点 y（可越界，会被夹取）
    ///   - delaysMs: 逐帧延时（毫秒）；缺项按最后一个值，空数组按 100ms
    static func xcursorData(frames: [NSImage],
                            nominalSize: Int,
                            hotspotX: Int,
                            hotspotY: Int,
                            delaysMs: [Double]) throws -> Data {
        let images = try encodedImages(frames: frames,
                                       nominalSize: nominalSize,
                                       hotspotX: hotspotX,
                                       hotspotY: hotspotY,
                                       delaysMs: delaysMs)
        return assembleXcursor(groups: [(nominal: nominalSize, images: images)])
    }

    // MARK: - 帧延时

    /// 计算每个状态写入 Xcursor 的延时（毫秒，Double，未取整）。
    ///
    /// 优先级（§6.4）：逐帧延时 `frameDelaysMs` → `1000/fps` → 100ms。
    /// 数组长度与帧数对齐；`frameDelaysMs` 短于帧数时用最后一个值补齐。
    static func delaysMs(for item: CursorDisplayItem) -> [Double] {
        let count = item.frames.count
        guard count > 0 else { return [] }

        // 1) 逐帧延时优先
        if let perFrame = item.frameDelaysMs, !perFrame.isEmpty {
            var result: [Double] = []
            result.reserveCapacity(count)
            for index in 0..<count {
                if index < perFrame.count {
                    result.append(perFrame[index])
                } else {
                    result.append(perFrame.last ?? fallbackDelayMs)
                }
            }
            return result
        }

        // 2) 统一 fps → 1000/fps
        if let fps = item.fps, fps.isFinite, fps > 0 {
            return Array(repeating: 1000.0 / fps, count: count)
        }

        // 3) 兜底
        return Array(repeating: fallbackDelayMs, count: count)
    }

    /// Double 毫秒 → Xcursor uint32 毫秒。四舍五入，最小 1ms；非法值按 1ms。
    static func delayMilliseconds(_ value: Double) -> UInt32 {
        guard value.isFinite else { return 1 }
        let rounded = value.rounded()
        guard rounded >= 1 else { return 1 }
        return UInt32(min(rounded, 4_294_967_295.0))
    }

    /// 热点从画布像素坐标换算到 nominal 坐标并夹取到 `0...nominalSize-1`。
    ///
    /// 四舍五入（.rounded()）；热点在画布外时夹到边界，保证写出的文件总能被 Xcursor 读取。
    static func scaledHotspot(_ value: Int, canvasSide: Int, nominalSize: Int) -> Int {
        guard canvasSide > 0, nominalSize > 0 else { return 0 }
        let scaled = (Double(value) * Double(nominalSize) / Double(canvasSide)).rounded()
        let clamped = min(max(scaled, 0), Double(nominalSize - 1))
        return Int(clamped)
    }

    // MARK: - 编码实现

    /// 一张 image chunk 的内容（不含 TOC 项）
    nonisolated private struct XcursorImageChunk {
        let width: Int
        let height: Int
        let xhot: Int
        let yhot: Int
        let delay: UInt32
        /// width*height 个 BGRA（预乘 alpha、小端、首行为图像顶部）
        let pixels: Data
    }

    /// 多尺寸：每个 nominal 生成 N 张 image chunk，打进同一个 Xcursor 文件
    private static func xcursorFileData(frames: [NSImage],
                                        nominalSizes: [Int],
                                        hotspotX: Int,
                                        hotspotY: Int,
                                        delaysMs: [Double]) throws -> Data {
        var groups: [(nominal: Int, images: [XcursorImageChunk])] = []
        groups.reserveCapacity(nominalSizes.count)
        for nominal in nominalSizes {
            let images = try encodedImages(frames: frames,
                                           nominalSize: nominal,
                                           hotspotX: hotspotX,
                                           hotspotY: hotspotY,
                                           delaysMs: delaysMs)
            groups.append((nominal: nominal, images: images))
        }
        return assembleXcursor(groups: groups)
    }

    /// 把帧序列编码成某个 nominal 尺寸下的 image chunk 列表
    private static func encodedImages(frames: [NSImage],
                                      nominalSize: Int,
                                      hotspotX: Int,
                                      hotspotY: Int,
                                      delaysMs: [Double]) throws -> [XcursorImageChunk] {
        guard !frames.isEmpty else { throw LinuxXcursorExportError.emptyFrames }
        // Xcursor 头里的宽高是 uint32，过大的值没有意义；上限对齐常见实现的 0x7FFF
        guard nominalSize > 0, nominalSize <= 0x7FFF else {
            throw LinuxXcursorExportError.invalidNominalSize(nominalSize)
        }

        // 画布 = 帧的真实像素尺寸；同一状态内所有帧必须同尺寸
        guard let first = PoiV2ImageCodec.pixelImage(from: frames[0]),
              first.width > 0, first.height > 0 else {
            throw LinuxXcursorExportError.imageEncodingFailed
        }
        let canvasWidth = first.width
        let canvasHeight = first.height
        for frame in frames {
            guard let cg = PoiV2ImageCodec.pixelImage(from: frame) else {
                throw LinuxXcursorExportError.imageEncodingFailed
            }
            guard cg.width == canvasWidth, cg.height == canvasHeight else {
                throw LinuxXcursorExportError.frameSizeMismatch
            }
        }

        // 下采样用面积平均（抗锯齿），上采样用最近邻（保留像素画）
        let smooth = nominalSize < canvasWidth || nominalSize < canvasHeight
        let xhot = scaledHotspot(hotspotX, canvasSide: canvasWidth, nominalSize: nominalSize)
        let yhot = scaledHotspot(hotspotY, canvasSide: canvasHeight, nominalSize: nominalSize)

        var chunks: [XcursorImageChunk] = []
        chunks.reserveCapacity(frames.count)
        for (index, frame) in frames.enumerated() {
            guard let scaled = PoiV2ImageCodec.scaledImage(frame, side: nominalSize, smooth: smooth) else {
                throw LinuxXcursorExportError.imageEncodingFailed
            }
            let pixels = try bgraPixels(from: scaled, side: nominalSize)

            // 缺项用最后一个延时，空数组用兜底 100ms
            let rawDelay: Double
            if delaysMs.indices.contains(index) {
                rawDelay = delaysMs[index]
            } else if let last = delaysMs.last {
                rawDelay = last
            } else {
                rawDelay = fallbackDelayMs
            }

            chunks.append(XcursorImageChunk(width: nominalSize,
                                            height: nominalSize,
                                            xhot: xhot,
                                            yhot: yhot,
                                            delay: delayMilliseconds(rawDelay),
                                            pixels: pixels))
        }
        return chunks
    }

    /// 按「文件头 + TOC + 依次排列的 image chunk」拼出完整 Xcursor 文件
    private static func assembleXcursor(groups: [(nominal: Int, images: [XcursorImageChunk])]) -> Data {
        let fileHeaderSize = 16
        let tocEntrySize = 12
        let imageHeaderSize = 36
        let imageChunkType: UInt32 = 0xFFFD0002

        var tocCount = 0
        for group in groups { tocCount += group.images.count }

        var toc = Data()
        toc.reserveCapacity(tocCount * tocEntrySize)
        var body = Data()
        var position = UInt32(fileHeaderSize + tocCount * tocEntrySize)

        for group in groups {
            for image in group.images {
                // TOC 项：chunk 类型 / nominal 尺寸 / chunk 绝对偏移
                toc.appendLEUInt32(imageChunkType)
                toc.appendLEUInt32(UInt32(group.nominal))
                toc.appendLEUInt32(position)

                // image chunk 头（36B）
                body.appendLEUInt32(UInt32(imageHeaderSize))
                body.appendLEUInt32(imageChunkType)
                body.appendLEUInt32(UInt32(group.nominal))
                body.appendLEUInt32(1)                       // version
                body.appendLEUInt32(UInt32(image.width))
                body.appendLEUInt32(UInt32(image.height))
                body.appendLEUInt32(UInt32(image.xhot))
                body.appendLEUInt32(UInt32(image.yhot))
                body.appendLEUInt32(image.delay)
                body.append(image.pixels)

                position += UInt32(imageHeaderSize + image.pixels.count)
            }
        }

        var data = Data()
        data.reserveCapacity(fileHeaderSize + toc.count + body.count)
        data.append(contentsOf: Array("Xcur".utf8))
        data.appendLEUInt32(UInt32(fileHeaderSize))
        data.appendLEUInt32(0x0001_0000)
        data.appendLEUInt32(UInt32(tocCount))
        data.append(toc)
        data.append(body)
        return data
    }

    /// 把已缩放到 side×side 的图像转成 Xcursor 需要的像素字节。
    ///
    /// Xcursor 像素 = 32 位小端 ARGB（内存顺序 B,G,R,A），alpha 预乘，首行为图像顶部。
    private static func bgraPixels(from image: NSImage, side: Int) throws -> Data {
        guard side > 0, let cgImage = PoiV2ImageCodec.pixelImage(from: image) else {
            throw LinuxXcursorExportError.imageEncodingFailed
        }
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        // byteOrder32Little + premultipliedFirst：内存里依次 B,G,R,A（小端 ARGB32）
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue
            | CGImageAlphaInfo.premultipliedFirst.rawValue
        guard let context = CGContext(data: nil,
                                      width: side,
                                      height: side,
                                      bitsPerComponent: 8,
                                      bytesPerRow: side * 4,
                                      space: colorSpace,
                                      bitmapInfo: bitmapInfo),
              let buffer = context.data else {
            throw LinuxXcursorExportError.imageEncodingFailed
        }
        context.clear(CGRect(x: 0, y: 0, width: side, height: side))
        context.interpolationQuality = .none
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: side, height: side))

        // CGBitmapContext 的数据缓冲区第 0 行就是图像顶部（与 Xcursor 的像素数组一致），
        // 直接按行拷贝即可；注意不要按用户坐标系再翻一次，否则会出现上下颠倒。
        let rowBytes = side * 4
        let bytes = buffer.bindMemory(to: UInt8.self, capacity: rowBytes * side)
        return Data(bytes: bytes, count: rowBytes * side)
    }

    /// 写一个 UTF-8 文本文件，返回写入字节数
    private static func writeText(_ text: String, to url: URL) throws -> Int {
        let data = Data(text.utf8)
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            throw LinuxXcursorExportError.writeFailed("写入 \(url.lastPathComponent) 失败：\(error.localizedDescription)")
        }
        return data.count
    }
}
