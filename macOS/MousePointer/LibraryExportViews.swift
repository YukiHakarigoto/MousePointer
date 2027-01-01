//
//  LibraryExportViews.swift
//  MousePointer
//
//  导出选项弹窗（依据《鼠标指针导出指南》）
//

import SwiftUI

enum ExportType {
    case poi
    case windowsFolder
    case linuxFolder
}

struct ExportOptionsView: View {
    let themeName: String
    let onSelect: (ExportType) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            Text("导出「\(themeName)」")
                .font(.title3)
                .fontWeight(.semibold)
                .padding(.top, 28)
                .padding(.bottom, 24)

            ExportOptionRow(
                systemImage: "globe",
                title: "导出为全平台鼠标指针",
                description: "需通过 Mouse Pointer 打开，支持 Windows、macOS、Linux。"
            ) {
                onSelect(.poi)
            }

            Divider()
                .padding(.horizontal, 20)

            ExportOptionRow(
                systemImage: "display",
                title: "导出为 Windows 鼠标指针",
                description: "仅支持 Windows。"
            ) {
                onSelect(.windowsFolder)
            }

            Divider()
                .padding(.horizontal, 20)

            ExportOptionRow(
                systemImage: "terminal",
                title: "导出为 Linux 鼠标指针",
                description: "仅支持 Linux（Xcursor 主题，含安装脚本）。"
            ) {
                onSelect(.linuxFolder)
            }

            Button("取消") {
                dismiss()
            }
            .padding(.top, 20)
            .padding(.bottom, 24)
        }
        .frame(width: 420)
    }
}

private struct ExportOptionRow: View {
    let systemImage: String
    let title: String
    let description: String
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: systemImage)
                    .font(.title2)
                    .foregroundColor(.accentColor)
                    .frame(width: 32)

                VStack(alignment: .leading, spacing: 4) {
                    Text(L(title))
                        .font(.body)
                        .fontWeight(.medium)
                        .foregroundColor(.primary)

                    Text(L(description))
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer()
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(isHovered ? Color.accentColor.opacity(0.08) : Color.clear)
            )
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovered = hovering
        }
    }
}

/// 「+」按钮弹窗：新建还是导入（与导出弹窗同款 UI）
struct AddProjectOptionsView: View {
    let isImporting: Bool
    let onNewProject: () -> Void
    let onImportProject: () -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            Text("新建鼠标指针项目")
                .font(.title3)
                .fontWeight(.semibold)
                .padding(.top, 28)
                .padding(.bottom, 24)

            ExportOptionRow(
                systemImage: "doc.badge.plus",
                title: "创建鼠标指针项目",
                description: "创建一份空白项目，在编辑器里逐个添加鼠标指针状态。"
            ) {
                onNewProject()
            }

            Divider()
                .padding(.horizontal, 20)

            ExportOptionRow(
                systemImage: "square.and.arrow.down",
                title: "导入鼠标指针项目",
                description: "支持文件夹、zip、poi 与 CUR/ANI 文件；导入后统一转为项目。"
            ) {
                onImportProject()
            }
            .disabled(isImporting)

            Button("取消") {
                dismiss()
            }
            .padding(.top, 20)
            .padding(.bottom, 24)
        }
        .frame(width: 440)
    }
}
