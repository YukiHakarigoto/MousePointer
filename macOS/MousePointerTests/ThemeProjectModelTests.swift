//
//  ThemeProjectModelTests.swift
//  MousePointerTests
//
//  项目元数据模型：新增字段的编解码、旧数据兼容、以及更新时保留工坊关联。
//

import Testing
import Foundation
@testable import MousePointer

@Suite("项目元数据模型")
struct ThemeProjectModelTests {

    @Test("新增字段可以往返编解码")
    func roundTripsNewFields() throws {
        var project = ThemeProject(
            name: "测试主题",
            author: "作者甲",
            description: "说明",
            version: "1.2",
            authorMode: .custom,
            authorCustom: "作者甲",
            tags: ["像素", "可爱"]
        )
        project.recordWorkshopPublish(
            publishedFileId: "1234567890",
            steamId: "10000000000000001",
            title: "线上标题",
            authorName: "作者甲",
            remoteDescription: "线上说明",
            remoteTags: ["像素"],
            visibility: "public",
            publishedVersion: "1.2"
        )

        let data = try #require(project.encoded())
        let decoded = try #require(ThemeProject.decode(from: data))

        #expect(decoded.authorMode == .custom)
        #expect(decoded.authorCustom == "作者甲")
        #expect(decoded.tags == ["像素", "可爱"])
        #expect(decoded.workshop?.remoteDescription == "线上说明")
        #expect(decoded.workshop?.remoteTags == ["像素"])
        #expect(decoded.workshop?.visibility == "public")
        #expect(decoded.workshop?.lastPublishedVersion == "1.2")
        #expect(decoded.workshop?.workshopURL == "https://steamcommunity.com/sharedfiles/filedetails/?id=1234567890")
    }

    @Test("许可证默认保留所有权利，可编码解码")
    func licenseRoundTrip() throws {
        var project = ThemeProject(name: "许可证测试")
        #expect(project.license == .allRightsReserved)
        project.license = .ccByNcSa

        let data = try #require(project.encoded())
        let decoded = try #require(ThemeProject.decode(from: data))
        #expect(decoded.license == .ccByNcSa)

        // 旧数据没有 license 字段
        let legacy = """
        { "name": "旧项目" }
        """
        let legacyDecoded = try #require(ThemeProject.decode(from: Data(legacy.utf8)))
        #expect(legacyDecoded.license == .allRightsReserved)
    }

    @Test("旧数据没有新字段时也能解码，不丢作者")
    func decodesLegacyProject() throws {
        let legacy = """
        {
          "name": "旧主题",
          "author": "老作者",
          "description": "旧说明",
          "version": "1.0"
        }
        """.data(using: .utf8)!

        let decoded = try #require(ThemeProject.decode(from: legacy))
        #expect(decoded.name == "旧主题")
        #expect(decoded.author == "老作者")
        // 旧数据里作者名非空 → 视为自定义署名，避免被 Steam 昵称覆盖
        #expect(decoded.authorMode == .custom)
        #expect(decoded.tags.isEmpty)
        #expect(decoded.workshop == nil)
    }

    @Test("旧数据作者为空时默认使用 Steam 昵称")
    func legacyEmptyAuthorDefaultsToSteam() throws {
        let legacy = #"{"name":"未署名","author":"","version":"1.0"}"#.data(using: .utf8)!
        let decoded = try #require(ThemeProject.decode(from: legacy))
        #expect(decoded.authorMode == .steam)
    }

    @Test("更新项目信息不会丢工坊关联与标签")
    func updatingProjectInfoKeepsWorkshop() throws {
        var project = ThemeProject(name: "原名", author: "作者", tags: ["像素"])
        project.recordWorkshopPublish(publishedFileId: "42", steamId: "7", title: "线上")
        project.workshop?.customPosterFile = "poster.png"

        let updated = project.updatingProjectInfo(name: "新名", version: "2.0")

        #expect(updated.name == "新名")
        #expect(updated.version == "2.0")
        #expect(updated.tags == ["像素"])
        #expect(updated.workshop?.publishedFileId == "42")
        #expect(updated.workshop?.customPosterFile == "poster.png")
    }

