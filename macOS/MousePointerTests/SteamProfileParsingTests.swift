//
//  SteamProfileParsingTests.swift
//  MousePointerTests
//
//  公开资料 XML 与简介 HTML 的解析测试；不访问网络。
//

import Testing
import Foundation
@testable import MousePointer

@Suite("Steam 作者资料解析")
struct SteamProfileParsingTests {

    private let steamID: UInt64 = 10000000000000001

    @Test("公开资料解析简介、链接并忽略群组简介")
    func publicProfileParsesSummaryAndLinks() throws {
        let xml = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <profile>
            <steamID64>10000000000000001</steamID64>
            <steamID><![CDATA[TestAuthor]]></steamID>
            <privacyState>public</privacyState>
            <customURL><![CDATA[test-author]]></customURL>
            <headline><![CDATA[Headline]]></headline>
            <summary><![CDATA[你好<br><a class="bb_link" href="https://steamcommunity.com/linkfilter/?u=https%3A%2F%2Fexample.com%2Fpage%3Fa%3D1" target="_blank">Example</a> <span class="bb_link_host">[example.com]</span><br><a href="javascript:alert(1)">bad</a><a href="https://discord.gg/abc">Discord</a>]]></summary>
            <groups>
                <group>
                    <summary><![CDATA[GROUP SUMMARY MUST BE IGNORED]]></summary>
                </group>
            </groups>
        </profile>
        """

        let profile = try #require(SteamProfileSummary.parse(xmlData: Data(xml.utf8), steamID: steamID))
        #expect(profile.isPublic)
        #expect(profile.personaName == "TestAuthor")
        #expect(profile.headline == "Headline")
        #expect(profile.profileURL?.absoluteString == "https://steamcommunity.com/id/test-author")
        #expect(profile.summary.contains("你好"))
        #expect(profile.summary.contains("Example"))
        #expect(profile.summary.contains("Discord"))
        #expect(!profile.summary.contains("GROUP SUMMARY"))
        #expect(!profile.summary.contains("javascript"))
        #expect(profile.links.count == 2)
        #expect(profile.links[0].url.absoluteString == "https://example.com/page?a=1")
        #expect(profile.links[0].title == "Example")
        #expect(profile.links[1].url.absoluteString == "https://discord.gg/abc")
        #expect(profile.hasDisplayContent)
    }

    @Test("仅好友或私密资料不展示简介")
    func privateProfileHasNoDisplayContent() throws {
        let xml = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <profile>
            <steamID64>10000000000000001</steamID64>
            <steamID><![CDATA[TestAuthor]]></steamID>
            <privacyState>friendsonly</privacyState>
        </profile>
        """

        let profile = try #require(SteamProfileSummary.parse(xmlData: Data(xml.utf8), steamID: steamID))
        #expect(!profile.isPublic)
        #expect(profile.summary.isEmpty)
        #expect(profile.links.isEmpty)
        #expect(!profile.hasDisplayContent)
    }

    @Test("HTML 清洗：去掉脚本，只保留 http(s) 链接")
    func htmlSanitizerFiltersScriptsAndSchemes() {
        let html = """
        <script>alert(1)</script>Hi <b>there</b><br>
        <a href="//example.com/a">Example</a>
        <a href="mailto:test@example.com">Mail</a>
        <a href="javascript:alert(2)">Bad</a>
        """
        let result = SteamProfileHTMLParser.parse(html)
        #expect(result.text.contains("Hi there"))
        #expect(!result.text.contains("alert"))
        #expect(result.links.count == 1)
        #expect(result.links.first?.url.absoluteString == "https://example.com/a")
    }

    @Test("链接文字是裸 URL 时显示域名")
    func rawURLLinkUsesHostAsTitle() {
        let result = SteamProfileHTMLParser.parse(
            #"<a href="https://www.example.com/page">https://www.example.com/page</a>"#
        )
        #expect(result.links.count == 1)
        #expect(result.links.first?.title == "example.com")
    }

    @Test("HTML 实体解码")
    func decodesEntities() {
        #expect(SteamProfileHTMLParser.decodeEntities("Tom &amp; Jerry&nbsp;&#x1F600;") == "Tom & Jerry 😀")
    }
}
