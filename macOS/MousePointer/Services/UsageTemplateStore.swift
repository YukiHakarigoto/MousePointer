//
//  UsageTemplateStore.swift
//  MousePointer
//
//  使用说明模板的持久化：Application Support/MousePointer/UsageTemplates.json
//  开发页「使用说明」可编辑；收尾生成 Windows/、Linux/ 与根 README 时读取。
//

import Foundation
import CryptoKit

nonisolated final class UsageTemplateStore: @unchecked Sendable {
    static let shared = UsageTemplateStore()

    /// 内置默认模板的版本号：修改默认文案时 +1，
    /// 未自定义过的旧模板会在启动时自动升级到最新默认。
    static let currentDefaultsVersion = 6

    private let lock = NSLock()
    private let fileURL: URL
    private var cached: UsageTemplates
    /// 用户是否手动改过模板（改过则升级默认模板时不覆盖）
    private var isCustom = false

    /// 存储包装：区分「内置默认」与「用户自定义」，并记录默认模板版本
    private struct Stored: Codable {
        var defaultsVersion: Int
        var isCustom: Bool
        var templates: UsageTemplates
    }

    /// - Parameter fileURL: 测试可传临时路径；App 内用默认路径
    init(fileURL: URL? = nil) {
        let url = fileURL ?? UsageTemplateStore.defaultFileURL()
        self.fileURL = url

        var resolved = UsageTemplates.defaults
        var resolvedCustom = false
        var needsSave = false

        if let data = try? Data(contentsOf: url) {
            if let stored = try? JSONDecoder().decode(Stored.self, from: data) {
                if stored.isCustom {
                    resolved = stored.templates
                    resolvedCustom = true
                    // 内容已经和最新内置文案完全一致时，视为默认模板。
                    // 这样用户在 App 里改完、我们把文案收进默认后，之后更新默认模板仍能自动跟随。
                    if stored.templates == UsageTemplates.defaults {
                        resolvedCustom = false
                        needsSave = true
                    }
                } else if stored.defaultsVersion < Self.currentDefaultsVersion {
                    // 内置默认升级了：无自定义内容直接换新默认
                    resolved = .defaults
                    needsSave = true
                } else {
                    resolved = stored.templates
                }
            } else if (try? JSONDecoder().decode(UsageTemplates.self, from: data)) != nil {
                // 旧格式没有「是否自定义」标记：历史上只在页面离开时误存过默认文案，
                // 按默认处理并升级，确保用户能看到最新模板。
                resolved = .defaults
                needsSave = true
            }
        } else {
            needsSave = true
        }

        self.cached = resolved
        self.isCustom = resolvedCustom
        if needsSave {
            self.saveLocked()
        }
    }

    private static func defaultFileURL() -> URL {
        let base = (try? FileManager.default.url(for: .applicationSupportDirectory,
                                                 in: .userDomainMask,
                                                 appropriateFor: nil,
                                                 create: true))
            ?? FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support", isDirectory: true)
        let dir = base.appendingPathComponent("MousePointer", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("UsageTemplates.json")
    }

    var templates: UsageTemplates {
        lock.lock()
        defer { lock.unlock() }
        return cached
    }

    /// 用户自定义内容
    var hasCustomContent: Bool {
        lock.lock()
        defer { lock.unlock() }
        return isCustom
    }

    /// 保存模板；返回是否写盘成功
    @discardableResult
    func update(_ templates: UsageTemplates, isCustom: Bool = true) -> Bool {
        lock.lock()
        cached = templates
        self.isCustom = isCustom
        let success = saveLocked()
        lock.unlock()
        return success
    }

    func resetToDefaults() {
        update(.defaults, isCustom: false)
    }

    /// 调用方已加锁
    @discardableResult
    private func saveLocked() -> Bool {
        let stored = Stored(defaultsVersion: Self.currentDefaultsVersion,
                            isCustom: isCustom,
                            templates: cached)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(stored) else { return false }
        do {
            try data.write(to: fileURL, options: .atomic)
            return true
        } catch {
            AppLog.error(AppLog.ui, "保存使用说明模板失败", error: error)
            return false
        }
    }

    /// 模板指纹：收尾判断派生物是否过期时使用（改文案也会触发重新生成说明文件）
    var revisionHash: String {
        lock.lock()
        let templates = cached
        lock.unlock()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(templates) else { return "" }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    func render(kind: UsageDocKind, context: UsageTemplateContext) -> String {
        let templates = self.templates
        let linuxDirectory = PoiV2Readme.sanitizedThemeDirectoryName(context.themeName)
        return UsageTemplateRenderer.render(kind: kind,
                                            templates: templates,
                                            context: context,
                                            linuxDirectoryName: linuxDirectory)
    }

    func rootReadme(context: UsageTemplateContext) -> String {
        render(kind: .root, context: context)
    }

    func windowsReadme(context: UsageTemplateContext) -> String {
        render(kind: .windows, context: context)
    }

    func linuxInstructions(context: UsageTemplateContext) -> String {
        render(kind: .linux, context: context)
    }
}