    @Test("无效字段不会让整份元数据解码失败")
    func toleratesBadFieldTypes() throws {
        let broken = """
        {
          "name": "标题",
          "author": 123,
          "version": ["1", "0"],
          "tags": "not-an-array",
          "workshop": { "publishedFileId": 42 }
        }
        """.data(using: .utf8)!

        let decoded = try #require(ThemeProject.decode(from: broken))
        #expect(decoded.name == "标题")
        #expect(decoded.author == "")
        #expect(decoded.version == "1.0")
        #expect(decoded.tags.isEmpty)
        // workshop 结构体内部字段容错，作品 ID 类型不符时保持为空
        #expect(decoded.workshop?.publishedFileId == nil)
    }

    // MARK: - 版本维护

    @Test("次版本按数字递增，不把 9 进位成 0")
    func nextMinor() {
        #expect(ProjectVersion.nextMinor("1.1") == "1.2")
        #expect(ProjectVersion.nextMinor("1.9") == "1.10")
        #expect(ProjectVersion.nextMinor("2") == "2.1")
        #expect(ProjectVersion.nextMinor("0.0") == "0.1")
    }

    @Test("大版本更新：主版本 +1，次版本归零")
    func nextMajor() {
        #expect(ProjectVersion.nextMajor("1.4") == "2.0")
        #expect(ProjectVersion.nextMajor("1.9") == "2.0")
        #expect(ProjectVersion.nextMajor("2.9.3") == "3.0")
    }

    @Test("发布版本建议：没改过版本时自动 +1，改高了就尊重作者")
    func suggestedPublishVersion() {
        // 首次发布：用当前值
        #expect(ProjectVersion.suggestedPublishVersion(current: "1.0", lastPublished: nil) == "1.0")
        // 没改过：自动给下一个次版本
        #expect(ProjectVersion.suggestedPublishVersion(current: "1.1", lastPublished: "1.1") == "1.2")
        // 比线上还低：提高到下一个次版本，避免发布被拦
        #expect(ProjectVersion.suggestedPublishVersion(current: "1.0", lastPublished: "1.1") == "1.2")
        // 作者已经手动提高：保留
        #expect(ProjectVersion.suggestedPublishVersion(current: "1.5", lastPublished: "1.1") == "1.5")
        // 空版本：从线上版本推下一个
        #expect(ProjectVersion.suggestedPublishVersion(current: "", lastPublished: "2.0") == "2.1")
    }

    @Test("版本低于线上版本时判定为不合法")
    func versionLowerThanPublished() {
        #expect(ProjectVersion.isLowerThanPublished("1.0", lastPublished: "1.1"))
        #expect(!ProjectVersion.isLowerThanPublished("1.1", lastPublished: "1.1"))
        #expect(!ProjectVersion.isLowerThanPublished("1.10", lastPublished: "1.9"))
        #expect(!ProjectVersion.isLowerThanPublished("1.0", lastPublished: nil))
    }

    // MARK: - 链接与小版本按钮

    @Test("作者主页与项目发布页可以往返编解码")
    func roundTripsProjectLinks() throws {
        var project = ThemeProject(name: "带链接")
        project.authorURL = "https://space.bilibili.com/123"
        project.projectURL = "https://www.bilibili.com/video/BV1xx"
        let data = try #require(project.encoded())
        let decoded = try #require(ThemeProject.decode(from: data))
        #expect(decoded.authorURL == "https://space.bilibili.com/123")
        #expect(decoded.projectURL == "https://www.bilibili.com/video/BV1xx")
    }

    @Test("旧数据没有链接字段时默认为空")
    func legacyProjectHasEmptyLinks() throws {
        let legacy = #"{"name":"旧","author":"","version":"1.0"}"#.data(using: .utf8)!
        let decoded = try #require(ThemeProject.decode(from: legacy))
        #expect(decoded.authorURL.isEmpty)
        #expect(decoded.projectURL.isEmpty)
    }

    @Test("更新项目信息不会丢链接")
    func updatingKeepsLinks() {
        var project = ThemeProject(name: "原名")
        project.authorURL = "https://example.com/a"
        project.projectURL = "https://example.com/b"
        let updated = project.updatingProjectInfo(name: "新名")
        #expect(updated.authorURL == "https://example.com/a")
        #expect(updated.projectURL == "https://example.com/b")
    }

