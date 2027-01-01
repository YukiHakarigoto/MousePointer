//
//  CursorDetailGridLayoutTests.swift
//  MousePointerTests
//

import Testing
import Foundation
@testable import MousePointer

@Suite("鼠标指针详情网格列数")
struct CursorDetailGridLayoutTests {

    @Test("70pt 卡片列数阈值：280→3、310→4、380→5")
    func breakpoints() {
        #expect(CursorDetailGridLayout.columnCount(for: 280) == 3)
        #expect(CursorDetailGridLayout.columnCount(for: 309) == 3)
        #expect(CursorDetailGridLayout.columnCount(for: 310) == 4)
        #expect(CursorDetailGridLayout.columnCount(for: 379) == 4)
        #expect(CursorDetailGridLayout.columnCount(for: 380) == 5)
        #expect(CursorDetailGridLayout.columnCount(for: 430) == 5)
    }

    @Test("极窄宽度也至少 3 列")
    func narrowMinimum() {
        #expect(CursorDetailGridLayout.columnCount(for: 0) == 3)
        #expect(CursorDetailGridLayout.columnCount(for: 250) == 3)
    }
}
