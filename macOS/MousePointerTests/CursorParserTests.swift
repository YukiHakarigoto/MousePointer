//
//  CursorParserTests.swift
//  MousePointerTests
//
//  纯逻辑测试：CUR/ANI 解析、热点修补、名称映射、展示顺序。
//  这些用例不需要真实 CGS 环境，构造字节数据即可验证。
//

import Testing
import Foundation
import AppKit
@testable import MousePointer

// 测试数据构造见 CursorTestFixtures.swift

// MARK: - CUR 解析

@Suite("CUR 解析")
struct CurParsingTests {

    @Test("解析出正确的尺寸、热点与帧数")
    func parsesMetadata() throws {
        let data = makeCurData(width: 32, height: 32, hotspotX: 5, hotspotY: 7)
        let parsed = try parseCurData(data, url: nil, name: "Normal")

        #expect(parsed.cursorSize == "32x32")
        #expect(parsed.hotspotX == 5)
        #expect(parsed.hotspotY == 7)
        #expect(parsed.frameCount == 1)
        #expect(parsed.isAnimated == false)
    }

    @Test("文件过短时抛出格式错误")
    func rejectsTooShortFile() {
        #expect(throws: ParserError.self) {
            _ = try parseCurData(Data(repeating: 0, count: 10), url: nil, name: "Broken")
        }
    }

    @Test("图像数据偏移越界时抛出格式错误，不会越界读取")
    func rejectsOutOfRangeImageOffset() {
        var data = makeCurData()
        // 把 bytesInRes 改成一个超出文件长度的值
        data.setLEUInt32(0xFFFF_FFFF, at: 14)
        #expect(throws: ParserError.self) {
            _ = try parseCurData(data, url: nil, name: "Broken")
        }
    }

    @Test("不支持的位深会被拒绝")
    func rejectsUnsupportedBitDepth() {
        var data = makeCurData()
        // 位深字段位于 BMP 头偏移 14，BMP 头从 22 开始
        data.setLEUInt16(7, at: 22 + 14)
        #expect(throws: ParserError.self) {
            _ = try parseCurData(data, url: nil, name: "Broken")
        }
    }
}

// MARK: - ANI 解析

@Suite("ANI 解析")
struct AniParsingTests {

    @Test("解析出帧数与帧率")
    func parsesFrames() throws {
        let data = makeAniData(frameCount: 3, jifRate: 6)
        let parsed = try parseAniData(data, url: nil, name: "Busy")

        #expect(parsed.isAnimated)
        #expect(parsed.frameCount == 3)
        // jiffies(6) × 1000/60 = 100ms/帧 → 10fps
        #expect(parsed.frameDurationMs != nil)
        if let ms = parsed.frameDurationMs {
            #expect(abs(ms - 100.0) < 0.01)
        }
        if let fps = parsed.fps {
            #expect(abs(fps - 10.0) < 0.01)
        }
    }

    @Test("非 ANI 数据被拒绝")
    func rejectsNonAniData() {
        #expect(throws: ParserError.self) {
            _ = try parseAniData(Data(repeating: 0, count: 64), url: nil, name: "Broken")
        }
    }

    @Test("RIFF 头正确但没有帧数据时被拒绝")
    func rejectsMissingFrames() {
        var riff = Data("RIFF".utf8)
        riff.appendLEUInt32(4)
        riff.append(Data("ACON".utf8))
        #expect(throws: ParserError.self) {
            _ = try parseAniData(riff, url: nil, name: "Broken")
        }
    }
}

// MARK: - 无损修补

@Suite("CUR/ANI 元数据修补")
struct PatchingTests {

    @Test("修补 CUR 热点后像素数据保持不变")
    func patchesCurHotspotWithoutTouchingPixels() throws {
        let original = makeCurData(hotspotX: 1, hotspotY: 2)
        let patched = try #require(patchCurHotspot(data: original, hotspotX: 9, hotspotY: 11))

        #expect(patched.count == original.count)

        let reparsed = try parseCurData(patched, url: nil, name: "Normal")
        #expect(reparsed.hotspotX == 9)
        #expect(reparsed.hotspotY == 11)

        // 像素区（22 之后）必须逐字节一致
        #expect(patched[22...] == original[22...])
    }

    @Test("结构异常的数据返回 nil，交给调用方回退重编码")
    func returnsNilForBrokenCur() {
        #expect(patchCurHotspot(data: Data(repeating: 0, count: 4), hotspotX: 1, hotspotY: 1) == nil)
    }

