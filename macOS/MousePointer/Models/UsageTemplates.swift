//
//  UsageTemplates.swift
//  MousePointer
//
//  使用说明模板：随 .poi / Windows / Linux 分发的说明文本。
//
//  设计：一份「公共说明」+ 三份「平台文件模板」。
//  平台模板里可以用占位符引用公共部分，避免同一段介绍写三遍：
//    {{公共说明}}    渲染时替换成公共说明正文
//    {{主题名}}      当前主题名
//    {{Linux目录名}} Linux 主题目录名（清洗后的安全名字）
//

import Foundation

/// 需要生成/展示的说明文件
nonisolated enum UsageDocKind: String, CaseIterable, Identifiable, Codable, Sendable {
    case root
    case windows
    case linux

    var id: String { rawValue }

    var title: String {
        switch self {
        case .root:    return "根目录 README.md"
        case .windows: return "Windows 使用说明"
        case .linux:   return "Linux 安装说明"
        }
    }

    var fileName: String {
        switch self {
        case .root:    return "README.md"
        case .windows: return "Windows/README.txt"
        case .linux:   return "Linux/安装说明.txt"
        }
    }

    var systemImage: String {
        switch self {
        case .root:    return "doc.text"
        case .windows: return "pc"
        case .linux:   return "terminal"
        }
    }
}

/// 渲染使用说明时需要的项目信息
nonisolated struct UsageTemplateContext: Equatable, Sendable {
    var themeName: String
    var author: String
    var description: String
    var version: String
    var tags: [String]
    var authorURL: String
    var projectURL: String
    var workshopURL: String
    var licenseTitle: String
    var licenseURL: String

    init(themeName: String,
         author: String = "",
         description: String = "",
         version: String = "",
         tags: [String] = [],
         authorURL: String = "",
         projectURL: String = "",
         workshopURL: String = "",
         licenseTitle: String = "",
         licenseURL: String = "") {
        self.themeName = themeName
        self.author = author
        self.description = description
        self.version = version
        self.tags = tags
        self.authorURL = authorURL
        self.projectURL = projectURL
        self.workshopURL = workshopURL
        self.licenseTitle = licenseTitle
        self.licenseURL = licenseURL
    }

    /// 开发页预览用的示例
    static let sample = UsageTemplateContext(
        themeName: "示例鼠标指针",
        author: "示例作者",
        description: "一套可爱的像素风鼠标指针，包含常用鼠标指针状态与动画。",
        version: "1.2",
        tags: ["像素", "可爱", "猫咪"],
        authorURL: "https://space.bilibili.com/1234567",
        projectURL: "https://www.bilibili.com/video/BV1xx411c7mD",
        workshopURL: "https://steamcommunity.com/sharedfiles/filedetails/?id=3628833093",
        licenseTitle: "CC BY-NC-SA 4.0（署名-非商业-相同方式共享）",
        licenseURL: "https://creativecommons.org/licenses/by-nc-sa/4.0/"
    )
}

/// 使用说明模板内容
nonisolated struct UsageTemplates: Codable, Equatable, Sendable {
    /// 公共说明（各平台文件共享的介绍部分）
    var common: String
    /// 根目录 README.md 模板
    var root: String
    /// Windows/README.txt 模板
    var windows: String
    /// Linux/安装说明.txt 模板
    var linux: String

    static var defaults: UsageTemplates {
        UsageTemplates(common: defaultCommon,
                       root: defaultRoot,
                       windows: defaultWindows,
                       linux: defaultLinux)
    }

    // MARK: 默认文案

    static let defaultCommon = """
    # {{主题名}}

    ## 作者

    {{作者}}
    {{作者链接}}

    ## 作品信息

    {{作品简介}}

    {{创意工坊链接}}
    {{作品链接}}
    - 版本：{{版本}}
    - 标签：{{标签}}
    - 许可证：{{许可证}}

    ## 关于 鼠标指针/MousePointer

    Steam 搜索“鼠标指针”或“MousePointer”即可下载。

    鼠标指针/MousePointer 是一款支持 Windows、macOS、Linux 的全平台鼠标指针工具：可以导入、编辑、应用鼠标指针，并允许发布到 Steam 创意工坊。

    Steam 商店页：https://store.steampowered.com/app/4855690

    **想要完整体验（动画、热点、一键应用）：用 鼠标指针/MousePointer 打开随包的 `.poi` 文件。**
    """

    static let defaultRoot = """
    {{公共说明}}

    ## 本压缩包内容

    - `MousePointer.json` / `MousePointer/`：项目数据源（MousePointer App 使用）
    - `Windows/`：Windows 鼠标指针与安装说明（如果包含）
    - `Linux/`：Linux 鼠标指针与安装说明（如果包含）
    - `Cover.png` / `Details.png`：工坊预览图（如果包含）
    - `original/`：导入时的原始文件备份
    - `README.md`：本说明

    ## 平台安装

    - **Windows**：见 `Windows/README.txt`
    - **Linux**：见 `Linux/安装说明.txt`
    - **macOS**：用 鼠标指针/MousePointer App 打开本 `.poi` 文件
    """

    static let defaultWindows = """
    {{公共说明}}

    ## Windows 安装

    方式一（推荐，需要管理员权限）：
      右键 install.inf → 安装
      安装完成后，在「鼠标属性 → 指针」里选择方案「{{主题名}}」。

    方式二（不需要管理员权限）：
      Windows 11：设置 → 辅助功能 → 鼠标指针 → 其他鼠标指针设置
      Windows 10：设置 → 设备 → 鼠标 → 相关设置 → 其他鼠标选项
      → 指针 → 逐个「浏览」选择本文件夹里的 .cur / .ani 文件 → 应用

    说明：
      · 每个鼠标指针状态对应一个文件：静态鼠标指针是 .cur，动态鼠标指针是 .ani。
      · 本文件夹由 鼠标指针/MousePointer 生成。
    """

    static let defaultLinux = """
    {{公共说明}}

    ## Linux 安装

    目标位置：
      ~/.local/share/icons/
      （如果设置了 XDG_DATA_HOME，则用 $XDG_DATA_HOME/icons）
      完整路径写法：${XDG_DATA_HOME:-$HOME/.local/share}/icons

    安装：
      bash install.sh
      或者手动把本目录里的「{{Linux目录名}}」文件夹复制到上面的目标位置

    选择主题：
      GNOME：在 GNOME Tweaks 的「外观」中选择鼠标指针
             或执行 gsettings set org.gnome.desktop.interface cursor-theme '{{Linux目录名}}'
      KDE：在「系统设置 → 颜色与主题」中选择鼠标指针

    提示：如果复制后主题列表里没有出现，注销再登录一次，或重启桌面环境。
    """
}

