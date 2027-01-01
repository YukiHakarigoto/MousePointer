//
//  AboutPageView.swift
//  MousePointer
//
//  「关于 MousePointer」页：作者 / VTuber、社交平台、讨论群组、
//  特别鸣谢与 GitHub 贡献者。
//

import SwiftUI
import AppKit

struct AboutView: View {
    // TODO: 以下社交/群组链接中是占位或尚未公开的地址，开放后替换。
    private let bilibiliURL = URL(string: "https://space.bilibili.com/3099872")!
    private let twitterURL = URL(string: "https://twitter.com/YukiHakarigoto")!
    private let githubURL = URL(string: "https://github.com/YukiHakarigoto/MousePointer")!
    private let feedbackURL = URL(string: "https://yukihakarigoto.com/")!

    @State private var shuffledThanks: [AboutPerson] = []
    @State private var showThanksSortHint = false

    private let specialThanks: [AboutPerson] = [
        AboutPerson(name: "@Lakr233", url: URL(string: "https://twitter.com/Lakr233")!),
        AboutPerson(name: "@Megabits", url: URL(string: "https://twitter.com/Megabits_mzq")!),
        AboutPerson(name: "@QPomelo", url: URL(string: "https://twitter.com/realQPomelo")!),
        AboutPerson(name: "@末影", url: URL(string: "https://space.bilibili.com/3387639")!),
    ]

    private let socials: [AboutSocialLink] = [
        AboutSocialLink(name: "哔哩哔哩", handle: "@雪谋酱", icon: "play.tv.fill",
                        assetName: "SocialBilibili", tint: .pink,
                        url: URL(string: "https://space.bilibili.com/3099872")!),
        AboutSocialLink(name: "YouTube", handle: "YukiHakarigoto", icon: "play.rectangle.fill",
                        assetName: "SocialYouTube", tint: .red,
                        url: URL(string: "https://www.youtube.com/@YukiHakarigoto")!),
        AboutSocialLink(name: "X / Twitter", handle: "@YukiHakarigoto", icon: "bird.fill",
                        assetName: "SocialTwitter", tint: .primary,
                        url: URL(string: "https://twitter.com/YukiHakarigoto")!),
        AboutSocialLink(name: "微博", handle: "待公布", icon: "megaphone.fill",
                        assetName: "SocialWeibo", tint: .orange,
                        url: nil),
        AboutSocialLink(name: "Pixiv", handle: "待公布", icon: "paintbrush.pointed.fill",
                        assetName: nil, tint: .blue,
                        url: nil),
    ]

    private let groups: [AboutGroupLink] = [
        AboutGroupLink(name: "QQ 群", handle: "群号准备中", icon: "person.3.fill",
                       assetName: nil, tint: .blue, url: nil),
        AboutGroupLink(name: "Discord", handle: "服务器准备中", icon: "bubble.left.and.bubble.right.fill",
                       assetName: "SocialDiscord", tint: .indigo, url: nil),
        AboutGroupLink(name: "Telegram", handle: "频道准备中", icon: "paperplane.fill",
                       assetName: "SocialTelegram", tint: .cyan, url: nil),
    ]

