//
//  WorkshopPreviewFiles.swift
//  MousePointer
//
//  上传到创意工坊的预览图文件名约定。
//
//  Steam 的附加预览图会保留上传时的**原始文件名**（GetQueryUGCAdditionalPreview
//  返回 pchOriginalFileName），App 就靠这个文件名在画廊里认出自己需要的那张图。
//

import Foundation

nonisolated enum WorkshopPreviewFiles {
    /// 不透明状态总览：给 Steam 画廊展示用
    static let galleryOverview = "MousePointer-gallery-overview.png"
    /// 透明主图：给 App 内卡片/详情用
    static let appCover = "MousePointer-app-cover.png"
    /// 透明状态总览（3×6）：给 App 内「鼠标指针状态」列表模式裁切用
    static let appStates = "MousePointer-app-states.png"
}
