//
//  SteamAvatarService.swift
//  MousePointer
//
//  通过 Steamworks ISteamFriends + ISteamUtils 读取作者头像。
//  Steam 的 GetMediumFriendAvatar 会返回图片 handle，随后用
//  GetImageSize / GetImageRGBA 取像素；首次可能拿不到，界面会短轮询重试。
//

import Foundation
import SwiftUI
import AppKit
import CoreGraphics

nonisolated final class SteamAvatarService: @unchecked Sendable {
    static let shared = SteamAvatarService()

    private let lock = NSLock()
    private var cache: [UInt64: NSImage] = [:]
    private var remoteURLCache: [UInt64: URL] = [:]

    private init() {}

    /// 取中号头像。Steam 未就绪、没有头像或图片尚未下载完成时返回 nil。
    func avatar(forSteamID steamID: UInt64) -> NSImage? {
        guard steamID != 0 else { return nil }

        lock.lock()
        if let cached = cache[steamID] {
            lock.unlock()
            return cached
        }
        lock.unlock()

        guard let interfaces = SteamService.shared.interfaces(),
              let friends = interfaces.friends,
              let utils = interfaces.utils else { return nil }

        typealias GetAvatarFn = @convention(c) (UnsafeMutableRawPointer?, UInt64) -> Int32
        typealias GetImageSizeFn = @convention(c) (UnsafeMutableRawPointer?, Int32,
                                                   UnsafeMutablePointer<UInt32>?,
                                                   UnsafeMutablePointer<UInt32>?) -> Bool
        typealias GetImageRGBAFn = @convention(c) (UnsafeMutableRawPointer?, Int32,
                                                   UnsafeMutablePointer<UInt8>?,
                                                   Int32) -> Bool

        guard let getAvatar = interfaces.symbol("SteamAPI_ISteamFriends_GetMediumFriendAvatar",
                                                as: GetAvatarFn.self),
              let getImageSize = interfaces.symbol("SteamAPI_ISteamUtils_GetImageSize",
                                                   as: GetImageSizeFn.self),
              let getImageRGBA = interfaces.symbol("SteamAPI_ISteamUtils_GetImageRGBA",
                                                   as: GetImageRGBAFn.self) else {
            return nil
        }

        let imageID = getAvatar(friends, steamID)
        guard imageID > 0 else { return nil }

        var width: UInt32 = 0
        var height: UInt32 = 0
        guard getImageSize(utils, imageID, &width, &height),
              width > 0, height > 0 else { return nil }

        let byteCount = Int(width) * Int(height) * 4
        var rgba = [UInt8](repeating: 0, count: byteCount)
        let ok = rgba.withUnsafeMutableBufferPointer { buffer in
            getImageRGBA(utils, imageID, buffer.baseAddress, Int32(byteCount))
        }
        guard ok, let provider = CGDataProvider(data: Data(rgba) as CFData) else { return nil }

        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        // Steam 返回的 GetImageRGBA 是 RGBA 字节序，非预乘。
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue)
        guard let cgImage = CGImage(width: Int(width),
                                    height: Int(height),
                                    bitsPerComponent: 8,
                                    bitsPerPixel: 32,
                                    bytesPerRow: Int(width) * 4,
                                    space: colorSpace,
                                    bitmapInfo: bitmapInfo,
                                    provider: provider,
                                    decode: nil,
                                    shouldInterpolate: false,
                                    intent: .defaultIntent) else {
            return nil
        }

        let image = NSImage(cgImage: cgImage, size: NSSize(width: Int(width), height: Int(height)))
        lock.lock()
        cache[steamID] = image
        lock.unlock()
        return image
    }

    /// Steamworks 的 GetMediumFriendAvatar 更偏向好友；对非好友作者
    /// 再通过公开社区资料页的 XML 取一次头像 URL。
    func remoteAvatarURL(forSteamID steamID: UInt64) async -> URL? {
        guard steamID != 0 else { return nil }

        if let cached = cachedRemoteURL(for: steamID) { return cached }

        guard let profileURL = URL(string: "https://steamcommunity.com/profiles/\(steamID)?xml=1") else {
            return nil
        }

        var request = URLRequest(url: profileURL)
        request.timeoutInterval = 8
        guard let (data, _) = try? await URLSession.shared.data(for: request),
              let text = String(data: data, encoding: .utf8) else {
            return nil
        }

        let pattern = #"<avatar(?:Medium|Full)><!\[CDATA\[(https://[^\]]+)\]\]></avatar(?:Medium|Full)>"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text,
                                           range: NSRange(text.startIndex..., in: text)),
              match.numberOfRanges > 1,
              let range = Range(match.range(at: 1), in: text),
              let url = URL(string: String(text[range])) else {
            return nil
        }

        storeRemoteURL(url, for: steamID)
        return url
    }

    private func cachedRemoteURL(for steamID: UInt64) -> URL? {
        lock.lock()
        defer { lock.unlock() }
        return remoteURLCache[steamID]
    }

    private func storeRemoteURL(_ url: URL, for steamID: UInt64) {
        lock.lock()
        remoteURLCache[steamID] = url
        lock.unlock()
    }
}

/// 作者头像的小圆组件；首次取不到会在后台短轮询几次。
struct SteamAuthorAvatarView: View {
    let steamID: UInt64
    var size: CGFloat = 21

    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
            } else {
                Circle()
                    .fill(Color.accentColor.opacity(0.14))
                    .overlay(
                        Image(systemName: "person.fill")
                            .font(.system(size: max(8, size * 0.44), weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                    )
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .task(id: steamID) {
            guard steamID != 0 else { return }

            // 先试 Steamworks 的本地头像（好友/已缓存时最快）。
            for _ in 0..<4 {
                if let loaded = SteamAvatarService.shared.avatar(forSteamID: steamID) {
                    image = loaded
                    return
                }
                try? await Task.sleep(for: .milliseconds(180))
                if Task.isCancelled { return }
            }

            // 非好友作者的本地头像可能取不到，再走公开资料页兜底。
            if let remoteURL = await SteamAvatarService.shared.remoteAvatarURL(forSteamID: steamID),
               let (data, _) = try? await URLSession.shared.data(from: remoteURL),
               let loaded = NSImage(data: data) {
                image = loaded
            }
        }
    }
}
