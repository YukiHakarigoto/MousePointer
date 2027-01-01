//
//  ThemeProject.swift
//  MousePointer
//
//  鼠标指针项目元数据。
//  依据《鼠标指针新建内容保存指南》：项目信息保存在鼠标指针项目内的「MousePointer.json」，
//  这样导出/移动主题时作者、描述、版本不会丢失。
//

import Foundation

// MARK: - 创意工坊信息

/// 记录主题与 Steam 创意工坊的关联。
///
/// 为什么必须持久化：`publishedFileId` 是"更新已有作品"的唯一凭据。
/// 丢了它，下次发布就会**重复新建**一个作品，而不是更新原来的。
nonisolated struct WorkshopInfo: Codable, Equatable {
    /// 结构版本，将来改格式时用于兼容判断
    var schemaVersion: Int = 1
    /// 工坊作品 ID（存在即表示"已发布过"或"来自工坊"）
    var publishedFileId: String?
    /// 作者 SteamID（判断"这是不是我发布的"）
    var steamId: String?
    /// 发布时使用的标题（工坊条目名）
    var title: String?
    /// 作者显示名（Steam 昵称，会变）
    var authorName: String?
    /// 首次发布时间（ISO8601）
    var createdAt: String?
    /// 最近一次同步时间（ISO8601）
    var updatedAt: String?
    /// 最低要求 App 版本，低于它不导入
    var minAppVersion: String?
    /// 线上描述（与本地 description 分开存，更新作品时不覆盖线上值）
    var remoteDescription: String?
    /// 线上标签
    var remoteTags: [String]?
    /// 可见性：public / friends / private
    var visibility: String?
    /// 最近一次成功发布的版本号（用于下次自动预填次版本）
    var lastPublishedVersion: String?
    /// 平台返回的最近更新时间（timeUpdated）
    var remoteUpdatedAt: String?
    /// 作品在 Steam 创意工坊的页面链接
    var workshopURL: String?
    /// 用户自选的主预览图文件名（存在主题目录内）。
    /// nil 表示未自选，发布时自动生成。
    var customPosterFile: String?

    init(schemaVersion: Int = 1,
         publishedFileId: String? = nil,
         steamId: String? = nil,
         title: String? = nil,
         authorName: String? = nil,
         createdAt: String? = nil,
         updatedAt: String? = nil,
         minAppVersion: String? = nil,
         remoteDescription: String? = nil,
         remoteTags: [String]? = nil,
         visibility: String? = nil,
         lastPublishedVersion: String? = nil,
         remoteUpdatedAt: String? = nil,
         workshopURL: String? = nil,
         customPosterFile: String? = nil) {
        self.schemaVersion = schemaVersion
        self.publishedFileId = publishedFileId
        self.steamId = steamId
        self.title = title
        self.authorName = authorName
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.minAppVersion = minAppVersion
        self.remoteDescription = remoteDescription
        self.remoteTags = remoteTags
        self.visibility = visibility
        self.lastPublishedVersion = lastPublishedVersion
        self.remoteUpdatedAt = remoteUpdatedAt
        self.workshopURL = workshopURL
        self.customPosterFile = customPosterFile
    }

    /// 手工实现解码：任何字段缺失或类型不符都不能让整个 workshop 段失效。
    /// 合成的解码器会因为缺少 `schemaVersion` 这类字段直接抛错，
    /// 而调用方用 `try?` 接住 → 工坊信息会被**静默丢弃**（这正是 R12 的本质）。
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion   = (try? c.decode(Int.self, forKey: .schemaVersion)) ?? 1
        publishedFileId = try? c.decodeIfPresent(String.self, forKey: .publishedFileId)
        steamId         = try? c.decodeIfPresent(String.self, forKey: .steamId)
        title           = try? c.decodeIfPresent(String.self, forKey: .title)
        authorName      = try? c.decodeIfPresent(String.self, forKey: .authorName)
        createdAt       = try? c.decodeIfPresent(String.self, forKey: .createdAt)
        updatedAt       = try? c.decodeIfPresent(String.self, forKey: .updatedAt)
        minAppVersion   = try? c.decodeIfPresent(String.self, forKey: .minAppVersion)
        remoteDescription = try? c.decodeIfPresent(String.self, forKey: .remoteDescription)
        remoteTags        = try? c.decodeIfPresent([String].self, forKey: .remoteTags)
        visibility        = try? c.decodeIfPresent(String.self, forKey: .visibility)
        lastPublishedVersion = try? c.decodeIfPresent(String.self, forKey: .lastPublishedVersion)
        remoteUpdatedAt      = try? c.decodeIfPresent(String.self, forKey: .remoteUpdatedAt)
        customPosterFile = try? c.decodeIfPresent(String.self, forKey: .customPosterFile)
    }

    /// 是否已关联工坊作品（自己发布的，或订阅来的）
    var isPublished: Bool { publishedFileId?.isEmpty == false }

    /// 用来生成文件名/显示：`<标题>-<作者>`。
    /// 两者都可能缺失，缺失时退回作品 ID，再退回「未命名」。
    var identityName: String {
        let t = title?.trimmingCharacters(in: .whitespacesAndNewlines)
        let a = authorName?.trimmingCharacters(in: .whitespacesAndNewlines)
        switch (t?.isEmpty == false ? t : nil, a?.isEmpty == false ? a : nil) {
        case let (t?, a?): return "\(t)-\(a)"
        case let (t?, nil): return t
        case let (nil, a?): return a
        default: return publishedFileId ?? L("未命名")
        }
    }
}

