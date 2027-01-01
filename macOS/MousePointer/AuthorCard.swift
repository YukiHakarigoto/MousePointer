//
//  AuthorCard.swift
//  MousePointer
//
//  探索页/关于页共用的作者卡片。
//

import SwiftUI

struct AuthorCard: View {
    var feedbackIconAsset: String? = nil
    var onFeedback: () -> Void

    private let feedbackText = "由雪谋酱开发。遇到问题、想要新功能，或者只是想和大家聊聊，都欢迎来反馈交流。"

    var body: some View {
        HStack(spacing: 14) {
            Image("AuthorAvatar")
                .resizable()
                .interpolation(.high)
                .scaledToFill()
                .frame(width: 50, height: 50)
                .clipShape(Circle())
                .overlay(Circle().strokeBorder(Color.white.opacity(0.16), lineWidth: 1))

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 7) {
                    Text(L("关于作者"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(verbatim: "雪谋酱")
                        .font(.callout)
                        .fontWeight(.medium)
                }
                Text(AppBrand.localized(feedbackText))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

            Button(action: onFeedback) {
                HStack(spacing: 6) {
                    if let feedbackIconAsset {
                        Image(feedbackIconAsset)
                            .resizable()
                            .interpolation(.high)
                            .scaledToFit()
                            .frame(width: 18, height: 18)
                            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                    } else {
                        Image(systemName: "bubble.left.and.bubble.right")
                    }
                    Text(L("前往反馈交流"))
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
        }
        .padding(18)
        .background(AppCardBackground(cornerRadius: 14))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
        }
    }
}
