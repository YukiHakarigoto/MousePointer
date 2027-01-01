//
//  LocalizationTests.swift
//  MousePointerTests
//
//  多语言：语言列表、资源文件与关键文案。
//

import Testing
import Foundation
@testable import MousePointer

@Suite("多语言")
struct LocalizationTests {

    private static let targetLanguages: [String] = [
        "en", "zh-Hans", "zh-Hant", "es", "ar", "hi", "id", "pt",
        "fr", "ja", "ru", "de", "ko", "it", "nl",
    ]

    @Test("语言列表覆盖系统 + 15 种语言")
    func languageList() {
        #expect(AppLanguage.allCases.count == 16)
        for language in AppLanguage.allCases {
            #expect(!language.displayName.isEmpty)
        }
    }

    @Test("首版仅开放简体中文与英文，其他语言保留但隐藏")
    func selectableLanguages() {
        #expect(AppLanguage.selectableLanguages == [.zhHans, .en])
        #expect(AppLanguage.allCases.count == 16, "隐藏语言的枚举与翻译资源仍保留")
    }

    @Test("隐藏语言不会自动启用")
    func hiddenLanguageFallback() {
        #expect(AppLanguage.resolved(raw: "zh-Hans", systemIsChinese: false) == .zhHans)
        #expect(AppLanguage.resolved(raw: "en", systemIsChinese: true) == .en)
        #expect(AppLanguage.resolved(raw: AppLanguage.system.rawValue, systemIsChinese: true) == .zhHans)
        #expect(AppLanguage.resolved(raw: AppLanguage.system.rawValue, systemIsChinese: false) == .en)
        #expect(AppLanguage.resolved(raw: "ja", systemIsChinese: true) == .en)
        #expect(AppLanguage.resolved(raw: "zh-Hant", systemIsChinese: false) == .en)
        #expect(AppLanguage.resolved(raw: "", systemIsChinese: true) == .zhHans)
    }

    @Test("15 种语言的 Localizable.strings 都打包进了 App")
    func resourcesExist() {
        guard let resources = Bundle.main.resourceURL else {
            Issue.record("找不到 App 资源目录")
            return
        }
        for code in Self.targetLanguages {
            let url = resources.appendingPathComponent("\(code).lproj/Localizable.strings")
            #expect(FileManager.default.fileExists(atPath: url.path), "缺少 \(code).lproj")
        }
    }

    @Test("各语言的关键文案都已翻译")
    func keyStringsTranslated() throws {
        guard let resources = Bundle.main.resourceURL else {
            Issue.record("找不到 App 资源目录")
            return
        }
        let samples = ["设置", "取消", "检查更新", "语言", "自动检查更新"]
        for code in Self.targetLanguages {
            let url = resources.appendingPathComponent("\(code).lproj/Localizable.strings")
            let dictionary = try #require(NSDictionary(contentsOf: url) as? [String: String])
            for key in samples {
                let value = try #require(dictionary[key], "\(code) 缺少「\(key)」")
                #expect(!value.isEmpty)
            }
        }
    }

    @Test("中日韩与 RTL 语言代码正确")
    func languageCodes() {
        #expect(AppLanguage.zhHans.appleLanguageCode == "zh-Hans")
        #expect(AppLanguage.zhHant.appleLanguageCode == "zh-Hant")
        #expect(AppLanguage.ar.localeIdentifier == "ar")
        #expect(AppLanguage.system.appleLanguageCode == nil)
        #expect(AppLanguage.system.isChinese == (Locale.current.language.languageCode?.identifier == "zh"))
    }
}
