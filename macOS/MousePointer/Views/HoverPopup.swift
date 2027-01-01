//
//  HoverPopup.swift
//  MousePointer
//
//  通用悬浮卡片浮层：
//  - 负责在可视区域内 clamp 定位（支持显示在目标上方 / 居中覆盖）
//  - 自动测量卡片实际尺寸，避免首次渲染位置跳变
//  - 拥有延时隐藏动画（hover 结束 80ms 后再消失，避免在卡片间移动时闪烁）
//

import SwiftUI

// MARK: - 定位方式

enum HoverPopupPlacement {
    /// 显示在目标点上方，offset 为与目标点的间距
    case above(offset: CGFloat)
    /// 卡片中心对齐目标点
    case center
}

// MARK: - 悬浮卡片浮层

struct HoverPopup<Content: View>: View {
    /// 父视图构建的卡片内容；为 nil 时不显示
    let content: Content?
    /// 是否要求显示；设为 false 后组件会延时动画隐藏
    @Binding var isPresented: Bool
    /// 目标点在父视图坐标空间中的位置
    let point: CGPoint?
    let placement: HoverPopupPlacement
    /// 首次测量前的估算尺寸，避免位置跳变
    let estimatedSize: CGSize
    /// 目标视图高度；上方放不下时用于回落到目标下方（nil 则不回落）
    let targetHeight: CGFloat?
    /// 隐藏动画完成后回调（父视图通常在这里清空内容状态）
    let onHidden: () -> Void

    @State private var showing = false
    @State private var measuredSize: CGSize
    @State private var hideTask: Task<Void, Never>? = nil

    init(content: Content?,
         isPresented: Binding<Bool>,
         point: CGPoint?,
         placement: HoverPopupPlacement = .above(offset: 8),
         estimatedSize: CGSize,
         targetHeight: CGFloat? = nil,
         onHidden: @escaping () -> Void) {
        self.content = content
        self._isPresented = isPresented
        self.point = point
        self.placement = placement
        self.estimatedSize = estimatedSize
        self.targetHeight = targetHeight
        self.onHidden = onHidden
        self._measuredSize = State(initialValue: estimatedSize)
    }

    var body: some View {
        GeometryReader { geo in
            if showing, let content, let point {
                content
                    .allowsHitTesting(false)
                    .background(
                        GeometryReader { cardGeo in
                            Color.clear
                                .onAppear { measuredSize = cardGeo.size }
                                .onChange(of: cardGeo.size) { _, newSize in
                                    measuredSize = newSize
                                }
                        }
                    )
                    .position(
                        x: clampToVisible(point.x,
                                          halfSize: measuredSize.width / 2,
                                          available: geo.size.width),
                        y: yPosition(for: point, available: geo.size.height)
                    )
                    .transition(.opacity.combined(with: .scale(scale: 0.92)))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            // 直接以当前状态渲染时（例如视图复用）同步一次
            if isPresented && content != nil && point != nil {
                showing = true
            }
        }
        .onChange(of: isPresented) { _, presented in
            hideTask?.cancel()
            if presented {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                    showing = true
                }
            } else {
                scheduleHide()
            }
        }
        .onDisappear {
            hideTask?.cancel()
            hideTask = nil
        }
    }

    // MARK: - 定位

    private func yPosition(for point: CGPoint, available: CGFloat) -> CGFloat {
        switch placement {
        case .above(let offset):
            let halfHeight = measuredSize.height / 2
            let aboveCenter = point.y - halfHeight - offset

            // 上方空间足够时保持原有「正上方」行为
            if aboveCenter >= halfHeight {
                return aboveCenter
            }

            // 上方放不下时回落到目标下方，避免第一行卡片被浮层挡住
            if let targetHeight {
                let belowCenter = point.y + targetHeight + halfHeight + offset
                let maxBound = max(halfHeight, available - halfHeight)
                if belowCenter <= maxBound {
                    return belowCenter
                }
            }

            // 上下都放不下时退化为居中 clamp
            return clampToVisible(aboveCenter,
                                  halfSize: halfHeight,
                                  available: available)
        case .center:
            return clampToVisible(point.y,
                                  halfSize: measuredSize.height / 2,
                                  available: available)
        }
    }

    /// 将坐标 clamp 到可视区域内，保证悬浮卡片不超出边界
    private func clampToVisible(_ value: CGFloat, halfSize: CGFloat, available: CGFloat) -> CGFloat {
        let minBound = halfSize
        let maxBound = max(minBound, available - halfSize)
        return min(max(value, minBound), maxBound)
    }

    // MARK: - 隐藏

    /// hover 结束 80ms 后再隐藏，避免在相邻卡片间快速移动时闪烁
    private func scheduleHide() {
        hideTask?.cancel()
        hideTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(80))
            guard !Task.isCancelled else { return }

            withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                showing = false
            }

            // 等退出动画结束后再清空父视图内容
            try? await Task.sleep(for: .milliseconds(320))
            guard !Task.isCancelled else { return }
            onHidden()
        }
    }
}
