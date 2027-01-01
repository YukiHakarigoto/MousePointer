//
//  ThemeContentStore.swift
//  MousePointer
//
//  编辑器内容写入的统一入口：
//  - v2 主题：写 MousePointer/<State>.png + <State>.json
//  - v1 主题：沿用旧的 CUR/ANI 文件写入
//
//  编辑器不需要关心主题格式；持久化格式在 v2 内切换时只改这一层。
//

import Foundation
import AppKit

nonisolated enum ThemeContentStore {

    /// 状态名会变成文件名/元数据路径的一部分，必须拒绝路径穿越与非法字符。
    static func isValidStateName(_ state: String) -> Bool {
        guard !state.isEmpty,
              state == state.trimmingCharacters(in: .whitespacesAndNewlines),
              !state.hasPrefix("."),
              !state.contains("/"),
              !state.contains("\\"),
              !state.contains(":"),
              !state.contains("\n"),
              !state.contains("\r") else { return false }
        return !state.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
    }

    /// 写入/替换某个状态的内容
    @discardableResult
    static func setContent(_ frames: [NSImage],
                           forState state: String,
                           in folder: URL,
                           hotspotX: Int = 0,
                           hotspotY: Int = 0,
                           frameRate: Int = 6,
                           frameDelaysMs: [Double]? = nil) throws -> URL {
        guard !frames.isEmpty else {
            throw CursorThemeBuilderError.writeFailed("没有可用的图片")
        }
        guard isValidStateName(state) else {
            throw CursorThemeBuilderError.writeFailed("鼠标指针状态名称包含非法字符")
        }

        if PoiV2Store.isV2Project(folder: folder) {
            let delay = Double(max(frameRate, 1)) * (1000.0 / 60.0)
            let delays = frameDelaysMs ?? Array(repeating: delay, count: frames.count)
            let size = PoiV2ImageCodec.pixelSize(of: frames[0])
            let item = CursorDisplayItem(
                id: state,
                name: cursorDisplayName(for: state),
                frames: frames,
                frameCount: frames.count,
                frameDurationMs: delays.first,
                fps: delay > 0 ? 1000.0 / delay : 10.0,
                cursorSize: "\(Int(size.width))x\(Int(size.height))",
                hotspotX: hotspotX,
                hotspotY: hotspotY,
                isAnimated: frames.count > 1,
                image: frames.first,
                sourceURL: nil,
                frameDelaysMs: delays
            )
            return try PoiV2Store.writeState(item, folder: folder)
        }

        // 旧格式没有任意状态的命名规则，只允许已知标准状态。
        guard CURSOR_TYPE_ALIASES[state] != nil else {
            throw CursorThemeBuilderError.unknownState(state)
        }
        return try CursorThemeBuilder.setContent(frames,
                                                 forState: state,
                                                 in: folder,
                                                 hotspotX: hotspotX,
                                                 hotspotY: hotspotY,
                                                 frameRate: frameRate)
    }

    /// 移除某个状态的内容
    @discardableResult
    static func removeContent(forState state: String, in folder: URL) throws -> Bool {
        guard isValidStateName(state) else { return false }
        if PoiV2Store.isV2Project(folder: folder) {
            let existed = !PoiV2Store.stateMetadataFiles(folder: folder)
                .filter { $0.deletingPathExtension().lastPathComponent == state }
                .isEmpty
            try PoiV2Store.removeState(state, folder: folder)
            return existed
        }
        guard CURSOR_TYPE_ALIASES[state] != nil else {
            throw CursorThemeBuilderError.unknownState(state)
        }
        return try CursorThemeBuilder.removeContent(forState: state, in: folder)
    }
}