/// 模板渲染：统一处理占位符，保证三份文件与公共说明一致
nonisolated enum UsageTemplateRenderer {
    static func render(template: String,
                       common: String,
                       context: UsageTemplateContext,
                       linuxDirectoryName: String) -> String {
        var text = template.replacingOccurrences(of: "{{公共说明}}",
                                                 with: common.trimmingCharacters(in: .whitespacesAndNewlines))

        let authorText = context.author.trimmingCharacters(in: .whitespacesAndNewlines)
        text = text.replacingOccurrences(of: "{{作者}}", with: authorText.isEmpty ? "未署名" : authorText)

        let descriptionText = context.description.trimmingCharacters(in: .whitespacesAndNewlines)
        text = text.replacingOccurrences(of: "{{作品简介}}",
                                         with: descriptionText.isEmpty ? "（作者未填写作品简介）" : descriptionText)

        text = text.replacingOccurrences(of: "{{版本}}",
                                         with: context.version.isEmpty ? "1.0" : context.version)
        let tags = context.tags
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        text = text.replacingOccurrences(of: "{{标签}}", with: tags.isEmpty ? "无" : tags.joined(separator: "、"))

        let authorURL = context.authorURL.trimmingCharacters(in: .whitespacesAndNewlines)
        text = text.replacingOccurrences(of: "{{作者链接}}",
                                         with: authorURL.isEmpty ? "" : "作者主页：\(authorURL)")
        let projectURL = context.projectURL.trimmingCharacters(in: .whitespacesAndNewlines)
        text = text.replacingOccurrences(of: "{{作品链接}}",
                                         with: projectURL.isEmpty ? "" : "- 作品主页：\(projectURL)")
        let workshopURL = context.workshopURL.trimmingCharacters(in: .whitespacesAndNewlines)
        text = text.replacingOccurrences(of: "{{创意工坊链接}}",
                                         with: workshopURL.isEmpty ? "" : "- Steam 创意工坊链接：\(workshopURL)")

        let licenseTitle = context.licenseTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let licenseURL = context.licenseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let licenseText: String
        if licenseTitle.isEmpty {
            licenseText = "保留所有权利（All Rights Reserved）"
        } else if licenseURL.isEmpty {
            licenseText = licenseTitle
        } else {
            licenseText = "\(licenseTitle)（\(licenseURL)）"
        }
        text = text.replacingOccurrences(of: "{{许可证}}", with: licenseText)

        text = text.replacingOccurrences(of: "{{主题名}}", with: context.themeName)
        text = text.replacingOccurrences(of: "{{Linux目录名}}", with: linuxDirectoryName)
        // 去掉占位符替换后可能出现的多余连续空行
        while text.contains("\n\n\n") {
            text = text.replacingOccurrences(of: "\n\n\n", with: "\n\n")
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines) + "\n"
    }

    static func render(kind: UsageDocKind,
                       templates: UsageTemplates,
                       context: UsageTemplateContext,
                       linuxDirectoryName: String) -> String {
        let raw: String
        switch kind {
        case .root:    raw = templates.root
        case .windows: raw = templates.windows
        case .linux:   raw = templates.linux
        }
        return render(template: raw,
                      common: templates.common,
                      context: context,
                      linuxDirectoryName: linuxDirectoryName)
    }
}
