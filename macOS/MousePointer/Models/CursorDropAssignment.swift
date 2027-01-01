//
//  CursorDropAssignment.swift
//  MousePointer
//
//  多文件拖放按文件名自动分配到鼠标指针状态。
//
//  例：一次拖入 Normal.png、Busy_01.png、Busy_02.png、Text select.png
//  → Normal 拿到 1 帧、Busy 拿到两帧、Text 拿到 1 帧。
//
//  与库导入共用 CursorFilenameMatcher。只在编辑器拖放时将同组文件合并为多帧。
//

import Foundation

/// 一组要写入同一个状态的文件
nonisolated struct CursorDropFileGroup {
    let state: String
    let urls: [URL]
}

nonisolated struct CursorDropAssignmentResult {
    /// 已识别出状态的分组（按状态展示顺序排序，帧按文件名自然排序）
    let groups: [CursorDropFileGroup]
    /// 没能从文件名认出状态的文件
    let unmatched: [URL]
}

nonisolated enum CursorDropAssigner {

    /// 拖放支持的扩展名（图片 + 鼠标指针文件）
    static let supportedExtensions: Set<String> = [
        "png", "jpg", "jpeg", "tif", "tiff", "gif", "bmp", "cur", "ani",
    ]

    static func isSupportedFile(_ url: URL) -> Bool {
        supportedExtensions.contains(url.pathExtension.lowercased())
    }

    /// 文件名 → 规范状态名；认不出来返回 nil
    static func stateName(forFileURL url: URL) -> String? {
        stateName(forFileName: url.deletingPathExtension().lastPathComponent)
    }

    /// 文件名（不含扩展名）→ 规范状态名
    static func stateName(forFileName fileName: String) -> String? {
        CursorFilenameMatcher.state(for: fileName)
    }

    /// 把一批文件按状态分组
    static func assign(_ urls: [URL]) -> CursorDropAssignmentResult {
        var buckets: [String: [URL]] = [:]
        var unmatched: [URL] = []

        for url in urls {
            guard isSupportedFile(url) else {
                unmatched.append(url)
                continue
            }
            if let state = stateName(forFileURL: url) {
                buckets[state, default: []].append(url)
            } else {
                unmatched.append(url)
            }
        }

        let groups = buckets.keys
            .sorted { cursorTypeSortIndex($0) < cursorTypeSortIndex($1) }
            .map { state in
                CursorDropFileGroup(
                    state: state,
                    urls: buckets[state, default: []].sorted(by: naturalFileOrder)
                )
            }
        return CursorDropAssignmentResult(groups: groups, unmatched: unmatched)
    }
}

/// 文件名的自然排序：Busy_2.png 排在 Busy_10.png 前面
nonisolated private func naturalFileOrder(_ lhs: URL, _ rhs: URL) -> Bool {
    lhs.lastPathComponent.localizedStandardCompare(rhs.lastPathComponent) == .orderedAscending
}
