//
//  NewThemeSheet.swift
//  MousePointer
//
//  创建空白鼠标指针项目的对话框。
//  只收最必要的三项：名称必填，作者与说明选填 ——
//  其余元数据（版本、时间）由 ThemeProject 自动填。
//

import SwiftUI

struct NewThemeSheet: View {
    /// 创建失败时的错误文本（由父层在回调里写入，sheet 不关闭）
    @Binding private var errorMessage: String?
    /// 三个字段回传：名称、作者、说明
    private let onCreate: (String, String, String) -> Void

    init(errorMessage: Binding<String?> = .constant(nil),
         onCreate: @escaping (String, String, String) -> Void) {
        self._errorMessage = errorMessage
        self.onCreate = onCreate
    }

    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var author = ""
    @State private var description = ""

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 名称里的路径分隔符会让主题跑到别处，直接拦在前面
    private var nameProblem: String? {
        if trimmedName.isEmpty { return nil }   // 空的时候不报错，只是禁用创建
        if trimmedName.contains("/") || trimmedName.contains(":") {
            return L("名称不能包含 / 或 :")
        }
        return nil
    }

    private var canCreate: Bool { !trimmedName.isEmpty && nameProblem == nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("创建鼠标指针项目")
                .font(.headline)
                .padding(.horizontal, 20)
                .padding(.top, 20)

            Text("会创建一份 .poi 鼠标指针项目。全部鼠标指针状态都在编辑器左侧列好了，给哪个放图，哪个就有了内容。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 20)
                .padding(.top, 4)

            VStack(alignment: .leading, spacing: 14) {
                field("鼠标指针名称", text: $name, prompt: "例如：我的第一款鼠标指针")
                if let nameProblem {
                    Text(nameProblem)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
                field("作者", text: $author, prompt: "选填")
                field("说明", text: $description, prompt: "选填")
                if let errorMessage, !errorMessage.isEmpty {
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("创建") {
                    onCreate(trimmedName, author, description)
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!canCreate)
            }
            .padding(20)
        }
        .frame(width: 420)
    }

    @ViewBuilder
    private func field(_ title: String, text: Binding<String>, prompt: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(L(title))
                .font(.caption)
                .foregroundStyle(.secondary)
            TextField(LocalizedStringKey(L(prompt)), text: text)
                .textFieldStyle(.roundedBorder)
        }
    }
}

#Preview {
    NewThemeSheet { _, _, _ in }
}