    @Test("链接规范化：省略协议时补 https，空白链接保持为空")
    func normalizesLinks() {
        #expect(ProjectLink.normalized("  https://a.com  ") == "https://a.com")
        #expect(ProjectLink.normalized("a.com/page") == "https://a.com/page")
        #expect(ProjectLink.normalized("   ") == "")
    }

    @Test("链接校验：空链接合法，非 http(s) 非法")
    func validatesLinks() {
        #expect(ProjectLink.isValid(""))
        #expect(ProjectLink.isValid("   "))
        #expect(ProjectLink.isValid("https://space.bilibili.com/1"))
        #expect(ProjectLink.isValid("http://example.com"))
        #expect(ProjectLink.isValid("space.bilibili.com/1"))   // 自动补协议后合法
        #expect(!ProjectLink.isValid("ftp://example.com"))
        #expect(!ProjectLink.isValid("not a url"))
        #expect(!ProjectLink.isValid("https://"))
    }

    @Test("版本框上下按钮：只改小版本号，最低到 0")
    func bumpMinorVersion() {
        #expect(ProjectVersion.bumpMinor("1.0", by: 1) == "1.1")
        #expect(ProjectVersion.bumpMinor("1.9", by: 1) == "1.10")
        #expect(ProjectVersion.bumpMinor("1.2", by: -1) == "1.1")
        #expect(ProjectVersion.bumpMinor("1.0", by: -1) == "1.0")   // 不会变成负数
        #expect(ProjectVersion.bumpMinor("1.2.3", by: 1) == "1.3.3")
        #expect(ProjectVersion.bumpMinor("2", by: -1) == "2.0")
    }

    // MARK: - 对外链接