/// 作品许可证
nonisolated enum ThemeLicense: String, Codable, CaseIterable, Identifiable, Sendable {
    case allRightsReserved
    case cc0
    case ccBy
    case ccBySa
    case ccByNd
    case ccByNc
    case ccByNcSa
    case ccByNcNd

    var id: String { rawValue }

    var title: String {
        switch self {
        case .allRightsReserved: return L("保留所有权利（All Rights Reserved）")
        case .cc0:               return L("CC0 1.0 公共领域")
        case .ccBy:              return L("CC BY 4.0（署名）")
        case .ccBySa:            return L("CC BY-SA 4.0（署名-相同方式共享）")
        case .ccByNd:            return L("CC BY-ND 4.0（署名-禁止演绎）")
        case .ccByNc:            return L("CC BY-NC 4.0（署名-非商业性使用）")
        case .ccByNcSa:          return L("CC BY-NC-SA 4.0（署名-非商业-相同方式共享）")
        case .ccByNcNd:          return L("CC BY-NC-ND 4.0（署名-非商业-禁止演绎）")
        }
    }

    /// 简短说明：在表单里选中后展示
    var summary: String {
        switch self {
        case .allRightsReserved:
            return L("保留所有权利。其他人不能改编或重新分发本作品；如需使用请联系作者。")
        case .cc0:
            return L("公共领域：可自由复制、改编和分发（含商业用途），无需署名。")
        case .ccBy:
            return L("可复制、改编和分发（含商业用途），必须署名作者。")
        case .ccBySa:
            return L("可复制、改编和分发（含商业用途），必须署名，衍生作品需使用相同许可证。")
        case .ccByNd:
            return L("可复制和分发（含商业用途），必须署名，但不能改编作品。")
        case .ccByNc:
            return L("可复制、改编和分发（仅限非商业用途），必须署名。")
        case .ccByNcSa:
            return L("可复制、改编和分发（仅限非商业用途），必须署名，衍生作品需使用相同许可证。")
        case .ccByNcNd:
            return L("可复制和分发（仅限非商业用途），必须署名，但不能改编作品。")
        }
    }

    /// 许可证全文链接（保留所有权利没有对应公开许可）
    var url: URL? {
        switch self {
        case .allRightsReserved: return nil
        case .cc0:               return URL(string: "https://creativecommons.org/publicdomain/zero/1.0/")
        case .ccBy:              return URL(string: "https://creativecommons.org/licenses/by/4.0/")
        case .ccBySa:            return URL(string: "https://creativecommons.org/licenses/by-sa/4.0/")
        case .ccByNd:            return URL(string: "https://creativecommons.org/licenses/by-nd/4.0/")
        case .ccByNc:            return URL(string: "https://creativecommons.org/licenses/by-nc/4.0/")
        case .ccByNcSa:          return URL(string: "https://creativecommons.org/licenses/by-nc-sa/4.0/")
        case .ccByNcNd:          return URL(string: "https://creativecommons.org/licenses/by-nc-nd/4.0/")
        }
    }

    var systemImage: String {
        switch self {
        case .allRightsReserved: return "lock.fill"
        default:                 return "doc.text"
        }
    }
}