    @Test("修补 ANI 热点与帧率")
    func patchesAniMetadata() throws {
        let original = makeAniData(frameCount: 2, jifRate: 6)
        let patched = try #require(patchAniMetadata(data: original, hotspotX: 3, hotspotY: 4, jifRate: 12))

        #expect(patched.count == original.count)

        let reparsed = try parseAniData(patched, url: nil, name: "Busy")
        #expect(reparsed.hotspotX == 3)
        #expect(reparsed.hotspotY == 4)
        // jiffies(12) × 1000/60 = 200ms/帧
        if let ms = reparsed.frameDurationMs {
            #expect(abs(ms - 200.0) < 0.01)
        }
    }

    @Test("非 ANI 数据返回 nil")
    func returnsNilForBrokenAni() {
        #expect(patchAniMetadata(data: Data(repeating: 0, count: 64), hotspotX: 1, hotspotY: 1, jifRate: 6) == nil)
    }

    @Test("帧率被夹到至少 1，避免写出 0 导致动画不前进")
    func clampsJifRate() throws {
        let original = makeAniData(frameCount: 2, jifRate: 6)
        let patched = try #require(patchAniMetadata(data: original, hotspotX: 0, hotspotY: 0, jifRate: 0))
        let reparsed = try parseAniData(patched, url: nil, name: "Busy")
        // 不应出现 0 或负数帧间隔
        #expect((reparsed.frameDurationMs ?? 0) > 0)
    }
}

// MARK: - 名称映射

@Suite("鼠标指针名称映射")
struct NameMappingTests {

    /// 《inf 文件指南》中列出的常见别名（Hand / hand 存在同形冲突，单独一条用例处理）
    static let aliasCases: [(String, String)] = [
        ("Normal", "Normal"), ("normal select", "Normal"), ("Arrow", "Normal"), ("Pointer", "Normal"),
        ("Text", "Text"), ("Text select", "Text"), ("IBeam", "Text"),
        ("Busy", "Busy"), ("Wait", "Busy"),
        ("Precision", "Precision"), ("crosshair", "Precision"), ("Precision select", "Precision"),
        ("Alternate", "Alternate"), ("UpArrow", "Alternate"),
        ("Diagonal 1", "Diagonal1"), ("SizeNWSE", "Diagonal1"),
        ("Diagonal 2", "Diagonal2"), ("SizeNESW", "Diagonal2"),
        ("Horizontal", "Horizontal"), ("SizeWE", "Horizontal"),
        ("Vertical", "Vertical"), ("SizeNS", "Vertical"),
        ("Move", "Move"), ("SizeAll", "Move"),
        ("Unavailable", "Unavailable"), ("No", "Unavailable"),
        ("Link", "Link"), ("Link select", "Link"),
        ("Working", "Working"), ("Work", "Working"), ("AppStarting", "Working"),
        ("Help", "Help"),
        ("Location", "Location"), ("Pin", "Location"),
        ("Person", "Person"),
        ("Handwriting", "Handwriting"), ("NWPen", "Handwriting"),
        ("Hand", "Link"), ("hand", "Link"),
        ("Zoom In", "ZoomIn"),
        ("Zoom Out", "ZoomOut"),
        ("Cell select", "Cell"),
    ]

    @Test("《inf 文件指南》里的别名都能映射到规范状态名")
    func mapsEveryGuideAlias() {
        let failures = Self.aliasCases.compactMap { alias, expected -> String? in
            let actual = cursorTypeName(for: alias, infMap: nil)
            return actual == expected ? nil : "「\(alias)」得到 \(actual)，应为 \(expected)"
        }
        if !failures.isEmpty {
            Issue.record(Comment(rawValue: "别名映射不符：" + failures.joined(separator: "；")))
        }
    }

    @Test("每个规范状态都能被自己的名字识别")
    func everyTypeHasAliases() {
        for type in CURSOR_TYPE_DISPLAY_ORDER {
            #expect(CURSOR_TYPE_ALIASES[type]?.isEmpty == false, "\(type) 缺少别名")
            #expect(cursorTypeName(for: type, infMap: nil) == type)
        }
    }

    @Test("别名表没有同形冲突")
    func hasNoAliasCollision() {
        // 归一化（去空格 + 小写）后不同状态抢同一个名字，会让判定随字典顺序漂移。
        var owners: [String: Set<String>] = [:]
        for (typeName, aliases) in CURSOR_TYPE_ALIASES {
            for alias in aliases {
                owners[normalizeName(alias), default: []].insert(typeName)
            }
        }
        let collisions = owners.filter { $0.value.count > 1 }
            .map { "\($0.key) ← \($0.value.sorted().joined(separator: " / "))" }
            .sorted()
        #expect(collisions.isEmpty, "存在同形别名冲突：\(collisions)")
    }

