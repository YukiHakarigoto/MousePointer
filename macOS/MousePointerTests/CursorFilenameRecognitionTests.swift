import Foundation
import Testing
@testable import MousePointer

@Suite("外部鼠标指针状态识别")
struct CursorFilenameRecognitionTests {
    private final class ResourceAnchor: NSObject {}
    private struct Sample: Decodable {
        let file: String
        let state: String
    }

    @Test("无 INF 的整套素材从库导入和编辑器拖放都匹配正确，写入项目后热点和帧数不串位")
    func numberedBilingualFiles() throws {
        let url = try #require(Bundle(for: ResourceAnchor.self).url(forResource: "PointerNames", withExtension: "json"))
        let examples = try JSONDecoder().decode([Sample].self, from: Data(contentsOf: url))
        try #require(!examples.isEmpty)
        let box = try TempThemesSandbox()
        var files: [String: Data] = [:]
        for (index, pair) in examples.enumerated() {
            let (file, state) = (pair.file, pair.state)
            files[file] = file.hasSuffix(".ani") ? makeAniData(frameCount: index + 2) : makeCurData(hotspotX: index)
            #expect(CursorDropAssigner.stateName(forFileURL: URL(fileURLWithPath: file)) == state)
        }
        let folder = try box.makeSourceFolder(named: "无安装方案", files: files)
        let report = box.library.importThemes(from: [folder])
        let name = try #require(report.imported.first)
        let loaded = box.library.loadThemeCursors(named: name)
        #expect(loaded.count == examples.count)
        for (index, pair) in examples.enumerated() {
            let item = try #require(loaded.first { $0.id == pair.state })
            #expect(!macIdentifiers(for: item.id).isEmpty)
            if pair.file.hasSuffix(".ani") {
                #expect(item.frames.count == index + 2)
            } else {
                #expect(item.hotspotX == index)
            }
        }
    }

    @Test("长词组优先，互相矛盾或只有编号时保留原名")
    func unambiguousNames() {
        let names = [
            "夜航.app_starting.v2": "Working", "27_up_arrow_浅灰": "Alternate",
            "网格 [size_nwse] 3": "Diagonal1", "工坊练习.pen.描边": "Handwriting",
            "01-Open-Hand": "Grab", "theme_vertical_text_select_2": "VerticalText",
            "01.手写输入": "Handwriting", "后台运行": "Working", "07_精确选择": "Precision",
            "IDC_IBEAM": "Text", "Hand_链接选择_雾面": "Link", "03_Copy": "Copy",
            "01Arrow": "Normal", "Busy02": "Busy", "04_dgn2": "Diagonal2",
        ]
        for (stem, expected) in names {
            #expect(CursorFilenameMatcher.state(for: stem) == expected)
        }
        for stem in ["01", "24-MyArtwork", "Moonlight", "No Name", "Work In Progress",
                     "Arrow-Help", "No-Help", "手写输入-Hand", "NotBusy", "MyArtwork - Copy (2)"] {
            #expect(CursorFilenameMatcher.state(for: stem) == nil)
        }
    }

    @Test("自定义变量按 INF 指定的角色分配，剩余状态按文件名补齐，冲突名保留")
    func partialInf() throws {
        let box = try TempThemesSandbox()
        let inf = #"""
        [Scheme.Reg]
        HKCU,"Control Panel\Cursors\Schemes","%SCHEME_NAME%",,"%10%\%CUR_DIR%\%my-file%,%helper%,%slot_C%,,%aimMark%,,%inkTool%,%lock.v2%"
        [Wreg]
        HKCU,"Control Panel\Cursors",Help,0x00020000,"%10%\%CUR_DIR%\forced.cur"
        [Strings]
        CUR_DIR="Cursors\Theme"
        SCHEME_NAME="DoNotMap"
        my-file="Busy.cur"
        helper="ignored.cur"
        slot_C="unknown1.ani"
        aimMark="unknown2.cur"
        inkTool="unknown3.cur"
        lock.v2=unknown4.cur
        """#
        let folder = try box.makeSourceFolder(named: "部分指定", files: [
            "Install.inf": Data(inf.utf8), "Busy.cur": makeCurData(hotspotX: 9),
            "草图_Arrow_4.cur": makeCurData(hotspotX: 3), "forced.cur": makeCurData(),
            "正文_IBeam_5.cur": makeCurData(), "Hand-Arrow.cur": makeCurData(),
            "unknown1.ani": makeAniData(), "unknown2.cur": makeCurData(),
            "unknown3.cur": makeCurData(), "unknown4.cur": makeCurData(),
        ])
        let map = try parseInfFile(folder.appendingPathComponent("Install.inf"))
        #expect(map == ["busy": "Normal", "forced": "Help", "unknown1": "Working",
                        "unknown2": "Precision", "unknown3": "Handwriting", "unknown4": "Unavailable"])
        let normal = box.library.readCursors(in: folder, forStates: ["Normal"])
        #expect(normal.map(\.hotspotX) == [9, 3])
        let name = try #require(try box.library.importTheme(from: folder))
        let items = box.library.loadThemeCursors(named: name)
        #expect(Set(items.map(\.id)) == ["Normal", "Normal 2", "Help", "Working", "Precision",
                                        "Handwriting", "Unavailable", "Text", "Hand-Arrow"])
        #expect(items.first { $0.id == "Normal" }?.hotspotX == 9)
        #expect(items.first { $0.id == "Normal 2" }?.hotspotX == 3)
    }

    @Test("用户选择的 INF 优先于同目录的 install.inf，同名 CUR 和 ANI 可分别指定")
    func selectedPlan() throws {
        let box = try TempThemesSandbox()
        let first = #"""
        [Wreg]
        HKCU,"Control Panel\Cursors",Arrow,,"Icon.cur"
        HKCU,"Control Panel\Cursors",Wait,,"Icon.ani"
        """#
        let other = #"""
        [Wreg]
        HKCU,"Control Panel\Cursors",Arrow,,"Icon.ani"
        HKCU,"Control Panel\Cursors",Wait,,"Icon.cur"
        """#
        let folder = try box.makeSourceFolder(named: "多方案", files: [
            "Install.inf": Data(first.utf8), "Alternate.inf": Data(other.utf8),
            "Icon.cur": makeCurData(), "Icon.ani": makeAniData(),
        ])
        let library = box.library
        let a = try #require(try library.importTheme(from: folder))
        let b = try #require(try library.importTheme(byInf: folder.appendingPathComponent("Alternate.inf")))
        #expect(library.loadNormalCursor(themeName: a)?.frames.count == 1)
        #expect(library.loadNormalCursor(themeName: b)?.frames.count == 2)
    }
}
