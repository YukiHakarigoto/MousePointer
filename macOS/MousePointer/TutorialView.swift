//
//  TutorialView.swift
//  MousePointer
//
//  首个版本使用的临时教程页：只放静态步骤，不加载库、不联网，尽量减少出错面。
//

import SwiftUI

struct TutorialView: View {
    var onNavigate: (AppMainWindow.Tab) -> Void = { _ in }

    private struct Step: Identifiable {
        let id = UUID()
        let number: String
        let title: String
        let detail: String
    }

    private var steps: [Step] {
        [
            Step(number: "1",
                 title: L("挑选或新建一套鼠标指针"),
                 detail: L("在「库」里导入现成的鼠标指针，或者点右上角「+」新建一个。")),
            Step(number: "2",
                 title: L("编辑你的鼠标指针"),
                 detail: L("点击库里的鼠标指针卡片打开编辑器；选中一个状态，把图片拖进去。")),
            Step(number: "3",
                 title: L("应用到系统"),
                 detail: L("回到「库」点击鼠标指针下方的「应用」；想恢复系统样式时，点「恢复系统鼠标指针」。")),
        ]
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                header

                VStack(alignment: .leading, spacing: 14) {
                    Text(L("三步开始使用"))
                        .font(.title3)
                        .fontWeight(.semibold)

                    ForEach(steps) { step in
                        stepRow(step)
                    }
                }

                HStack(spacing: 10) {
                    Button {
                        onNavigate(.library)
                    } label: {
                        Label(L("打开鼠标指针库"), systemImage: "square.grid.2x2.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)

                    Button {
                        onNavigate(.settings)
                    } label: {
                        Label(L("打开设置"), systemImage: "gearshape.fill")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                }

                AuthorCard {
                    onNavigate(.about)
                }
            }
            .frame(maxWidth: 860, alignment: .leading)
            .padding(32)
        }
        .navigationTitle(L("教程"))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 14) {
            Image("BrandAppIcon")
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .frame(width: 58, height: 58)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

            VStack(alignment: .leading, spacing: 4) {
                Text(LF("欢迎使用 %@", AppBrand.displayName))
                    .font(.system(size: 30, weight: .bold))
            }
        }
    }

    private func stepRow(_ step: Step) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Text(step.number)
                .font(.callout.weight(.semibold))
                .foregroundStyle(Color.accentColor)
                .frame(width: 30, height: 30)
                .background(Circle().fill(Color.accentColor.opacity(0.12)))

            VStack(alignment: .leading, spacing: 4) {
                Text(step.title)
                    .font(.callout)
                    .fontWeight(.semibold)
                Text(step.detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppCardBackground(cornerRadius: 14))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
        }
    }
}