    @Test("Hand / hand 一律归超链接手型（依据《inf 文件指南》Link 行）")
    func handBelongsToLink() {
        // 匹配忽略大小写与空格，Hand 与 hand 归一化后同为 "hand"。
        // 指南里 hand 只出现在 Link 行，所以两者都必须判为链接选择。
        #expect(cursorTypeName(for: "Hand", infMap: nil) == "Link")
        #expect(cursorTypeName(for: "hand", infMap: nil) == "Link")
        #expect(cursorTypeName(for: "HAND", infMap: nil) == "Link")

        // 手写笔走无歧义的名字，或由 INF 变量声明
        #expect(cursorTypeName(for: "NWPen", infMap: nil) == "Handwriting")
        #expect(cursorTypeName(for: "Handwriting", infMap: nil) == "Handwriting")
        #expect(cursorTypeName(for: "hand", infMap: ["hand": "Handwriting"]) == "Handwriting")
    }

    @Test("大小写与空格差异不影响映射")
    func ignoresCaseAndSpacing() {
        #expect(cursorTypeName(for: "  NORMAL   SELECT ", infMap: nil) == "Normal")
        #expect(normalizeName("Normal Select") == "normalselect")
    }

    @Test("INF 的声明优先于内置别名")
    func infIsConsultedFirst() {
        // INF 只声明了带序号的那个文件，规范名文件仍按内置别名解析
        let infMap = ["normalselect2": "Normal"]
        #expect(cursorTypeName(for: "Normal select", infMap: infMap) == "Normal")
        #expect(cursorTypeName(for: "Normal select 2", infMap: infMap) == "Normal")
    }

    @Test("未知名称原样返回，不会误判")
    func keepsUnknownNames() {
        #expect(cursorTypeName(for: "MyWeirdCursor", infMap: nil) == "MyWeirdCursor")
    }

    @Test("macOS 标识符映射与《应用到系统指南》一致")
    func mapsMacIdentifiers() {
        #expect(macIdentifiers(for: "Normal").contains("com.apple.coregraphics.Arrow"))
        #expect(macIdentifiers(for: "Text").contains("com.apple.coregraphics.IBeamS"))
        #expect(macIdentifiers(for: "Busy").contains("com.apple.cursor.4"))
        // IDC_PIN / IDC_PERSON 在指南中明确「不映射」
        #expect(macIdentifiers(for: "Pin").isEmpty)
        #expect(macIdentifiers(for: "NotARealState").isEmpty)
    }
}

// MARK: - 展示顺序

/// 《鼠标指针状态展示指南》表格的行序
private enum GuideOrder {
    nonisolated static let types = [
        "Normal", "Text", "Busy", "Precision", "Alternate",
        "Diagonal1", "Diagonal2", "Horizontal", "Vertical", "Move",
        "Unavailable", "Link", "Working", "Help", "Location", "Person",
        "Handwriting", "ZoomIn", "ZoomOut", "Copy", "Grab", "Grabbing", "Cell",
    ]
}

@Suite("状态展示顺序")
struct DisplayOrderTests {

    @Test("规范状态按《鼠标指针状态展示指南》排序", arguments: GuideOrder.types)
    func followsGuideOrder(type: String) throws {
        let index = try #require(GuideOrder.types.firstIndex(of: type))
        #expect(cursorTypeSortIndex(type) == index, "\(type) 的顺序应为 \(index)")
    }

    @Test("展示顺序表与展示名称表一一对应，没有遗漏")
    func orderCoversEveryDisplayName() {
        #expect(Set(CURSOR_TYPE_DISPLAY_ORDER) == Set(CURSOR_DISPLAY_NAMES.keys))
        #expect(CURSOR_TYPE_DISPLAY_ORDER.count == CURSOR_DISPLAY_NAMES.count)
    }

    @Test("未知状态排在所有已知状态之后")
    func unknownGoesLast() {
        #expect(cursorTypeSortIndex("MyWeirdCursor") == unknownCursorTypeSortIndex)
        #expect(unknownCursorTypeSortIndex > cursorTypeSortIndex("Cell"))
    }

    @Test("展示名称符合指南表格")
    func displayNames() {
        #expect(CURSOR_DISPLAY_NAMES["Normal"] == "Normal select")
        #expect(CURSOR_DISPLAY_NAMES["Working"] == "Working in background")
        #expect(CURSOR_DISPLAY_NAMES["Cell"] == "Cell select")
        #expect(CURSOR_DISPLAY_NAMES_CN["Normal"] == "正常选择")
        #expect(CURSOR_DISPLAY_NAMES_CN["Grabbing"] == "拖拽中")
    }
}

