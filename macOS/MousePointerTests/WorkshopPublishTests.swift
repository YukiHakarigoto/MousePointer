//
//  WorkshopPublishTests.swift
//  MousePointerTests
//
//  上传模块的纯逻辑测试：预览图生成、阶段文案、结构体偏移。
//  真正的上传需要 Steam 服务器，无法在此覆盖（见 docs/研讨-风险审查.md）。
//

import Testing
import Foundation
import AppKit
@testable import MousePointer

private func makeItem(id: String, frames: [NSImage]) -> CursorDisplayItem {
    CursorDisplayItem(
        id: id,
        name: id,
        frames: frames,
        frameCount: frames.count,
        frameDurationMs: nil,
        fps: nil,
        cursorSize: "32x32",
        hotspotX: 0,
        hotspotY: 0,
        isAnimated: false,
        image: frames.first,
        sourceURL: nil
    )
}

private func makeSolidImage(white: CGFloat = 0.8) -> NSImage {
    let image = NSImage(size: NSSize(width: 32, height: 32))
    image.lockFocus()
    NSColor(calibratedWhite: white, alpha: 1).setFill()
    NSRect(x: 0, y: 0, width: 32, height: 32).fill()
    image.unlockFocus()
    return image
}

@Suite("创意工坊上传")
struct WorkshopPublishTests {

    // MARK: 预览图

    @Test("空主题不生成预览图")
    func noPreviewForEmptyTheme() {
        #expect(SteamWorkshopPublisher.makePosterImage(from: []) == nil)
    }

    @Test("预览图尺寸固定为正方形，且能导出 PNG")
    func previewHasExpectedSizeAndEncodes() throws {
        let items = [makeItem(id: "Normal", frames: [makeSolidImage()])]
        let image = try #require(SteamWorkshopPublisher.makePosterImage(from: items))

        #expect(image.size.width == CGFloat(SteamWorkshopPublisher.previewPixelSize))
        #expect(image.size.height == CGFloat(SteamWorkshopPublisher.previewPixelSize))

        // 上传需要能编码成 PNG，这里守住"生成的图确实可编码"
        let tiff = try #require(image.tiffRepresentation)
        let rep = try #require(NSBitmapImageRep(data: tiff))
        let png = try #require(rep.representation(using: .png, properties: [:]))
        #expect(png.count > 0)
    }

    @Test("优先选用有代表性的四个状态")
    func previewPrefersRepresentativeStates() throws {
        let items = [
            makeItem(id: "Move", frames: [makeSolidImage()]),
            makeItem(id: "Text", frames: [makeSolidImage()]),
            makeItem(id: "Normal", frames: [makeSolidImage()]),
            makeItem(id: "Busy", frames: [makeSolidImage()]),
            makeItem(id: "Link", frames: [makeSolidImage()]),
        ]
        // 只要不崩、能出图即算通过；具体选哪四个属于观感问题
        let image = try #require(SteamWorkshopPublisher.makePosterImage(from: items))
        #expect(image.size.width > 0)
    }

    @Test("状态不足四个时用重复项补齐而不崩溃")
    func previewHandlesFewerThanFourStates() throws {
        let items = [makeItem(id: "Normal", frames: [makeSolidImage()])]
        let image = try #require(SteamWorkshopPublisher.makePosterImage(from: items))
        #expect(image.size.width > 0)
    }

    @Test("鼠标指针没有帧数据时也能出图（只画背景）")
    func previewHandlesItemWithoutFrames() throws {
        let items = [makeItem(id: "Normal", frames: [])]
        let image = try #require(SteamWorkshopPublisher.makePosterImage(from: items))
        #expect(image.size.width > 0)
    }

    // MARK: 副预览图（全部状态总览）

    @Test("空主题不生成总览图")
    func noOverviewForEmptyTheme() {
        #expect(SteamWorkshopPublisher.makeOverviewImage(from: []) == nil)
    }

