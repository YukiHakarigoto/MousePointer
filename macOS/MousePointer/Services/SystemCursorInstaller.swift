//
//  SystemCursorInstaller.swift
//  MousePointer
//
//  把主题里的鼠标指针文件应用到 macOS 系统鼠标指针。
//
//  系统鼠标指针由窗口服务器管理，公开 API 无法替换，只能调用它提供的 C 接口：
//  先按名称注册图像，再按系统鼠标指针 ID 激活。下面这些接口来自本机系统框架的导出符号
//  （CoreGraphics / AppKit），调用方式与参数含义由本机实验标定。
//
//  实测结论（维护时请保持）：
//  1. 动画鼠标指针要传「整张纵向精灵图 + 帧数」，由系统自己切帧；
//     传逐帧 CGImage 数组会被上下拉伸。
//  2. 注册后必须按系统鼠标指针 ID 再激活一次，否则不生效。
//  3. 帧数上限 24；动画的帧时长必须大于 0，否则画面不前进。
//  4. Arrow 与 IBeam 系列需要关闭 Dock 的鼠标指针覆盖，否则在 Dock 上会退回系统鼠标指针。
//  5. 应用前把原始鼠标指针以备份名称重新注册一份，恢复时写回；
//     没有备份的系统鼠标指针则直接按 ID 重置回系统定义鼠标指针。
//

import Foundation
import os
import AppKit
import CoreGraphics

// MARK: - 系统鼠标指针接口

@_silgen_name("CGSMainConnectionID")
nonisolated func CGSMainConnectionID() -> Int32

/// 按名称注册鼠标指针图像。
/// - setGlobally: 注册到全局（而不是只作用于当前连接）
/// - instantly: 注册后立即替换屏幕上正在显示的鼠标指针
/// - cursorSize / hotspot: 以点为单位；hotspot 是热点在鼠标指针图内的坐标
/// - frameCount / frameDuration: 帧数与单帧时长（秒）；图像数组传整张精灵图
@_silgen_name("CGSRegisterCursorWithImages")
nonisolated func CGSRegisterCursorWithImages(
    _ cid: Int32,
    _ cursorName: UnsafePointer<CChar>,
    _ setGlobally: Bool,
    _ instantly: Bool,
    _ cursorSize: CGSize,
    _ hotspot: CGPoint,
    _ frameCount: UInt,
    _ frameDuration: CGFloat,
    _ imageArray: CFArray,
    _ seed: UnsafeMutablePointer<Int32>
) -> CGError

/// 移除按名称注册过的鼠标指针
@_silgen_name("CGSRemoveRegisteredCursor")
nonisolated func CGSRemoveRegisteredCursor(
    _ cid: Int32,
    _ cursorName: UnsafePointer<CChar>,
    _ unknownFlag: Bool
) -> CGError

/// 清除所有自定义注册的系统鼠标指针（按数字 ID 那套）
@_silgen_name("CoreCursorUnregisterAll")
nonisolated func CoreCursorUnregisterAll(_ cid: Int32) -> CGError

/// 把某个数字 ID 的系统鼠标指针重置为系统默认
@_silgen_name("CoreCursorSet")
nonisolated func CoreCursorSet(_ cid: Int32, _ cursorID: Int32) -> CGError

/// 查询按名称注册的鼠标指针数据大小（返回非 0 即表示已注册）
@_silgen_name("CGSGetRegisteredCursorDataSize")
nonisolated func CGSGetRegisteredCursorDataSize(
    _ cid: Int32,
    _ cursorName: UnsafePointer<CChar>,
    _ size: UnsafeMutablePointer<Int>
) -> CGError

/// 读取按名称注册的鼠标指针图像（com.apple.coregraphics.* 这类命名鼠标指针）
@_silgen_name("CGSCopyRegisteredCursorImages")
nonisolated func CGSCopyRegisteredCursorImages(
    _ cid: Int32,
    _ cursorName: UnsafePointer<CChar>,
    _ imageSize: UnsafeMutablePointer<CGSize>,
    _ hotSpot: UnsafeMutablePointer<CGPoint>,
    _ frameCount: UnsafeMutablePointer<Int>,
    _ frameDuration: UnsafeMutablePointer<CGFloat>,
    _ imageArray: UnsafeMutablePointer<CFArray?>
) -> CGError

