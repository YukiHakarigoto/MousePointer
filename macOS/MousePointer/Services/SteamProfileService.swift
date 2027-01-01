//
//  SteamProfileService.swift
//  MousePointer
//
//  按需读取作者公开的 Steam 个人资料，用于作者页展示简介和链接。
//  只在用户打开作者页时请求；资料私密时不尝试绕过。数据仅做会话内短期缓存，
//  不经过任何自建服务器。
//

import Foundation

// MARK: - 模型

nonisolated struct SteamProfileLink: Identifiable, Sendable, Equatable {
    let title: String
    let url: URL

    var id: String { url.absoluteString.lowercased() }
}

nonisolated struct SteamProfileSummary: Sendable, Equatable {
    let steamID: UInt64
    let personaName: String
    let headline: String?
    /// 从 Steam 资料 summary 的 HTML 里清洗出的纯文本。
    let summary: String
    /// summary 里出现的公开链接，已去重、过滤非 http(s) 链接。
    let links: [SteamProfileLink]
    let profileURL: URL?
    let isPublic: Bool

    var hasDisplayContent: Bool {
        guard isPublic else { return false }
        return !summary.isEmpty || !(headline?.isEmpty ?? true) || !links.isEmpty
    }
}

// MARK: - XML 解析

/// 只读取 profile 根节点下的顶层字段。
/// Steam 的 groups 里也有同名 summary，不能误把群组简介当作者简介。
nonisolated enum SteamProfileXMLParser {

    private static let wantedFields: Set<String> = [
        "steamID64", "steamID", "privacyState", "customURL", "headline", "summary"
    ]

    static func fields(from data: Data) -> [String: String]? {
        let delegate = Delegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        return parser.parse() ? delegate.fields : nil
    }

    private final class Delegate: NSObject, XMLParserDelegate {
        private(set) var fields: [String: String] = [:]
        private var stack: [String] = []
        private var capturing: String?
        private var buffer = ""

        func parser(_ parser: XMLParser,
                    didStartElement elementName: String,
                    namespaceURI: String?,
                    qualifiedName qName: String?,
                    attributes attributeDict: [String: String] = [:]) {
            stack.append(elementName)
            guard stack.count == 2, stack[0] == "profile",
                  SteamProfileXMLParser.wantedFields.contains(elementName),
                  capturing == nil else { return }
            capturing = elementName
            buffer = ""
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            guard capturing != nil else { return }
            buffer += string
        }

        func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
            guard capturing != nil,
                  let text = String(data: CDATABlock, encoding: .utf8) else { return }
            buffer += text
        }

        func parser(_ parser: XMLParser,
                    didEndElement elementName: String,
                    namespaceURI: String?,
                    qualifiedName qName: String?) {
            if capturing == elementName, stack == ["profile", elementName] {
                fields[elementName] = buffer
                capturing = nil
                buffer = ""
            }
            if !stack.isEmpty { stack.removeLast() }
        }
    }
}

// MARK: - 简介 HTML 清洗

