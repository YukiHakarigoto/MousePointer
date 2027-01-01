//
//  HomeView.swift
//  MousePointer
//
//  「探索」页：教程、创意工坊热门、更新日志与作者入口。
//

import SwiftUI
import AppKit

struct HomeView: View {
    /// 探索页里的快捷键入口；由主窗口负责切换侧边栏页面
    var onNavigate: (AppMainWindow.Tab) -> Void = { _ in }

    @AppStorage("AppliedThemeName") private var appliedThemeName = ""

    @State private var themeNames: [String] = []
    @State private var hasLoadedLibrary = false
    @State private var trendingItems: [WorkshopItem] = []
    @State private var isLoadingTrending = true
    @State private var trendingMessage: String?

    private let feedbackURL = URL(string: "https://yukihakarigoto.com/")!

    private var appliedTitle: String {
        appliedThemeName.isEmpty ? "系统默认鼠标指针" : appliedThemeName
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                hero
                statsRow
                tutorialSection
                trendingSection
                changelogSection
                authorSection
            }
            .frame(maxWidth: 1040)
            .padding(.horizontal, 32)
            .padding(.top, 24)
            .padding(.bottom, 44)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(AppWindowMaterialBackground())
        .navigationTitle("探索")
        .task { await loadContent() }
    }

    // MARK: - 顶部

    private var hero: some View {
        ZStack(alignment: .topTrailing) {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color.accentColor.opacity(0.26),
                            Color.purple.opacity(0.16),
                            Color.primary.opacity(0.025),
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )

            Image(systemName: "cursorarrow.rays")
                .font(.system(size: 170, weight: .ultraLight))
                .foregroundStyle(Color.white.opacity(0.055))
                .rotationEffect(.degrees(-12))
                .offset(x: 34, y: 22)
                .clipped()

            HStack(alignment: .center, spacing: 20) {
                VStack(alignment: .leading, spacing: 12) {
                    Text("探索 \(AppBrand.displayName)")
                        .font(.system(size: 32, weight: .bold))
                        .foregroundStyle(.primary)

                    Text("把你的鼠标指针风格，变成每天都会用到的桌面细节。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    statusPill

                    HStack(spacing: 10) {
                        Button {
                            onNavigate(.library)
                        } label: {
                            Label("打开鼠标指针库", systemImage: "square.grid.2x2.fill")
                                .frame(minWidth: 116)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)

                        Button {
                            onNavigate(.workshop)
                        } label: {
                            Label("逛逛创意工坊", systemImage: "square.grid.3x3.topleft.filled")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.large)
                    }
                }

                Spacer(minLength: 8)
                appIcon
            }
            .padding(26)
        }
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        }
        .shadow(color: Color.black.opacity(0.10), radius: 16, x: 0, y: 8)
    }

    private var appIcon: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Color.accentColor, Color.indigo.opacity(0.92)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )

            Circle()
                .fill(Color.white.opacity(0.13))
                .frame(width: 70, height: 70)
                .blur(radius: 10)
                .offset(x: 18, y: -20)

            Image(systemName: "cursorarrow.rays")
                .font(.system(size: 44, weight: .semibold))
                .foregroundStyle(.white)
                .shadow(color: Color.black.opacity(0.16), radius: 4, x: 0, y: 2)
        }
        .frame(width: 104, height: 104)
        .overlay {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(Color.white.opacity(0.18), lineWidth: 1)
        }
        .shadow(color: Color.black.opacity(0.20), radius: 14, x: 0, y: 8)
    }

    private var statusPill: some View {
        HStack(spacing: 7) {
            Circle()
                .fill(appliedThemeName.isEmpty ? Color.secondary.opacity(0.55) : Color.green)
                .frame(width: 7, height: 7)
            Text(appliedThemeName.isEmpty ? L("当前使用系统默认鼠标指针") : LF("正在使用「%@」", appliedThemeName))
                .font(.callout)
                .lineLimit(1)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 6)
        .background(Capsule().fill(Color.primary.opacity(0.055)))
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.07), lineWidth: 1))
    }

    // MARK: - 库概览

    private var statsRow: some View {
        HStack(spacing: 12) {
            statCard(icon: "rectangle.stack.fill",
                     tint: .accentColor,
                     title: "库中鼠标指针",
                     value: hasLoadedLibrary ? "\(themeNames.count)" : "—",
                     destination: .library)

            statCard(icon: "flame.fill",
                     tint: .pink,
                     title: "工坊热门",
                     value: isLoadingTrending ? "…" : (trendingMessage == nil ? "\(trendingItems.count)" : "—"),
                     destination: .workshop)

            statCard(icon: "cursorarrow.rays",
                     tint: .green,
                     title: "当前鼠标指针",
                     value: appliedTitle,
                     destination: .library)
        }
    }

    private func statCard(icon: String,
                          tint: Color,
                          title: String,
                          value: String,
                          destination: AppMainWindow.Tab) -> some View {
        Button {
            onNavigate(destination)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(tint.opacity(0.13)))

                VStack(alignment: .leading, spacing: 2) {
                    Text(value)
                        .font(.system(size: 17, weight: .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Text(title)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 0)

                Image(systemName: "chevron.right")
                    .font(.caption2)
                    .foregroundStyle(.secondary.opacity(0.55))
            }
            .padding(14)
            .frame(maxWidth: .infinity)
            .background(AppCardBackground(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
            }
        }
        .buttonStyle(.plain)
    }

    // MARK: - 使用教程

    private var tutorialSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                sectionHeading("使用教程", subtitle: "第一次使用，从这里开始")
                Spacer()
                Button("重看欢迎页") {
                    NotificationCenter.default.post(name: .showWelcomeRequested, object: nil)
                }
                .buttonStyle(.link)
                .font(.callout)

                Button("打开鼠标指针库") {
                    onNavigate(.library)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            HStack(spacing: 12) {
                ForEach(Array(Self.tutorialSteps.enumerated()), id: \.offset) { index, step in
                    tutorialCard(index: index, step: step)
                }
            }
        }
    }

    private func tutorialCard(index: Int, step: TutorialStep) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(String(format: "%02d", index + 1))
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .foregroundStyle(step.tint)
                Spacer()
                Image(systemName: step.icon)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(step.tint)
            }

            Text(step.title)
                .font(.headline)

            Text(step.body)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 0)
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 150, alignment: .topLeading)
        .background(AppCardBackground(cornerRadius: 14))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
        }
    }

    // MARK: - 创意工坊热门

    private var trendingSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                sectionHeading("创意工坊热度飙升", subtitle: "最近大家在订阅的鼠标指针作品")
                Spacer()
                Button("查看全部") {
                    onNavigate(.workshop)
                }
                .buttonStyle(.link)
                .font(.callout)
            }

            trendingContent
        }
    }

    @ViewBuilder
    private var trendingContent: some View {
        if isLoadingTrending {
            HStack(spacing: 12) {
                ForEach(0..<3, id: \.self) { _ in
                    VStack(alignment: .leading, spacing: 10) {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.primary.opacity(0.055))
                            .frame(height: 112)
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(Color.primary.opacity(0.05))
                            .frame(width: 130, height: 12)
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(Color.primary.opacity(0.04))
                            .frame(width: 80, height: 10)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(AppCardBackground(cornerRadius: 12))
                }
            }
        } else if let trendingMessage {
            HStack(spacing: 12) {
                Image(systemName: "cloud.slash")
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 3) {
                    Text(trendingMessage)
                        .font(.callout)
                        .fontWeight(.medium)
                    Text("需要 Steam 客户端登录后浏览，也可以稍后再试。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("打开创意工坊") {
                    onNavigate(.workshop)
                }
                .buttonStyle(.bordered)
            }
            .padding(16)
            .background(AppCardBackground(cornerRadius: 14))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
            }
        } else if trendingItems.isEmpty {
            HStack(spacing: 12) {
                Image(systemName: "flame")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(.secondary)
                Text("还没有热门作品，去看看创意工坊的最新作品吧。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("打开创意工坊") {
                    onNavigate(.workshop)
                }
                .buttonStyle(.bordered)
            }
            .padding(16)
            .background(AppCardBackground(cornerRadius: 14))
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(trendingItems) { item in
                        trendingCard(item)
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    private func trendingCard(_ item: WorkshopItem) -> some View {
        Button {
            onNavigate(.workshop)
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                ZStack(alignment: .bottomLeading) {
                    WorkshopThumbnail(url: item.appCoverURL,
                                      cornerRadius: 10,
                                      contentAspect: 16.0 / 10.0,
                                      imageContentMode: .fit)
                        .frame(width: 190)

                    if item.subscriptions > 0 {
                        Label(WorkshopText.count(item.subscriptions) + " 订阅",
                              systemImage: "person.2.fill")
                            .font(.caption2)
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 4)
                            .background(.ultraThinMaterial, in: Capsule())
                            .padding(6)
                    }
                }

                Text(item.title.isEmpty ? "未命名作品" : item.title)
                    .font(.callout)
                    .fontWeight(.medium)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(height: 34, alignment: .topLeading)

                HStack(spacing: 6) {
                    Text(item.displayAuthorName)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Image(systemName: "arrow.up.right")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 190, alignment: .leading)
            .padding(10)
            .background(AppCardBackground(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
            }
        }
        .buttonStyle(.plain)
    }

    // MARK: - 更新日志

    private var changelogSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionHeading("更新日志", subtitle: AppBrand.localized("MousePointer 最近的变化"))

            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(ExploreReleaseNotes.entries.enumerated()), id: \.element.id) { index, entry in
                    releaseRow(entry, isLatest: index == 0)
                    if index < ExploreReleaseNotes.entries.count - 1 {
                        Divider()
                            .padding(.leading, 92)
                    }
                }
            }
            .padding(18)
            .background(AppCardBackground(cornerRadius: 14))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
            }
        }
    }

    private func releaseRow(_ entry: ExploreReleaseNote, isLatest: Bool) -> some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .trailing, spacing: 4) {
                Text(entry.date)
                    .font(.caption2)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                if isLatest {
                    Text("最新")
                        .font(.caption2)
                        .fontWeight(.medium)
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.accentColor.opacity(0.12)))
                }
            }
            .frame(width: 78, alignment: .trailing)

            VStack(alignment: .leading, spacing: 7) {
                Text(entry.title)
                    .font(.callout)
                    .fontWeight(.semibold)

                ForEach(entry.highlights, id: \.self) { highlight in
                    HStack(alignment: .top, spacing: 7) {
                        Circle()
                            .fill(Color.accentColor.opacity(0.55))
                            .frame(width: 4, height: 4)
                            .padding(.top, 6)
                        Text(highlight)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .padding(.vertical, 10)
    }

    // MARK: - 关于作者

    private var authorSection: some View {
        HStack(spacing: 14) {
            Image("AuthorAvatar")
                .resizable()
                .interpolation(.high)
                .scaledToFill()
                .frame(width: 50, height: 50)
                .clipShape(Circle())
                .overlay(Circle().strokeBorder(Color.white.opacity(0.16), lineWidth: 1))

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 7) {
                    Text("关于作者")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("雪谋酱")
                        .font(.callout)
                        .fontWeight(.medium)
                }
                Text(AppBrand.localized("由雪谋酱开发。遇到问题、想要新功能，或者只是想和大家聊聊，都欢迎来反馈交流。"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

            Button {
                ExternalLinkGuard.requestOpen(feedbackURL)
            } label: {
                Label("前往反馈交流", systemImage: "bubble.left.and.bubble.right")
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
        }
        .padding(18)
        .background(AppCardBackground(cornerRadius: 14))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
        }
    }

    // MARK: - 通用

    private func sectionHeading(_ title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.title3)
                .fontWeight(.semibold)
            Text(subtitle)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - 数据加载

    private func loadContent() async {
        let names = await Task.detached(priority: .utility) {
            CursorLibraryService.shared.listThemes()
        }.value
        guard !Task.isCancelled else { return }
        themeNames = names
        hasLoadedLibrary = true

        await loadTrending()
    }

    private func loadTrending() async {
        isLoadingTrending = true
        defer { isLoadingTrending = false }

        do {
            try await SteamWorkshop.shared.prepare()
            let page = try await SteamWorkshop.shared.listItems(page: 1, sort: .trend)
            guard !Task.isCancelled else { return }
            trendingItems = Array(page.items.prefix(8))
            trendingMessage = nil
        } catch is CancellationError {
            return
        } catch {
            trendingItems = []
            trendingMessage = "创意工坊暂时不可用"
        }
    }

    // MARK: - 教程数据

    private struct TutorialStep {
        let icon: String
        let tint: Color
        let title: String
        let body: String
    }

    private static let tutorialSteps: [TutorialStep] = [
        TutorialStep(icon: "square.and.arrow.down",
                     tint: .accentColor,
                     title: "导入鼠标指针",
                     body: "把 .poi 文件拖进窗口，或从创意工坊订阅喜欢的作品。"),
        TutorialStep(icon: "slider.horizontal.3",
                     tint: .orange,
                     title: "微调鼠标指针",
                     body: "在库里选中鼠标指针打开编辑器，逐帧调整热点、尺寸与动画。"),
        TutorialStep(icon: "cursorarrow.rays",
                     tint: .green,
                     title: "应用到系统",
                     body: "一键替换 macOS 鼠标指针，随时可以恢复系统默认。"),
    ]
}

// MARK: - 更新日志数据

/// 发版前记得在这里补上本次更新；日期使用 yyyy-MM-dd。
nonisolated struct ExploreReleaseNote: Identifiable, Sendable {
    let id = UUID()
    let title: String
    let date: String
    let highlights: [String]
}

nonisolated enum ExploreReleaseNotes {
    static let entries: [ExploreReleaseNote] = [
        ExploreReleaseNote(
            title: "探索页与详情打磨",
            date: "2026-11-05",
            highlights: [
                "新的探索页：教程、工坊热门、更新日志一处查看",
                "关于页改版：作者 / VTuber 介绍、社交平台、讨论群组与 GitHub 贡献者",
                "库详情顶部卡片改为毛玻璃，滚动内容会从下方滑过",
                "鼠标指针状态卡统一高度，详情栏按宽度自适应列数",
            ]
        ),
        ExploreReleaseNote(
            title: "创意工坊与启动页",
            date: "2026-11-04",
            highlights: [
                "作品详情支持进入作者作品页，浏览作者的全部公开作品",
                "设置新增启动页选项，默认启动后进入库",
                "侧边栏「首页」改名为「探索」",
            ]
        ),
        ExploreReleaseNote(
            title: "Steam 云与多库",
            date: "2026-11-03",
            highlights: [
                "Steam 版与非 Steam 版统一使用 SteamCloud 主库",
                "支持查看 Steam 云状态，本地调试启动会明确提示不会同步",
                "库支持额外文件夹与创意工坊鼠标指针聚合",
            ]
        ),
    ]
}

// MARK: - Preview

#Preview {
    HomeView()
        .frame(width: 1000, height: 800)
}