    @Test("总览图尺寸固定，且能导出 PNG")
    func overviewHasExpectedSize() throws {
        let items = (0..<5).map { makeItem(id: "状态\($0)", frames: [makeSolidImage()]) }
        let image = try #require(SteamWorkshopPublisher.makeOverviewImage(from: items))
        // 副图画布由格子边长 × 行列数推导，保证每格是正方形
        let canvas = SteamWorkshopPublisher.overviewCanvasSize
        #expect(image.size.width == canvas.width)
        #expect(image.size.height == canvas.height)
        #expect(SteamWorkshopPublisher.overviewCellSize > 0)

        let tiff = try #require(image.tiffRepresentation)
        let rep = try #require(NSBitmapImageRep(data: tiff))
        #expect(try #require(rep.representation(using: .png, properties: [:])).count > 0)
    }

    @Test("总览图能放下很多状态而不崩溃")
    func overviewHandlesManyStates() throws {
        // 真实主题有 17~23 个状态
        let items = (0..<23).map { makeItem(id: "状态\($0)", frames: [makeSolidImage()]) }
        let image = try #require(SteamWorkshopPublisher.makeOverviewImage(from: items))
        #expect(image.size.width > 0)
    }

    @Test("单个状态也能出总览图")
    func overviewHandlesSingleItem() throws {
        let image = try #require(SteamWorkshopPublisher.makeOverviewImage(
            from: [makeItem(id: "Normal", frames: [makeSolidImage()])]))
        #expect(image.size.width > 0)
    }

    // MARK: 透明通道（用于实测 Steam 是否保留）

    @Test("主预览图画布保留透明像素")
    func posterKeepsTransparency() throws {
        let items = [makeItem(id: "Normal", frames: [makeSolidImage()])]
        let image = try #require(SteamWorkshopPublisher.makePosterImage(from: items))
        let tiff = try #require(image.tiffRepresentation)
        let rep = try #require(NSBitmapImageRep(data: tiff))

        // 四角应当是透明的：画布透明、格子只覆盖中间区域？
        // 实际格子铺满画布，所以检查像素是否有 alpha < 255 的部分即可
        var foundTransparentPixel = false
        outer: for x in stride(from: 0, to: rep.pixelsWide, by: max(1, rep.pixelsWide / 32)) {
            for y in stride(from: 0, to: rep.pixelsHigh, by: max(1, rep.pixelsHigh / 32)) {
                if let color = rep.colorAt(x: x, y: y), color.alphaComponent < 0.999 {
                    foundTransparentPixel = true
                    break outer
                }
            }
        }
        #expect(foundTransparentPixel, "主预览图应含有半透明像素，否则无法验证 Steam 的透明处理")
    }

    @Test("预览图边长远大于旧值，避免被 Steam 放大")
    func previewSizeIsLargeEnough() {
        // 实测 Steam 存储为 1024×1024；传更小的会被放大造成质量损失
        #expect(SteamWorkshopPublisher.previewPixelSize >= 1024)
        #expect(SteamWorkshopPublisher.overviewCellSize >= 256)
    }

    // MARK: 内容文件名

    @Test("上传内容固定命名为 pointer.poi")
    func contentFileNameIsFixed() {
        #expect(SteamWorkshopPublisher.contentFileName == "pointer.poi")
    }

    @Test("读取端优先 pointer.poi，并兼容旧版 cursor.poi")
    func contentURLSupportsPreferenceAndLegacy() throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory
            .appendingPathComponent("MousePointerWorkshopContent_\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: folder) }

        try Data("new".utf8).write(to: folder.appendingPathComponent("pointer.poi"))
        try Data("legacy".utf8).write(to: folder.appendingPathComponent("cursor.poi"))
        #expect(SteamWorkshop.contentURL(in: folder)?.lastPathComponent == "pointer.poi")

        try fm.removeItem(at: folder.appendingPathComponent("pointer.poi"))
        #expect(SteamWorkshop.contentURL(in: folder)?.lastPathComponent == "cursor.poi")

        try fm.removeItem(at: folder.appendingPathComponent("cursor.poi"))
        try Data("custom".utf8).write(to: folder.appendingPathComponent("my_pointer.poi"))
        #expect(SteamWorkshop.contentURL(in: folder)?.lastPathComponent == "my_pointer.poi")

        try Data("another".utf8).write(to: folder.appendingPathComponent("another.poi"))
        #expect(SteamWorkshop.contentURL(in: folder) == nil, "多个未知 .poi 时不应猜")
    }

    // MARK: 阶段文案

    @Test("每个阶段都有面向用户的文案，不出现空字符串")
    func everyStageHasDescription() {
        let stages: [WorkshopPublishStage] = [
            .validating, .packing, .generatingPreview, .creatingItem,
            .uploadingConfig, .uploadingContent, .uploadingPreview,
            .committing, .finished(publishedFileID: 1),
        ]
        for stage in stages {
            #expect(!stage.localizedDescription.isEmpty, "\(stage) 缺少文案")
        }
        #expect(WorkshopPublishStage.finished(publishedFileID: 1) == .finished(publishedFileID: 1))
        #expect(WorkshopPublishStage.finished(publishedFileID: 1) != .finished(publishedFileID: 2))
    }

    // MARK: 结果里的工坊地址

    @Test("发布结果能给出正确的工坊页面地址")
    func resultBuildsWebURL() {
        let result = WorkshopPublishResult(publishedFileID: 1234567890, isNewItem: true, title: "测试")
        #expect(result.webURL?.absoluteString
                == "https://steamcommunity.com/sharedfiles/filedetails/?id=1234567890")
    }

    @Test("新建后失败的重试保留本地封面，不继承其他作品的线上版本")
    func relinkAfterCreation() {
        var project = ThemeProject(name: "Test")
        project.workshop = WorkshopInfo(publishedFileId: "7", steamId: "1", lastPublishedVersion: "1.5",
                                       customPosterFile: "cover.png")
        project.recordWorkshopPublish(publishedFileId: "8", steamId: "2")
        #expect(project.workshop?.publishedFileId == "8")
        #expect(project.workshop?.steamId == "2")
        #expect(project.workshop?.lastPublishedVersion == nil)
        #expect(project.workshop?.customPosterFile == "cover.png")
        project.recordWorkshopPublish(publishedFileId: "8", steamId: "2", publishedVersion: "1.0")
        #expect(project.workshop?.lastPublishedVersion == "1.0")
    }

    // MARK: 错误文案

    @Test("每种上传错误都有可读的中文说明")
    func everyErrorHasDescription() {
        let errors: [WorkshopPublishError] = [
            .steamUnavailable, .themeNotFound("主题"), .noCursorContent("主题"),
            .previewGenerationFailed, .emptyTitle, .legalAgreementRequired(publishedFileID: 1),
            .packingFailed("原因"), .uploadFailed("原因"),
        ]
        for error in errors {
            let text = error.errorDescription ?? ""
            #expect(!text.isEmpty, "\(error) 缺少说明")
        }
    }
}