    @Test("作者创意工坊主页链接：只用数字 SteamID 生成")
    func authorWorkshopURL() {
        #expect(ProjectLinkOpener.authorWorkshopURL(steamID: "10000000000000001")
                == URL(string: "https://steamcommunity.com/profiles/10000000000000001/myworkshopfiles/?appid=4855690"))
        #expect(ProjectLinkOpener.authorWorkshopURL(steamID: " 10000000000000001 ") != nil)
        #expect(ProjectLinkOpener.authorWorkshopURL(steamID: "") == nil)
        #expect(ProjectLinkOpener.authorWorkshopURL(steamID: "abc") == nil)
    }

    @Test("ThemeLinks：空值与可用值区分正确")
    func themeLinksAvailability() {
        let empty = ThemeLinks(authorURL: "  ", projectURL: "", authorSteamID: nil)
        #expect(!empty.hasAny)
        #expect(empty.availableAuthorURL == nil)
        #expect(empty.availableProjectURL == nil)
        #expect(empty.availableAuthorWorkshopURL == nil)

        let full = ThemeLinks(authorURL: "https://space.bilibili.com/1",
                              projectURL: "https://www.bilibili.com/video/BV1",
                              authorSteamID: "10000000000000001")
        #expect(full.hasAny)
        #expect(full.availableAuthorURL == "https://space.bilibili.com/1")
        #expect(full.availableProjectURL == "https://www.bilibili.com/video/BV1")
        #expect(full.availableAuthorWorkshopURL != nil)
    }

    // MARK: - 表单修改检测

    @Test("只有首尾空白差异时不算修改")
    func draftSnapshotIgnoresWhitespace() {
        var project = ThemeProject(name: "测试", author: "作者", description: "说明", version: "1.0")
        project.tags = ["像素", "可爱"]
        let edited = project
        var padded = ThemeProject(name: "  测试  ",
                                  author: " 作者 ",
                                  description: " 说明 ",
                                  version: " 1.0 ")
        padded.tags = [" 像素 ", "可爱 "]
        #expect(ProjectDraftSnapshot(project) == ProjectDraftSnapshot(padded))
        _ = edited
    }

    @Test("字段变化会被识别为有修改")
    func draftSnapshotDetectsChanges() {
        let base = ThemeProject(name: "测试", author: "作者", version: "1.0")
        #expect(ProjectDraftSnapshot(base) != ProjectDraftSnapshot(
            base.updatingProjectInfo(name: "新名字")))
        #expect(ProjectDraftSnapshot(base) != ProjectDraftSnapshot(
            base.updatingProjectInfo(version: "1.1")))
        #expect(ProjectDraftSnapshot(base) != ProjectDraftSnapshot(
            base.updatingProjectInfo(tags: ["像素"])))
        #expect(ProjectDraftSnapshot(base) != ProjectDraftSnapshot(
            base.updatingProjectInfo(authorURL: "https://example.com")))
    }

    @Test("更新时版本与线上相同会自动 +1；发布新作品或版本不同则保持")
    func resolvedPublishVersion() {
        #expect(ProjectVersion.resolvedPublishVersion(current: "1.2", lastPublished: "1.2", isUpdating: true) == "1.3")
        #expect(ProjectVersion.resolvedPublishVersion(current: " 1.2 ", lastPublished: "1.2", isUpdating: true) == "1.3")
        #expect(ProjectVersion.resolvedPublishVersion(current: "1.3", lastPublished: "1.2", isUpdating: true) == "1.3")
        #expect(ProjectVersion.resolvedPublishVersion(current: "1.2", lastPublished: "1.2", isUpdating: false) == "1.2")
        #expect(ProjectVersion.resolvedPublishVersion(current: "1.0", lastPublished: nil, isUpdating: true) == "1.0")
        #expect(ProjectVersion.resolvedPublishVersion(current: "1.9", lastPublished: "1.9", isUpdating: true) == "1.10")
        // 低于线上：不阻止发布，自动用线上版本的小版本 +1
        #expect(ProjectVersion.resolvedPublishVersion(current: "1.0", lastPublished: "1.2", isUpdating: true) == "1.3")
        #expect(ProjectVersion.resolvedPublishVersion(current: "1.1", lastPublished: "1.2", isUpdating: true) == "1.3")
    }

    // MARK: - 预览图背景设置

    @Test("手动背景设置随项目元数据往返，旧数据默认为 nil（自动）")
    func posterBackgroundRoundTrip() throws {
        var project = ThemeProject(name: "带背景")
        project.posterBackground = PosterBackground(automatic: false, hue: 0.2,
                                                    saturation: 0.35, lightness: 0.3)
        let data = try #require(project.encoded())
        let decoded = try #require(ThemeProject.decode(from: data))
        #expect(decoded.posterBackground?.automatic == false)
        #expect(decoded.posterBackground?.hue == 0.2)

        let legacy = #"{"name":"旧","version":"1.0"}"#.data(using: .utf8)!
        #expect(try #require(ThemeProject.decode(from: legacy)).posterBackground == nil)
    }

    @Test("更新项目信息可修改背景设置，且不会被重置")
    func updatingPosterBackground() {
        var project = ThemeProject(name: "原名")
        let settings = PosterBackground(automatic: false, hue: 0.5, saturation: 0.3, lightness: 0.2)
        project.posterBackground = settings
        let updated = project.updatingProjectInfo(name: "新名")
        #expect(updated.posterBackground == settings)

        let changed = project.updatingProjectInfo(
            posterBackground: PosterBackground(automatic: true))
        #expect(changed.posterBackground?.automatic == true)
    }

    @Test("表单修改检测会识别背景设置变化")
    func snapshotDetectsPosterBackground() {
        let base = ThemeProject(name: "测试")
        var changed = base
        changed.posterBackground = PosterBackground(automatic: true, hue: 0.1,
                                                    saturation: 0.2, lightness: 0.9)
        #expect(ProjectDraftSnapshot(base) != ProjectDraftSnapshot(changed))
    }

    // MARK: - 工坊作品归属

    @Test("只有作者本人算「自己的已发布作品」")
    func authoredByCurrentUser() {
        #expect(ThemeOriginClassifier.isAuthoredByCurrentUser(
            hasWorkshopInfo: true, ownerSteamID: 7, currentSteamID: 7))
        #expect(!ThemeOriginClassifier.isAuthoredByCurrentUser(
            hasWorkshopInfo: true, ownerSteamID: 7, currentSteamID: 8))
        #expect(!ThemeOriginClassifier.isAuthoredByCurrentUser(
            hasWorkshopInfo: true, ownerSteamID: 7, currentSteamID: nil))
        #expect(!ThemeOriginClassifier.isAuthoredByCurrentUser(
            hasWorkshopInfo: false, ownerSteamID: 7, currentSteamID: 7))
        #expect(!ThemeOriginClassifier.isAuthoredByCurrentUser(
            hasWorkshopInfo: true, ownerSteamID: nil, currentSteamID: 7))
    }
}
