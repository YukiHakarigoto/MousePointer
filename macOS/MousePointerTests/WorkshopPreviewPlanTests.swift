//
//  WorkshopPreviewPlanTests.swift
//  MousePointerTests
//
//  方案 B 的预览图体系：不透明图给 Steam 展示，透明图按文件名留给 App 使用。
//

import Testing
import Foundation
import AppKit
@testable import MousePointer

private func solidImage(_ color: NSColor, side: Int = 32) -> NSImage {
    let image = NSImage(size: NSSize(width: side, height: side))
    image.lockFocus()
    color.setFill()
    NSRect(x: 0, y: 0, width: side, height: side).fill()
    image.unlockFocus()
    return image
}

private func transparentImage(side: Int = 32) -> NSImage {
    let image = NSImage(size: NSSize(width: side, height: side))
    image.lockFocus()
    NSColor.clear.setFill()
    NSRect(x: 0, y: 0, width: side, height: side).fill()
    image.unlockFocus()
    return image
}

private func makeCursorItem(id: String, color: NSColor) -> CursorDisplayItem {
    let frame = solidImage(color)
    return CursorDisplayItem(
        id: id, name: id, frames: [frame], frameCount: 1,
        frameDurationMs: nil, fps: nil, cursorSize: "32x32",
        hotspotX: 0, hotspotY: 0, isAnimated: false,
        image: frame, sourceURL: nil
    )
}

@Suite("主题取色与不透明预览")
struct WorkshopPreviewPlanTests {

    // MARK: 取色

    @Test("鼠标指针偏暗时用浅色底，保证鼠标指针可辨")
    func darkCursorGetsLightBackground() {
        let items = [makeCursorItem(id: "Normal", color: NSColor(srgbRed: 0.08, green: 0.08, blue: 0.12, alpha: 1))]
        let palette = ThemeColorPalette.make(from: items)
        #expect(palette.usesLightBackground)
        #expect(palette.backgroundTop.relativeLuminance > 0.6)
        #expect(palette.cursorLuminance < 0.2)
    }

    @Test("鼠标指针偏亮时用深色底")
    func brightCursorGetsDarkBackground() {
        let items = [makeCursorItem(id: "Normal", color: NSColor(srgbRed: 1.0, green: 0.98, blue: 0.9, alpha: 1))]
        let palette = ThemeColorPalette.make(from: items)
        #expect(!palette.usesLightBackground)
        #expect(palette.backgroundTop.relativeLuminance < 0.25)
        #expect(palette.cursorLuminance > 0.8)
    }

    @Test("背景色保留主题色相（红色主题 → 偏红的浅底）")
    func backgroundKeepsDominantHue() {
        let items = [makeCursorItem(id: "Normal", color: NSColor(srgbRed: 0.85, green: 0.1, blue: 0.1, alpha: 1))]
        let palette = ThemeColorPalette.make(from: items)
        // 红色偏暗 → 浅底；浅底应仍是偏红而不是灰
        #expect(palette.usesLightBackground)
        #expect(palette.backgroundTop.red > palette.backgroundTop.green)
        #expect(palette.backgroundTop.red > palette.backgroundTop.blue)
        // 但饱和度被压低，不会抢过鼠标指针本身
        let maxC = max(palette.backgroundTop.red, palette.backgroundTop.green, palette.backgroundTop.blue)
        let minC = min(palette.backgroundTop.red, palette.backgroundTop.green, palette.backgroundTop.blue)
        #expect(maxC - minC < 0.55)
    }

    @Test("完全透明的主题退回中性灰背景")
    func transparentThemeFallsBackToNeutral() {
        let frame = transparentImage()
        let item = CursorDisplayItem(id: "Normal", name: "Normal", frames: [frame], frameCount: 1,
                                     frameDurationMs: nil, fps: nil, cursorSize: "32x32",
                                     hotspotX: 0, hotspotY: 0, isAnimated: false,
                                     image: frame, sourceURL: nil)
        let palette = ThemeColorPalette.make(from: [item])
        #expect(abs(palette.backgroundTop.red - palette.backgroundTop.green) < 0.001)
        #expect(abs(palette.backgroundTop.green - palette.backgroundTop.blue) < 0.001)
    }

