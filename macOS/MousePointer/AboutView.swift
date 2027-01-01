//
//  AboutView.swift
//  MousePointer
//
//  Created by YukiHakarigoto on 25/4/30.
//

import SwiftUI

struct LegacyAboutView: View {

    // MARK: - 可在此修改鸣谢与致谢列表
    private let specialThanks: [(String, String)] = [
        ("@Lakr233", "https://twitter.com/Lakr233"),
        ("@Megabits", "https://twitter.com/Megabits_mzq"),
        ("@QPomelo", "https://twitter.com/realQPomelo"),
        ("@末影", "https://space.bilibili.com/3387639"),
    ]

    private let openSourceLibraries: [String] = [
    ]

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                HStack(spacing: 20) {
                    AppIconView

                    VStack(alignment: .leading, spacing: 8) {
                        AppNameTitle
                        AppVersionInfo
                        MadeBy
                        SpecialThanksView
                    }
                }

                if !openSourceLibraries.isEmpty {
                    AcknowledgmentsView
                }

                Copyright
            }
            .padding(.top, 60)
            .padding(.horizontal, 24)
        }
        // 关键：ScrollView 默认按内容理想宽度居中（会出现"中间一列、两边透明"），
        // 必须撑满详情栏，材质背景才能铺满整页。
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // 与首页/库/创意工坊一致：整页铺毛玻璃材质，
        // 否则窗口开启毛玻璃后这一页会整片透出桌面
        .background(AppWindowMaterialBackground())
        // 标题由外层容器决定（开发页「关于 MousePointer」子页面）
    }

    // MARK: - App Icon
    private var AppIconView: some View {
        Image(nsImage: appIconImage)
            .resizable()
            .frame(width: 156, height: 156)
    }

    // MARK: - App Name
    private var AppNameTitle: some View {
        Text(appName)
            .font(.largeTitle)
            .fontWeight(.bold)
            .lineLimit(1)
            .foregroundColor(.primary)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: - Version & Build
    private var AppVersionInfo: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("版本")
                Text(verbatim: appVersion)
            }
            .foregroundStyle(.secondary)
            .font(.callout)
            .fontWeight(.light)

            HStack {
                Text("Build")
                Text(verbatim: appBuild)
            }
            .foregroundStyle(.secondary)
            .font(.callout)
            .fontWeight(.light)
        }
    }

    // MARK: - Made By
    private var MadeBy: some View {
        HStack {
            Text("由")
            Link(destination: URL(string: "https://twitter.com/YukiHakarigoto")!) {
                Text(verbatim: "雪谋酱")
            }
            Text("用 ♡ 制作")
        }
    }

    // MARK: - Special Thanks
    @State private var showSortExplanation = false

    private var SpecialThanksView: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading) {
                HStack(spacing: 4) {
                    Text("特别鸣谢")
                    Button {
                        showSortExplanation.toggle()
                    } label: {
                        Image(systemName: "questionmark.circle")
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                    }
                    .buttonStyle(.plain)
                    .onHover { showSortExplanation = $0 }
                    .popover(isPresented: $showSortExplanation, arrowEdge: .bottom) {
                        Text("每次打开随机排序，排名不分先后")
                            .font(.callout)
                            .padding(12)
                            .frame(width: 220)
                    }
                }
            }
            VStack(alignment: .leading) {
                ForEach(specialThanks.shuffled(), id: \.0) { name, url in
                    Link(destination: URL(string: url)!) {
                        Text(name)
                    }
                }
            }
        }
    }

    // MARK: - Acknowledgments
    private var AcknowledgmentsView: some View {
        HStack(alignment: .top) {
            Text("致谢")
                .foregroundStyle(.secondary)
                .font(.subheadline)
            VStack(alignment: .leading) {
                ForEach(openSourceLibraries, id: \.self) { url in
                    let urlObj = URL(string: url)!
                    let path = urlObj.path().dropFirst()
                    Link(destination: urlObj) {
                        Text(String(path))
                    }
                }
            }
        }
    }

    // MARK: - Copyright
    private var Copyright: some View {
        VStack {
            Text(verbatim: "Copyright © yukihakarigoto.com")
                .foregroundStyle(.secondary)
                .font(.footnote)
            Text(verbatim: "All rights reserved.")
                .foregroundStyle(.secondary)
                .font(.footnote)
        }
    }

    // MARK: - Helpers
    private var appName: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
        ?? Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String
        ?? "MousePointer"
    }

    private var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
    }

    private var appBuild: String {
        Bundle.main.object(forInfoDictionaryKey: kCFBundleVersionKey as String) as? String ?? "1"
    }

    private var appIconImage: NSImage {
        // 优先使用 dock 图标，回退到 AppIcon 素材，再回退到系统默认图标
        if let icon = NSApp.applicationIconImage {
            return icon
        }
        if let icon = NSImage(named: NSImage.applicationIconName) {
            return icon
        }
        return NSImage(size: NSSize(width: 156, height: 156))
    }
}

#Preview {
    LegacyAboutView()
        .frame(width: 500, height: 600)
}
