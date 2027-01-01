//
//  CursorStateListModelTests.swift
//  MousePointerTests
//
//  编辑器左侧状态列表的分组。
//  列表是用户接触全部状态的唯一入口，分组错了会让某些状态"看不见"，
//  所以完整覆盖一遍。
//

import Testing
import Foundation
@testable import MousePointer

@Suite("鼠标指针状态列表分组")
struct CursorStateListModelTests {

    private func groups(_ materialized: Set<String> = []) -> [CursorStateListGroup] {
        CursorStateListModel.groups(materialized: materialized)
    }

    private func allItems(_ list: [CursorStateListGroup]) -> [CursorStateListItem] {
        list.flatMap(\.items)
    }

    @Test("三组：常用、更多、备选&未识别")
    func hasExpectedGroups() {
        let list = groups()
        #expect(list.count == 3, "实际 \(list.map(\.title))")
        #expect(list[0].title == CursorStateListModel.commonGroupTitle)
        #expect(list[1].title == CursorStateListModel.moreGroupTitle)
        #expect(list[2].title == CursorStateListModel.alternativeGroupTitle)
        #expect(list[2].kind == .alternatives)
    }

    @Test("备选组收纳未识别、重复和空的自定义状态")
    func alternativeGroupItems() {
        let list = CursorStateListModel.groups(
            materialized: ["Normal 2", "my cursor", "备选鼠标指针"],
            alternativeIDs: ["Normal 2", "my cursor"],
            emptyAlternativeNames: ["备选鼠标指针", "Normal"]
        )
        let alt = list.first { $0.kind == .alternatives }
        #expect(alt?.items.map(\.id) == ["备选鼠标指针", "Normal 2", "my cursor"])
        #expect(alt?.items.first?.hasContent == true)
        #expect(alt?.items.first { $0.id == "Normal 2" }?.hasContent == true)
        #expect(alt?.items.first { $0.id == "my cursor" }?.hasContent == true)
        #expect(alt?.isCollapsible == false)
    }

    @Test("常用不可折叠，更多默认折叠")
    func collapsePolicy() {
        let list = groups()
        let common = list[0], more = list[1]
        #expect(common.isCollapsible == false, "常用不应可折叠")
        #expect(more.isCollapsible == true)
        #expect(more.isCollapsedByDefault == true, "更多应默认折叠")
    }

    @Test("全部支持的状态都在列表里，且不重复")
    func coversEveryStateOnce() {
        let ids = allItems(groups()).map(\.id)
        #expect(Set(ids) == Set(CURSOR_TYPE_ALIASES.keys),
                "缺：\(Set(CURSOR_TYPE_ALIASES.keys).subtracting(ids).sorted())")
        #expect(ids.count == Set(ids).count, "有重复项")
    }

    @Test("无论有没有内容，状态都在列表里（列表不因内容增减）")
    func listIndependentOfContent() {
        let empty = allItems(groups()).map(\.id)
        let some = allItems(groups(["Normal", "Text"])).map(\.id)
        #expect(empty == some, "有没有内容不应改变列表构成")
    }

    @Test("有内容的状态标记为 hasContent，没有的为 false")
    func flagsContent() {
        let list = groups(["Normal", "Busy"])
        let normal = allItems(list).first { $0.id == "Normal" }
        let text = allItems(list).first { $0.id == "Text" }
        #expect(normal?.hasContent == true)
        #expect(text?.hasContent == false)
    }

    @Test("带重复后缀的 id（如 Normal 2）按规范名识别为有内容")
    func duplicateSuffixCountsAsContent() {
        let list = groups(["Normal 2"])
        let normal = allItems(list).first { $0.id == "Normal" }
        #expect(normal?.hasContent == true)
        // 且不会多出一个 "Normal 2" 的行
        #expect(allItems(list).filter { $0.id == "Normal 2" }.isEmpty)
    }

    @Test("常用与更多按展示顺序排列，且不重不漏")
    func followsDisplayOrder() {
        let list = groups()
        let common = list[0].items.map(\.id)
        let more = list[1].items.map(\.id)
        #expect(common == CURSOR_TYPE_DISPLAY_ORDER.filter { common.contains($0) })
        #expect(more == CURSOR_TYPE_DISPLAY_ORDER.filter { more.contains($0) })
        #expect(Set(common + more) == Set(CURSOR_TYPE_DISPLAY_ORDER))
        #expect(Set(common).isDisjoint(with: Set(more)))
    }

    @Test("常用组里确实都是常用状态，更多组里都不是")
    func groupsMatchCommonSet() {
        let list = groups()
        #expect(list[0].items.allSatisfy { CursorStateListModel.isCommon($0.id) })
        #expect(list[1].items.allSatisfy { !CursorStateListModel.isCommon($0.id) })
    }

    @Test("行身份随内容变化，但同一状态下稳定")
    func rowIdentity() {
        let withContent = CursorStateListItem(id: "Normal", hasContent: true)
        let without = CursorStateListItem(id: "Normal", hasContent: false)
        #expect(withContent.rowIdentity != without.rowIdentity,
                "放图前后应视为不同的行，以便原地更新")
        #expect(withContent.rowIdentity == CursorStateListItem(id: "Normal", hasContent: true).rowIdentity)
    }
}
