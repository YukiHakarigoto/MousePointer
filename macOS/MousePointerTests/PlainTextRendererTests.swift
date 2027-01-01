//
//  PlainTextRendererTests.swift
//  MousePointerTests
//
//  说明文件转纯文本：导出的 .txt 不应带 Markdown 符号。
//

import Testing
import Foundation
@testable import MousePointer

@Suite("说明文件纯文本")
struct PlainTextRendererTests {

    @Test("去掉标题、加粗、行内代码等 Markdown 符号")
    func stripsMarkdownSymbols() {
        let markdown = """
        # 示例主题

        感谢使用「**示例主题**」。这是一个 `MousePointer` 鼠标指针项目。

        ## 安装

        - 方式一
        - 方式二

        > 提示：随便看看
        """
        let plain = PlainTextRenderer.plainText(from: markdown)
        #expect(!plain.contains("#"))
        #expect(!plain.contains("**"))
        #expect(!plain.contains("`"))
        #expect(!plain.contains("> "))
        #expect(plain.contains("示例主题"))
        #expect(plain.contains("MousePointer"))
        #expect(plain.contains("方式一"))
        #expect(plain.contains("· 方式一"))
    }

    @Test("链接保留文字，去掉地址")
    func stripsLinks() {
        let plain = PlainTextRenderer.plainText(from: "见 [MousePointer 官网](https://example.com)。")
        #expect(plain.contains("MousePointer 官网"))
        #expect(!plain.contains("example.com"))
        #expect(!plain.contains("["))
    }

    @Test("Windows README.txt 不含 Markdown 符号，且保留两种安装方式")
    func windowsReadmeIsPlainText() {
        let text = WindowsCursorThemeExporter.readmeText(themeName: "测试主题")
        #expect(!text.contains("##"))
        #expect(!text.contains("**"))
        #expect(!text.contains("`"))
        #expect(text.contains("右键 install.inf"))
        #expect(text.contains("管理员"))
        #expect(text.contains("辅助功能"))
        #expect(text.contains("其他鼠标指针设置"))
        #expect(text.contains("浏览"))
        #expect(text.contains("测试主题"))
        // Windows 文件保持 CRLF
        #expect(text.contains("\r\n"))
    }

    @Test("连续空行被合并，结尾保留单个换行")
    func normalizesBlankLines() {
        let plain = PlainTextRenderer.plainText(from: "A\n\n\n\nB")
        #expect(plain == "A\n\nB\n")
    }
}
