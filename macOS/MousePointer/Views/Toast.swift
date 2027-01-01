//
//  Toast.swift
//  MousePointer
//
//  轻量操作反馈：应用/导出/导入完成后在窗口底部弹出提示并自动消失。
//  比 alert 更适合「成功」这类无需用户确认的结果。
//

import SwiftUI

// MARK: - 数据模型

nonisolated struct Toast: Identifiable, Equatable {
    enum Style: Equatable {
        case success
        case failure
        case info

        var systemImage: String {
            switch self {
            case .success: return "checkmark.circle.fill"
            case .failure: return "exclamationmark.triangle.fill"
            case .info: return "info.circle.fill"
            }
        }

        var tint: Color {
            switch self {
            case .success: return .green
            case .failure: return .red
            case .info: return .accentColor
            }
        }
    }

    let id = UUID()
    var style: Style
    var message: String
    var detail: String?

    static func success(_ message: String, detail: String? = nil) -> Toast {
        Toast(style: .success, message: L(message), detail: detail.map { L($0) })
    }

    static func failure(_ message: String, detail: String? = nil) -> Toast {
        Toast(style: .failure, message: L(message), detail: detail.map { L($0) })
    }

    static func info(_ message: String, detail: String? = nil) -> Toast {
        Toast(style: .info, message: L(message), detail: detail.map { L($0) })
    }
}

// MARK: - 浮层

private struct ToastOverlay: ViewModifier {
    @Binding var toast: Toast?

    func body(content: Content) -> some View {
        content.overlay(alignment: .bottom) {
            if let toast {
                ToastView(toast: toast)
                    .padding(.bottom, 24)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .id(toast.id)
                    .task(id: toast.id) {
                        // 失败提示停留久一点，方便看清原因
                        let seconds = toast.style == .failure ? 4.0 : 2.4
                        try? await Task.sleep(for: .seconds(seconds))
                        guard !Task.isCancelled else { return }
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                            self.toast = nil
                        }
                    }
            }
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.85), value: toast?.id)
    }
}

private struct ToastView: View {
    let toast: Toast

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: toast.style.systemImage)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(toast.style.tint)
                .padding(.top, 1)

            VStack(alignment: .leading, spacing: 2) {
                Text(toast.message)
                    .font(.callout)
                    .fontWeight(.medium)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)

                if let detail = toast.detail, !detail.isEmpty {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: 420, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(.regularMaterial)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.18), radius: 14, x: 0, y: 6)
    }
}

extension View {
    /// 在窗口底部展示自动消失的操作反馈
    func toast(_ toast: Binding<Toast?>) -> some View {
        modifier(ToastOverlay(toast: toast))
    }
}