/// 读取数字 ID 对应的系统鼠标指针图像（com.apple.cursor.N 这类）
@_silgen_name("CoreCursorCopyImages")
nonisolated func CoreCursorCopyImages(
    _ cid: Int32,
    _ cursorID: Int32,
    _ imageArray: UnsafeMutablePointer<CFArray?>,
    _ imageSize: UnsafeMutablePointer<CGSize>,
    _ hotSpot: UnsafeMutablePointer<CGPoint>,
    _ frameCount: UnsafeMutablePointer<Int>,
    _ frameDuration: UnsafeMutablePointer<CGFloat>
) -> CGError

/// 数字 ID → 鼠标指针名称（不存在的 ID 返回空）
@_silgen_name("CGSCursorNameForSystemCursor")
nonisolated func CGSCursorNameForSystemCursor(_ cursorID: Int32) -> UnsafeMutablePointer<CChar>?

/// 关闭/开启 Dock 对鼠标指针的自绘覆盖
@_silgen_name("CGSSetDockCursorOverride")
nonisolated func CGSSetDockCursorOverride(_ cid: Int32, _ flag: Bool) -> Void

/// 按数字 ID 激活系统鼠标指针
@_silgen_name("CGSSetSystemDefinedCursor")
nonisolated func CGSSetSystemDefinedCursor(_ cid: Int32, _ cursorID: Int32) -> CGError

/// 读取系统鼠标指针缩放比例（1.0 对应 32×32 pt）
@_silgen_name("CGSGetCursorScale")
nonisolated func CGSGetCursorScale(_ cid: Int32, _ scale: UnsafeMutablePointer<Float>) -> CGError

/// 设置系统鼠标指针缩放比例
@_silgen_name("CGSSetCursorScale")
nonisolated func CGSSetCursorScale(_ cid: Int32, _ scale: Float) -> CGError

// MARK: - 通知

nonisolated extension Notification.Name {
    /// 应用/恢复主题后发出，供界面刷新「已应用」标记
    static let appliedThemeDidChange = Notification.Name("MousePointerAppliedThemeDidChange")
}

// MARK: - 系统鼠标指针应用器

