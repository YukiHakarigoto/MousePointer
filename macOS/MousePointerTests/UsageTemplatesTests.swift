//
//  UsageTemplatesTests.swift
//  MousePointerTests
//
//  使用说明模板：默认文案、占位符渲染、模板持久化与指纹变化。
//

import Testing
import Foundation
@testable import MousePointer

@Suite("使用说明模板")
struct UsageTemplatesTests {

    @Test("默认模板渲染后没有残留占位符，且包含主题名")
    func defaultsRenderCleanly() {
        let templates = UsageTemplates.defaults
        for kind in UsageDocKind.allCases {
            let text = UsageTemplateRenderer.render(
                kind: kind,
                templates: templates,
                context: UsageTemplateContext(
                    themeName: "测试主题",
                    author: "示例作者",
                    description: "示例作品简介",
                    version: "1.2",
                    tags: ["像素", "可爱"],
                    authorURL: "https://example.com/author",
                    projectURL: "https://example.com/project",
                    workshopURL: "https://steamcommunity.com/sharedfiles/filedetails/?id=123",
                    licenseTitle: "CC BY 4.0",
                    licenseURL: "https://creativecommons.org/licenses/by/4.0/"
                ),
                linuxDirectoryName: "测试主题"
            )
            #expect(!text.contains("{{"), "\(kind) 渲染后仍有占位符")
            #expect(text.contains("测试主题"))
            #expect(text.contains("MousePointer"))
            #expect(text.contains("作者主页：https://example.com/author"))
            #expect(text.contains("Steam 创意工坊链接：https://steamcommunity.com/sharedfiles/filedetails/?id=123"))
            #expect(text.contains("- 作品主页：https://example.com/project"))
            #expect(text.contains("CC BY 4.0"))
            #expect(text.contains("creativecommons.org"))
            #expect(text.contains("1.2"))
            #expect(text.contains("像素、可爱"))
        }
    }

    @Test("旧格式模板文件会自动升级到最新默认")
    func migratesLegacyTemplateFile() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("UsageTemplatesLegacy_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let fileURL = dir.appendingPathComponent("UsageTemplates.json")

        // 模拟旧版（没有版本/自定义包装）
        let legacy = UsageTemplates.defaults
        try JSONEncoder().encode(legacy).write(to: fileURL)

        let store = UsageTemplateStore(fileURL: fileURL)
        #expect(store.templates == .defaults)
        #expect(store.hasCustomContent == false)

        // 新格式包装已写回
        let data = try Data(contentsOf: fileURL)
        let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        #expect(object?["defaultsVersion"] as? Int == UsageTemplateStore.currentDefaultsVersion)
    }

    @Test("自定义模板不会被默认升级覆盖")
    func preservesCustomTemplateOnUpgrade() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("UsageTemplatesCustom_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let fileURL = dir.appendingPathComponent("UsageTemplates.json")

        let store = UsageTemplateStore(fileURL: fileURL)
        var custom = UsageTemplates.defaults
        custom.common = "# 我的自定义说明"
        #expect(store.update(custom, isCustom: true))
        #expect(store.hasCustomContent)

        let reloaded = UsageTemplateStore(fileURL: fileURL)
        #expect(reloaded.templates.common == "# 我的自定义说明")
        #expect(reloaded.hasCustomContent)
        reloaded.resetToDefaults()
        #expect(reloaded.hasCustomContent == false)
    }

    @Test("平台模板能引用公共说明与变量")
    func rendersPlaceholders() {
        let templates = UsageTemplates(
            common: "【公共段】",
            root: "{{公共说明}}\n根：{{主题名}}",
            windows: "{{公共说明}}\nWin：{{主题名}}",
            linux: "{{公共说明}}\nDir：{{Linux目录名}}"
        )

        let context = UsageTemplateContext(themeName: "猫猫", author: "示例作者", description: "示例作品简介")
        let root = UsageTemplateRenderer.render(kind: .root, templates: templates,
                                                context: context, linuxDirectoryName: "猫猫")
        #expect(root.contains("【公共段】"))
        #expect(root.contains("根：猫猫"))

        let linux = UsageTemplateRenderer.render(kind: .linux, templates: templates,
                                                 context: context, linuxDirectoryName: "猫猫-Linux")
        #expect(linux.contains("Dir：猫猫-Linux"))
    }

    @Test("默认 Windows 说明包含两种安装方式")
    func windowsDefaultsCoverBothWays() {
        let text = UsageTemplateRenderer.render(
            kind: .windows,
            templates: .defaults,
            context: UsageTemplateContext(themeName: "示例", author: "示例作者", description: "示例作品简介"),
            linuxDirectoryName: "示例"
        )
        #expect(text.contains("右键 install.inf"))
        #expect(text.contains("管理员"))
        #expect(text.contains("辅助功能"))
        #expect(text.contains("其他鼠标指针设置"))
        #expect(text.contains("浏览"))
    }

    @Test("默认 Linux 说明包含路径、命令与桌面入口")
    func linuxDefaultsCoverInstallSteps() {
        let text = UsageTemplateRenderer.render(
            kind: .linux,
            templates: .defaults,
            context: UsageTemplateContext(themeName: "示例", author: "示例作者", description: "示例作品简介"),
            linuxDirectoryName: "示例-Linux"
        )
        #expect(text.contains("~/.local/share/icons"))
        #expect(text.contains("XDG_DATA_HOME"))
        #expect(text.contains("bash install.sh"))
        #expect(text.contains("GNOME"))
        #expect(text.contains("KDE"))
        #expect(text.contains("示例-Linux"))
    }

    @Test("模板保存到磁盘并可重新读取；指纹随内容变化")
    func storePersistsAndHashes() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("UsageTemplatesTests_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let fileURL = dir.appendingPathComponent("UsageTemplates.json")

        let store = UsageTemplateStore(fileURL: fileURL)
        #expect(store.templates == .defaults)
        let defaultHash = store.revisionHash

        var custom = UsageTemplates.defaults
        custom.common = "# 自定义公共说明"
        #expect(store.update(custom))
        #expect(store.revisionHash != defaultHash)

        let reloaded = UsageTemplateStore(fileURL: fileURL)
        #expect(reloaded.templates.common == "# 自定义公共说明")

        reloaded.resetToDefaults()
        #expect(reloaded.templates == .defaults)
        #expect(reloaded.revisionHash == defaultHash)
    }
}

@Suite("使用说明模板默认升级")
struct UsageTemplatesDefaultPromotionTests {
    @Test("自定义内容与最新默认一致时自动归为默认")
    func promotesMatchingCustomContent() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("UsageTemplatesPromote_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let fileURL = dir.appendingPathComponent("UsageTemplates.json")

        let store = UsageTemplateStore(fileURL: fileURL)
        #expect(store.update(UsageTemplates.defaults, isCustom: true))
        #expect(store.hasCustomContent)

        let reloaded = UsageTemplateStore(fileURL: fileURL)
        #expect(reloaded.hasCustomContent == false)
        #expect(reloaded.templates == .defaults)
    }
}
