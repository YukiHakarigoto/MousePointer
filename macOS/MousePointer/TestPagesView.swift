//
//  TestPagesView.swift
//  MousePointer
//
//  开发测试页：保留首个版本前的探索页和关于页，方便随时对照。
//

import SwiftUI

struct TestPagesView: View {
    @State private var page = 0

    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $page) {
                Text(L("探索页（旧）")).tag(0)
                Text(L("关于页（旧）")).tag(1)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 24)
            .padding(.vertical, 10)

            Text(L("当前版本使用的临时页面；这里保留改版前的探索页和关于页。"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.bottom, 8)

            Divider()

            if page == 0 {
                HomeView(onNavigate: { _ in })
            } else {
                AboutView()
            }
        }
        .navigationTitle(L("旧页面预览"))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppWindowMaterialBackground())
    }
}
