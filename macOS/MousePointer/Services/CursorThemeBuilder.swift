//
//  CursorThemeBuilder.swift
//  MousePointer
//
//  新建空白主题 / 往主题里添加空白鼠标指针状态。
//
//  设计要点：**复用既有的命名约定**。
//  状态 ↔ 文件名走 CURSOR_TYPE_ALIASES 的首个别名（如 Normal → "Normal.cur"），
//  这样 CursorLibraryService.loadThemeCursors 能原样识别回来，
//  不需要为"新建"单独维护一套命名规则。
//

import Foundation
import AppKit

/// 空白主题 / 空白状态相关的错误
nonisolated enum CursorThemeBuilderError: LocalizedError, Equatable {
    case emptyThemeName
    case themeAlreadyExists(String)
    case invalidThemeName(String)
    case unknownState(String)
    case stateAlreadyExists(String)
    case writeFailed(String)

    var errorDescription: String? {
        switch self {
        case .emptyThemeName:
            return L("请填写鼠标指针名称。")
        case .themeAlreadyExists(let name):
            return LF("已经存在名为「%@」的鼠标指针，请换一个名称。", name)
        case .invalidThemeName(let name):
            return LF("「%@」不能用作鼠标指针名称：不能包含 / 或 : 等字符。", name)
        case .unknownState(let name):
            return LF("未知的鼠标指针状态「%@」。", name)
        case .stateAlreadyExists(let name):
            return LF("这个鼠标指针里已经有「%@」了。", name)
        case .writeFailed(let reason):
            return LF("写入失败：%@", reason)
        }
    }
}

