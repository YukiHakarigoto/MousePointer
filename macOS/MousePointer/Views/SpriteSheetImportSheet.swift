//
//  SpriteSheetImportSheet.swift
//  MousePointer
//
//  导入图片时检测到精灵图后弹出的临时切图编辑器。
//  只有点「导入」才把帧写进当前鼠标指针状态；取消不会动项目。
//

import SwiftUI
import AppKit

/// 一次待处理的精灵图导入请求
struct SpriteSheetImportRequest: Identifiable {
    let id = UUID()
    let image: NSImage
    let fileName: String
    let state: String
    /// 中部拖拽时为追加，选择图片/拖到状态上时为替换
    let append: Bool
    let candidate: SpriteSheetCandidate?
}

struct SpriteSheetImportSheet: View {
    let request: SpriteSheetImportRequest
    let onCancel: () -> Void
    /// frames：切好的帧；fps：用户选择的帧率
    let onImport: ([NSImage], Double) -> Void
    /// 把原图直接作为单帧导入
    let onSingle: () -> Void

    @State private var layout: SpriteSheetLayout
    @State private var previewFrames: [NSImage] = []
    @State private var fps: Double = 12
    /// 正在拖动框选区域时记录起始布局，避免连续手势累计误差
    @State private var dragStartLayout: SpriteSheetLayout?
    @State private var isDraggingSelection = false
    @State private var sourcePixelSize: CGSize
    @State private var cellWidthText = ""
    @State private var cellHeightText = ""
    @FocusState private var focusedCellField: CellField?

    private enum CellField: Hashable {
        case width
        case height
    }

    private let maxPreviewFrames = 24