/// 作者署名方式
nonisolated enum AuthorMode: String, Codable {
    /// 使用当前登录的 Steam 昵称
    case steam
    /// 作者自定义名称
    case custom
}

// MARK: - 项目元数据

// MARK: - 线上预览图背景

/// 线上预览图的背景设置：自动取色，或作者手动调色。
nonisolated struct PosterBackground: Codable, Equatable, Sendable {
    /// 是否自动取色（默认）
    var automatic: Bool
    /// 色相 0…1
    var hue: Double
    /// 饱和度 0…1
    var saturation: Double
    /// 明度 0…1
    var lightness: Double

    init(automatic: Bool = true,
         hue: Double = 0.5,
         saturation: Double = 0.30,
         lightness: Double = 0.88) {
        self.automatic = automatic
        self.hue = hue
        self.saturation = saturation
        self.lightness = lightness
    }
}

nonisolated struct ThemeProject: Codable, Equatable {
    static let fileName = "MousePointer.json"
    /// 导入时的原始文件备份目录（不参与应用、导出与发布）
    static let originalDirectoryName = "original"
    /// 当前支持的 workshop 结构版本
    static let supportedWorkshopSchemaVersion = 1

    var name: String
    /// 展示用的作者名（Steam 模式下是昵称快照，自定义模式下等于 authorCustom）
    var author: String
    var description: String
    var version: String
    /// 作者署名方式：Steam 昵称 / 自定义
    var authorMode: AuthorMode
    /// 自定义作者名（authorMode = custom 时使用）
    var authorCustom: String
    /// 标签（本地与发布共用；不含品类保留标签）
    var tags: [String]
    /// 作品品类；旧数据没有该字段时按鼠标指针处理
    var category: ThemeCategory
    /// 作品许可证；旧数据没有该字段时按「保留所有权利」处理
    var license: ThemeLicense = .allRightsReserved
    /// 作者主页链接（例如哔哩哔哩个人空间）；可为空
    var authorURL: String
    /// 鼠标指针项目的发布/宣传页链接（例如宣传视频）；可为空
    var projectURL: String
    /// 最近一次写入时间（ISO8601）
    var updatedAt: String?
    /// 线上预览图背景设置；nil 表示使用自动取色
    var posterBackground: PosterBackground?
    /// 创意工坊关联信息；未发布到工坊时为 nil
    var workshop: WorkshopInfo?
    /// 格式版本：1 = 旧版（根目录直接放 .cur/.ani），2 = v2（MousePointer/ 数据源 + 派生物）
    var schemaVersion: Int
    /// 状态名索引（权威来源是 MousePointer/*.json）
    var states: [String]
    /// 用户新增的备选状态名（可能还没有内容；有内容的备选状态同时会出现在 MousePointer/*.json）
    var alternativeStates: [String]
    /// 派生物生成信息；nil 表示从未生成/已过期
    var derived: PoiV2Derived?

    init(name: String,
         author: String = "",
         description: String = "",
         version: String = "1.0",
         authorMode: AuthorMode = .steam,
         authorCustom: String = "",
         tags: [String] = [],
         category: ThemeCategory = .default,
         license: ThemeLicense = .allRightsReserved,
         authorURL: String = "",
         projectURL: String = "",
         posterBackground: PosterBackground? = nil,
         updatedAt: String? = nil,
         workshop: WorkshopInfo? = nil,
         schemaVersion: Int = 1,
         states: [String] = [],
         alternativeStates: [String] = [],
         derived: PoiV2Derived? = nil) {
        self.name = name
        self.author = author
        self.description = description
        self.version = version
        self.authorMode = authorMode
        self.authorCustom = authorCustom
        self.tags = tags
        self.category = category
        self.license = license
        self.authorURL = authorURL
        self.projectURL = projectURL
        self.posterBackground = posterBackground
        self.updatedAt = updatedAt
        self.workshop = workshop
        self.schemaVersion = schemaVersion
        self.states = states
        self.alternativeStates = alternativeStates
        self.derived = derived
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }()

    private static let decoder = JSONDecoder()

    /// 解码。
    /// 手工实现 `init(from:)` 的原因：任何字段缺失或类型不符都不能让整份元数据解码失败，
    /// 否则用户的项目信息会被静默重置为默认值。
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name        = (try? c.decode(String.self, forKey: .name)) ?? ""
        author      = (try? c.decode(String.self, forKey: .author)) ?? ""
        description = (try? c.decode(String.self, forKey: .description)) ?? ""
        version     = (try? c.decode(String.self, forKey: .version)) ?? "1.0"
        // 旧数据没有署名模式：已有作者名的按「自定义」保留，否则用 Steam 昵称
        if let decoded = try? c.decode(AuthorMode.self, forKey: .authorMode) {
            authorMode = decoded
        } else {
            authorMode = author.isEmpty ? .steam : .custom
        }
        authorCustom = (try? c.decode(String.self, forKey: .authorCustom)) ?? ""
        tags         = (try? c.decode([String].self, forKey: .tags)) ?? []
        // 旧项目没有品类：默认鼠标指针；遇到未来版本的新品类也回退为默认，
        // 不让整份元数据解码失败。
        category     = (try? c.decodeIfPresent(ThemeCategory.self, forKey: .category)) ?? .default
        license      = (try? c.decodeIfPresent(ThemeLicense.self, forKey: .license)) ?? .allRightsReserved
        authorURL    = (try? c.decode(String.self, forKey: .authorURL)) ?? ""
        projectURL   = (try? c.decode(String.self, forKey: .projectURL)) ?? ""
        posterBackground = try? c.decodeIfPresent(PosterBackground.self, forKey: .posterBackground)
        updatedAt   = try? c.decodeIfPresent(String.self, forKey: .updatedAt)
        workshop    = try? c.decodeIfPresent(WorkshopInfo.self, forKey: .workshop)
        // 旧数据没有 workshopURL：按 publishedFileId 补上
        if var info = workshop, info.workshopURL == nil,
           let id = info.publishedFileId, !id.isEmpty {
            info.workshopURL = Self.workshopPageURLString(publishedFileId: id)
            workshop = info
        }
        schemaVersion = (try? c.decodeIfPresent(Int.self, forKey: .schemaVersion)) ?? 1
        states      = (try? c.decode([String].self, forKey: .states)) ?? []
        alternativeStates = (try? c.decodeIfPresent([String].self, forKey: .alternativeStates)) ?? []
        derived     = try? c.decodeIfPresent(PoiV2Derived.self, forKey: .derived)
    }

    static func decode(from data: Data) -> ThemeProject? {
        try? decoder.decode(ThemeProject.self, from: data)
    }

    func encoded() -> Data? {
        var copy = self
        copy.updatedAt = ISO8601DateFormatter().string(from: Date())
        return try? Self.encoder.encode(copy)
    }

    /// 展示用作者名：优先 author 快照，其次 authorCustom
    var displayAuthor: String {
        let primary = author.trimmingCharacters(in: .whitespacesAndNewlines)
        if !primary.isEmpty { return primary }
        return authorCustom.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 只更新项目信息字段，保留工坊关联、标签等其它内容。
    /// 需求背景：直接构造新的 ThemeProject 会把 workshop 段整个丢掉，
    /// 导致「改一次作者名就再也更新不了已发布作品」。
    func updatingProjectInfo(name: String? = nil,
                             author: String? = nil,
                             description: String? = nil,
                             version: String? = nil,
                             authorMode: AuthorMode? = nil,
                             authorCustom: String? = nil,
                             tags: [String]? = nil,
                             authorURL: String? = nil,
                             projectURL: String? = nil,
                             posterBackground: PosterBackground? = nil,
                             license: ThemeLicense? = nil) -> ThemeProject {
        var copy = self
        if let name { copy.name = name }
        if let author { copy.author = author }
        if let description { copy.description = description }
        if let version { copy.version = version }
        if let authorMode { copy.authorMode = authorMode }
        if let authorCustom { copy.authorCustom = authorCustom }
        if let tags { copy.tags = tags }
        if let authorURL { copy.authorURL = authorURL }
        if let projectURL { copy.projectURL = projectURL }
        if let posterBackground { copy.posterBackground = posterBackground }
        if let license { copy.license = license }
        return copy
    }

    // MARK: 创意工坊辅助

    /// 工坊作品页面链接
    static func workshopPageURLString(publishedFileId: String) -> String? {
        let trimmed = publishedFileId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, UInt64(trimmed) != nil else { return nil }
        return "https://steamcommunity.com/sharedfiles/filedetails/?id=\(trimmed)"
    }

    private static func nowString() -> String {
        ISO8601DateFormatter().string(from: Date())
    }

    /// 自己发布（或更新）后记录同步结果。
    /// `createdAt` 只在首次记录，用于区分"首次发布"与"后续更新"。
    mutating func recordWorkshopPublish(publishedFileId: String,
                                        steamId: String?,
                                        title: String? = nil,
                                        authorName: String? = nil,
                                        remoteDescription: String? = nil,
                                        remoteTags: [String]? = nil,
                                        visibility: String? = nil,
                                        publishedVersion: String? = nil) {
        var info = workshop ?? WorkshopInfo()
        if info.publishedFileId != publishedFileId {
            // 新条目只能沿用本地封面，不能继承另一个条目的线上版本、作者或时间。
            info = WorkshopInfo(customPosterFile: info.customPosterFile)
        }
        info.publishedFileId = publishedFileId
        if let steamId { info.steamId = steamId }
        if let title { info.title = title }
        if let authorName { info.authorName = authorName }
        if let remoteDescription { info.remoteDescription = remoteDescription }
        if let remoteTags { info.remoteTags = ThemeCategory.userTags(from: remoteTags) }
        if let visibility { info.visibility = visibility }
        if let publishedVersion { info.lastPublishedVersion = publishedVersion }
        info.workshopURL = Self.workshopPageURLString(publishedFileId: publishedFileId)
        let now = Self.nowString()
        if info.createdAt == nil { info.createdAt = now }
        info.updatedAt = now
        workshop = info
    }

    /// 从工坊订阅/下载后记录来源信息。
    /// 与 `recordWorkshopPublish` 的区别：这里记的是**别人的**作品，
    /// `steamId` 是原作者而不是本机用户。
    mutating func recordWorkshopImport(publishedFileId: String,
                                       ownerSteamId: String?,
                                       title: String?,
                                       authorName: String?,
                                       minAppVersion: String? = nil) {
        var info = workshop ?? WorkshopInfo()
        info.publishedFileId = publishedFileId
        info.steamId = ownerSteamId
        info.title = title
        info.authorName = authorName
        info.minAppVersion = minAppVersion
        info.workshopURL = Self.workshopPageURLString(publishedFileId: publishedFileId)
        let now = Self.nowString()
        if info.createdAt == nil { info.createdAt = now }
        info.updatedAt = now
        workshop = info
    }
}

