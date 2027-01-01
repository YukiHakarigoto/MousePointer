//
//  ExternalLinkGuardTests.swift
//  MousePointerTests
//

import Testing
import Foundation
@testable import MousePointer

@Suite("外部链接 Steam 策略")
struct ExternalLinkGuardTests {
    private func url(_ raw: String) -> URL {
        URL(string: raw)!
    }

    @Test("Steam 商店与创意工坊链接走 Steam")
    func steamStoreAndWorkshopUseSteam() {
        #expect(ExternalLinkGuard.shouldUseSteam(
            for: url("https://store.steampowered.com/app/4855690/"),
            steamAvailable: true))
        #expect(ExternalLinkGuard.shouldUseSteam(
            for: url("https://steamcommunity.com/sharedfiles/filedetails/?id=123"),
            steamAvailable: true))
        #expect(ExternalLinkGuard.shouldUseSteam(
            for: url("https://steamcommunity.com/app/4855690/workshop/"),
            steamAvailable: true))
        #expect(ExternalLinkGuard.shouldUseSteam(
            for: url("https://steamcommunity.com/profiles/1/myworkshopfiles/?appid=4855690"),
            steamAvailable: true))
    }

    @Test("普通外部链接与 Steam 个人资料走浏览器")
    func normalLinksUseBrowser() {
        #expect(!ExternalLinkGuard.shouldUseSteam(
            for: url("https://twitter.com/HakarigotoYuki"),
            steamAvailable: true))
        #expect(!ExternalLinkGuard.shouldUseSteam(
            for: url("https://steamcommunity.com/profiles/10000000000000001"),
            steamAvailable: true))
        #expect(!ExternalLinkGuard.shouldUseSteam(
            for: url("https://youtu.be/example"),
            steamAvailable: true))
    }

    @Test("没有 Steam 时所有链接都走浏览器")
    func noSteamFallsBackToBrowser() {
        #expect(!ExternalLinkGuard.shouldUseSteam(
            for: url("https://store.steampowered.com/app/4855690/"),
            steamAvailable: false))
        #expect(!ExternalLinkGuard.shouldUseSteam(
            for: url("https://steamcommunity.com/sharedfiles/filedetails/?id=123"),
            steamAvailable: false))
    }

    @Test("只信任 Steam 官方域名下的作者个人资料页")
    func trustedSteamProfile() {
        let path = ExternalLinkGuard.authorSteamProfilePath
        let profile = "https://steamcommunity.com" + path
        #expect(ExternalLinkGuard.isTrustedAuthorLink(url(profile)))
        #expect(ExternalLinkGuard.isTrustedAuthorLink(url(profile + "/?l=schinese")))
        #expect(!ExternalLinkGuard.isTrustedAuthorLink(url(profile + "1")))
        #expect(!ExternalLinkGuard.isTrustedAuthorLink(url(profile + "/myworkshopfiles")))
        #expect(!ExternalLinkGuard.isTrustedAuthorLink(url("https://example.com/?next=" + profile)))
        #expect(!ExternalLinkGuard.isTrustedAuthorLink(url("http://steamcommunity.com" + path)))
    }

    @Test("显式要求优先 Steam 的调用仍然生效")
    func explicitSteamStillWorks() {
        #expect(ExternalLinkGuard.shouldUseSteam(
            for: url("https://example.com/"),
            explicit: true,
            steamAvailable: true))
    }
}
