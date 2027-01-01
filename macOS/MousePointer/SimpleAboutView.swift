//
//  SimpleAboutView.swift
//  MousePointer
//
//  首个版本使用的临时关于页：App 信息、作者、社交媒体、特别鸣谢与页脚。
//

import SwiftUI
import AppKit

struct SimpleAboutView: View {
    private struct SocialLink: Identifiable {
        let id = UUID()
        let name: String
        let subtitle: String?
        let assetName: String?
        let systemImage: String
        let tint: Color
        let url: URL
    }

    private struct ThanksPerson: Identifiable {
        let id = UUID()
        let name: String
        let url: URL
    }

    private let storeURL = URL(string: "https://store.steampowered.com/app/4855690/")!
    private let bilibiliURL = URL(string: "https://space.bilibili.com/3099872")!
    private let twitterURL = URL(string: "https://twitter.com/YukiHakarigoto")!

    @State private var shuffledThanks: [ThanksPerson] = []
    @State private var showThanksSortHint = false

    private let specialThanks: [ThanksPerson] = [
        ThanksPerson(name: "@Lakr233", url: URL(string: "https://twitter.com/Lakr233")!),
        ThanksPerson(name: "@Megabits", url: URL(string: "https://twitter.com/Megabits_mzq")!),
        ThanksPerson(name: "@QPomelo", url: URL(string: "https://twitter.com/realQPomelo")!),
        ThanksPerson(name: "@末影", url: URL(string: "https://space.bilibili.com/3387639")!),
    ]

    private var englishLinks: [SocialLink] {
        [
            SocialLink(name: "Twitter", subtitle: "@HakarigotoYuki",
                       assetName: "SocialTwitter", systemImage: "bird.fill", tint: .primary,
                       url: URL(string: "https://twitter.com/HakarigotoYuki")!),
            SocialLink(name: "Discord", subtitle: "Group",
                       assetName: "SocialDiscord", systemImage: "bubble.left.and.bubble.right.fill", tint: .indigo,
                       url: URL(string: "https://discord.gg/2yg43avJ3k")!),
            SocialLink(name: "Telegram", subtitle: "Group",
                       assetName: "SocialTelegram", systemImage: "paperplane.fill", tint: .cyan,
                       url: URL(string: "https://t.me/+TSpjNN1vkEc0OWI1")!),
        ]
    }

    private var chineseLinks: [SocialLink] {
        [
            SocialLink(name: "哔哩哔哩", subtitle: "@雪谋酱",
                       assetName: "SocialBilibili", systemImage: "play.tv.fill", tint: .pink,
                       url: URL(string: "https://space.bilibili.com/3099872")!),
            SocialLink(name: "Twitter", subtitle: "@YukiHakarigoto",
                       assetName: "SocialTwitter", systemImage: "bird.fill", tint: .primary,
                       url: URL(string: "https://twitter.com/YukiHakarigoto")!),
            SocialLink(name: "QQ 群", subtitle: "1132122130",
                       assetName: "SocialQQ", systemImage: "person.3.fill", tint: .blue,
                       url: URL(string: "https://qun.qq.com/universal-share/share?ac=1&authKey=mJJw7cageoY%2BSZLfQDRs82cMRyfG%2BgqrEehxc3TDzufFx07R5Opfkss4UqlGVgRJ&busi_data=eyJncm91cENvZGUiOiIxMTMyMTIyMTMwIiwidG9rZW4iOiJ2bjFZZ00yMDJNYUNtcFRGclUzRFArVmJNYjQ0dENoZ1hueGxreUVkM1pWQ2NhbkRvMWpZd1lPVGxsM0V4SnhzIiwidWluIjoiMjMzNjIwMjQ3MCJ9&data=67LwEj-xXqgGr0lp13ZwtwiV6I8Yqt1rAA4P8YZ1tW2bQj-PWtGJPIoGrDDgaKz-dWfIlKFhxXxrFu90RolvCw&svctype=4&tempid=h5_group_info")!),
            SocialLink(name: "QQ 频道", subtitle: "雪谋酱",
                       assetName: "SocialQQ", systemImage: "megaphone.fill", tint: .blue,
                       url: URL(string: "https://pd.qq.com/s/9y56otx1w1")!),
            SocialLink(name: "Discord", subtitle: "讨论组",
                       assetName: "SocialDiscord", systemImage: "bubble.left.and.bubble.right.fill", tint: .indigo,
                       url: URL(string: "https://discord.gg/5AZv99axs7")!),
            SocialLink(name: "Telegram", subtitle: "讨论组",
                       assetName: "SocialTelegram", systemImage: "paperplane.fill", tint: .cyan,
                       url: URL(string: "https://t.me/+94Pwm1rYU3o4ZmVl")!),
            SocialLink(name: "微博", subtitle: "雪谋酱",
                       assetName: "SocialWeibo", systemImage: "megaphone.fill", tint: .orange,
                       url: URL(string: "https://weibo.com/u/6193090141")!),
            SocialLink(name: "小红书", subtitle: "雪谋酱",
                       assetName: "SocialXiaohongshu", systemImage: "book.fill", tint: .red,
                       url: URL(string: "https://www.xiaohongshu.com/user/profile/5cd4e22f0000000011000532")!),
            SocialLink(name: "YouTube", subtitle: "YukiHakarigoto",
                       assetName: "SocialYouTube", systemImage: "play.rectangle.fill", tint: .red,
                       url: URL(string: "https://www.youtube.com/@YukiHakarigoto")!),
        ]
    }