// MARK: - 项目版本维护

/// 发布时帮作者维护版本号。
///
/// 规则（与设计文档一致）：
/// - 从未发布：不自动改，作者填什么就是什么（默认 1.0）
/// - 再次发布且作者没改过版本：自动给出次版本 +1（1.1 → 1.2，1.9 → 1.10）
/// - 「大版本更新」：主版本 +1，次版本归零（1.x → 2.0）
nonisolated enum ProjectVersion {

    /// 次版本 +1。按数字递增，不把 9 进位成 0（1.9 → 1.10）。
    static func nextMinor(_ version: String) -> String {
        var parts = version.split(separator: ".").map { Int($0) ?? 0 }
        if parts.isEmpty { return "1.1" }
        if parts.count == 1 { parts.append(0) }
        parts[1] += 1
        return parts.map(String.init).joined(separator: ".")
    }

    /// 主版本 +1，次版本与修订号归零。
    static func nextMajor(_ version: String) -> String {
        let parts = version.split(separator: ".").map { Int($0) ?? 0 }
        let major = (parts.first ?? 1) + 1
        return "\(major).0"
    }

    /// 打开发布表单时建议的版本。
    /// - 从未发布 → 用当前值（空则 1.0）
    /// - 当前值与线上相同、或比线上还小 → 自动给出下一个次版本
    /// - 作者已经手动提高过 → 尊重作者
    static func suggestedPublishVersion(current: String,
                                        lastPublished: String?) -> String {
        let trimmed = current.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let last = lastPublished?.trimmingCharacters(in: .whitespacesAndNewlines),
              !last.isEmpty else {
            return trimmed.isEmpty ? "1.0" : trimmed
        }
        if trimmed.isEmpty || AppVersion.compare(trimmed, last) <= 0 {
            return nextMinor(last)
        }
        return trimmed
    }

    /// 小版本号加减（版本框左侧的上下按钮用）。
    /// 只调整第二段：1.0 → 1.1；1.2.3 → 1.3.3；已经是最小值时不再减少。
    static func bumpMinor(_ version: String, by delta: Int) -> String {
        var parts = version.split(separator: ".").map { Int($0) ?? 0 }
        if parts.isEmpty { parts = [1, 0] }
        if parts.count == 1 { parts.append(0) }
        parts[1] = max(parts[1] + delta, 0)
        return parts.map(String.init).joined(separator: ".")
    }

    /// 本次实际会发布的版本：
    /// 更新已发布作品时，如果作者填的版本与线上相同，自动把小版本号 +1。
    static func resolvedPublishVersion(current: String,
                                       lastPublished: String?,
                                       isUpdating: Bool) -> String {
        let trimmed = current.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let lastPublished, isUpdating else { return trimmed }
        // 与线上相同或更低：自动用线上版本的小版本 +1，保证线上版本不会倒退
        guard AppVersion.compare(trimmed, lastPublished) <= 0 else { return trimmed }
        return bumpMinor(lastPublished, by: 1)
    }

    /// 发布前校验：版本不能小于线上版本
    static func isLowerThanPublished(_ version: String, lastPublished: String?) -> Bool {
        guard let last = lastPublished, !last.isEmpty else { return false }
        return AppVersion.compare(version, last) < 0
    }
}