nonisolated class SystemCursorInstaller {

    /// 串行队列：应用/恢复/重置都会改系统鼠标指针，必须排队执行。
    static let operationQueue = DispatchQueue(label: "com.mousepointer.SystemCursorInstaller",
                                              qos: .userInitiated)

    private static let appliedThemeKey = "AppliedThemeName"
    private static let originalScaleKey = "OriginalCursorScale"
    static let userScaleKey = "UserCursorScale"
    /// 大小来源（0 = 跟随系统，1 = 由 App 控制），与真正的缩放值分开存。
    static let controlModeKey = "CursorSizeControlMode"

    /// 备份鼠标指针的名称前缀：原始鼠标指针以这个名字再注册一份
    private static let backupPrefix = "com.mousepointer.backup."

    /// 系统注册鼠标指针 ID 的探测范围。
    /// 这些 ID 集中在较小范围；越界调用只会返回错误，不会崩溃。
    /// 恢复时逐个重置，确保没有被主题覆盖过的 ID 也能回到系统默认。
    private static let registeredCursorIDRange: Range<Int32> = 0..<45

    /// 主题里的鼠标指针全部可能涉及的标识符（去重后）
    private static var managedIdentifiers: [String] {
        var seen = Set<String>()
        var result: [String] = []
        for identifiers in CURSOR_NAME_MAPPING.values {
            for identifier in identifiers where seen.insert(identifier).inserted {
                result.append(identifier)
            }
        }
        return result
    }

    /// 系统鼠标指针名称 → 数字 ID，用于注册后激活
    private static let systemCursorIDs: [String: Int32] = SystemCursorCatalog.nameToID()

    /// 当前已应用的主题名；变化时发通知
    static var appliedThemeName: String? {
        get { UserDefaults.standard.string(forKey: appliedThemeKey) }
        set {
            let old = UserDefaults.standard.string(forKey: appliedThemeKey)
            guard old != newValue else { return }
            if let newValue {
                UserDefaults.standard.set(newValue, forKey: appliedThemeKey)
            } else {
                UserDefaults.standard.removeObject(forKey: appliedThemeKey)
            }
            NotificationCenter.default.post(name: .appliedThemeDidChange, object: nil)
        }
    }

    // MARK: - 公开入口

    /// 应用主题（同步，内部串行执行）
    @discardableResult
    static func applyTheme(named themeName: String) -> (success: Int, failure: Int, unmapped: [String]) {
        operationQueue.sync { applyThemeOnQueue(themeName: themeName) }
    }

    /// 应用主题（异步，不占用主线程）
    @discardableResult
    static func applyThemeAsync(named themeName: String) async -> (success: Int, failure: Int, unmapped: [String]) {
        await withCheckedContinuation { continuation in
            operationQueue.async {
                continuation.resume(returning: applyThemeOnQueue(themeName: themeName))
            }
        }
    }

    /// 恢复系统默认鼠标指针（有备份就用备份写回）
    static func restoreAllCursors() {
        operationQueue.sync { restoreOnQueue() }
    }

    static func restoreAllCursorsAsync() async {
        await withCheckedContinuation { continuation in
            operationQueue.async {
                restoreOnQueue()
                continuation.resume()
            }
        }
    }

    /// 无条件重置：不写回备份，直接清掉自定义注册
    static func resetAllCursors() {
        operationQueue.sync { resetOnQueue() }
    }

    static func resetAllCursorsAsync() async {
        await withCheckedContinuation { continuation in
            operationQueue.async {
                resetOnQueue()
                continuation.resume()
            }
        }
    }

    // MARK: - 应用流程（须在 operationQueue 内）

    private static func applyThemeOnQueue(themeName: String) -> (success: Int, failure: Int, unmapped: [String]) {
        // 统一从主题读取状态：v2 读 MousePointer/ 数据源，旧格式读根目录 CUR/ANI。
        // 之前这里只扫根目录的 .cur/.ani，v2 主题会读到 0 个状态，表现为"无法应用"。
        let all = CursorLibraryService.shared.loadThemeCursors(named: themeName)
        let cursors = primaryStates(all)
        guard cursors.contains(where: { !macIdentifiers(for: baseCursorTypeName($0.id)).isEmpty }) else {
            return (0, 0, cursors.map(\.id))
        }

        // 顺序很重要：先备份原始鼠标指针（仅首次），再清掉现有自定义注册，最后应用新主题
        backupIfNeededOnQueue()
        clearCustomCursorsOnQueue()
        rememberOriginalScaleIfNeeded()

        var successCount = 0
        var failureCount = 0
        var unmapped: [String] = []

        for item in cursors {
            let typeName = baseCursorTypeName(item.id)
            let identifiers = macIdentifiers(for: typeName)
            guard !identifiers.isEmpty else {
                unmapped.append(typeName)
                continue
            }

            do {
                let parsed = try registrationCursor(from: item)
                let placement = placement(for: parsed)
                let duration = frameDuration(of: parsed)

                for identifier in identifiers {
                    apply(parsed: parsed,
                          identifier: identifier,
                          placement: placement,
                          frameDuration: duration,
                          successCount: &successCount,
                          failureCount: &failureCount)
                }
            } catch {
                failureCount += 1
                AppLog.error(AppLog.cursor, "准备鼠标指针失败 \(item.id)", error: error)
            }
        }

        applyCursorScale(currentUserScale())
        if successCount > 0 {
            appliedThemeName = themeName
            ThemeRecencyStore.shared.markUsed(themeName)
        }
        return (successCount, failureCount, unmapped)
    }

    /// 同一角色只注册一次。备选状态如 Normal 2 不能覆盖 Normal。
    static func primaryStates(_ items: [CursorDisplayItem]) -> [CursorDisplayItem] {
        let ids = Set(items.map(\.id))
        var used = Set<String>()
        return items.filter { item in
            let base = baseCursorTypeName(item.id)
            if base != item.id && ids.contains(base) { return false }
            return used.insert(base).inserted
        }
    }

    /// CGS 注册允许的最大帧数（实测 24，超过注册失败）
    static let maxRegistrationFrames = 24

    /// 把状态模型转成注册用的 ParsedCursor（帧数超过 CGS 上限时等距抽帧）
    static func registrationCursor(from item: CursorDisplayItem) throws -> ParsedCursor {
        let frames = sampledFrames(item.frames, limit: maxRegistrationFrames)
        guard !frames.isEmpty else { throw PoiV2Error.emptyFrames }
        // 系统只接收统一帧间隔，抽帧后仍须保持原来的循环时长。
        let total = item.editingDelays.reduce(0, +)
        let duration = total / Double(frames.count)
        let sheet = try PoiV2ImageCodec.makeVerticalSheet(frames: frames)
        let pixelSize = PoiV2ImageCodec.pixelSize(of: frames[0])
        return ParsedCursor(
            name: baseCursorTypeName(item.id),
            image: sheet.image,
            frameCount: frames.count,
            cursorSize: "\(Int(pixelSize.width))x\(Int(pixelSize.height))",
            hotspotX: item.hotspotX,
            hotspotY: item.hotspotY,
            fileType: frames.count > 1 ? "ANI" : "CUR",
            frameDurationMs: duration,
            fps: duration > 0 ? 1000 / duration : item.fps
        )
    }

    /// 超过上限时等距抽帧：保留首帧，尽量均匀覆盖整个动画
    static func sampledFrames(_ frames: [NSImage], limit: Int) -> [NSImage] {
        guard limit > 0, frames.count > limit else { return frames }
        if limit == 1 { return [frames[0]] }
        var result: [NSImage] = []
        result.reserveCapacity(limit)
        for index in 0..<limit {
            let source = Int((Double(index) * Double(frames.count - 1) / Double(limit - 1)).rounded())
            result.append(frames[min(max(source, 0), frames.count - 1)])
        }
        return result
    }

    private static func parseCursorFile(_ url: URL, typeName: String) throws -> ParsedCursor {
        let data = try Data(contentsOf: url)
        if url.pathExtension.lowercased() == "ani" {
            return try parseAniData(data, url: url, name: typeName)
        }
        return try parseCurData(data, url: url, name: typeName)
    }

    private static func frameDuration(of parsed: ParsedCursor) -> CGFloat {
        if let milliseconds = parsed.frameDurationMs, milliseconds > 0 {
            return CGFloat(milliseconds) / 1000.0
        }
        if let fps = parsed.fps, fps > 0 {
            return 1.0 / CGFloat(fps)
        }
        return 0
    }

    /// 统一按 32×32 注册（系统鼠标指针的标准尺寸），热点按比例缩放后夹在范围内
    private static func placement(for parsed: ParsedCursor) -> (size: CGSize, hotspot: CGPoint) {
        let size = CGSize(width: 32, height: 32)
        let sourceWidth = CGFloat(parsed.cursorSize.components(separatedBy: "x").first
            .flatMap { Int($0) } ?? 32)
        let ratio = size.width / max(sourceWidth, 1)
        let hotspot = CGPoint(
            x: min(max(round(CGFloat(parsed.hotspotX) * ratio), 0), size.width - 1),
            y: min(max(round(CGFloat(parsed.hotspotY) * ratio), 0), size.height - 1)
        )
        return (size, hotspot)
    }

    /// 把解析好的鼠标指针注册到某个标识符并激活
    private static func apply(parsed: ParsedCursor,
                              identifier: String,
                              placement: (size: CGSize, hotspot: CGPoint),
                              frameDuration: CGFloat,
                              successCount: inout Int,
                              failureCount: inout Int) {
        let cid = CGSMainConnectionID()

        // 先移除同名旧注册，避免上一个主题的图像残留
        _ = identifier.withCString { CGSRemoveRegisteredCursor(cid, $0, false) }

        guard let image = standaloneImage(from: parsed.image) else {
            failureCount += 1
            return
        }

        let registered = registerCursor(cid: cid,
                                        identifier: identifier,
                                        image: image,
                                        size: placement.size,
                                        hotspot: placement.hotspot,
                                        frameCount: parsed.frameCount,
                                        frameDuration: frameDuration)
        guard registered else {
            failureCount += 1
            return
        }

        // Dock 会用自己的鼠标指针覆盖 Arrow / IBeam，关掉才能在这些位置看到自定义鼠标指针
        if identifier == "com.apple.coregraphics.Arrow"
            || identifier.hasPrefix("com.apple.coregraphics.IBeam") {
            CGSSetDockCursorOverride(cid, false)
        }

        activate(cid: cid, identifier: identifier)
        successCount += 1
    }

    // MARK: - 备份

    private static func backupIfNeededOnQueue() {
        let cid = CGSMainConnectionID()

        // 已经有备份就不重复备份，避免把「上一套自定义鼠标指针」当成原始鼠标指针存下来
        let probe = backupPrefix + "com.apple.coregraphics.Arrow"
        if isRegistered(cid: cid, identifier: probe) {
            AppLog.cursor.debug("备份已存在，跳过")
            return
        }

        for identifier in managedIdentifiers {
            backup(identifier: identifier, cid: cid)
        }
        AppLog.cursor.info("已备份系统鼠标指针")
    }

    private static func backup(identifier: String, cid: Int32) {
        guard isRegistered(cid: cid, identifier: identifier),
              let cursorData = readCursorData(identifier: identifier, cid: cid) else {
            return
        }
        let backupIdentifier = backupPrefix + identifier
        _ = backupIdentifier.withCString { CGSRemoveRegisteredCursor(cid, $0, false) }

        let frameCount = clampFrameCount(cursorData.frameCount)
        if writeRegistration(cid: cid,
                             identifier: backupIdentifier,
                             images: cursorData.images,
                             size: cursorData.size,
                             hotspot: cursorData.hotspot,
                             frameCount: frameCount,
                             frameDuration: cursorData.frameDuration) {
            AppLog.cursor.debug("已备份 \(identifier, privacy: .public)")
            return
        }

        // 原始数据注册不回去时，退化成单帧居中热点，至少保证能还原一个可用的鼠标指针
        guard let first = cursorData.images.first else {
            AppLog.error(AppLog.cursor, "备份失败 \(identifier)：无可用图像")
            return
        }
        let fallbackSize = CGSize(width: 32, height: 32)
        let fallbackHotspot = CGPoint(x: fallbackSize.width / 2, y: fallbackSize.height / 2)
        if writeRegistration(cid: cid,
                             identifier: backupIdentifier,
                             images: [first],
                             size: fallbackSize,
                             hotspot: fallbackHotspot,
                             frameCount: 1,
                             frameDuration: 0) {
            AppLog.cursor.debug("已降级备份 \(identifier, privacy: .public)")
        } else {
            AppLog.error(AppLog.cursor, "备份失败 \(identifier)")
        }
    }

    // MARK: - 恢复 / 重置

    private static func restoreOnQueue() {
        let cid = CGSMainConnectionID()

        for identifier in managedIdentifiers {
            let backupIdentifier = backupPrefix + identifier
            let hasBackup = isRegistered(cid: cid, identifier: backupIdentifier)

            // 先移除当前主题注册的鼠标指针，再决定是写回备份还是回退到系统鼠标指针
            _ = identifier.withCString { CGSRemoveRegisteredCursor(cid, $0, false) }

            guard hasBackup else {
                if let systemID = systemCursorIDs[identifier] {
                    _ = CGSSetSystemDefinedCursor(cid, systemID)
                }
                continue
            }

            guard let data = readCursorData(identifier: backupIdentifier, cid: cid) else {
                AppLog.error(AppLog.cursor, "无法读取备份 \(backupIdentifier)")
                _ = backupIdentifier.withCString { CGSRemoveRegisteredCursor(cid, $0, false) }
                continue
            }

            let restored = writeRegistration(cid: cid,
                                             identifier: identifier,
                                             images: data.images,
                                             size: data.size,
                                             hotspot: data.hotspot,
                                             frameCount: clampFrameCount(data.frameCount),
                                             frameDuration: data.frameDuration)
            if restored {
                if let systemID = systemCursorIDs[identifier] {
                    _ = CGSSetSystemDefinedCursor(cid, systemID)
                }
                _ = backupIdentifier.withCString { CGSRemoveRegisteredCursor(cid, $0, false) }
            } else {
                AppLog.error(AppLog.cursor, "恢复失败 \(identifier)")
            }
        }

        resetRegisteredCursors(cid: cid)
        restoreOriginalScale()
        reapplyUserScaleIfNeeded()
        appliedThemeName = nil
        AppLog.cursor.info("已恢复系统默认鼠标指针")
    }

    private static func resetOnQueue() {
        clearCustomCursorsOnQueue()

        // 无条件重置：备份也一并清掉
        let cid = CGSMainConnectionID()
        for identifier in managedIdentifiers {
            _ = (backupPrefix + identifier).withCString { CGSRemoveRegisteredCursor(cid, $0, false) }
        }

        restoreOriginalScale()
        reapplyUserScaleIfNeeded()
        AppLog.cursor.info("已重置系统鼠标指针")
    }

    /// 移除当前所有自定义注册，但**不碰备份**
    private static func clearCustomCursorsOnQueue() {
        let cid = CGSMainConnectionID()
        for identifier in managedIdentifiers {
            _ = identifier.withCString { CGSRemoveRegisteredCursor(cid, $0, false) }
        }
        resetRegisteredCursors(cid: cid)
        appliedThemeName = nil
    }

    /// 把数字 ID 那套系统鼠标指针全部恢复成系统定义版本
    private static func resetRegisteredCursors(cid: Int32) {
        guard CoreCursorUnregisterAll(cid) == .success else { return }
        for cursorID in registeredCursorIDRange {
            _ = CoreCursorSet(cid, cursorID)
        }
    }

    // MARK: - 鼠标指针大小

    /// 1.0 对应系统默认的 32×32 pt
    static let defaultCursorScale: Double = 1.0
    static let cursorScaleRange: ClosedRange<Double> = 1.0...4.0
    static let cursorScaleStep: Double = 0.5

    static var hasStoredUserScale: Bool {
        UserDefaults.standard.object(forKey: userScaleKey) != nil
    }

    /// 用户在设置里选定的大小；没选过时读系统当前值
    static func currentUserScale() -> Double {
        if let stored = UserDefaults.standard.object(forKey: userScaleKey) as? Double, stored > 0 {
            return stored
        }
        var scale: Float = Float(defaultCursorScale)
        if CGSGetCursorScale(CGSMainConnectionID(), &scale) == .success, scale > 0 {
            return Double(scale)
        }
        return defaultCursorScale
    }

    /// 应用鼠标指针大小设置（供外部读取当前值）
    static func currentUserCursorScale() -> Double {
        currentUserScale()
    }

    static func setUserCursorScale(_ scale: Double) {
        let clamped = min(max(scale, cursorScaleRange.lowerBound), cursorScaleRange.upperBound)
        // 第一次由 App 接管大小前，先记住系统原本的缩放值。
        rememberOriginalScaleIfNeeded()
        UserDefaults.standard.set(clamped, forKey: userScaleKey)
        operationQueue.async { applyCursorScale(clamped) }
    }

    /// 回到系统默认大小
    static func resetCursorScaleToSystem() {
        UserDefaults.standard.removeObject(forKey: userScaleKey)
        operationQueue.async { restoreOriginalScale() }
    }

    /// 启动时把用户选定的大小重新应用一次
    static func reapplyUserCursorScaleIfNeeded() {
        operationQueue.async { reapplyUserScaleIfNeeded() }
    }

    private static func applyCursorScale(_ scale: Double) {
        _ = CGSSetCursorScale(CGSMainConnectionID(), Float(scale))
    }

    /// 读取系统辅助功能里的鼠标指针大小偏好（1.0 为正常）。
    /// 有该值时它比 CGS 当前值更可靠：CGS 可能已经被本 App 覆盖。
    private static func systemPreferenceScale() -> Double? {
        guard let domain = UserDefaults.standard.persistentDomain(forName: "com.apple.universalaccess"),
              let raw = domain["mouseDriverCursorSize"] as? NSNumber else { return nil }
        let value = raw.doubleValue
        guard value >= cursorScaleRange.lowerBound, value <= cursorScaleRange.upperBound else { return nil }
        return value
    }

    private static func rememberOriginalScaleIfNeeded() {
        guard UserDefaults.standard.object(forKey: originalScaleKey) == nil else { return }
        if let systemScale = systemPreferenceScale() {
            UserDefaults.standard.set(systemScale, forKey: originalScaleKey)
            AppLog.cursor.info("已记录系统偏好鼠标指针缩放 \(systemScale, privacy: .public)")
            return
        }
        var scale: Float = Float(defaultCursorScale)
        if CGSGetCursorScale(CGSMainConnectionID(), &scale) == .success {
            UserDefaults.standard.set(Double(scale), forKey: originalScaleKey)
            AppLog.cursor.info("已记录原始鼠标指针缩放 \(Double(scale), privacy: .public)")
        }
    }

    private static func restoreOriginalScale() {
        guard let original = UserDefaults.standard.object(forKey: originalScaleKey) as? Double else {
            return
        }
        applyCursorScale(original)
        UserDefaults.standard.removeObject(forKey: originalScaleKey)
        AppLog.cursor.info("已恢复原始鼠标指针缩放 \(original, privacy: .public)")
    }

    private static func reapplyUserScaleIfNeeded() {
        guard UserDefaults.standard.object(forKey: userScaleKey) != nil else { return }
        applyCursorScale(currentUserScale())
    }

    // MARK: - 注册与读取

    private static func isRegistered(cid: Int32, identifier: String) -> Bool {
        var size = 0
        let error = identifier.withCString { CGSGetRegisteredCursorDataSize(cid, $0, &size) }
        return error == .success && size > 0
    }

    private struct CursorData {
        let images: [CGImage]
        let size: CGSize
        let hotspot: CGPoint
        let frameCount: Int
        let frameDuration: CGFloat
    }

    private static func readCursorData(identifier: String, cid: Int32) -> CursorData? {
        var size = CGSize.zero
        var hotspot = CGPoint.zero
        var frameCount = 0
        var frameDuration: CGFloat = 0
        var images: CFArray?

        let error: CGError
        if identifier.hasPrefix("com.apple.cursor."),
           let cursorID = Int32(identifier.dropFirst("com.apple.cursor.".count)) {
            error = CoreCursorCopyImages(cid, cursorID, &images, &size, &hotspot,
                                         &frameCount, &frameDuration)
        } else {
            error = identifier.withCString { name in
                CGSCopyRegisteredCursorImages(cid, name, &size, &hotspot,
                                              &frameCount, &frameDuration, &images)
            }
        }

        guard error == .success,
              let source = images as? [CGImage],
              !source.isEmpty else { return nil }

        // 拷贝一份独立的图像，避免后续释放时与系统共享的数据纠缠
        let copied = source.compactMap { deepCopy($0) }
        guard !copied.isEmpty else { return nil }
        return CursorData(images: copied, size: size, hotspot: hotspot,
                          frameCount: frameCount, frameDuration: frameDuration)
    }

    /// 注册（不激活）。动画必须传整张精灵图与帧数，见文件头说明。
    private static func writeRegistration(cid: Int32,
                                          identifier: String,
                                          images: [CGImage],
                                          size: CGSize,
                                          hotspot: CGPoint,
                                          frameCount: Int,
                                          frameDuration: CGFloat) -> Bool {
        var duration = frameDuration
        if frameCount > 1 && duration <= 0 {
            // 帧时长为 0 时动画不前进，给一个最小值
            duration = 0.01
        }
        var seed: Int32 = 0
        let error = identifier.withCString { name in
            CGSRegisterCursorWithImages(cid, name, true, true, size, hotspot,
                                        UInt(frameCount), duration,
                                        images as CFArray, &seed)
        }
        if error != .success {
            AppLog.error(AppLog.cursor, "注册鼠标指针失败 \(identifier)：error=\(error.rawValue)")
        }
        return error == .success
    }

    private static func registerCursor(cid: Int32,
                                       identifier: String,
                                       image: CGImage,
                                       size: CGSize,
                                       hotspot: CGPoint,
                                       frameCount: Int,
                                       frameDuration: CGFloat) -> Bool {
        let frames = clampFrameCount(frameCount)
        guard frames == max(frameCount, 1) else {
            AppLog.error(AppLog.cursor, "帧数 \(frameCount) 超出范围 [1...24]（\(identifier)）")
            return false
        }
        return writeRegistration(cid: cid,
                                 identifier: identifier,
                                 images: [image],
                                 size: size,
                                 hotspot: hotspot,
                                 frameCount: frames,
                                 frameDuration: frameDuration)
    }

    private static func clampFrameCount(_ count: Int) -> Int {
        min(max(count, 1), 24)
    }

    private static func activate(cid: Int32, identifier: String) {
        guard let systemID = systemCursorIDs[identifier] else { return }
        _ = CGSSetSystemDefinedCursor(cid, systemID)
    }

    // MARK: - 图像工具

    /// 生成独立 CGImage：走一次位图重编码，彻底脱离原 NSImage 的共享数据
    private static func standaloneImage(from image: NSImage) -> CGImage? {
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return nil
        }
        return deepCopy(cgImage)
    }

    private static func deepCopy(_ image: CGImage) -> CGImage? {
        let rep = NSBitmapImageRep(cgImage: image)
        guard let data = rep.representation(using: .png, properties: [:]),
              let copy = NSBitmapImageRep(data: data) else { return nil }
        return copy.cgImage
    }
}
