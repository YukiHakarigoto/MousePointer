//
//  CursorStateCatalog.swift
//  MousePointer
//
//  鼠标指针状态的说明文案：什么时候会出现，以及它对应哪些系统鼠标指针。
//  编辑器的右侧面板用它填充「基本信息」的说明行与折叠详情。
//

import Foundation

nonisolated enum CursorStateCatalog {

    /// 每个状态在什么场景下出现。键是主题内的规范状态名。
    static let whenAppears: [String: String] = [
        "Normal":       "平时移动鼠标时",
        "Text":         "鼠标移到可输入文字的地方",
        "Busy":         "某个 App 卡住不响应时（转圈彩球）",
        "Precision":    "需要精确点击时，如画图工具",
        "Alternate":    "按住 Option 拖动文件时",
        "Diagonal1":    "拖拽窗口左上角或右下角",
        "Diagonal2":    "拖拽窗口右上角或左下角",
        "Horizontal":   "拖拽窗口左右边缘",
        "Vertical":     "拖拽窗口上下边缘",
        "Move":         "移动窗口或图标时",
        "Unavailable":  "拖到不能放下的地方",
        "Link":         "悬停在链接上",
        "Working":      "后台有任务在跑，但界面仍可操作",
        "Help":         "悬停在帮助提示上",
        "Location":     "部分 App 里选择位置时",
        "Person":       "部分 App 里选择人物时",
        "Handwriting":  "手写输入或触控板书写时",
        "Crosshair":    "需要精确定位时",
        "ZoomIn":       "放大视图时",
        "ZoomOut":      "缩小视图时",
        "Copy":         "拖动时按住 Option 以复制",
        "Grab":         "抓住画布准备拖动时",
        "Grabbing":     "正在拖动画布时",
        "Cell":         "表格里选择单元格时",
        "VerticalText": "竖排文字里选择文本时",
    ]

    /// 什么时候会出现；未知状态返回 nil，界面据此不显示这一行
    static func whenAppears(for typeName: String) -> String? {
        whenAppears[typeName].map(L)
    }

    /// 该状态会接管的系统鼠标指针标识
    static func systemCursorIDs(for typeName: String) -> [String] {
        CURSOR_NAME_MAPPING[typeName] ?? []
    }
}