// MARK: - 重复序号识别

@Suite("重复序号识别")
struct DuplicateSuffixTests {

    @Test("带序号的 id 被识别出来", arguments: ["Normal 2", "Text 10", "Busy 3"])
    func detectsSuffix(id: String) {
        #expect(hasDuplicateSuffix(id))
        #expect(baseCursorTypeName(id) == id.split(separator: " ").dropLast().joined(separator: " "))
    }

    @Test("规范展示名不会被误判", arguments: ["Normal select", "Text select", "Diagonal resize 1", "Working in background"])
    func keepsCanonicalNames(id: String) {
        // 注意：结尾是数字的 "Diagonal resize 1" 会被规则视为带序号，
        // 但它的 base 不是合法状态名，因此重命名逻辑会跳过它（见 EditorRenameTests）
        if id.hasSuffix(" 1") {
            #expect(baseCursorTypeName(id) == "Diagonal resize")
        } else {
            #expect(!hasDuplicateSuffix(id))
        }
    }
}

// MARK: - INF 生成与解析

@Suite("INF 生成与解析")
struct InfTests {

    private func makeTempFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("MousePointerTests_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test("生成的 INF 能被自己解析回同一组映射")
    func roundTrip() throws {
        let folder = try makeTempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }

        let files: Set<String> = ["Normal select.cur", "Text select.cur", "Busy.ani"]
        try generateInf(cursors: files, schemeName: "测试主题", outputDir: folder)

        let infURL = folder.appendingPathComponent("install.inf")
        #expect(FileManager.default.fileExists(atPath: infURL.path))

        let map = try parseInfFile(infURL)
        #expect(map["normalselect"] == "Normal")
        #expect(map["textselect"] == "Text")
        #expect(map["busy"] == "Busy")
    }

    @Test("同名多候选时确定性选择规范名文件")
    func deterministicCandidateChoice() throws {
        let folder = try makeTempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }

        // 两个文件都映射到 Normal：必须稳定选中规范名那个
        let files: Set<String> = ["Normal select.cur", "Normal 2.cur"]
        try generateInf(cursors: files, schemeName: "主题", outputDir: folder)

        let infURL = folder.appendingPathComponent("install.inf")
        let content = try String(contentsOf: infURL, encoding: .utf16LittleEndian)
        #expect(content.contains("Normal select.cur"))
        #expect(!content.contains("pointer\t\t= \"Normal 2.cur\""))

