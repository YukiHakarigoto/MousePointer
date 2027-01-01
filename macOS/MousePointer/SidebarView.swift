//
//  SidebarView.swift
//  MousePointer
//
//  Created by YukiHakarigoto on 25/4/26.
//

import SwiftUI

struct SidebarView: View {
    @Binding var selectedTab: AppMainWindow.Tab

    /// 开发者模式开关：开启后才显示「开发」页
    @AppStorage(developerModeKey) private var developerMode = false

    // Main section tabs: 教程、创意工坊、库（仅 Debug 构建在开发者模式下追加「开发」）
    private var mainTabs: [AppMainWindow.Tab] {
        #if DEBUG
        developerMode ? [.home, .workshop, .library, .developer] : [.home, .workshop, .library]
        #else
        [.home, .workshop, .library]
        #endif
    }
    // Bottom section tabs: 关于、设置
    private let bottomTabs: [AppMainWindow.Tab] = [.about, .settings]

    @State private var hoveredTab: AppMainWindow.Tab? = nil
    @State private var bilibiliHovered = false

    /// 品牌信息：B 站主页
    nonisolated static let bilibiliURL = URL(string: "https://space.bilibili.com/3099872")!

    #if !STEAM_BUILD
    @ObservedObject private var updates = UpdateService.shared
    #endif

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            brandHeader
                .padding(.bottom, 12)

            // ── Main section ──
            VStack(alignment: .leading, spacing: 5) {
                ForEach(mainTabs, id: \.self) { tab in
                    sidebarItem(tab: tab)
                }
            }

            Spacer()

            // ── Bottom section ──
            VStack(alignment: .leading, spacing: 5) {
                #if !STEAM_BUILD
                updateHint
                #endif
                ForEach(bottomTabs, id: \.self) { tab in
                    sidebarItem(tab: tab)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.ultraThinMaterial)
        .navigationSplitViewColumnWidth(220)
    }



    // MARK: - 品牌露出

    private var brandHeader: some View {
        HStack(spacing: 8) {
            brandIcon

            Text(AppBrand.displayName)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .layoutPriority(1)

            Spacer(minLength: 6)

            Button {
                ExternalLinkGuard.requestOpen(Self.bilibiliURL)
            } label: {
                Image("BrandBilibili")
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .opacity(bilibiliHovered ? 1.0 : 0.75)
                    .frame(width: 28, height: 28)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .background(
                        RoundedRectangle(cornerRadius: 6)
                            .fill(Color.primary.opacity(bilibiliHovered ? 0.07 : 0))
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { bilibiliHovered = $0 }
            .help("Bilibili")
            .accessibilityLabel("Bilibili")
        }
        .frame(height: 46)
        .padding(.leading, 15)
        .padding(.trailing, 8)
    }

    private var brandIcon: some View {
        Image("BrandAppIcon")
            .resizable()
            .interpolation(.high)
            .scaledToFit()
            .frame(width: 46, height: 46)
            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
    }

    // MARK: - 更新提示（非 Steam 版）

    #if !STEAM_BUILD
    @ViewBuilder
    private var updateHint: some View {
        switch updates.phase {
        case .available(let update):
            updateHintButton(title: LF("发现新版本 v%@", update.version), symbol: "arrow.down.circle.fill")
        case .downloading:
            updateHintButton(title: "正在下载更新…", symbol: "arrow.down.circle", showsProgress: true)
        case .installing:
            updateHintButton(title: "正在安装更新…", symbol: "gearshape.2", showsProgress: true)
        default:
            EmptyView()
        }
    }

    private func updateHintButton(title: String,
                                  symbol: String,
                                  showsProgress: Bool = false) -> some View {
        Button {
            NotificationCenter.default.post(name: .showUpdateSheetRequested, object: nil)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.system(size: 16))
                    .frame(width: 22, alignment: .center)
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
                Spacer(minLength: 4)
                if showsProgress {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Circle()
                        .fill(Color.accentColor)
                        .frame(width: 7, height: 7)
                }
            }
            .foregroundStyle(Color.accentColor)
            .frame(height: 40)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 15)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(Color.accentColor.opacity(0.12))
            )
            .contentShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .help("查看更新详情")
    }
    #endif

    // MARK: - Sidebar Item

    @ViewBuilder
    private func sidebarItem(tab: AppMainWindow.Tab) -> some View {
        let isSelected = selectedTab == tab
        let isHovered = hoveredTab == tab

        Button {
            selectedTab = tab
        } label: {
            HStack(spacing: 8) {
                Image(systemName: tab.icon)
                    .font(.system(size: 16))
                    .frame(width: 22, alignment: .center)
                Text(tab.localizedTitle)
                    .font(.system(size: 16, weight: isSelected ? .medium : .regular))
            }
            .foregroundStyle(isSelected ? Color.accentColor : .primary)
            .frame(height: 40)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 15)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(
                        isSelected
                            ? Color.accentColor.opacity(0.18)
                            : (isHovered ? Color.primary.opacity(0.06) : Color.clear)
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            hoveredTab = hovering ? tab : nil
        }
    }
}