    private var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
    }

    private var appBuild: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                appHeader
                authorIntro
                socialSection
                communitySection
                thanksSection
                contributorsSection
                footer
            }
            .frame(maxWidth: 1000)
            .padding(.horizontal, 32)
            .padding(.top, 26)
            .padding(.bottom, 40)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(AppWindowMaterialBackground())
        .navigationTitle(LF("关于 %@", AppBrand.displayName))
        .onAppear {
            // 排名不分先后：每次进入关于页都重新打乱一次，页面停留期间保持稳定。
            shuffledThanks = specialThanks.shuffled()
        }
    }

    // MARK: - 顶部身份

    private var appHeader: some View {
        HStack(spacing: 14) {
            Image("BrandAppIcon")
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .frame(width: 58, height: 58)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .shadow(color: Color.black.opacity(0.16), radius: 8, x: 0, y: 4)

            VStack(alignment: .leading, spacing: 3) {
                Text(AppBrand.displayName)
                    .font(.title3)
                    .fontWeight(.semibold)
                Text("为 macOS 打造的鼠标指针工作台")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 3) {
                Text(LF("版本 %@", appVersion))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("Build \(appBuild)")
                    .font(.caption2)
                    .foregroundStyle(.secondary.opacity(0.75))
            }
        }
    }

    // MARK: - 作者 / VTuber

    private var authorIntro: some View {
        HStack(alignment: .top, spacing: 26) {
            CharacterPortrait()

            VStack(alignment: .leading, spacing: 13) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text("雪谋酱")
                        .font(.system(size: 34, weight: .bold))
                    Text("YukiHakarigoto")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }

                Label("VTuber · 独立开发者", systemImage: "sparkles")
                    .font(.callout)
                    .foregroundStyle(.secondary)

                Text(AppBrand.localized("写代码、做界面，也偶尔开播。喜欢把喜欢的角色、动画和桌面上的小细节，做成每天都能用到的工具。MousePointer 就是这样开始的。"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 7) {
                    tag("VTuber", tint: .pink)
                    tag("独立开发", tint: .accentColor)
                    tag("鼠标指针爱好者", tint: .green)
                }

                HStack(spacing: 8) {
                    Link(destination: bilibiliURL) {
                        Label("在 Bilibili 关注", systemImage: "play.tv.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)

                    Link(destination: twitterURL) {
                        Label("X / Twitter", systemImage: "bird.fill")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                }
                .padding(.top, 2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(24)
        .background(AppCardBackground(cornerRadius: 18))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.07), lineWidth: 1)
        }
    }

    private func tag(_ text: String, tint: Color) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(tint)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(Capsule().fill(tint.opacity(0.10)))
            .overlay(Capsule().strokeBorder(tint.opacity(0.14), lineWidth: 1))
    }

    // MARK: - 社交平台

    private var socialSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionHeading("社交平台", subtitle: "想看看平时的动态、画画和直播，可以从这里找到我")

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 190, maximum: 280), spacing: 12)],
                      spacing: 12) {
                ForEach(socials) { social in
                    socialCard(social)
                }
            }
        }
    }

    @ViewBuilder
    private func socialCard(_ social: AboutSocialLink) -> some View {
        let content = HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(social.tint.opacity(0.13))
                if let assetName = social.assetName {
                    Image(assetName)
                        .renderingMode(.template)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 21, height: 21)
                        .foregroundStyle(social.tint)
                } else {
                    Image(systemName: social.icon)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(social.tint)
                }
            }
            .frame(width: 38, height: 38)

            VStack(alignment: .leading, spacing: 3) {
                Text(social.name)
                    .font(.callout)
                    .fontWeight(.medium)
                Text(social.handle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 0)

            Image(systemName: social.url == nil ? "clock" : "arrow.up.right")
                .font(.caption2)
                .foregroundStyle(.secondary.opacity(0.7))
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppCardBackground(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
        }

        if let url = social.url {
            Link(destination: url) { content }
                .buttonStyle(.plain)
        } else {
            content
                .opacity(0.62)
                .help("这个平台的入口还在准备中")
        }
    }

    // MARK: - 讨论群组

    private var communitySection: some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionHeading("讨论群组", subtitle: "一起聊鼠标指针、反馈问题，或者分享你做的鼠标指针")

            HStack(spacing: 12) {
                ForEach(groups) { group in
                    groupCard(group)
                }
            }

            HStack(spacing: 10) {
                Image(systemName: "info.circle")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Text("群组入口正在准备中；开放后会在这里和更新日志里通知。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Button {
                    ExternalLinkGuard.requestOpen(feedbackURL)
                } label: {
                    Label("先通过反馈联系我", systemImage: "bubble.left.and.bubble.right")
                }
                .buttonStyle(.link)
                .font(.caption)
            }
            .padding(.horizontal, 2)
        }
    }

    private func groupCard(_ group: AboutGroupLink) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Group {
                    if let assetName = group.assetName {
                        Image(assetName)
                            .renderingMode(.template)
                            .resizable()
                            .scaledToFit()
                            .frame(width: 20, height: 20)
                            .foregroundStyle(group.tint)
                    } else {
                        Image(systemName: group.icon)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(group.tint)
                    }
                }
                Spacer()
                Text(group.url == nil ? "准备中" : "可加入")
                    .font(.caption2)
                    .foregroundStyle(group.tint)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(group.tint.opacity(0.10)))
            }

            Text(group.name)
                .font(.callout)
                .fontWeight(.medium)
            Text(group.handle)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)

            if let url = group.url {
                Link("进入群组", destination: url)
                    .font(.caption)
                    .buttonStyle(.link)
            } else {
                Text("即将开放")
                    .font(.caption)
                    .foregroundStyle(.secondary.opacity(0.65))
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppCardBackground(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
        }
        .opacity(group.url == nil ? 0.82 : 1)
    }

    // MARK: - 特别鸣谢

    private var thanksSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 6) {
                sectionHeading("特别鸣谢", subtitle: "感谢在开发过程中帮过忙、提过建议的朋友")

                Button {
                    showThanksSortHint.toggle()
                } label: {
                    Image(systemName: "questionmark.circle")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .onHover { showThanksSortHint = $0 }
                .help("特别鸣谢每次打开随机排序，排名不分先后")
                .popover(isPresented: $showThanksSortHint, arrowEdge: .bottom) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("随机排序")
                            .font(.caption)
                            .fontWeight(.semibold)
                        Text("每次打开关于页都会重新打乱顺序，排名不分先后。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(12)
                    .frame(width: 220, alignment: .leading)
                }

                Spacer()
            }

            HStack(spacing: 12) {
                ForEach(shuffledThanks.isEmpty ? specialThanks : shuffledThanks) { person in
                    Link(destination: person.url) {
                        HStack(spacing: 11) {
                            ZStack {
                                Circle()
                                    .fill(Color.accentColor.opacity(0.12))
                                Text(String(person.name.dropFirst().prefix(1)))
                                    .font(.callout)
                                    .fontWeight(.semibold)
                                    .foregroundStyle(Color.accentColor)
                            }
                            .frame(width: 34, height: 34)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(person.name)
                                    .font(.callout)
                                    .fontWeight(.medium)
                                Text("特别鸣谢")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }

                            Spacer(minLength: 0)
                            Image(systemName: "arrow.up.right")
                                .font(.caption2)
                                .foregroundStyle(.secondary.opacity(0.6))
                        }
                        .padding(13)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(AppCardBackground(cornerRadius: 12))
                        .overlay {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }

            Text(AppBrand.localized("以及每一位测试 MousePointer、提交反馈、分享鼠标指针作品的朋友。"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 2)
        }
    }

    // MARK: - GitHub 与贡献者

    private var contributorsSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionHeading("开源与贡献", subtitle: "代码、文档、鼠标指针作品、反馈和点子，都是贡献")

            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .center, spacing: 13) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color.primary.opacity(0.06))
                        Image(systemName: "chevron.left.forwardslash.chevron.right")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(.primary)
                    }
                    .frame(width: 44, height: 44)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(AppBrand.localized("MousePointer on GitHub"))
                            .font(.callout)
                            .fontWeight(.semibold)
                        Text("Issue、PR、文档修正与工坊作品投稿都欢迎。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Spacer(minLength: 8)

                    Link(destination: githubURL) {
                        Label("GitHub 仓库", systemImage: "arrow.up.right")
                    }
                    .buttonStyle(.bordered)
                }

                HStack(spacing: 10) {
                    Link(destination: githubURL.appendingPathComponent("issues")) {
                        Label("提交 Issue", systemImage: "exclamationmark.bubble")
                    }
                    .buttonStyle(.link)
                    .font(.callout)

                    Link(destination: githubURL.appendingPathComponent("pulls")) {
                        Label("发起 Pull Request", systemImage: "arrow.triangle.pull")
                    }
                    .buttonStyle(.link)
                    .font(.callout)
                }

                Divider()

                HStack(spacing: 12) {
                    HStack(spacing: -8) {
                        ForEach(0..<5, id: \.self) { index in
                            ZStack {
                                Circle()
                                    .fill(Color.primary.opacity(0.055))
                                Image(systemName: "person.fill")
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary.opacity(0.45))
                            }
                            .frame(width: 30, height: 30)
                            .overlay(Circle().strokeBorder(Color.primary.opacity(0.08), lineWidth: 1))
                            .zIndex(Double(5 - index))
                        }
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        Text("贡献者席位")
                            .font(.callout)
                            .fontWeight(.medium)
                        Text("开源后将在这里展示 GitHub 贡献者头像。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Spacer(minLength: 0)

                    Link("参与贡献", destination: githubURL)
                        .buttonStyle(.link)
                        .font(.callout)
                }

                HStack(spacing: 7) {
                    contributionTag("代码")
                    contributionTag("文档")
                    contributionTag("鼠标指针作品")
                    contributionTag("反馈与测试")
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

    private func contributionTag(_ text: String) -> some View {
        Text(text)
            .font(.caption2)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Capsule().fill(Color.primary.opacity(0.05)))
    }

    // MARK: - 页脚

    private var footer: some View {
        VStack(spacing: 5) {
            Text("Copyright © 2026 yukihakarigoto.com")
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text("All rights reserved. · Made with ♡ for macOS")
                .font(.caption2)
                .foregroundStyle(.secondary.opacity(0.7))
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 2)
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
}

// MARK: - 立绘

private struct CharacterPortrait: View {
    var body: some View {
        Image("AuthorPortrait")
            .resizable()
            .interpolation(.high)
            .scaledToFill()
            .frame(width: 232, height: 312)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.16), lineWidth: 1)
            }
            .shadow(color: Color.black.opacity(0.12), radius: 12, x: 0, y: 6)
    }
}

// MARK: - 数据

private struct AboutPerson: Identifiable {
    let id = UUID()
    let name: String
    let url: URL
}

private struct AboutSocialLink: Identifiable {
    let id = UUID()
    let name: String
    let handle: String
    let icon: String
    let assetName: String?
    let tint: Color
    let url: URL?
}

private struct AboutGroupLink: Identifiable {
    let id = UUID()
    let name: String
    let handle: String
    let icon: String
    let assetName: String?
    let tint: Color
    let url: URL?
}

// MARK: - Preview

#Preview {
    AboutView()
        .frame(width: 1000, height: 800)
}