// MARK: - 表单草稿快照

/// 表单里可编辑、需要判断「是否有未保存修改」的字段快照。
/// 比较前先去掉首尾空白，避免鼠标指针进出输入框造成误判。
nonisolated struct ProjectDraftSnapshot: Equatable {
    var name: String
    var description: String
    var authorMode: AuthorMode
    var author: String
    var authorCustom: String
    var version: String
    var tags: [String]
    var license: ThemeLicense
    var authorURL: String
    var projectURL: String
    var posterBackground: PosterBackground?

    init(_ project: ThemeProject) {
        name = project.name.trimmingCharacters(in: .whitespacesAndNewlines)
        description = project.description.trimmingCharacters(in: .whitespacesAndNewlines)
        authorMode = project.authorMode
        author = project.author.trimmingCharacters(in: .whitespacesAndNewlines)
        authorCustom = project.authorCustom.trimmingCharacters(in: .whitespacesAndNewlines)
        version = project.version.trimmingCharacters(in: .whitespacesAndNewlines)
        tags = project.tags
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        license = project.license
        authorURL = project.authorURL.trimmingCharacters(in: .whitespacesAndNewlines)
        projectURL = project.projectURL.trimmingCharacters(in: .whitespacesAndNewlines)
        posterBackground = project.posterBackground
    }
}