    // MARK: 不透明 / 透明画布

    @Test("不透明主图四角不透明，透明主图四角透明")
    func opaquePosterHasOpaqueCorners() throws {
        let items = [makeCursorItem(id: "Normal", color: NSColor(srgbRed: 0.2, green: 0.7, blue: 0.8, alpha: 1)),
                     makeCursorItem(id: "Text", color: NSColor(srgbRed: 0.9, green: 0.9, blue: 0.9, alpha: 1))]
        let opaque = try #require(SteamWorkshopPublisher.makePosterImage(from: items, opaque: true))
        let transparent = try #require(SteamWorkshopPublisher.makePosterImage(from: items, opaque: false))

        let opaqueTiff = try #require(opaque.tiffRepresentation)
        let opaqueRep = try #require(NSBitmapImageRep(data: opaqueTiff))
        let transparentTiff = try #require(transparent.tiffRepresentation)
        let transparentRep = try #require(NSBitmapImageRep(data: transparentTiff))

        let opaqueCorner = try #require(opaqueRep.colorAt(x: 2, y: 2)?.usingColorSpace(.sRGB))
        let transparentCorner = try #require(transparentRep.colorAt(x: 2, y: 2)?.usingColorSpace(.sRGB))
        #expect(opaqueCorner.alphaComponent > 0.99)
        #expect(transparentCorner.alphaComponent < 0.01)
    }

    @Test("不透明状态总览四角不透明，透明版四角透明")
    func opaqueOverviewHasOpaqueCorners() throws {
        let items = [makeCursorItem(id: "Normal", color: NSColor(srgbRed: 0.1, green: 0.4, blue: 0.2, alpha: 1))]
        let opaque = try #require(SteamWorkshopPublisher.makeOverviewImage(from: items, opaque: true))
        let transparent = try #require(SteamWorkshopPublisher.makeOverviewImage(from: items, opaque: false))

        let opaqueTiff = try #require(opaque.tiffRepresentation)
        let opaqueRep = try #require(NSBitmapImageRep(data: opaqueTiff))
        let transparentTiff = try #require(transparent.tiffRepresentation)
        let transparentRep = try #require(NSBitmapImageRep(data: transparentTiff))
        #expect(try #require(opaqueRep.colorAt(x: 2, y: 2)).alphaComponent > 0.99)
        #expect(try #require(transparentRep.colorAt(x: 2, y: 2)).alphaComponent < 0.01)
    }

    // MARK: 文件名约定与 App 取图

    @Test("三张附加预览图的文件名约定稳定且互不相同")
    func previewFileNames() {
        let names = [WorkshopPreviewFiles.galleryOverview,
                     WorkshopPreviewFiles.appCover,
                     WorkshopPreviewFiles.appStates]
        #expect(Set(names).count == 3)
        #expect(names.allSatisfy { $0.hasSuffix(".png") })
        #expect(WorkshopPreviewFiles.appCover == "MousePointer-app-cover.png")
        #expect(WorkshopPreviewFiles.appStates == "MousePointer-app-states.png")
    }