        let map = try parseInfFile(infURL)
        #expect(map["normalselect"] == "Normal")
    }

    @Test("多次生成结果完全一致")
    func generationIsStable() throws {
        let files: Set<String> = ["Normal select.cur", "Normal 2.cur", "Text select.cur"]

        var outputs: [Data] = []
        for _ in 0..<3 {
            let folder = try makeTempFolder()
            defer { try? FileManager.default.removeItem(at: folder) }
            try generateInf(cursors: files, schemeName: "主题", outputDir: folder)
            outputs.append(try Data(contentsOf: folder.appendingPathComponent("install.inf")))
        }

        #expect(outputs[0] == outputs[1])
        #expect(outputs[1] == outputs[2])
    }

    @Test("未映射的鼠标指针文件仍出现在 [Scheme.Cur] 清单里")
    func keepsUnmappedFilesInListing() throws {
        let folder = try makeTempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }

        try generateInf(cursors: ["Normal select.cur", "Weird custom thing.cur"],
                        schemeName: "主题", outputDir: folder)
        let content = try String(contentsOf: folder.appendingPathComponent("install.inf"),
                                 encoding: .utf16LittleEndian)
        #expect(content.contains("Weird custom thing.cur"))
    }

    @Test("[Scheme.Reg] 回退不会把 %SCHEME_NAME% 当成鼠标指针变量")
    func fallbackSkipsPlaceholderVariables() throws {
        let folder = try makeTempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }

        // 只有 [Scheme.Reg]，没有 [Wreg]：必须按 Windows 指针列表顺序回退，
        // 且只接受真正的鼠标指针变量（不能把 %CUR_DIR% / %SCHEME_NAME% 当成鼠标指针变量）。
        // 顺序同项目参考文件「参考资料/鼠标指针文件示例1/install.inf」。
        let schemeValue = [
            "%pointer%", "%help%", "%working%", "%busy%", "%precision%",
            "%text%", "%hand%", "%unavailable%", "%vert%", "%horz%",
            "%dgn1%", "%dgn2%", "%move%", "%alternate%", "%link%",
            "%pin%", "%person%",
        ].joined(separator: ",")
        let inf = """
        [Version]
        signature="$CHICAGO$"

        [Scheme.Reg]
        HKCU,"Control Panel\\Cursors\\Schemes","%SCHEME_NAME%",,"\(schemeValue)"

        [Strings]
        CUR_DIR = "Cursors\\主题"
        SCHEME_NAME = "主题"
        pointer = "Normal select.cur"
        help = "Help select.cur"
        working = "Working in background.ani"
        text = "Text select.cur"
        hand = "Handwriting.cur"
        """
        let infURL = folder.appendingPathComponent("install.inf")
        var bom = Data([0xFF, 0xFE])
        bom.append(inf.data(using: .utf16LittleEndian)!)
        try bom.write(to: infURL)

        let map = try parseInfFile(infURL)
        #expect(map["normalselect"] == "Normal")
        #expect(map["helpselect"] == "Help")
        #expect(map["workinginbackground"] == "Working")
        #expect(map["textselect"] == "Text")
        #expect(map["handwriting"] == "Handwriting")
        // 占位符不能被当成鼠标指针变量
        #expect(map["cur_dir"] == nil)
        #expect(map["scheme_name"] == nil)
    }

    @Test("判断鼠标指针变量时排除目录/方案占位符")
    func identifiesCursorVariables() {
        #expect(isCursorInfVariable("pointer"))
        #expect(isCursorInfVariable("text"))
        #expect(!isCursorInfVariable("10"))
        #expect(!isCursorInfVariable("SCHEME_NAME"))
        #expect(!isCursorInfVariable("CUR_DIR"))
    }

    // MARK: 方案顺序（回归：曾经 Help 与 AppStarting 写反）

    /// 项目参考文件「参考资料/鼠标指针文件示例1/install.inf」中 [Scheme.Reg] 的实际顺序
    nonisolated static let referenceSchemeOrder: [String] = [
        "pointer", "help", "working", "busy", "precision",
        "text", "hand", "unavailable", "vert", "horz",
        "dgn1", "dgn2", "move", "alternate", "link",
        "pin", "person",
    ]

    @Test("SCHEME_ORDER 与 Windows 指针列表顺序一致", arguments: Array(referenceSchemeOrder.enumerated()))
    func schemeOrderMatchesWindows(item: (offset: Int, element: String)) {
        let expectedRole = INF_MAP.values.first { $0.infVar == item.element }?.regNames.first
        let actualRole = primaryRegistryName(forRegistryRoleName: SCHEME_ORDER[item.offset])
        #expect(actualRole == expectedRole,
                "第 \(item.offset) 位应是 \(item.element)（角色 \(expectedRole ?? "nil")），实际是 \(actualRole ?? "nil")")
    }

    @Test("SCHEME_ORDER 的每一项都能解析成规范状态")
    func schemeOrderResolvesToTypes() {
        for (index, orderName) in SCHEME_ORDER.enumerated() {
            let role = primaryRegistryName(forRegistryRoleName: orderName)
            #expect(role != nil, "第 \(index) 位 \(orderName) 没有对应角色")
            if let role {
                #expect(cursorTypeName(forRegistryRole: role) != nil, "角色 \(role) 没有对应状态")
            }
        }
    }

    @Test("生成的 INF 不会把 Help 与 Working 弄反")
    func parsesReferenceSchemeOrder() throws {
        let folder = try makeTempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }

        let files: Set<String> = [
            "Normal select.cur", "Help select.cur", "Working in background.ani",
            "Busy.ani", "Text select.cur",
        ]
        try generateInf(cursors: files, schemeName: "参考", outputDir: folder)

        let map = try parseInfFile(folder.appendingPathComponent("install.inf"))
        #expect(map["normalselect"] == "Normal")
        #expect(map["helpselect"] == "Help")
        #expect(map["workinginbackground"] == "Working")
        #expect(map["textselect"] == "Text")
    }
}

// MARK: - 优先候选选择

@Suite("INF 候选文件选择")
struct PreferredFileTests {

    @Test("优先选择不带重复序号的文件")
    func prefersCanonical() {
        let picked = preferredInfFile(from: ["Normal 2.cur", "Normal select.cur"], typeName: "Normal")
        #expect(picked == "Normal select.cur")
    }

    @Test("只有带序号的文件时才退回选它")
    func fallsBackToSuffixed() {
        let picked = preferredInfFile(from: ["Normal 3.cur"], typeName: "Normal")
        #expect(picked == "Normal 3.cur")
    }

    @Test("空集合返回 nil")
    func emptyReturnsNil() {
        #expect(preferredInfFile(from: [], typeName: "Normal") == nil)
    }
}