    init(request: SpriteSheetImportRequest,
         onCancel: @escaping () -> Void,
         onImport: @escaping ([NSImage], Double) -> Void,
         onSingle: @escaping () -> Void) {
        self.request = request
        self.onCancel = onCancel
        self.onImport = onImport
        self.onSingle = onSingle

        let size = SpriteSheetSlicer.pixelSize(of: request.image)
        let initialLayout: SpriteSheetLayout
        if let candidate = request.candidate {
            initialLayout = candidate.layout
        } else {
            let columns = max(1, min(8, Int(size.width / max(size.height, 1))))
            initialLayout = SpriteSheetLayout(
                columns: columns,
                rows: 1,
                cellWidth: size.width / CGFloat(columns),
                cellHeight: size.height
            )
        }
        _sourcePixelSize = State(initialValue: size)
        _layout = State(initialValue: initialLayout)
        _fps = State(initialValue: 12)
        _cellWidthText = State(initialValue: "\(Int(initialLayout.cellWidth.rounded()))")
        _cellHeightText = State(initialValue: "\(Int(initialLayout.cellHeight.rounded()))")
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            HStack(spacing: 0) {
                imageEditor
                Divider()
                controls
                    .frame(width: 300)
            }
            Divider()
            footer
        }
        .frame(minWidth: 900, idealWidth: 980, minHeight: 620, idealHeight: 700)
        .background(AppWindowMaterialBackground())
        .task { refreshPreview() }
        .onChange(of: layout) { _, newLayout in
            cellWidthText = "\(Int(newLayout.cellWidth.rounded()))"
            cellHeightText = "\(Int(newLayout.cellHeight.rounded()))"
            if !isDraggingSelection { refreshPreview() }
        }
        .onChange(of: focusedCellField) { oldValue, newValue in
            if oldValue != nil, newValue == nil {
                applyCellSizeInputs()
            }
        }
    }

    // MARK: - 头部

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "square.grid.3x3.fill")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Color.accentColor)
                .frame(width: 34, height: 34)
                .background(RoundedRectangle(cornerRadius: 9).fill(Color.accentColor.opacity(0.12)))

            VStack(alignment: .leading, spacing: 2) {
                Text("按精灵图导入")
                    .font(.headline)
                Text("\(request.fileName) · \(Int(sourcePixelSize.width)) × \(Int(sourcePixelSize.height)) px")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if request.candidate != nil {
                Text("自动识别")
                    .font(.caption2)
                    .foregroundStyle(Color.accentColor)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color.accentColor.opacity(0.12)))
            }

            Spacer()

            Text("导入到「\(request.state)」")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    // MARK: - 图片/网格

    private var imageEditor: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("拖框内移动第一帧位置，拖边或角调整单格大小")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                if request.candidate != nil {
                    Button("恢复自动识别") {
                        if let candidate = request.candidate {
                            layout = candidate.layout
                        }
                    }
                    .buttonStyle(.link)
                    .font(.caption)
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 14)

            GeometryReader { geo in
                let displayRect = fittedImageRect(in: geo.size)
                ZStack(alignment: .topLeading) {
                    Color.primary.opacity(0.035)

                    Image(nsImage: request.image)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .frame(width: displayRect.width, height: displayRect.height)
                        .position(x: displayRect.midX, y: displayRect.midY)

                    gridOverlay(displayRect: displayRect)
                        .allowsHitTesting(false)

                    selectionOverlay(displayRect: displayRect)
                }
                .frame(width: geo.size.width, height: geo.size.height)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// 第一帧的框选区域：始终显示，可移动、可拖边/角缩放。
    @ViewBuilder
    private func selectionOverlay(displayRect: CGRect) -> some View {
        let rect = firstCellDisplayRect(displayRect: displayRect)
        ZStack {
            Rectangle()
                .fill(Color.accentColor.opacity(0.12))
                .frame(width: rect.width, height: rect.height)
                .position(x: rect.midX, y: rect.midY)
                .gesture(dragGesture(for: .move, displayRect: displayRect))
                .help("拖动框内调整第一帧位置")

            Rectangle()
                .strokeBorder(Color.accentColor, lineWidth: 1.8)
                .frame(width: rect.width, height: rect.height)
                .position(x: rect.midX, y: rect.midY)
                .allowsHitTesting(false)

            ForEach(SelectionHandle.resizeHandles) { handle in
                Circle()
                    .fill(Color.accentColor)
                    .frame(width: 9, height: 9)
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.85), lineWidth: 1))
                    .position(x: rect.minX + rect.width * handle.unitX,
                              y: rect.minY + rect.height * handle.unitY)
                    .gesture(dragGesture(for: handle, displayRect: displayRect))
                    .help(handle.helpText)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func firstCellDisplayRect(displayRect: CGRect) -> CGRect {
        let scale = displayRect.width / max(sourcePixelSize.width, 1)
        let x = displayRect.minX + layout.originX * scale
        let y = displayRect.minY + layout.originY * scale
        let width = min(layout.cellWidth * scale, max(1, displayRect.maxX - x))
        let height = min(layout.cellHeight * scale, max(1, displayRect.maxY - y))
        return CGRect(x: x, y: y, width: max(1, width), height: max(1, height))
    }

    // MARK: - 框选拖动

    private enum SelectionHandle: String, CaseIterable, Identifiable {
        case move
        case topLeft, top, topRight
        case left, right
        case bottomLeft, bottom, bottomRight

        var id: String { rawValue }

        static var resizeHandles: [SelectionHandle] {
            allCases.filter { $0 != .move }
        }

        var unitX: CGFloat {
            switch self {
            case .topLeft, .left, .bottomLeft: return 0
            case .top, .move, .bottom: return 0.5
            case .topRight, .right, .bottomRight: return 1
            }
        }

        var unitY: CGFloat {
            switch self {
            case .topLeft, .top, .topRight: return 0
            case .left, .move, .right: return 0.5
            case .bottomLeft, .bottom, .bottomRight: return 1
            }
        }

        var movesLeft: Bool { self == .topLeft || self == .left || self == .bottomLeft }
        var movesRight: Bool { self == .topRight || self == .right || self == .bottomRight }
        var movesTop: Bool { self == .topLeft || self == .top || self == .topRight }
        var movesBottom: Bool { self == .bottomLeft || self == .bottom || self == .bottomRight }

        var helpText: String {
            switch self {
            case .move: return L("拖动框内移动第一帧")
            case .top: return L("调整上边")
            case .bottom: return L("调整下边")
            case .left: return L("调整左边")
            case .right: return L("调整右边")
            default: return L("调整角")
            }
        }
    }

    private func dragGesture(for handle: SelectionHandle, displayRect: CGRect) -> some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { value in
                if dragStartLayout == nil {
                    dragStartLayout = layout
                    isDraggingSelection = true
                }
                guard let start = dragStartLayout else { return }
                let scale = displayRect.width / max(sourcePixelSize.width, 1)
                guard scale > 0 else { return }

                let dx = value.translation.width / scale
                let dy = value.translation.height / scale
                let minCell: CGFloat = 8
                var originX = start.originX
                var originY = start.originY
                var cellW = start.cellWidth
                var cellH = start.cellHeight

                if handle == .move {
                    originX = min(max(0, start.originX + dx), max(0, sourcePixelSize.width - cellW))
                    originY = min(max(0, start.originY + dy), max(0, sourcePixelSize.height - cellH))
                } else {
                    let right = start.originX + start.cellWidth
                    let bottom = start.originY + start.cellHeight
                    if handle.movesLeft {
                        let newX = min(max(0, start.originX + dx), right - minCell)
                        originX = newX
                        cellW = right - newX
                    }
                    if handle.movesRight {
                        cellW = min(max(minCell, start.cellWidth + dx),
                                    max(minCell, sourcePixelSize.width - start.originX))
                    }
                    if handle.movesTop {
                        let newY = min(max(0, start.originY + dy), bottom - minCell)
                        originY = newY
                        cellH = bottom - newY
                    }
                    if handle.movesBottom {
                        cellH = min(max(minCell, start.cellHeight + dy),
                                    max(minCell, sourcePixelSize.height - start.originY))
                    }
                }

                // 框住第一格后，剩余空间能放几列几行就是几列几行。
                let columns = max(1, Int(((sourcePixelSize.width - originX) / cellW).rounded(.down)))
                let rows = max(1, Int(((sourcePixelSize.height - originY) / cellH).rounded(.down)))
                layout = SpriteSheetLayout(columns: columns,
                                           rows: rows,
                                           cellWidth: cellW,
                                           cellHeight: cellH,
                                           originX: originX,
                                           originY: originY,
                                           order: start.order)
            }
            .onEnded { _ in
                dragStartLayout = nil
                isDraggingSelection = false
                refreshPreview()
            }
    }

    private func gridOverlay(displayRect: CGRect) -> some View {
        Canvas { context, _ in
            let scale = displayRect.width / max(sourcePixelSize.width, 1)
            var path = Path()

            for column in 0...layout.columns {
                let x = (layout.originX + CGFloat(column) * layout.cellWidth) * scale
                path.move(to: CGPoint(x: x, y: 0))
                path.addLine(to: CGPoint(x: x, y: displayRect.height))
            }

            for row in 0...layout.rows {
                let y = (layout.originY + CGFloat(row) * layout.cellHeight) * scale
                path.move(to: CGPoint(x: 0, y: y))
                path.addLine(to: CGPoint(x: displayRect.width, y: y))
            }

            context.stroke(path, with: .color(Color.accentColor.opacity(0.8)), lineWidth: 1)
        }
        .frame(width: displayRect.width, height: displayRect.height)
        .position(x: displayRect.midX, y: displayRect.midY)
    }

    private func fittedImageRect(in size: CGSize) -> CGRect {
        let availableWidth = max(size.width - 36, 1)
        let availableHeight = max(size.height - 36, 1)
        let scale = min(availableWidth / max(sourcePixelSize.width, 1),
                        availableHeight / max(sourcePixelSize.height, 1))
        let width = sourcePixelSize.width * scale
        let height = sourcePixelSize.height * scale
        return CGRect(x: (size.width - width) / 2,
                      y: (size.height - height) / 2,
                      width: width,
                      height: height)
    }

    // MARK: - 控件

    private var controls: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("网格")
                        .font(.caption)
                        .fontWeight(.semibold)
                        .foregroundStyle(.secondary)

                    HStack {
                        Text("列数")
                        Spacer()
                        Stepper("\(layout.columns)", value: Binding(
                            get: { layout.columns },
                            set: { newValue in
                                layout = SpriteSheetLayout(
                                    columns: newValue,
                                    rows: layout.rows,
                                    cellWidth: sourcePixelSize.width / CGFloat(newValue),
                                    cellHeight: sourcePixelSize.height / CGFloat(layout.rows),
                                    order: layout.order
                                )
                            }
                        ), in: 1...32)
                        .labelsHidden()
                        Text("\(layout.columns)")
                            .monospacedDigit()
                            .frame(width: 30, alignment: .trailing)
                    }

                    HStack {
                        Text("行数")
                        Spacer()
                        Stepper("\(layout.rows)", value: Binding(
                            get: { layout.rows },
                            set: { newValue in
                                layout = SpriteSheetLayout(
                                    columns: layout.columns,
                                    rows: newValue,
                                    cellWidth: sourcePixelSize.width / CGFloat(layout.columns),
                                    cellHeight: sourcePixelSize.height / CGFloat(newValue),
                                    order: layout.order
                                )
                            }
                        ), in: 1...32)
                        .labelsHidden()
                        Text("\(layout.rows)")
                            .monospacedDigit()
                            .frame(width: 30, alignment: .trailing)
                    }

                    LabeledContent("单格") {
                        HStack(spacing: 4) {
                            TextField("宽", text: $cellWidthText)
                                .textFieldStyle(.roundedBorder)
                                .font(.callout.monospacedDigit())
                                .multilineTextAlignment(.trailing)
                                .frame(width: 62)
                                .focused($focusedCellField, equals: .width)
                                .onSubmit { applyCellSizeInputs() }
                                .onChange(of: cellWidthText) { _, newValue in
                                    let filtered = newValue.filter(\.isNumber)
                                    if filtered != newValue { cellWidthText = filtered }
                                }
                            Text("×")
                                .foregroundStyle(.secondary)
                            TextField("高", text: $cellHeightText)
                                .textFieldStyle(.roundedBorder)
                                .font(.callout.monospacedDigit())
                                .multilineTextAlignment(.trailing)
                                .frame(width: 62)
                                .focused($focusedCellField, equals: .height)
                                .onSubmit { applyCellSizeInputs() }
                                .onChange(of: cellHeightText) { _, newValue in
                                    let filtered = newValue.filter(\.isNumber)
                                    if filtered != newValue { cellHeightText = filtered }
                                }
                            Text("px")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    LabeledContent("总帧数") {
                        Text("\(layout.frameCount) 帧")
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(14)
                .background(AppCardBackground(cornerRadius: 12))

                VStack(alignment: .leading, spacing: 10) {
                    Text("导入设置")
                        .font(.caption)
                        .fontWeight(.semibold)
                        .foregroundStyle(.secondary)

                    Picker("读取顺序", selection: $layout.order) {
                        ForEach(SpriteSheetFrameOrder.allCases) { order in
                            Text(order.displayName).tag(order)
                        }
                    }
                    .pickerStyle(.menu)

                    HStack {
                        Text("帧率")
                        Spacer()
                        Stepper("\(Int(fps)) fps", value: $fps, in: 1...30)
                    }
                }
                .padding(14)
                .background(AppCardBackground(cornerRadius: 12))

                VStack(alignment: .leading, spacing: 8) {
                    Text("预览")
                        .font(.caption)
                        .fontWeight(.semibold)
                        .foregroundStyle(.secondary)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(Array(previewFrames.prefix(maxPreviewFrames).enumerated()), id: \.offset) { _, frame in
                                Image(nsImage: frame)
                                    .resizable()
                                    .interpolation(.high)
                                    .aspectRatio(contentMode: .fit)
                                    .frame(width: 52, height: 52)
                                    .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.05)))
                                    .clipShape(RoundedRectangle(cornerRadius: 6))
                            }
                        }
                        .padding(.vertical, 2)
                    }

                    Text(previewFrames.count > maxPreviewFrames
                         ? "显示前 \(maxPreviewFrames) / \(layout.frameCount) 帧"
                         : "共 \(layout.frameCount) 帧")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .padding(14)
                .background(AppCardBackground(cornerRadius: 12))
            }
            .padding(16)
        }
    }

    // MARK: - 底部

    private var footer: some View {
        HStack(spacing: 10) {
            Button("取消", role: .cancel) { onCancel() }

            Spacer()

            Button("作为单张图片导入") { onSingle() }
                .buttonStyle(.bordered)

            Button {
                let frames = SpriteSheetSlicer.frames(from: request.image, layout: layout)
                onImport(frames, fps)
            } label: {
                Label("导入 \(layout.frameCount) 帧", systemImage: "square.and.arrow.down")
            }
            .buttonStyle(.borderedProminent)
            .disabled(layout.frameCount == 0)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    // MARK: - 切图预览

    private func applyCellSizeInputs() {
        let width = Int(cellWidthText.filter(\.isNumber)) ?? 0
        let height = Int(cellHeightText.filter(\.isNumber)) ?? 0
        guard width >= 8, height >= 8,
              CGFloat(width) <= sourcePixelSize.width,
              CGFloat(height) <= sourcePixelSize.height else {
            cellWidthText = "\(Int(layout.cellWidth.rounded()))"
            cellHeightText = "\(Int(layout.cellHeight.rounded()))"
            return
        }

        let originX = min(layout.originX, max(0, sourcePixelSize.width - CGFloat(width)))
        let originY = min(layout.originY, max(0, sourcePixelSize.height - CGFloat(height)))
        let columns = max(1, Int(((sourcePixelSize.width - originX) / CGFloat(width)).rounded(.down)))
        let rows = max(1, Int(((sourcePixelSize.height - originY) / CGFloat(height)).rounded(.down)))
        layout = SpriteSheetLayout(columns: columns,
                                   rows: rows,
                                   cellWidth: CGFloat(width),
                                   cellHeight: CGFloat(height),
                                   originX: originX,
                                   originY: originY,
                                   order: layout.order)
        refreshPreview()
    }

    private func refreshPreview() {
        let frames = SpriteSheetSlicer.frames(from: request.image, layout: layout)
        previewFrames = frames
    }
}

// MARK: - Preview

#Preview {
    let image = NSImage(size: NSSize(width: 800, height: 400))
    image.lockFocus()
    NSColor.systemBlue.setFill()
    NSRect(x: 0, y: 0, width: 800, height: 400).fill()
    image.unlockFocus()
    return SpriteSheetImportSheet(
        request: SpriteSheetImportRequest(image: image,
                                          fileName: "sprite.png",
                                          state: "Busy",
                                          append: false,
                                          candidate: nil),
        onCancel: {},
        onImport: { _, _ in },
        onSingle: {}
    )
}