/// Steam 的 summary 是已经渲染过的 HTML（<br>、<a>、linkfilter 链接等）。
/// 这里只提取纯文本和安全外链，不渲染任意 HTML。
nonisolated enum SteamProfileHTMLParser {

    struct Result: Sendable, Equatable {
        let text: String
        let links: [SteamProfileLink]
    }

    private static let linkPattern = #"(?is)<a\b([^>]*)>(.*?)</a>"#
    private static let hrefPattern = #"(?i)\bhref\s*=\s*(?:"([^"]*)"|'([^']*)')"#

    static func parse(_ html: String) -> Result {
        let withoutScripts = html
            .replacingOccurrences(of: #"(?is)<script\b[^>]*>.*?</script>"#,
                                  with: "", options: .regularExpression)
            .replacingOccurrences(of: #"(?is)<style\b[^>]*>.*?</style>"#,
                                  with: "", options: .regularExpression)

        var links: [SteamProfileLink] = []
        var seen = Set<String>()
        if let regex = try? NSRegularExpression(pattern: linkPattern) {
            let matches = regex.matches(in: withoutScripts,
                                        range: NSRange(withoutScripts.startIndex..., in: withoutScripts))
            for match in matches {
                guard links.count < 6,
                      match.numberOfRanges >= 3,
                      let attrRange = Range(match.range(at: 1), in: withoutScripts),
                      let innerRange = Range(match.range(at: 2), in: withoutScripts),
                      let url = linkURL(from: String(withoutScripts[attrRange])) else { continue }
                let key = url.absoluteString.lowercased()
                guard seen.insert(key).inserted else { continue }

                var title = plainText(from: String(withoutScripts[innerRange]))
                if title.isEmpty
                    || title.lowercased().hasPrefix("http://")
                    || title.lowercased().hasPrefix("https://") {
                    title = url.host?.replacingOccurrences(of: "www.", with: "") ?? "链接"
                }
                if title.count > 42 { title = String(title.prefix(41)) + "…" }
                links.append(SteamProfileLink(title: title, url: url))
            }
        }

        var text = withoutScripts
            .replacingOccurrences(of: #"(?is)<span[^>]*class=["'][^"']*bb_link_host[^"']*["'][^>]*>.*?</span>"#,
                                  with: "", options: .regularExpression)
            .replacingOccurrences(of: #"(?i)<br\s*/?>"#, with: "\n", options: .regularExpression)
            .replacingOccurrences(of: #"(?i)</p\s*>"#, with: "\n\n", options: .regularExpression)
            .replacingOccurrences(of: #"(?i)<li\b[^>]*>"#, with: "\n• ", options: .regularExpression)
            .replacingOccurrences(of: #"(?is)<[^>]+>"#, with: "", options: .regularExpression)

        text = decodeEntities(text)
        let lines = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
            .map { line in
                line.replacingOccurrences(of: #"[ \t]+"#, with: " ", options: .regularExpression)
                    .trimmingCharacters(in: .whitespaces)
            }
        text = lines.joined(separator: "\n")
            .replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if text.count > 1600 { text = String(text.prefix(1599)) + "…" }

        return Result(text: text, links: links)
    }

    // MARK: 链接

    private static func linkURL(from attributes: String) -> URL? {
        guard let regex = try? NSRegularExpression(pattern: hrefPattern),
              let match = regex.firstMatch(in: attributes,
                                           range: NSRange(attributes.startIndex..., in: attributes)),
              match.numberOfRanges >= 3 else { return nil }

        let raw: String
        if let range = Range(match.range(at: 1), in: attributes) {
            raw = String(attributes[range])
        } else if let range = Range(match.range(at: 2), in: attributes) {
            raw = String(attributes[range])
        } else {
            return nil
        }

        var value = decodeEntities(raw).trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasPrefix("//") { value = "https:" + value }
        if value.hasPrefix("/") { value = "https://steamcommunity.com" + value }
        guard var components = URLComponents(string: value),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else { return nil }

        // Steam 会把外部链接包成 steamcommunity.com/linkfilter/?u=...
        // 展示时解出真实地址，但仍然只允许 http(s)。
        if let host = components.host?.lowercased(),
           host == "steamcommunity.com" || host.hasSuffix(".steamcommunity.com"),
           components.path.contains("linkfilter"),
           let encoded = components.queryItems?.first(where: { $0.name == "u" })?.value,
           var target = URLComponents(string: encoded),
           let targetScheme = target.scheme?.lowercased(),
           targetScheme == "http" || targetScheme == "https" {
            target.fragment = target.fragment
            components = target
        }

        guard let url = components.url, url.host != nil else { return nil }
        return url
    }

    private static func plainText(from html: String) -> String {
        var text = html
            .replacingOccurrences(of: #"(?i)<br\s*/?>"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"(?is)<[^>]+>"#, with: "", options: .regularExpression)
        text = decodeEntities(text)
        text = text.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: 实体

    private static let namedEntities: [String: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'",
        "nbsp": " ", "mdash": "—", "ndash": "–", "hellip": "…",
        "copy": "©", "reg": "®", "trade": "™"
    ]

    static func decodeEntities(_ input: String) -> String {
        guard input.contains("&"),
              let regex = try? NSRegularExpression(pattern: #"&(#x?[0-9A-Fa-f]+|[A-Za-z][A-Za-z0-9]+);"#) else {
            return input
        }
        var result = input
        let matches = regex.matches(in: input, range: NSRange(input.startIndex..., in: input))
        for match in matches.reversed() {
            guard let full = Range(match.range(at: 0), in: result),
                  let body = Range(match.range(at: 1), in: result) else { continue }
            let code = String(result[body])
            let replacement: String
            if code.hasPrefix("#x") || code.hasPrefix("#X") {
                let digits = String(code.dropFirst(2))
                if let value = UInt32(digits, radix: 16), let scalar = UnicodeScalar(value) {
                    replacement = String(scalar)
                } else {
                    replacement = String(result[full])
                }
            } else if code.hasPrefix("#") {
                let digits = String(code.dropFirst())
                if let value = UInt32(digits, radix: 10), let scalar = UnicodeScalar(value) {
                    replacement = String(scalar)
                } else {
                    replacement = String(result[full])
                }
            } else {
                replacement = namedEntities[code.lowercased()] ?? String(result[full])
            }
            result.replaceSubrange(full, with: replacement)
        }
        return result
    }
}

// MARK: - 资料构造

nonisolated extension SteamProfileSummary {

    /// 从公开资料 XML 构造展示模型；解析失败返回 nil，私密资料返回 isPublic=false。
    static func parse(xmlData: Data, steamID: UInt64) -> SteamProfileSummary? {
        guard let fields = SteamProfileXMLParser.fields(from: xmlData) else { return nil }

        let privacy = fields["privacyState"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let rawSummary = fields["summary"] ?? ""
        // 正常情况下公开资料才有 summary；没有 privacyState 时用 summary 是否存在兜底。
        let isPublic = privacy == "public" || (privacy.isEmpty && !rawSummary.isEmpty)
        let parsed = isPublic ? SteamProfileHTMLParser.parse(rawSummary)
                              : SteamProfileHTMLParser.Result(text: "", links: [])

        let persona = fields["steamID"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let headline = fields["headline"]?.trimmingCharacters(in: .whitespacesAndNewlines)
        let customURL = fields["customURL"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        let profileURL = customURL.isEmpty
            ? URL(string: "https://steamcommunity.com/profiles/\(steamID)")
            : (URL(string: "https://steamcommunity.com/id/\(customURL)")
               ?? URL(string: "https://steamcommunity.com/profiles/\(steamID)"))

        return SteamProfileSummary(
            steamID: steamID,
            personaName: persona,
            headline: headline?.isEmpty == true ? nil : headline,
            summary: parsed.text,
            links: parsed.links,
            profileURL: profileURL,
            isPublic: isPublic
        )
    }
}

// MARK: - 请求与缓存

/// 只在作者页出现时调用。缓存 30 分钟，避免来回切换作者页时反复请求 Steam。
actor SteamProfileService {
    static let shared = SteamProfileService()

    private struct CacheEntry {
        let profile: SteamProfileSummary
        let fetchedAt: Date
    }

    private let cacheLifetime: TimeInterval = 30 * 60
    private var cache: [UInt64: CacheEntry] = [:]

    /// 使用临时会话，不把公开资料 XML 写进 URLSession 的持久磁盘缓存；
    /// 只保留本服务自己的 30 分钟内存缓存。
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 8
        return URLSession(configuration: configuration)
    }()

    func profile(forSteamID steamID: UInt64) async -> SteamProfileSummary? {
        guard steamID != 0 else { return nil }

        if let entry = cache[steamID],
           Date().timeIntervalSince(entry.fetchedAt) < cacheLifetime {
            return entry.profile
        }

        guard let data = await fetch(steamID: steamID) else { return nil }
        guard let profile = SteamProfileSummary.parse(xmlData: data, steamID: steamID) else {
            return nil
        }

        if cache.count >= 80 {
            cache = cache.filter { Date().timeIntervalSince($0.value.fetchedAt) < cacheLifetime }
            if cache.count >= 80, let oldest = cache.min(by: { $0.value.fetchedAt < $1.value.fetchedAt }) {
                cache.removeValue(forKey: oldest.key)
            }
        }
        cache[steamID] = CacheEntry(profile: profile, fetchedAt: Date())
        return profile
    }

    private func fetch(steamID: UInt64) async -> Data? {
        guard let url = URL(string: "https://steamcommunity.com/profiles/\(steamID)/?xml=1") else {
            return nil
        }

        var request = URLRequest(url: url)
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/xml, text/xml;q=0.9, */*;q=0.1",
                         forHTTPHeaderField: "Accept")

        guard let (data, response) = try? await Self.session.data(for: request),
              !data.isEmpty else { return nil }
        if let http = response as? HTTPURLResponse,
           !(200..<300).contains(http.statusCode) {
            return nil
        }
        return data
    }

    private static var userAgent: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"
        return "MousePointer/\(version) (macOS; SteamProfile)"
    }
}