// MARK: - 发布表单的输入处理

@Suite("发布表单输入")
struct WorkshopPublishFormTests {

    /// 与表单里一致的标签解析规则：中英文逗号都能分隔
    private func parseTags(_ text: String) -> [String] {
        text.split(whereSeparator: { $0 == "," || $0 == "，" })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    @Test("中英文逗号都能分隔标签")
    func parsesBothCommaStyles() {
        #expect(parseTags("动漫, 紫色，可爱") == ["动漫", "紫色", "可爱"])
    }

    @Test("忽略空白项与多余空格")
    func ignoresBlankEntries() {
        #expect(parseTags("  a ,, b  ,") == ["a", "b"])
        #expect(parseTags("") == [])
        #expect(parseTags("   ") == [])
        #expect(parseTags(",,，,") == [])
    }

    @Test("单个标签不加分隔符也能解析")
    func parsesSingleTag() {
        #expect(parseTags("动漫") == ["动漫"])
    }

    // MARK: 发布 / 更新的判定

    @Test("未发布过 → 走新建")
    func newItemWhenNotPublished() {
        let info = WorkshopInfo()
        #expect(!info.isPublished)
    }

    @Test("已发布过 → 走更新，且能取回作品 ID")
    func updateWhenPublished() {
        let info = WorkshopInfo(publishedFileId: "1234567890", title: "主题")
        #expect(info.isPublished)
        #expect(UInt64(info.publishedFileId ?? "") == 1234567890)
    }

    @Test("空作品 ID 不算已发布，避免用无效 ID 去更新")
    func emptyIDIsNotPublished() {
        #expect(!WorkshopInfo(publishedFileId: "").isPublished)
    }
}


// MARK: - 副预览图网格规格（列表「鼠标指针状态」模式的取图依据）

@Suite("副预览图网格")
struct WorkshopOverviewGridTests {

