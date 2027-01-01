//
//  AnimatedCursorView.swift
//  MousePointer
//
//  Created by YukiHakarigoto on 30/4/26.
//

import SwiftUI
import AppKit

// MARK: - 动态鼠标指针精灵图预览组件

/// 将精灵图按指定帧率逐帧播放。
/// 动画帧由一个叶子 `CALayer` 直接替换 contents；这是避免库页布局风暴的关键，详见下方实现注释。
struct AnimatedCursorView: View {
    let frames: [NSImage]
    let fps: Double
    let displaySize: CGFloat
    var frameDelaysMs: [Double]? = nil

    var body: some View {
        Group {
            if frames.isEmpty {
                Color.clear
                    .frame(width: displaySize, height: displaySize)
            } else if frames.count > 1 {
                let timing = CursorPlaybackTiming(count: frames.count, fps: fps, delays: frameDelaysMs)
                AnimatedCursorFrameView(frames: frames, timing: timing)
                    .frame(width: displaySize, height: displaySize)
            } else {
                Image(nsImage: frames[0])
                    .resizable()
                    .interpolation(.none)
                    .frame(width: displaySize, height: displaySize)
            }
        }
    }
}

/// 仅替换 CALayer.contents，**不修改 NSImageView.image / intrinsicContentSize**。
/// NSImageView 每次换图都会让 AppKit 重新量尺寸，20+ 张卡片同时动画时整个 SwiftUI 窗口
/// 会持续布局（实测主线程长时间停在 _layoutSubtreeWithOldSize），导致鼠标点击/滚动迟钝。
/// 直接写一个叶子 CALayer 不会触发布局，只重绘这一小块。
private struct AnimatedCursorFrameView: NSViewRepresentable {
    let frames: [NSImage]
    let timing: CursorPlaybackTiming

    func makeCoordinator() -> Coordinator { Coordinator(frames: frames, timing: timing) }

    func makeNSView(context: Context) -> AnimatedCursorDisplayView {
        let view = AnimatedCursorDisplayView()
        context.coordinator.attach(view)
        return view
    }

    func updateNSView(_ nsView: AnimatedCursorDisplayView, context: Context) {
        context.coordinator.update(frames: frames, timing: timing, view: nsView)
    }

    static func dismantleNSView(_ nsView: AnimatedCursorDisplayView, coordinator: Coordinator) {
        coordinator.stop()
    }

    final class Coordinator: NSObject {
        private var cgImages: [CGImage]
        private var frameIDs: [ObjectIdentifier]
        private var timing: CursorPlaybackTiming
        private weak var view: AnimatedCursorDisplayView?
        private var timer: Timer?
        private var lastIndex = -1

        init(frames: [NSImage], timing: CursorPlaybackTiming) {
            self.cgImages = Self.makeCGImages(frames)
            self.frameIDs = frames.map(ObjectIdentifier.init)
            self.timing = timing
        }

        func attach(_ view: AnimatedCursorDisplayView) {
            self.view = view
            lastIndex = -1
            applyFrame(force: true)
            startTimer()
        }

        func update(frames: [NSImage], timing: CursorPlaybackTiming, view: AnimatedCursorDisplayView) {
            let newIDs = frames.map(ObjectIdentifier.init)
            if newIDs != frameIDs {
                frameIDs = newIDs
                cgImages = Self.makeCGImages(frames)
                lastIndex = -1
            }
            self.timing = timing
            self.view = view
            applyFrame(force: true)
            if timer == nil { startTimer() }
        }

        func stop() {
            timer?.invalidate()
            timer = nil
        }

        private static func makeCGImages(_ frames: [NSImage]) -> [CGImage] {
            frames.compactMap { image in
                var rect = NSRect(origin: .zero, size: image.size)
                return image.cgImage(forProposedRect: &rect, context: nil, hints: nil)
            }
        }

        private func startTimer() {
            timer?.invalidate()
            let timer = Timer(timeInterval: max(1.0 / 120.0, timing.interval), repeats: true) { [weak self] _ in
                self?.tick()
            }
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        }

        private func tick() {
            guard let view, view.window?.occlusionState.contains(.visible) == true else { return }
            applyFrame(force: false)
        }

        private func applyFrame(force: Bool) {
            guard let view, !cgImages.isEmpty else { return }
            let index = timing.index(seconds: Date().timeIntervalSinceReferenceDate)
            guard force || index != lastIndex else { return }
            lastIndex = index
            view.layer?.contents = cgImages[min(max(index, 0), cgImages.count - 1)]
        }
    }
}

