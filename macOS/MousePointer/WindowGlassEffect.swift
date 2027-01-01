//
//  WindowGlassEffect.swift
//  MousePointer
//
//  主窗口共用一层材质，覆盖标题栏和内容区。编辑窗口保留系统外观。
//

import SwiftUI
import AppKit

extension View {
    func windowGlassEffect(unifiedTitlebar: Bool) -> some View {
        modifier(WindowGlassEffectModifier(unifiedTitlebar: unifiedTitlebar))
    }
}

private struct WindowGlassEffectModifier: ViewModifier {
    let unifiedTitlebar: Bool
    @AppStorage(appWindowEffectKey) private var effectRaw = AppWindowEffect.glass.rawValue

    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let glass = AppWindowEffect(rawValue: effectRaw) == .glass
        content
            .background {
                // 只有背景越过安全区，工具栏仍可拖动，列表也不会跑到按钮下面。
                AppWindowMaterialBackground()
                    // 深色超薄材质叠在浅色窗口上时，仍要让浅色文字可读。
                    .overlay(Color.black.opacity(glass && colorScheme == .dark ? 0.38 : 0))
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
                WindowTransparencyConfigurator(isGlass: glass, unifiedTitlebar: glass || unifiedTitlebar)
                    .frame(width: 0, height: 0)
            }
    }
}

/// 页面底层材质：毛玻璃模式下由设置里的「浓度」决定，标准模式下保持原有观感。
struct AppWindowMaterialBackground: View {
    @AppStorage(appWindowEffectKey) private var effectRaw = AppWindowEffect.glass.rawValue
    @AppStorage(appWindowGlassLevelLightKey) private var lightLevelRaw = AppWindowGlassLevel.thick.rawValue
    @AppStorage(appWindowGlassLevelDarkKey) private var darkLevelRaw = AppWindowGlassLevel.ultraThin.rawValue
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        if AppWindowEffect(rawValue: effectRaw) == .glass {
            let raw = colorScheme == .light ? lightLevelRaw : darkLevelRaw
            let level = AppWindowGlassLevel(rawValue: raw) ?? .thick
            Rectangle().fill(level.material)
        } else {
            Rectangle().fill(.ultraThinMaterial)
        }
    }
}

/// 把承载它的窗口改成透明（或恢复默认）
private struct WindowTransparencyConfigurator: NSViewRepresentable {
    let isGlass: Bool
    let unifiedTitlebar: Bool

    func makeNSView(context: Context) -> WindowTransparencyView {
        let view = WindowTransparencyView()
        view.isGlass = isGlass
        view.unifiedTitlebar = unifiedTitlebar
        return view
    }

    func updateNSView(_ nsView: WindowTransparencyView, context: Context) {
        nsView.isGlass = isGlass
        nsView.unifiedTitlebar = unifiedTitlebar
        nsView.scheduleApply()
    }
}

/// 把承载它的窗口改成透明（或恢复默认）。
///
/// 注意：**不能在布局过程中同步改窗口属性**。
/// SwiftUI 的 updateNSView 可能发生在 AppKit 的布局事务里（例如打开/收起
/// 侧边栏 inspector 的动画中），此时修改 isOpaque / titlebarAppearsTransparent
/// 会触发 NSHostingView 重新算安全区，AppKit 直接抛异常闪退（实测）。
/// 所以统一推迟到下一个 runloop 再应用，并且状态没变就跳过。
private final class WindowTransparencyView: NSView {
    var isGlass = false
    var unifiedTitlebar = false

    private var appliedGlass: Bool?
    private var appliedUnifiedTitlebar: Bool?
    private var hasPendingApply = false
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        appliedGlass = nil
        appliedUnifiedTitlebar = nil
        scheduleApply()
    }

    func scheduleApply() {
        guard !hasPendingApply else { return }
        hasPendingApply = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.hasPendingApply = false
            self.applyIfNeeded()
        }
    }

    private func applyIfNeeded() {
        guard let window else { return }
        if appliedGlass != isGlass {
            appliedGlass = isGlass
            window.isOpaque = !isGlass
            window.backgroundColor = isGlass ? .clear : .windowBackgroundColor
        }

        // 标准窗口也可以让顶栏沿用页面底色，窗口本身仍然不透明。
        if appliedUnifiedTitlebar != unifiedTitlebar {
            appliedUnifiedTitlebar = unifiedTitlebar
            window.titlebarAppearsTransparent = unifiedTitlebar
            window.titlebarSeparatorStyle = unifiedTitlebar ? .none : .automatic
        }
    }
}
