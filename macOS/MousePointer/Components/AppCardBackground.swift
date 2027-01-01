//
//  AppCardBackground.swift
//  MousePointer
//
//  统一的卡片表面：所有毛玻璃页面上的卡片共用「开发 → 卡片白度」的深浅色数值。
//

import SwiftUI

struct AppCardBackground: View {
    var cornerRadius: CGFloat = 12
    /// 可选叠色（选中/悬停的状态色等），正常状态传 nil
    var tint: Color? = nil

    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(appCardOpacityLightKey) private var lightOpacity = appCardOpacityLightDefault
    @AppStorage(appCardOpacityDarkKey) private var darkOpacity = appCardOpacityDarkDefault

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        ZStack {
            shape.fill(Color.white.opacity(colorScheme == .dark ? darkOpacity : lightOpacity))
            if let tint {
                shape.fill(tint)
            }
        }
    }
}
