//
//  ThemeCategory.swift
//  MousePointer
//
//  创意工坊物品的"品类"。
//
//  背景：目前只有鼠标指针一种作品，但之后可能扩充（鼠标挂件、跟随宠物等）。
//  Steam 创意工坊没有"物品类型"字段，标签是唯一能同时被玩家页面、筛选、
//  API 读取的通用位置，所以品类用**保留标签**表达。
//
//  规则：
//  - 保留标签由发布流程自动写入，不进入用户可编辑的标签列表；
//  - App 内不展示保留标签（WorkshopBrowserView / 项目编辑器的标签区都会过滤）；
//  - Steam 页面可见，方便玩家按品类筛选；
//  - 读取线上作品时，没有保留标签的（旧作品）按鼠标指针处理。
//

import Foundation

/// 作品品类。新增品类时：加一个 case、给出 workshopTag/displayName，
/// 发布与读取逻辑不用改。
nonisolated enum ThemeCategory: String, Codable, CaseIterable {
    case cursor = "cursor"

    static let `default`: ThemeCategory = .cursor

    /// Steam 创意工坊上的可见标签
    var workshopTag: String {
        switch self {
        case .cursor: return "鼠标指针"
        }
    }

    /// App 内展示用的名字（目前不在 App 内展示，保留给未来）
    var displayName: String {
        switch self {
        case .cursor: return L("鼠标指针")
        }
    }

    // MARK: - 保留标签

    /// 是否是品类保留标签（忽略大小写与空格）
    static func isReservedTag(_ tag: String) -> Bool {
        let normalized = normalizeName(tag)
        guard !normalized.isEmpty else { return false }
        return allCases.contains { normalizeName($0.workshopTag) == normalized }
    }

    /// 从线上标签解析品类；没有保留标签的按默认品类（鼠标指针）处理。
    static func fromWorkshopTags(_ tags: [String]) -> ThemeCategory {
        let normalized = tags.map(normalizeName)
        for category in allCases where normalized.contains(normalizeName(category.workshopTag)) {
            return category
        }
        return .default
    }

    /// 过滤掉品类保留标签后的用户标签：保序、去重（忽略大小写与空格）。
    static func userTags(from tags: [String]) -> [String] {
        deduplicated(tags.filter { !isReservedTag($0) })
    }

    /// 发布用标签：品类标签放最前 + 用户标签；去重并限制在 Steam 上限内。
    static func mergedWorkshopTags(userTags: [String], category: ThemeCategory) -> [String] {
        var merged = [category.workshopTag]
        merged.append(contentsOf: ThemeCategory.userTags(from: userTags))
        return Array(ThemeCategory.deduplicated(merged).prefix(ThemeCategory.maxWorkshopTags))
    }

    /// Steam 单个作品的标签上限
    static let maxWorkshopTags = 32

    // MARK: - 辅助

    private static func deduplicated(_ tags: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for tag in tags {
            let trimmed = tag.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let key = normalizeName(trimmed)
            guard seen.insert(key).inserted else { continue }
            result.append(trimmed)
        }
        return result
    }
}
