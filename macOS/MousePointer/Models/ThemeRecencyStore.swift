//
//  ThemeRecencyStore.swift
//  MousePointer
//
//  记录主题最近应用时间，供库页「最近使用」排序使用。
//

import Foundation

nonisolated final class ThemeRecencyStore {
    static let shared = ThemeRecencyStore()

    private let key = "ThemeLastUsedDates"
    private let lock = NSLock()

    private func readAll() -> [String: Double] {
        (UserDefaults.standard.dictionary(forKey: key) as? [String: Double]) ?? [:]
    }

    /// 记录某主题刚被应用
    func markUsed(_ themeName: String) {
        lock.lock()
        defer { lock.unlock() }
        var all = readAll()
        all[themeName] = Date().timeIntervalSince1970
        UserDefaults.standard.set(all, forKey: key)
    }

    /// 最近使用时间；从未使用过返回 nil
    func lastUsed(_ themeName: String) -> Date? {
        lock.lock()
        defer { lock.unlock() }
        guard let timestamp = readAll()[themeName] else { return nil }
        return Date(timeIntervalSince1970: timestamp)
    }

    func allLastUsed() -> [String: Date] {
        lock.lock()
        defer { lock.unlock() }
        return readAll().mapValues { Date(timeIntervalSince1970: $0) }
    }

    /// 主题被删除/重命名时同步清理或迁移记录
    func rename(from oldName: String, to newName: String) {
        lock.lock()
        defer { lock.unlock() }
        var all = readAll()
        guard let value = all.removeValue(forKey: oldName) else { return }
        all[newName] = value
        UserDefaults.standard.set(all, forKey: key)
    }

    func remove(_ themeName: String) {
        lock.lock()
        defer { lock.unlock() }
        var all = readAll()
        guard all.removeValue(forKey: themeName) != nil else { return }
        UserDefaults.standard.set(all, forKey: key)
    }
}