nonisolated enum CursorThemeBuilder {
    /// 空白鼠标指针的默认尺寸。32×32 是 Windows 鼠标指针的常见规格，
    /// 也是这套 CUR 编码器最稳的尺寸（24 位 BMP + AND 掩码）。
    static let defaultCursorSide = 32

    /// 状态 → 文件名。
    ///
    /// 用别名表的首个别名：它同时也是 `cursorTypeName(for:infMap:)` 能识别回来的名字。
    /// 取不到别名时退回状态名本身（解析时也会原样保留）。
    static func fileName(forState state: String, isAnimated: Bool = false) -> String {
        let alias = CURSOR_TYPE_ALIASES[state]?.first ?? state
        return "\(alias).\(isAnimated ? "ani" : "cur")"
    }

    // MARK: - 新建主题

    /// 在一个库目录里新建空白主题文件夹。
    /// - Returns: 新主题的文件夹 URL
    @discardableResult
    static func createBlankTheme(in directory: URL,
                                 name: String,
                                 author: String = "",
                                 description: String = "") throws -> URL {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { throw CursorThemeBuilderError.emptyThemeName }
        // 路径分隔符会让主题跑到别处去，直接拒绝
        guard !trimmedName.contains("/"), !trimmedName.contains(":") else {
            throw CursorThemeBuilderError.invalidThemeName(trimmedName)
        }

        let fm = FileManager.default
        let poiURL = directory.appendingPathComponent("\(trimmedName).poi")
        // 与文件夹 / zip / poi 任一重名都拒绝
        let candidates = [
            directory.appendingPathComponent(trimmedName, isDirectory: true),
            poiURL,
            directory.appendingPathComponent("\(trimmedName).zip"),
        ]
        if candidates.contains(where: { fm.fileExists(atPath: $0.path) }) {
            throw CursorThemeBuilderError.themeAlreadyExists(trimmedName)
        }

        // v2：新建项目就是 .poi（MousePointer.json + 空数据源）
        let staging = fm.temporaryDirectory
            .appendingPathComponent("MousePointer_newtheme_\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: staging) }
        do {
            try fm.createDirectory(at: staging, withIntermediateDirectories: true)
            let project = ThemeProject(
                name: trimmedName,
                author: author.trimmingCharacters(in: .whitespacesAndNewlines),
                description: description.trimmingCharacters(in: .whitespacesAndNewlines),
                version: "1.0",
                schemaVersion: PoiV2.schemaVersion,
                states: []
            )
            guard let data = project.encoded() else {
                throw CursorThemeBuilderError.writeFailed("元数据编码失败")
            }
            try data.write(to: staging.appendingPathComponent(ThemeProject.fileName), options: .atomic)
            try ZipUtils.storeContents(folder: staging, to: poiURL)
        } catch {
            // 创建到一半失败就清掉，避免留下残缺文件
            try? fm.removeItem(at: poiURL)
            throw CursorThemeBuilderError.writeFailed(error.localizedDescription)
        }
        return poiURL
    }

    // MARK: - 给状态放内容 / 移除内容

    /// 主题里所有映射到这个状态的文件。
    ///
    /// **必须按加载器同一套别名规则来找**，不能只按规范文件名。
    /// 导入的主题里文件常叫 "Normal Select.ani"，而我们写出去的是 "Normal.cur"；
    /// 只认规范名会导致两个后果（都实测过）：
    ///   - 删不掉：删除去删 "Normal.cur"，而实际文件是 "Normal Select.ani"
    ///   - 变重复：写入时没清掉旧文件，两个文件都映射到 Normal，
    ///     加载后变成 "Normal" 与 "Normal 2" 两个状态
    static func filesForState(_ state: String, in folder: URL) -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
        return files.filter { file in
            guard ["cur", "ani"].contains(file.pathExtension.lowercased()) else { return false }
            let raw = file.deletingPathExtension().lastPathComponent
            return cursorTypeName(for: raw, infMap: nil) == state
        }
    }

    /// 把一个或多个鼠标指针状态**放上图片**，真正落盘。
    ///
    /// 单张图写成静态 `.cur`；多张图写成动态 `.ani`。
    /// 尺寸取自图片本身（沿用 CUR/ANI 编码器的能力）。
    ///
    /// 列表里所有状态本来就"在"（没有内容的只是占位），
    /// 所以这里不叫"添加状态"，而是"给这个状态放内容"。
    /// - Returns: 写出的文件 URL
    @discardableResult
    static func setContent(_ images: [NSImage],
                           forState state: String,
                           in folder: URL,
                           hotspotX: Int = 0,
                           hotspotY: Int = 0,
                           frameRate: Int = 6) throws -> URL {
        guard CURSOR_TYPE_ALIASES[state] != nil else {
            throw CursorThemeBuilderError.unknownState(state)
        }
        guard !images.isEmpty else {
            throw CursorThemeBuilderError.writeFailed("没有可用的图片")
        }

        // 先清掉**所有**映射到这个状态的文件：可能叫规范名，也可能叫 "Normal Select" 这类别名，
        // 扩展名还可能是 cur 或 ani。不清干净就会留下两个文件 → 加载后变成两个状态。
        _ = try? removeContent(forState: state, in: folder)

        let isAnimated = images.count > 1
        let fileURL = folder.appendingPathComponent(fileName(forState: state, isAnimated: isAnimated))
        do {
            let data = isAnimated
                ? try imagesToAni(frames: images, hotspotX: hotspotX,
                                  hotspotY: hotspotY, frameRate: frameRate)
                : try imageToCur(image: images[0], hotspotX: hotspotX, hotspotY: hotspotY)
            try data.write(to: fileURL)
        } catch {
            throw CursorThemeBuilderError.writeFailed(error.localizedDescription)
        }
        return fileURL
    }

    /// 移除某个状态的内容（即从主题里去掉这个鼠标指针）。
    /// 状态的存废由"有没有内容"决定，所以这就是"删除状态"。
    /// - Returns: 是否真的删掉了文件
    @discardableResult
    static func removeContent(forState state: String, in folder: URL) throws -> Bool {
        guard CURSOR_TYPE_ALIASES[state] != nil else {
            throw CursorThemeBuilderError.unknownState(state)
        }
        let targets = filesForState(state, in: folder)
        for url in targets {
            try FileManager.default.removeItem(at: url)
        }
        return !targets.isEmpty
    }

    // MARK: - 精灵图识别

    /// 单张图若是精灵图，推断它由几帧拼成。
    ///
    /// 判据：**一个边是另一个边的整数倍**（倍数 ≥ 2）。
    /// 鼠标指针精灵图就是把等大的帧首尾相接排成一条，参考项目里的 ANI 正是
    /// 8 帧 32×32 → 整图 32×256，高正好是宽的 8 倍。
    /// 正方形图（1:1）不触发，普通大图也不会被误拆。
    ///
    /// - Returns: 帧数；不像精灵图时返回 nil
    static func spriteSheetFrameCount(width: Int, height: Int) -> Int? {
        guard width > 0, height > 0 else { return nil }
        // 纵向排列：高是宽的整数倍
        if height % width == 0, height / width >= 2 { return height / width }
        // 横向排列：宽是高的整数倍
        if width % height == 0, width / height >= 2 { return width / height }
        return nil
    }

    /// 用户选中的图片是否应当按精灵图拆帧。
    /// 只在**只选了一张图**时判断 —— 选了多张就说明用户本来就想做成动画。
    static func spriteSheetFrames(from image: NSImage) -> [NSImage]? {
        let rep = image.representations.first
        let width = rep?.pixelsWide ?? Int(image.size.width)
        let height = rep?.pixelsHigh ?? Int(image.size.height)
        guard let count = spriteSheetFrameCount(width: width, height: height) else { return nil }
        let vertical = height > width
        let frames = splitSpriteSheet(image, into: count, vertical: vertical)
        // 拆出来帧数不对就当作普通单图，避免把用户的图切坏
        return frames.count == count ? frames : nil
    }

    /// 把精灵图按等分切开。`vertical` 为真表示帧是纵向排列的。
    static func splitSpriteSheet(_ image: NSImage, into count: Int, vertical: Bool) -> [NSImage] {
        guard count > 1,
              let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return [image]
        }
        let pixelWidth = CGFloat(cgImage.width)
        let pixelHeight = CGFloat(cgImage.height)
        // 保持点尺寸与像素的比例，切出来的帧在界面里尺寸才正确
        let scale = image.size.width > 0 ? pixelWidth / image.size.width : 1

        var frames: [NSImage] = []
        for index in 0..<count {
            let rect: CGRect
            if vertical {
                let frameHeight = pixelHeight / CGFloat(count)
                rect = CGRect(x: 0, y: CGFloat(index) * frameHeight,
                              width: pixelWidth, height: frameHeight)
            } else {
                let frameWidth = pixelWidth / CGFloat(count)
                rect = CGRect(x: CGFloat(index) * frameWidth, y: 0,
                              width: frameWidth, height: pixelHeight)
            }
            if let cropped = cgImage.cropping(to: rect) {
                frames.append(NSImage(cgImage: cropped,
                                      size: NSSize(width: rect.width / scale,
                                                   height: rect.height / scale)))
            }
        }
        return frames.isEmpty ? [image] : frames
    }

    /// 从任意扩展名（png/jpg/…）读成 NSImage
    static func loadImage(at url: URL) throws -> NSImage {
        guard let image = NSImage(contentsOf: url) else {
            throw CursorThemeBuilderError.writeFailed(LF("无法读取图片：%@", url.lastPathComponent))
        }
        return image
    }

    /// 主题里已经有哪些状态（按同一套命名约定反查文件名）
    static func existingStates(in folder: URL) -> Set<String> {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
        var result = Set<String>()
        for file in files where ["cur", "ani"].contains(file.pathExtension.lowercased()) {
            let raw = file.deletingPathExtension().lastPathComponent
            result.insert(cursorTypeName(for: raw, infMap: nil))
        }
        return result
    }

    /// 还能添加哪些状态：按《鼠标指针状态展示指南》的顺序排列
    static func addableStates(in folder: URL) -> [String] {
        let existing = existingStates(in: folder)
        return CURSOR_TYPE_ALIASES.keys
            .filter { !existing.contains($0) }
            .sorted { cursorTypeSortIndex($0) < cursorTypeSortIndex($1) }
    }

    // MARK: - 内部

    /// 全透明画布
    private static func blankImage(side: Int) throws -> NSImage {
        guard side > 0, side <= 256 else {
            throw CursorThemeBuilderError.writeFailed(LF("尺寸 %lld 超出允许范围", Int64(side)))
        }
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: side, pixelsHigh: side,
            bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0
        ) else {
            throw CursorThemeBuilderError.writeFailed(LF("无法创建 %lld×%lld 画布", Int64(side), Int64(side)))
        }
        // 明确清零：不依赖分配器是否恰好给到零页
        if let data = rep.bitmapData {
            memset(data, 0, rep.bytesPerRow * side)
        }
        let image = NSImage(size: NSSize(width: side, height: side))
        image.addRepresentation(rep)
        return image
    }
}
