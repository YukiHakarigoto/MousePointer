//
//  LibraryAdditionalFoldersTests.swift
//  MousePointerTests
//
//  额外库文件夹：聚合、优先级与移除。
//

import Testing
import Foundation
@testable import MousePointer

@Suite("额外库文件夹")
struct LibraryAdditionalFoldersTests {

    private func makeSandbox() throws -> (root: URL, primary: URL) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("LibraryAdditionalFolders-\(UUID().uuidString)", isDirectory: true)
        let primary = root.appendingPathComponent("Primary", isDirectory: true)
        try FileManager.default.createDirectory(at: primary, withIntermediateDirectories: true)
        return (root, primary)
    }

    private func restoreDefaults(_ previous: [String]?) {
        if let previous {
            UserDefaults.standard.set(previous, forKey: CursorLibraryService.additionalThemesDirectoriesKey)
        } else {
            UserDefaults.standard.removeObject(forKey: CursorLibraryService.additionalThemesDirectoriesKey)
        }
    }

    @Test("额外文件夹的主题会和主库聚合，且不改变所在根")
    func aggregatesThemesFromAdditionalFolders() throws {
        let sandbox = try makeSandbox()
        defer { try? FileManager.default.removeItem(at: sandbox.root) }
        let previous = UserDefaults.standard.stringArray(forKey: CursorLibraryService.additionalThemesDirectoriesKey)
        defer { restoreDefaults(previous) }
        UserDefaults.standard.removeObject(forKey: CursorLibraryService.additionalThemesDirectoriesKey)

        let extra = sandbox.root.appendingPathComponent("Extra", isDirectory: true)
        try FileManager.default.createDirectory(at: extra.appendingPathComponent("ExtraTheme", isDirectory: true), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: sandbox.primary.appendingPathComponent("PrimaryTheme", isDirectory: true), withIntermediateDirectories: true)

        let service = CursorLibraryService(themesDirectoryOverride: sandbox.primary)
        try service.addAdditionalThemesDirectory(extra)

        let names = service.listThemes()
        #expect(names.contains("PrimaryTheme"))
        #expect(names.contains("ExtraTheme"))
        #expect(service.themeLocation(named: "ExtraTheme") == .user)
        #expect(service.themeURL(named: "ExtraTheme").standardizedFileURL
            == extra.appendingPathComponent("ExtraTheme").standardizedFileURL)

        service.removeAdditionalThemesDirectory(extra)
        #expect(!service.listThemes().contains("ExtraTheme"))
        #expect(service.listThemes().contains("PrimaryTheme"))
    }

    @Test("同名主题主库优先")
    func primaryWinsOnDuplicateName() throws {
        let sandbox = try makeSandbox()
        defer { try? FileManager.default.removeItem(at: sandbox.root) }
        let previous = UserDefaults.standard.stringArray(forKey: CursorLibraryService.additionalThemesDirectoriesKey)
        defer { restoreDefaults(previous) }
        UserDefaults.standard.removeObject(forKey: CursorLibraryService.additionalThemesDirectoriesKey)

        let extra = sandbox.root.appendingPathComponent("Extra", isDirectory: true)
        try FileManager.default.createDirectory(at: extra.appendingPathComponent("Same", isDirectory: true), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: sandbox.primary.appendingPathComponent("Same", isDirectory: true), withIntermediateDirectories: true)

        let service = CursorLibraryService(themesDirectoryOverride: sandbox.primary)
        try service.addAdditionalThemesDirectory(extra)

        #expect(service.themeURL(named: "Same").standardizedFileURL
            == sandbox.primary.appendingPathComponent("Same").standardizedFileURL)
        #expect(service.listThemes().filter { $0 == "Same" }.count == 1)
    }

    @Test("不能重复添加同一个文件夹")
    func rejectsDuplicateAdditionalFolder() throws {
        let sandbox = try makeSandbox()
        defer { try? FileManager.default.removeItem(at: sandbox.root) }
        let previous = UserDefaults.standard.stringArray(forKey: CursorLibraryService.additionalThemesDirectoriesKey)
        defer { restoreDefaults(previous) }
        UserDefaults.standard.removeObject(forKey: CursorLibraryService.additionalThemesDirectoriesKey)

        let extra = sandbox.root.appendingPathComponent("Extra", isDirectory: true)
        try FileManager.default.createDirectory(at: extra, withIntermediateDirectories: true)
        let service = CursorLibraryService(themesDirectoryOverride: sandbox.primary)
        try service.addAdditionalThemesDirectory(extra)
        try service.addAdditionalThemesDirectory(extra)
        #expect(service.additionalThemesDirectories.count == 1)
    }
}