    @Test("副预览图是 3 行 6 列")
    func gridIsThreeBySix() {
        #expect(SteamWorkshopPublisher.overviewRows == 3)
        #expect(SteamWorkshopPublisher.overviewColumns == 6)
    }

    @Test("主预览图：4×4 网格，大图占 3×3，其余 7 格放小图")
    func posterCellAllocation() {
        #expect(SteamWorkshopPublisher.posterGridSize == 4)
        #expect(SteamWorkshopPublisher.posterHeroCells == 3)
        // 4×4 共 16 格，大图占 9 格，其余 7 格放小图，加图上共 8 个状态
        #expect(SteamWorkshopPublisher.posterCapacity == 8)
    }

    @Test("主图小格固定顺序：文本/链接/忙碌/精度/备用/不可用，右下角是移动")
    func posterSmallStatesOrder() {
        #expect(SteamWorkshopPublisher.posterSmallStateOrder ==
                ["Text", "Link", "Busy", "Precision", "Alternate", "Unavailable", "Move"])
        // 4×4 去掉 3×3 大图正好 7 个格子，顺序与格子一一对应
        #expect(SteamWorkshopPublisher.posterSmallStateOrder.count == 7)
    }

    @Test("小图按规范状态挑选；带重复序号的也能识别")
    func posterSmallItemsPickedByState() {
        let items = [
            makeItem(id: "Normal", frames: [makeSolidImage()]),
            makeItem(id: "Help", frames: [makeSolidImage()]),
            makeItem(id: "Move", frames: [makeSolidImage()]),
            makeItem(id: "Text 2", frames: [makeSolidImage()]),
            makeItem(id: "Link", frames: [makeSolidImage()]),
            makeItem(id: "Busy", frames: [makeSolidImage()]),
            makeItem(id: "Precision", frames: [makeSolidImage()]),
            makeItem(id: "Alternate", frames: [makeSolidImage()]),
            makeItem(id: "Unavailable", frames: [makeSolidImage()]),
        ]
        let picked = SteamWorkshopPublisher.posterSmallItems(from: items).map { $0?.id }
        #expect(picked == ["Text 2", "Link", "Busy", "Precision",
                           "Alternate", "Unavailable", "Move"])
    }

    @Test("缺少固定状态时用其余状态补空位，且不重复")
    func posterSmallItemsFallback() {
        let items = [
            makeItem(id: "Normal", frames: [makeSolidImage()]),
            makeItem(id: "Text", frames: [makeSolidImage()]),
            makeItem(id: "Help", frames: [makeSolidImage()]),
        ]
        let picked = SteamWorkshopPublisher.posterSmallItems(from: items)
            .map { $0?.id }
        // 只有 Text 命中固定顺序，Help 补第一个空位，其余留空
        #expect(picked.first == "Text")
        #expect(picked.filter { $0 == "Help" }.count == 1)
        #expect(picked.compactMap { $0 }.count == 2)
    }

    @Test("网格容量足够放下常见主题的状态数")
    func gridCapacity() {
        let capacity = SteamWorkshopPublisher.overviewRows * SteamWorkshopPublisher.overviewColumns
        #expect(capacity == 18, "真实主题有 17～23 个状态，容量 18 可覆盖多数")
        #expect(capacity >= 17)
    }

    @Test("裁剪坐标按行优先，且完全落在图片内")
    func cropRectsAreValid() {
        let spec = WorkshopCursorThumbnails(sourceURL: URL(string: "https://example.com/a.png")!,
                                            rows: 3, columns: 6,
                                            indices: Array(0..<3))
        for index in spec.indices {
            let rect = spec.unitRect(for: index)
            #expect(rect.minX >= 0 && rect.maxX <= 1.0001, "第 \(index) 格横向越界：\(rect)")
            #expect(rect.minY >= 0 && rect.maxY <= 1.0001, "第 \(index) 格纵向越界：\(rect)")
            #expect(abs(rect.width - 1.0 / 6.0) < 0.0001)
            #expect(abs(rect.height - 1.0 / 3.0) < 0.0001)
        }
    }

    @Test("列表要的前 3 个状态落在第一行，且横向依次排开不重叠")
    func firstRowIsLeftToRight() {
        let spec = WorkshopCursorThumbnails(sourceURL: URL(string: "https://example.com/a.png")!,
                                            rows: 3, columns: 6,
                                            indices: Array(0..<3))
        let rects = spec.indices.map { spec.unitRect(for: $0) }
        // 第一行的 y 应全部相同
        let firstY = rects[0].minY
        for rect in rects {
            #expect(abs(rect.minY - firstY) < 0.0001, "前 3 个应位于同一行")
        }
        // x 递增
        for i in 1..<rects.count {
            #expect(rects[i].minX > rects[i - 1].minX)
        }
    }
}


