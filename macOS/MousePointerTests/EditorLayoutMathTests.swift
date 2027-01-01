import Testing
import Foundation
import CoreGraphics
@testable import MousePointer

@Suite("编辑器中间栏尺寸计算")
struct EditorLayoutMathTests {
    /// 一组极端窗口尺寸：极窄、极矮、极宽、极高，以及常见尺寸
    private static let extremes: [(name: String, width: CGFloat, height: CGFloat)] = [
        ("常见", 460, 700),
        ("极窄", 200, 700),
        ("更窄", 120, 700),
        ("极矮", 460, 200),
        ("更矮", 460, 120),
        ("矮且窄", 180, 240),
        ("极宽", 1400, 700),
        ("极高", 460, 2000),
        ("窄且高", 220, 1400),
    ]

    @Test("画布边长永远不小于下限，也不超过上限")
    func canvasWithinBounds() {
        for c in Self.extremes {
            let hpad = EditorLayoutMath.horizontalPadding(paneWidth: c.width)
            let side = EditorLayoutMath.canvasSide(paneWidth: c.width - hpad * 2,
                                                  availableHeight: c.height)
            #expect(side >= EditorLayoutMath.canvasMin,
                    "\(c.name)：画布 \(side) 小于下限")
            #expect(side <= EditorLayoutMath.canvasMax,
                    "\(c.name)：画布 \(side) 超过上限")
        }
    }

    @Test("窄栏时画布应贴合可用宽度（而不是固定一半）")
    func canvasUsesWidthWhenNarrow() {
        // 够高的窄栏：画布应受宽度限制，且接近栏宽的 72%
        let hpad = EditorLayoutMath.horizontalPadding(paneWidth: 240)
        let side = EditorLayoutMath.canvasSide(paneWidth: 240 - hpad * 2, availableHeight: 900)
        let expected = (240 - hpad * 2) * EditorLayoutMath.canvasWidthRatio
        #expect(abs(side - expected) < 0.5,
                "窄栏下画布应贴合宽度：得到 \(side)，期望 \(expected)")
    }

    @Test("宽栏时画布不超过上限，不会把像素画拉得过大")
    func canvasCappedOnWidePane() {
        let side = EditorLayoutMath.canvasSide(paneWidth: 2000, availableHeight: 2000)
        #expect(side == EditorLayoutMath.canvasMax)
    }

    @Test("栏很窄时左右留白收紧，把宽度让给画布")
    func horizontalPaddingShrinks() {
        #expect(EditorLayoutMath.horizontalPadding(paneWidth: 600)
                == EditorLayoutMath.normalHorizontalPadding)
        #expect(EditorLayoutMath.horizontalPadding(paneWidth: 240)
                == EditorLayoutMath.compactHorizontalPadding)
    }

    @Test("极窄栏：画布不会退化成看不清的大小，也不会算出负数")
    func neverDegenerate() {
        for c in Self.extremes {
            let hpad = EditorLayoutMath.horizontalPadding(paneWidth: c.width)
            let side = EditorLayoutMath.canvasSide(paneWidth: c.width - hpad * 2,
                                                  availableHeight: c.height)
            #expect(side >= EditorLayoutMath.canvasMin, "\(c.name)：画布退化")
            #expect(hpad >= 0)
        }
    }

    @Test("单帧：帧序列仍占高度，但不为播放控件预留")
    func singleFrameReservesSpriteRowOnly() {
        let expected = 79 + EditorLayoutMath.spacing
        #expect(EditorLayoutMath.otherContentHeight(spriteRowHeight: 79, hasPlayback: false) == expected,
                "帧序列始终显示，播放控件不预留")
    }

    @Test("多帧：帧序列 + 播放控件 + 两段间距")
    func multipleFramesReserveFrameArea() {
        let expected = 79 + EditorLayoutMath.playbackRowHeight + EditorLayoutMath.spacing * 2
        #expect(EditorLayoutMath.otherContentHeight(spriteRowHeight: 79, hasPlayback: true) == expected)
    }
}
