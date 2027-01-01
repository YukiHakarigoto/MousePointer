//
//  SyntaxTextEditor.swift
//  MousePointer
//
//  带 Markdown / 占位符高亮的文本编辑器（开发页「使用说明」用）。
//
//  用 NSTextView 承载：底层文本仍是纯文本，只有显示属性由正则高亮，
//  所以保存/预览拿到的永远是无格式原文。
//

import SwiftUI
import AppKit

struct SyntaxTextEditor: NSViewRepresentable {
    @Binding var text: String
    var minHeight: CGFloat = 130
    var fontSize: CGFloat = 12

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text, fontSize: fontSize)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder

        let textView = HighlightingTextView()
        textView.isEditable = true
        textView.isSelectable = true
        textView.isRichText = true
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.drawsBackground = false
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainerInset = NSSize(width: 8, height: 8)
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false

        textView.delegate = context.coordinator
        context.coordinator.attach(textView: textView)
        textView.string = text
        context.coordinator.highlightNow()

        scrollView.documentView = textView
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = context.coordinator.textView else { return }
        if textView.string != text {
            let selection = textView.selectedRange()
            textView.string = text
            textView.setSelectedRange(NSRange(location: min(selection.location, textView.string.utf16.count),
                                              length: 0))
            context.coordinator.highlightNow()
        }
    }

    // MARK: - Coordinator

    final class Coordinator: NSObject, NSTextViewDelegate {
        @Binding var text: String
        let fontSize: CGFloat
        weak var textView: HighlightingTextView?

        private var isHighlighting = false
        private var highlightWorkItem: DispatchWorkItem?

        init(text: Binding<String>, fontSize: CGFloat) {
            self._text = text
            self.fontSize = fontSize
        }

        func attach(textView: HighlightingTextView) {
            self.textView = textView
            textView.onAppearanceChange = { [weak self] in
                self?.highlightNow()
            }
        }

        func textDidChange(_ notification: Notification) {
            guard let textView, !isHighlighting else { return }
            text = textView.string
            scheduleHighlight()
        }

        func scheduleHighlight() {
            highlightWorkItem?.cancel()
            let item = DispatchWorkItem { [weak self] in
                self?.highlightNow()
            }
            highlightWorkItem = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.10, execute: item)
        }

        /// 立即重设基础属性并叠加语法颜色；只改显示属性，不改字符。
        func highlightNow() {
            guard let textView else { return }
            isHighlighting = true
            defer {
                isHighlighting = false
                textView.typingAttributes = baseAttributes
            }

            let string = textView.string
            let fullRange = NSRange(location: 0, length: (string as NSString).length)
            let selection = textView.selectedRange()

            guard let storage = textView.textStorage else {
                return
            }
            storage.beginEditing()
            storage.setAttributes(baseAttributes, range: fullRange)

            let ns = string as NSString

            // 标题：整行加粗 + 蓝色
            apply(pattern: "(?m)^[ \\t]*#{1,6}[ \\t].*$", to: ns, range: fullRange) { range in
                storage.addAttributes([
                    .foregroundColor: NSColor.systemBlue,
                    .font: NSFont.monospacedSystemFont(ofSize: self.fontSize, weight: .bold),
                ], range: range)
            }

            // 加粗 **text**
            apply(pattern: "\\*\\*[^*\\n]+\\*\\*", to: ns, range: fullRange) { range in
                storage.addAttributes([
                    .font: NSFont.monospacedSystemFont(ofSize: self.fontSize, weight: .bold),
                    .foregroundColor: NSColor.labelColor,
                ], range: range)
            }

            // 行内代码 `code`
            apply(pattern: "`[^`\\n]+`", to: ns, range: fullRange) { range in
                storage.addAttributes([
                    .foregroundColor: NSColor.systemTeal,
                    .backgroundColor: NSColor.systemTeal.withAlphaComponent(0.10),
                ], range: range)
            }

            // 列表 / 引用标记
            apply(pattern: "(?m)^[ \\t]*[-*+][ \\t]", to: ns, range: fullRange) { range in
                storage.addAttributes([
                    .foregroundColor: NSColor.systemOrange,
                    .font: NSFont.monospacedSystemFont(ofSize: self.fontSize, weight: .semibold),
                ], range: range)
            }
            apply(pattern: "(?m)^[ \\t]*>.*$", to: ns, range: fullRange) { range in
                storage.addAttributes([.foregroundColor: NSColor.secondaryLabelColor], range: range)
            }

            // 模板占位符 {{...}}：醒目的橙色 + 浅底
            apply(pattern: "\\{\\{[^}\\n]+\\}\\}", to: ns, range: fullRange) { range in
                storage.addAttributes([
                    .foregroundColor: NSColor.systemOrange,
                    .backgroundColor: NSColor.systemOrange.withAlphaComponent(0.14),
                    .font: NSFont.monospacedSystemFont(ofSize: self.fontSize, weight: .semibold),
                ], range: range)
            }

            storage.endEditing()

            let length = storage.length
            textView.setSelectedRange(NSRange(location: min(selection.location, length),
                                              length: min(selection.length, max(0, length - min(selection.location, length)))))
        }

        private var baseAttributes: [NSAttributedString.Key: Any] {
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineSpacing = 3
            return [
                .font: NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular),
                .foregroundColor: NSColor.labelColor,
                .paragraphStyle: paragraph,
            ]
        }

        private func apply(pattern: String,
                           to string: NSString,
                           range: NSRange,
                           action: (NSRange) -> Void) {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { return }
            regex.enumerateMatches(in: string as String, range: range) { match, _, _ in
                guard let match else { return }
                action(match.range)
            }
        }
    }
}

/// 监听外观切换（浅色/深色）后重新上色
final class HighlightingTextView: NSTextView {
    var onAppearanceChange: (() -> Void)?

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        onAppearanceChange?()
    }
}