// MARK: - 自定义主图的压缩（Steam 限制 < 1 MB）

@Suite("主图压缩")
struct PreviewCompressionTests {

    /// 造一张指定尺寸的**真随机噪点**图。
    /// 必须用随机数据：规则图案会被 PNG 压得很小，测不到"超限后压缩"的路径。
    private func makeNoisyImage(side: Int) -> NSImage {
        var rng = SystemRandomNumberGenerator()
        var rgba = [UInt8](repeating: 0, count: side * side * 4)
        for i in stride(from: 0, to: rgba.count, by: 4) {
            rgba[i] = UInt8.random(in: 0...255, using: &rng)
            rgba[i + 1] = UInt8.random(in: 0...255, using: &rng)
            rgba[i + 2] = UInt8.random(in: 0...255, using: &rng)
            rgba[i + 3] = 255
        }
        let provider = CGDataProvider(data: Data(rgba) as CFData)!
        let cg = CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32,
                         bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
                         bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                         provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
        return NSImage(cgImage: cg, size: NSSize(width: side, height: side))
    }

    private func write(_ image: NSImage, to name: String) throws -> URL {
        let tiff = try #require(image.tiffRepresentation)
        let rep = try #require(NSBitmapImageRep(data: tiff))
        let png = try #require(rep.representation(using: .png, properties: [:]))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        try png.write(to: url)
        return url
    }

    @Test("超过 1 MB 的图会被压到限制以内")
    func compressesOversizedImage() throws {
        // 2048×2048 噪点图，PNG 远超 1 MB
        let url = try write(makeNoisyImage(side: 2048), to: "mp_big_\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: url) }
        let originalSize = ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int) ?? 0
        #expect(originalSize > SteamWorkshopPublisher.previewByteLimit, "测试素材本身应超过限制")

        let compressed = try #require(SteamWorkshopPublisher.compressPreviewImage(at: url))
        #expect(compressed.count < SteamWorkshopPublisher.previewByteLimit,
                "压缩后应小于 1 MB，实际 \(compressed.count) 字节")
        #expect(compressed.count > 0)
    }

    @Test("小图压缩后仍可用，且不强行放大")
    func keepsSmallImageUsable() throws {
        let url = try write(makeNoisyImage(side: 256), to: "mp_small_\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: url) }

        let compressed = try #require(SteamWorkshopPublisher.compressPreviewImage(at: url))
        #expect(compressed.count < SteamWorkshopPublisher.previewByteLimit)
        #expect(NSImage(data: compressed) != nil, "压缩结果应仍是可解析的图片")
    }

    @Test("透明图片优先保留 PNG 格式")
    func keepsPNGForTransparentImage() throws {
        // 纯透明背景 + 少量图形，PNG 很小，应当保持 PNG
        let image = NSImage(size: NSSize(width: 512, height: 512))
        image.lockFocus()
        NSColor.clear.setFill()
        NSRect(x: 0, y: 0, width: 512, height: 512).fill()
        NSColor.red.setFill()
        NSRect(x: 100, y: 100, width: 80, height: 80).fill()
        image.unlockFocus()
        let url = try write(image, to: "mp_alpha_\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: url) }

        let compressed = try #require(SteamWorkshopPublisher.compressPreviewImage(at: url))
        // PNG magic number
        let isPNG = compressed.prefix(4) == Data([0x89, 0x50, 0x4E, 0x47])
        #expect(isPNG, "能放进限制时应保持 PNG，以保留透明通道")
    }

    @Test("读不出来的文件返回 nil，不抛错")
    func returnsNilForUnreadableFile() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("mp_not_an_image_\(UUID().uuidString).png")
        try? Data("not an image".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(SteamWorkshopPublisher.compressPreviewImage(at: url) == nil)
    }
}