    private var chineseFirst: Bool {
        AppLanguage.current.isChinese
    }

    private var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
    }

    private var appBuild: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
    }

    private var steamIcon: NSImage? {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.valvesoftware.steam") {
            return NSWorkspace.shared.icon(forFile: url.path)
        }
        let fallback = URL(fileURLWithPath: "/Applications/Steam.app")
        if FileManager.default.fileExists(atPath: fallback.path) {
            return NSWorkspace.shared.icon(forFile: fallback.path)
        }
        return nil
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                appInfo
                AuthorCard(feedbackIconAsset: "BrandBilibili") {
                    ExternalLinkGuard.requestOpen(bilibiliURL)
                }

                if chineseFirst {
                    socialGroup(language: "中文", links: chineseLinks)
                    socialGroup(language: "English", links: englishLinks)
                } else {
                    socialGroup(language: "English", links: englishLinks)
                    socialGroup(language: "中文", links: chineseLinks)
                }

                thanksSection
                footer
            }
            .frame(maxWidth: 1000, alignment: .leading)
            .padding(.horizontal, 32)
            .padding(.top, 26)
            .padding(.bottom, 40)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .navigationTitle(LF("关于 %@", AppBrand.displayName))
        .onAppear {
            shuffledThanks = specialThanks.shuffled()
        }
    }

    // MARK: - App 信息

    private var appInfo: some View {
        HStack(alignment: .top, spacing: 20) {
            Image("BrandAppIcon")
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .frame(width: 156, height: 156)

            VStack(alignment: .leading, spacing: 8) {
                Text(AppBrand.displayName)
                    .font(.largeTitle)
                    .fontWeight(.bold)

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 4) {
                        Text(L("版本"))
                        Text(verbatim: appVersion)
                    }
                    HStack(spacing: 4) {
                        Text(verbatim: "Build")
                        Text(verbatim: appBuild)
                    }
                }
                .font(.callout)
                .fontWeight(.light)
                .foregroundStyle(.secondary)

                HStack(spacing: 4) {
                    Text(L("由"))
                    Link(destination: twitterURL) {
                        Text(verbatim: "雪谋酱")
                    }
                    Text(L("用 ♡ 制作"))
                }
                .font(.callout)

                HStack(spacing: 8) {
                    if let steamIcon {
                        Image(nsImage: steamIcon)
                            .resizable()
                            .interpolation(.high)
                            .frame(width: 18, height: 18)
                    } else {
                        Image(systemName: "gamecontroller.fill")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    Link(destination: storeURL) {
                        Text(L("Steam 商店页"))
                            .font(.callout)
                            .foregroundStyle(Color.blue)
                    }
                }
            }
        }
    }

    // MARK: - 社交平台

    private func socialGroup(language: String, links: [SocialLink]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(L("交流反馈"))
                    .font(.headline)
                Text(verbatim: language)
                    .font(.headline)
                    .foregroundStyle(.secondary)
            }

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 190, maximum: 280), spacing: 12)],
                      spacing: 12) {
                ForEach(links) { link in
                    socialCard(link)
                }
            }
        }
    }

    private func socialCard(_ link: SocialLink) -> some View {
        Link(destination: link.url) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(link.tint.opacity(0.13))
                    if let assetName = link.assetName {
                        Image(assetName)
                            .renderingMode(.template)
                            .resizable()
                            .scaledToFit()
                            .frame(width: 21, height: 21)
                            .foregroundStyle(link.tint)
                    } else {
                        Image(systemName: link.systemImage)
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(link.tint)
                    }
                }
                .frame(width: 38, height: 38)

                VStack(alignment: .leading, spacing: 3) {
                    Text(L(link.name))
                        .font(.callout)
                        .fontWeight(.medium)
                    if let subtitle = link.subtitle {
                        Text(L(subtitle))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 0)

                Image(systemName: "arrow.up.right")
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
        }
        .buttonStyle(.plain)
    }

    // MARK: - 特别鸣谢

    private var thanksSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 6) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(L("特别鸣谢"))
                        .font(.title3)
                        .fontWeight(.semibold)
                    Text(L("感谢帮助过雪谋酱的朋友"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Button {
                    showThanksSortHint.toggle()
                } label: {
                    Image(systemName: "questionmark.circle")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help(L("特别鸣谢每次打开随机排序，排名不分先后"))
                .popover(isPresented: $showThanksSortHint, arrowEdge: .bottom) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(L("随机排序"))
                            .font(.caption)
                            .fontWeight(.semibold)
                        Text(L("每次打开关于页都会重新打乱顺序，排名不分先后。"))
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
                                Text(verbatim: person.name)
                                    .font(.callout)
                                    .fontWeight(.medium)
                                Text(L("特别鸣谢"))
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

            Text(L("以及每一位使用过此 App、提交反馈、分享鼠标指针作品的大家，谢谢喵。"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 2)
        }
    }

    // MARK: - 页脚

    private var footer: some View {
        VStack(spacing: 5) {
            Text(verbatim: "Copyright © 2026 yukihakarigoto.com")
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(verbatim: "All rights reserved. · Made with ♡ for macOS")
                .font(.caption2)
                .foregroundStyle(.secondary.opacity(0.7))
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 2)
    }
}