    @Test("发布后按作品 ID 精确定位，允许列表尚未同步，拒绝误选别人的作品")
    func findPublication() async throws {
        let other = makeWorkshopItem(previewURL: nil, additional: [])
        let page = WorkshopPage(items: [other], page: 1, pageSize: 50, totalMatching: 1, nextCursor: "")
        let existing = try await page.publishedItem(id: 42) { _ in throw SteamWorkshopError.itemNotFound(42) }
        #expect(existing.id == 42)
        let mine = makeWorkshopItem(id: 99, owned: true, previewURL: nil, additional: [])
        let justPublished = try await page.publishedItem(id: 99) { _ in mine }
        #expect(justPublished.id == 99)
        await #expect(throws: SteamWorkshopError.self) {
            try await page.publishedItem(id: 12) { _ in mine }
        }
        let foreign = makeWorkshopItem(id: 99, previewURL: nil, additional: [])
        await #expect(throws: SteamWorkshopError.self) {
            try await page.publishedItem(id: 99) { _ in foreign }
        }
    }

    private func makeWorkshopItem(id: UInt64 = 42, owned: Bool = false, previewURL: URL?,
                                  additional: [WorkshopPreview]) -> WorkshopItem {
        WorkshopItem(id: id,
                     title: "测试",
                     description: "",
                     ownerSteamID: 7,
                     creatorAppID: 4855690,
                     consumerAppID: 4855690,
                     fileType: 0,
                     result: 1,
                     createdAt: nil,
                     updatedAt: nil,
                     votesUp: 0,
                     votesDown: 0,
                     score: 0,
                     numChildren: 0,
                     subscriptions: 0,
                     comments: 0,
                     previewURL: previewURL,
                     additionalPreviews: additional,
                     tags: [],
                     flags: [],
                     isPublishedByCurrentUser: owned)
    }

    @Test("App 卡片优先用透明主图，状态模式优先用透明总览")
    func appPicksTransparentPreviews() throws {
        let main = try #require(URL(string: "https://example.com/main.jpg"))
        let overview = try #require(URL(string: "https://example.com/gallery.png"))
        let appCover = try #require(URL(string: "https://example.com/app-cover.png"))
        let appStates = try #require(URL(string: "https://example.com/app-states.png"))
        let item = makeWorkshopItem(previewURL: main, additional: [
            WorkshopPreview(urlOrVideoID: overview.absoluteString,
                            originalFileName: WorkshopPreviewFiles.galleryOverview, type: .image),
            WorkshopPreview(urlOrVideoID: appCover.absoluteString,
                            originalFileName: WorkshopPreviewFiles.appCover, type: .image),
            WorkshopPreview(urlOrVideoID: appStates.absoluteString,
                            originalFileName: WorkshopPreviewFiles.appStates, type: .image),
        ])
        #expect(item.appCoverURL == appCover)
        #expect(item.appStatesURL == appStates)
        #expect(item.cursorStateThumbnails()?.sourceURL == appStates)
    }

    @Test("老作品没有 App 专用图时回退到主图 / 第一张附加图")
    func fallsBackForLegacyItems() throws {
        let main = try #require(URL(string: "https://example.com/main.jpg"))
        let legacyAdditional = try #require(URL(string: "https://example.com/old-preview.png"))
        let item = makeWorkshopItem(previewURL: main, additional: [
            WorkshopPreview(urlOrVideoID: legacyAdditional.absoluteString,
                            originalFileName: "preview2.png", type: .image),
        ])
        #expect(item.appCoverURL == main)
        #expect(item.appStatesURL == legacyAdditional)
        #expect(item.cursorStateThumbnails()?.sourceURL == legacyAdditional)
    }

    @Test("没有附加图时状态缩略图为空")
    func noAdditionalPreviews() throws {
        let main = try #require(URL(string: "https://example.com/main.jpg"))
        let item = makeWorkshopItem(previewURL: main, additional: [])
        #expect(item.appCoverURL == main)
        #expect(item.appStatesURL == nil)
        #expect(item.cursorStateThumbnails() == nil)
    }

    // MARK: 作者手动调色

    @Test("手动背景：明度决定深浅方向，色相保持不变")
    func manualPaletteKeepsHue() {
        let light = ThemeColorPalette.manual(hue: 0.0, saturation: 0.4, lightness: 0.9)
        #expect(light.usesLightBackground)
        #expect(light.backgroundTop.red > light.backgroundTop.green)
        #expect(light.backgroundTop.red > light.backgroundTop.blue)

        let dark = ThemeColorPalette.manual(hue: 0.6, saturation: 0.3, lightness: 0.12)
        #expect(!dark.usesLightBackground)
        #expect(dark.backgroundTop.blue > dark.backgroundTop.red)
    }

    @Test("自动开关：自动走取色算法，手动走作者设置")
    func paletteRespectsAutomaticFlag() {
        let items = [makeCursorItem(id: "Normal", color: NSColor(srgbRed: 0.85, green: 0.1, blue: 0.1, alpha: 1))]
        let auto = ThemeColorPalette.palette(from: items, background: nil)
        #expect(auto == ThemeColorPalette.make(from: items))

        let automatic = ThemeColorPalette.palette(from: items,
                                                  background: PosterBackground(automatic: true))
        #expect(automatic == auto)

        let manualSettings = PosterBackground(automatic: false, hue: 0.6,
                                              saturation: 0.4, lightness: 0.2)
        let manual = ThemeColorPalette.palette(from: items, background: manualSettings)
        #expect(manual == ThemeColorPalette.manual(hue: 0.6, saturation: 0.4, lightness: 0.2))
        #expect(manual != auto)
    }

    @Test("手动背景的不透明主图使用作者选的颜色")
    func manualBackgroundOnPoster() throws {
        let items = [makeCursorItem(id: "Normal", color: NSColor(srgbRed: 0.9, green: 0.9, blue: 0.9, alpha: 1))]
        let settings = PosterBackground(automatic: false, hue: 0.0,
                                        saturation: 0.35, lightness: 0.85)
        let poster = try #require(SteamWorkshopPublisher.makePosterImage(
            from: items, opaque: true, background: settings))
        let tiff = try #require(poster.tiffRepresentation)
        let rep = try #require(NSBitmapImageRep(data: tiff))
        let corner = try #require(rep.colorAt(x: rep.pixelsWide / 2, y: 1)?.usingColorSpace(.sRGB))
        let palette = ThemeColorPalette.manual(hue: 0.0, saturation: 0.35, lightness: 0.85)
        #expect(abs(corner.redComponent - palette.backgroundTop.red) < 0.08)
        #expect(abs(corner.blueComponent - palette.backgroundTop.blue) < 0.08)
    }

    @Test("HSL 反解：`自动取色` 的结果切到手动时能回填成相近颜色")
    func hslComponentsRecoverColor() {
        let palette = ThemeColorPalette.manual(hue: 0.42, saturation: 0.3, lightness: 0.7)
        let hsl = ThemeColorPalette.hslComponents(of: palette.backgroundTop)
        let recovered = ThemeColorPalette.manual(hue: hsl.hue,
                                                 saturation: hsl.saturation,
                                                 lightness: hsl.lightness)
        #expect(abs(recovered.backgroundTop.red - palette.backgroundTop.red) < 0.06)
        #expect(abs(recovered.backgroundTop.green - palette.backgroundTop.green) < 0.06)
        #expect(abs(recovered.backgroundTop.blue - palette.backgroundTop.blue) < 0.06)
    }

    @Test("从总览图取色：左上角/右下角坐标映射正确")
    func sampleColorFromOverview() throws {
        // 上红下蓝的图，用来确认 (0,0) 对应左上角
        let image = NSImage(size: NSSize(width: 64, height: 32))
        image.lockFocus()
        NSColor(srgbRed: 0.9, green: 0.1, blue: 0.1, alpha: 1).setFill()
        NSRect(x: 0, y: 16, width: 64, height: 16).fill()
        NSColor(srgbRed: 0.1, green: 0.1, blue: 0.9, alpha: 1).setFill()
        NSRect(x: 0, y: 0, width: 64, height: 16).fill()
        image.unlockFocus()

        let top = try #require(ThemeColorPalette.color(atNormalized: CGPoint(x: 0.1, y: 0.1), in: image))
        #expect(top.red > 0.5 && top.blue < 0.5)

        let bottom = try #require(ThemeColorPalette.color(atNormalized: CGPoint(x: 0.9, y: 0.9), in: image))
        #expect(bottom.blue > 0.5 && bottom.red < 0.5)
    }

    // MARK: 颜色值输入

    @Test("颜色值往返：RGB ↔ #RRGGBB")
    func hexRoundTrip() {
        let color = MousePointer.RGBColor(red: CGFloat(0x33) / 255,
                                          green: CGFloat(0x66) / 255,
                                          blue: CGFloat(0x99) / 255)
        #expect(ThemeColorPalette.hexString(from: color) == "#336699")
        let parsed = ThemeColorPalette.color(fromHex: "#336699")
        #expect(parsed != nil)
        #expect(abs((parsed?.red ?? 0) - color.red) < 0.002)
        #expect(abs((parsed?.green ?? 0) - color.green) < 0.002)
        #expect(abs((parsed?.blue ?? 0) - color.blue) < 0.002)
    }

    @Test("颜色值支持 #RGB、无 #、0x 前缀、大小写")
    func hexParsingVariants() {
        #expect(ThemeColorPalette.color(fromHex: "#369") == ThemeColorPalette.color(fromHex: "#336699"))
        #expect(ThemeColorPalette.color(fromHex: "336699") == ThemeColorPalette.color(fromHex: "#336699"))
        #expect(ThemeColorPalette.color(fromHex: "0x336699") == ThemeColorPalette.color(fromHex: "#336699"))
        #expect(ThemeColorPalette.color(fromHex: "  #336699  ") == ThemeColorPalette.color(fromHex: "#336699"))
        #expect(ThemeColorPalette.color(fromHex: "#33669A") != ThemeColorPalette.color(fromHex: "#336699"))
    }

    @Test("非法颜色值返回 nil")
    func hexRejectsInvalid() {
        #expect(ThemeColorPalette.color(fromHex: "") == nil)
        #expect(ThemeColorPalette.color(fromHex: "#12345") == nil)
        #expect(ThemeColorPalette.color(fromHex: "#GGGGGG") == nil)
        #expect(ThemeColorPalette.color(fromHex: "#1234567") == nil)
        #expect(ThemeColorPalette.color(fromHex: "颜色") == nil)
    }

    // MARK: 列表显示模式

    @Test("工坊列表有三种显示模式，标题与图标齐全")
    func workshopDisplayModes() {
        #expect(WorkshopListDisplayMode.allCases.count == 3)
        #expect(WorkshopListDisplayMode.allCases.first == .backgroundCover)
        #expect(WorkshopListDisplayMode.appCover.title == L("无背景封面"))
        #expect(WorkshopListDisplayMode.backgroundCover.title == L("有背景封面"))
        #expect(WorkshopListDisplayMode.cursorStates.title == L("鼠标指针状态"))
        #expect(Set(WorkshopListDisplayMode.allCases.map(\.symbol)).count == 3)
    }

    @Test("卡片尺寸滑块范围合理（可小可大，状态条会跟着缩放）")
    func cardWidthRange() {
        #expect(WorkshopBrowserView.cardWidthRange.lowerBound == 120)
        #expect(WorkshopBrowserView.cardWidthRange.upperBound == 240)
        #expect(WorkshopBrowserView.cardWidthRange.upperBound > WorkshopBrowserView.cardWidthRange.lowerBound)
    }

    @Test("鼠标指针状态模式取靠前的 3 个状态")
    func cursorStateThumbnailLimit() throws {
        let source = try #require(URL(string: "https://example.com/app-states.png"))
        let item = makeWorkshopItem(previewURL: nil, additional: [
            WorkshopPreview(urlOrVideoID: source.absoluteString,
                            originalFileName: WorkshopPreviewFiles.appStates, type: .image),
        ])
        let grid = try #require(item.cursorStateThumbnails(limit: 3))
        #expect(grid.indices.count == 3)
        #expect(grid.sourceURL == source)
    }
}
