//
//  CursorStateListModel.swift
//  MousePointer
//
//  编辑器左侧「鼠标指针状态」列表的数据模型。
//
//  设计意图：**全部支持的状态永远都在**，列表只区分"有没有内容"。
//  - 有内容：磁盘上存在对应文件，缩略图正常显示，可编辑
//  - 没有内容：留一个占位，点进去也能选中，放一张图就自动落盘
//
//  这样用户不需要"添加 / 删除状态"这两个动作 ——
//  状态的存废由"是否给它放了图"决定，少一层心智负担。
//

import Foundation

/// 列表里的一项
nonisolated struct CursorStateListItem: Identifiable, Equatable {
    let id: String          // 规范状态名，如 "Normal"
    let hasContent: Bool    // 主题里是否已有对应文件

    /// 展示名（英文规范名，与 INF / 系统一致，便于和外部工具对照）
    var displayName: String { id }

    /// 行身份：有无内容算不同的行，但同一状态在同一状态下的身份稳定。
    /// 放图后该行原地更新，而不是重建整个列表（重建会让 List 丢失滚动位置）。
    var rowIdentity: String { "\(id)#\(hasContent ? "on" : "off")" }
}

/// 列表分组的语义类型
nonisolated enum CursorStateGroupKind: String, Sendable {
    case common
    case more
    case alternatives
}

/// 列表分组
nonisolated struct CursorStateListGroup: Identifiable {
    let title: String
    let kind: CursorStateGroupKind
    let items: [CursorStateListItem]
    /// 是否可折叠。「常用」不可折叠：它是日常最常看的一组，收起来只会碍事。
    let isCollapsible: Bool
    let isCollapsedByDefault: Bool

    var id: String { title }
}

nonisolated enum CursorStateListModel {
    static var commonGroupTitle: String { L("常用") }
    static var moreGroupTitle: String { L("更多") }
    static var alternativeGroupTitle: String { L("备选&未识别") }

    /// 常用状态：覆盖日常一定会用到的那些。
    ///
    /// 挑选依据是「用户平时能见到、且改了最容易察觉」：
    /// 基本选择与文本、加载、精确、调整大小的四向与对角、移动、禁用、链接、
    /// 后台工作、帮助、位置。其余（手写笔、缩放、复制、抓取、表格、竖排文本）
    /// 属于特定场景，收进「更多」。
    /// 分组是数据驱动的：不在这个名单里的一律进「更多」，
    /// 以后要调整常用范围，只改这里即可，界面代码不用动。
    static let commonStates: Set<String> = [
        "Normal", "Text", "Busy", "Precision",
        "Alternate", "Diagonal1", "Diagonal2", "Horizontal", "Vertical",
        "Move", "Unavailable", "Link", "Working", "Help", "Location",
    ]

    static func isCommon(_ state: String) -> Bool {
        commonStates.contains(state)
    }

    /// 组装三个分组：常用、更多、备选&未识别。
    /// 顺序遵循《鼠标指针状态展示指南》的既定顺序；备选组永远存在，
    /// 即使为空也显示，因为组头右侧有「添加备选状态」按钮。
    ///
    /// - Parameters:
    ///   - materialized: 主题里已有内容的状态名（可能带重复后缀，如 "Normal 2"）
    ///   - alternativeIDs: 备选组里的鼠标指针状态 ID（未识别项、重复项、自定义项）
    ///   - emptyAlternativeNames: 已创建但还没有内容的备选状态名
    static func groups(materialized: Set<String>,
                       alternativeIDs: [String] = [],
                       emptyAlternativeNames: [String] = []) -> [CursorStateListGroup] {
        // 已有内容的标准状态按规范名归一，去掉 "Normal 2" 这类重复后缀
        let knownContent = Set(materialized.map { baseCursorTypeName($0) })
        let all = CURSOR_TYPE_DISPLAY_ORDER

        func item(_ state: String) -> CursorStateListItem {
            CursorStateListItem(id: state, hasContent: knownContent.contains(state))
        }

        let knownIDs = Set(all)
        var seenAlternatives = Set<String>()
        var alternativeItems: [CursorStateListItem] = []
        for id in emptyAlternativeNames + alternativeIDs
        where !id.isEmpty && !knownIDs.contains(id) {
            guard seenAlternatives.insert(id).inserted else { continue }
            alternativeItems.append(
                CursorStateListItem(id: id, hasContent: materialized.contains(id))
            )
        }

        return [
            CursorStateListGroup(
                title: commonGroupTitle,
                kind: .common,
                items: all.filter { isCommon($0) }.map(item),
                isCollapsible: false,
                isCollapsedByDefault: false),
            CursorStateListGroup(
                title: moreGroupTitle,
                kind: .more,
                items: all.filter { !isCommon($0) }.map(item),
                isCollapsible: true,
                isCollapsedByDefault: true),
            CursorStateListGroup(
                title: alternativeGroupTitle,
                kind: .alternatives,
                items: alternativeItems,
                isCollapsible: false,
                isCollapsedByDefault: false),
        ]
    }
}