/// 叶子渲染视图：没有 intrinsicContentSize / 子视图；改 layer.contents 不会让宿主重新布局。
private final class AnimatedCursorDisplayView: NSView {
    override var isOpaque: Bool { false }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.contentsGravity = .resize
        layer?.magnificationFilter = .nearest
        layer?.minificationFilter = .nearest
        layer?.masksToBounds = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

/// 在视图更新时计算时间边界，播放时按时间查找，避免逐帧累积误差。
nonisolated struct CursorPlaybackTiming {
    let interval: TimeInterval
    private let ends: [Double]
    private let duration: Double

    init(count: Int, fps: Double, delays: [Double]?) {
        let values: [Double]
        if let delays, delays.count == count { values = delays }
        else { values = Array(repeating: 1000 / max(fps, 1), count: count) }
        var total = 0.0
        ends = values.map { delay in
            total += delay.isFinite ? max(1, delay) : 100
            return total
        }
        duration = total
        interval = max(1.0 / 120, (values.min() ?? 100) / 1000)
    }

    func index(seconds: TimeInterval) -> Int {
        guard duration > 0 else { return 0 }
        let t = (seconds * 1000).truncatingRemainder(dividingBy: duration)
        var lo = 0, hi = ends.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if ends[mid] <= t { lo = mid + 1 } else { hi = mid }
        }
        return min(lo, ends.count - 1)
    }
}

// MARK: - 普通卡片（固定大小，位于 grid 中）

/// 正常鼠标指针卡片，大小固定，不影响 grid 布局
struct CursorCardView: View {
    let item: CursorDisplayItem
    let isHovered: Bool
    let onHoverChanged: (Bool) -> Void

    var cardWidth: CGFloat = 100
    var previewSize: CGFloat = 64

    var body: some View {
        VStack(spacing: 6) {
            AnimatedCursorView(
                frames: item.frames,
                fps: item.fps ?? 10.0,
                displaySize: previewSize,
                frameDelaysMs: item.frameDelaysMs
            )
            .frame(width: cardWidth, height: previewSize)

            // 名称统一预留两行高度：单行/双行名称的卡片外高完全一致。
            // 用不可见的“M\nM”占位，行高会跟随 caption2 的实际字体度量。
            ZStack(alignment: .top) {
                Text("M\nM")
                    .font(.caption2)
                    .opacity(0)
                    .accessibilityHidden(true)
                Text(item.name)
                    .font(.caption2)
                    .foregroundColor(.primary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity)
        }
        .frame(width: cardWidth)
        .padding(6)
        .onHover { hovering in
            onHoverChanged(hovering)
        }
    }
}

// MARK: - 悬浮展开卡片（在 HomeView ZStack 顶层渲染）

/// 大卡片浮层，hover 时从顶层 ZStack 渲染，不受 grid 裁剪
struct ExpandedCard: View {
    let item: CursorDisplayItem

    private let expandedWidth: CGFloat = 170
    private let expandedPreviewSize: CGFloat = 88

    var body: some View {
        VStack(spacing: 10) {
            AnimatedCursorView(
                frames: item.frames,
                fps: item.fps ?? 10.0,
                displaySize: expandedPreviewSize,
                frameDelaysMs: item.frameDelaysMs
            )
            .frame(width: expandedWidth - 32, height: expandedPreviewSize)

            Text(item.name)
                .font(.headline)
                .foregroundColor(.primary)

            detailInfo
        }
        .padding(16)
        .frame(width: expandedWidth)
        .background(
            RoundedRectangle(cornerRadius: 14)
                .fill(.ultraThinMaterial)
        )
        .shadow(color: .black.opacity(0.18), radius: 16, x: 0, y: 6)
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(Color.accentColor.opacity(0.25), lineWidth: 1)
        )
    }

    // MARK: - 详细信息
    @ViewBuilder
    private var detailInfo: some View {
        VStack(alignment: .leading, spacing: 3) {
            Divider()
                .padding(.vertical, 4)

            LabeledContent {
                Text(L(item.isAnimated ? "动态鼠标指针" : "静态鼠标指针"))
            } label: {
                Image(systemName: item.isAnimated ? "film" : "cursorarrow")
            }

            if item.isAnimated {
                LabeledContent {
                    Text(LF("%lld帧 · %lldfps", Int64(item.frameCount), Int64(item.fps ?? 0)))
                } label: {
                    Image(systemName: "play.square")
                }

                if let ms = item.frameDurationMs {
                    LabeledContent {
                        Text(LF("%lldms/帧", Int64(ms)))
                    } label: {
                        Image(systemName: "clock")
                    }
                }
            }

            LabeledContent {
                Text(item.cursorSize)
            } label: {
                Image(systemName: "square.dashed")
            }

            LabeledContent {
                Text("(\(item.hotspotX), \(item.hotspotY))")
            } label: {
                Image(systemName: "target")
            }
        }
        .font(.caption)
        .foregroundColor(.secondary)
    }
}

// MARK: - Preview

#Preview {
    CursorCardView(
        item: CursorDisplayItem(
            id: "Normal",
            name: "Normal",
            frames: [],
            frameCount: 8,
            frameDurationMs: 100.0,
            fps: 10.0,
            cursorSize: "32x32",
            hotspotX: 1,
            hotspotY: 1,
            isAnimated: true,
            image: nil,
            sourceURL: nil
        ),
        isHovered: false,
        onHoverChanged: { _ in }
    )
    .padding()
}