// MARK: - 链接规范化

nonisolated enum ProjectLink {
    /// 规范化用户填写的链接：去首尾空白；**没有协议**时补 https://。
    /// 已经带协议的保持原样（是否允许由 isValid 判断）。
    static func normalized(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if trimmed.contains("://") { return trimmed }
        return "https://" + trimmed
    }

    /// 空字符串视为合法（链接可选）；非空时必须是 http(s) 链接。
    static func isValid(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }
        // 不允许空白；已带协议但又不是 http(s) 的（ftp:// 等）直接拒绝
        guard !trimmed.contains(where: { $0.isWhitespace }) else { return false }
        if trimmed.contains("://"),
           !trimmed.hasPrefix("http://"),
           !trimmed.hasPrefix("https://") {
            return false
        }
        guard let url = URL(string: normalized(trimmed)),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host, !host.isEmpty else { return false }
        return true
    }
}

// MARK: - 版本比较

nonisolated enum AppVersion {
    /// 当前 App 版本（取 Info.plist 的 CFBundleShortVersionString）
    static var current: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
    }

    /// 比较两个点分版本号。
    /// **不能直接字符串比较** —— 那样 "1.10" 会被判为小于 "1.9"。
    /// 返回：lhs < rhs 为 -1，相等为 0，lhs > rhs 为 1。
    static func compare(_ lhs: String, _ rhs: String) -> Int {
        let a = lhs.split(separator: ".").map { Int($0) ?? 0 }
        let b = rhs.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0
            let y = i < b.count ? b[i] : 0
            if x != y { return x < y ? -1 : 1 }
        }
        return 0
    }

    /// 当前 App 版本是否满足最低要求
    static func satisfies(minimum: String?) -> Bool {
        guard let minimum, !minimum.isEmpty else { return true }
        return compare(current, minimum) >= 0
    }
}
