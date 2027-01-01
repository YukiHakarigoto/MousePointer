//
//  CursorDropImport.swift
//  MousePointer
//
//  拖放导入：把访达拖进来的文件统一读成"帧序列 + 热点 + 帧率"。
//
//  之前编辑器只认普通图片；从访达把 .cur / .ani 拖到左侧状态行会报"无法读取图片"。
//  这里集中处理三种输入：
//  - .cur：解析成单帧，并带上文件自带的热点
//  - .ani：解析成多帧，并带上文件自带的热点与帧率
//  - 普通图片：交给 CursorThemeBuilder.loadImage；精灵图由编辑器在导入前检测并弹窗确认
//

import Foundation
import AppKit

/// 一次拖放的解析结果
nonisolated struct CursorDropImportResult {
    /// 读到的帧序列（按拖入顺序拼接）
    var frames: [NSImage]
    /// 鼠标指针文件自带的热点；拖入的只是普通图片时为 nil
    var hotspotX: Int?
    var hotspotY: Int?
    /// 鼠标指针文件自带的帧率；普通图片为 nil
    var fps: Double?
    /// 需要提示给用户的额外信息（例如精灵图拆分）
    var notice: String?
    var frameDelaysMs: [Double]? = nil

    func delays(appendingTo item: CursorDisplayItem?, fallbackRate: Int) -> [Double] {
        let prefix = item?.editingDelays ?? []
        let delay = item?.frameDurationMs ?? Double(fallbackRate) * (1000.0 / 60.0)
        return prefix + (frameDelaysMs ?? Array(repeating: delay, count: frames.count))
    }
}

extension CursorDisplayItem {
    nonisolated var editingDelays: [Double] {
        if let frameDelaysMs, frameDelaysMs.count == frames.count { return frameDelaysMs }
        let fallback = frameDurationMs ?? (1000 / max(fps ?? 10, 1))
        return Array(repeating: fallback, count: frames.count)
    }
}

nonisolated enum CursorDropImporter {

    /// 是否为支持直接解析的鼠标指针文件
    static func isCursorFileURL(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        return ext == "cur" || ext == "ani"
    }

    /// 把拖入的文件读成帧序列。
    /// 多个文件按拖入顺序拼接；热点与帧率取**第一个**鼠标指针文件的值。
    static func load(from urls: [URL]) throws -> CursorDropImportResult {
        var frames: [NSImage] = []
        var hotspotX: Int?
        var hotspotY: Int?
        var fps: Double?
        var notice: String?
        var cursorFileCount = 0
        var delays: [Double?] = []

        for url in urls {
            switch url.pathExtension.lowercased() {
            case "ani":
                let parsed = try parseAniFile(url: url, name: url.lastPathComponent)
                let split = splitFrames(from: parsed.image,
                                        frameCount: max(parsed.frameCount, 1))
                frames.append(contentsOf: split)
                for index in split.indices {
                    if let values = parsed.frameDelaysMs, values.indices.contains(index) {
                        delays.append(values[index])
                    } else { delays.append(parsed.frameDurationMs) }
                }
                if hotspotX == nil {
                    hotspotX = parsed.hotspotX
                    hotspotY = parsed.hotspotY
                }
                if fps == nil { fps = parsed.fps }
                cursorFileCount += 1
            case "cur":
                let parsed = try parseCurFile(url: url, name: url.lastPathComponent)
                frames.append(parsed.image)
                delays.append(nil)
                if hotspotX == nil {
                    hotspotX = parsed.hotspotX
                    hotspotY = parsed.hotspotY
                }
                cursorFileCount += 1
            default:
                frames.append(try CursorThemeBuilder.loadImage(at: url))
                delays.append(nil)
            }
        }

        guard !frames.isEmpty else {
            throw CursorThemeBuilderError.writeFailed("没有读到可用的图片或鼠标指针文件")
        }

        // 普通图片不再在这里静默拆精灵图：编辑器会在导入前检测并弹出切图确认。
        // 自动检测没把握时先作为单帧导入。

        // 新导入的图片统一补透明边到正方形；已有库内容不受影响。
        if let normalized = SquareCanvasNormalizer.normalize(frames: frames) {
            frames = normalized.frames
            if let x = hotspotX { hotspotX = x + normalized.offsetX }
            if let y = hotspotY { hotspotY = y + normalized.offsetY }
            if normalized.didPad {
                notice = LF("已补全透明像素至正方形（%lld×%lld）", Int64(normalized.side), Int64(normalized.side))
            }
        }

        return CursorDropImportResult(frames: frames,
                                      hotspotX: hotspotX,
                                      hotspotY: hotspotY,
                                      fps: fps,
                                      notice: notice,
                                      frameDelaysMs: fps.map { rate in delays.map { $0 ?? (1000 / rate) } })
    }
}
