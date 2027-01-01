//
//  UpdateViews.swift
//  MousePointer
//
//  更新弹窗：GitHub Releases 的版本信息、发布说明与下载安装入口。
//

import SwiftUI
import AppKit

extension Notification.Name {
    /// 请求主窗口弹出更新详情
    static let showUpdateSheetRequested = Notification.Name("MousePointer.ShowUpdateSheetRequested")
}

struct UpdateSheet: View {
    @ObservedObject private var updates = UpdateService.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header

            if let update = updates.latestUpdate {
                releaseNotes(for: update)
                statusLine
                footer(for: update)
            } else {
                Text(updates.phaseDescription)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                HStack {
                    Spacer()
                    Button("关闭") { dismiss() }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(24)
        .frame(width: 540)
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: "arrow.down.circle.fill")
                .font(.system(size: 34))
                .foregroundStyle(Color.accentColor)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(updates.latestUpdate.map { LF("发现新版本 v%@", $0.version) } ?? L("检查更新"))
                        .font(.system(size: 20, weight: .bold))
                    if updates.isSimulating {
                        Text("测试模拟")
                            .font(.caption2)
                            .fontWeight(.medium)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color.orange.opacity(0.18)))
                            .foregroundStyle(.orange)
                    }
                }
                Text(LF("当前版本 v%@", updates.currentVersion))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()
        }
    }

    private func releaseNotes(for update: AppUpdate) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("更新内容")
                .font(.caption)
                .fontWeight(.semibold)
                .foregroundStyle(.secondary)

            ScrollView {
                Text(notesText(update.notes))
                    .font(.callout)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
            }
            .frame(maxHeight: 190)
            .background {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.primary.opacity(0.04))
            }
        }
    }

    private func notesText(_ notes: String) -> AttributedString {
        if let markdown = try? AttributedString(markdown: notes) {
            return markdown
        }
        return AttributedString(notes)
    }

    @ViewBuilder
    private var statusLine: some View {
        switch updates.phase {
        case .downloading(let progress):
            HStack(spacing: 10) {
                if let progress {
                    ProgressView(value: progress)
                        .frame(maxWidth: 220)
                } else {
                    ProgressView().controlSize(.small)
                }
                Text(updates.phaseDescription)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        case .installing:
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text("正在安装，完成后会自动重启")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        case .installed(let version):
            Label(updates.isSimulating
                  ? LF("模拟完成：已安装 v%@（不会重启）", version)
                  : LF("已安装 v%@，正在重启…", version),
                  systemImage: "checkmark.circle.fill")
                .font(.caption)
                .foregroundStyle(.green)
                .fixedSize(horizontal: false, vertical: true)
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(.red)
                .fixedSize(horizontal: false, vertical: true)
        default:
            EmptyView()
        }
    }

    private func footer(for update: AppUpdate) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if update.downloadURL == nil {
                Label("这个版本没有可自动安装的 zip 包，请前往发布页手动下载。",
                      systemImage: "info.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Divider()

            HStack(spacing: 10) {
                if let pageURL = update.pageURL {
                    Link("打开发布页", destination: pageURL)
                        .font(.callout)
                }

                Spacer()

                Button("稍后") { dismiss() }
                    .buttonStyle(.bordered)

                installButton(for: update)
            }
        }
    }

    @ViewBuilder
    private func installButton(for update: AppUpdate) -> some View {
        switch updates.phase {
        case .downloading, .installing:
            Button("正在更新…") {}
                .buttonStyle(.borderedProminent)
                .disabled(true)
        case .installed:
            Button("已安装") {}
                .buttonStyle(.borderedProminent)
                .disabled(true)
        default:
            if update.downloadURL != nil {
                Button(updates.isSimulating ? "下载并安装（模拟）" : "下载并安装") {
                    Task { await updates.downloadAndInstall() }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            } else if let pageURL = update.pageURL {
                Link("前往发布页", destination: pageURL)
                    .buttonStyle(.borderedProminent)
            }
        }
    }
}
