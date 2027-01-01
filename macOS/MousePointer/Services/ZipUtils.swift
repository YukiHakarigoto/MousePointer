//
//  ZipUtils.swift
//  MousePointer
//
//  压缩包读写：解压用 ditto（能正确处理非 UTF-8 编码的中文文件名），
//  打包用系统 zip 的 store-only 模式（poi 文件要求不压缩）。
//

import Foundation
import os

nonisolated enum ZipUtils {
    /// 单次压缩/解压的最长等待时间，避免异常输入导致进程挂死
    private static let timeout: TimeInterval = 120

    /// 解压 zip 文件到目标目录（使用 ditto 以正确处理非 UTF-8 编码文件名）
    static func unzip(file zipURL: URL, to destination: URL) throws {
        try run(
            executable: "/usr/bin/ditto",
            arguments: ["-x", "-k", zipURL.path, destination.path],
            currentDirectory: nil,
            describe: "解压 \(zipURL.lastPathComponent)"
        )
    }

    /// 将文件夹打包为不压缩的 zip（含顶层目录名，用于主题文件夹 → 压缩包）
    static func store(folder: URL, to outputURL: URL) throws {
        try run(
            executable: "/usr/bin/zip",
            arguments: ["-r", "-0", "-y", outputURL.path, folder.lastPathComponent],
            currentDirectory: folder.deletingLastPathComponent(),
            describe: "打包 \(folder.lastPathComponent)"
        )
    }

    /// 将文件夹的内容打包为不压缩的 zip（不含顶层目录）
    /// 用于把编辑后的主题工作目录打包回原 zip/poi 文件，保持压缩包内直接是鼠标指针文件。
    /// 读取压缩包内单个条目的内容，不需要整包解压。
    /// 用于「只读一个 MousePointer.json」这种场景：19MB 的主题也能毫秒级拿到元数据。
    /// 条目不存在时返回 nil。
    static func readEntry(named entry: String, from archive: URL) throws -> Data? {
        // 在主线程上起 Process 会泵运行循环；若此时正处于 SwiftUI 布局，
        // 可能重入视图更新并触发 AttributeGraph 崩溃。
        // 这里显式投递到后台线程执行，并用信号量等待结果。
        //
        // 注意不能用 DispatchQueue.global().sync：dispatch_sync 可能直接在调用线程上
        // 执行 block（主线程仍然成立），会再次进入本函数导致无限递归。
        guard Thread.isMainThread else {
            return try readEntryDirect(named: entry, from: archive)
        }
        var outcome: Result<Data?, Error>!
        let semaphore = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async {
            outcome = Result { try readEntryDirect(named: entry, from: archive) }
            semaphore.signal()
        }
        semaphore.wait()
        return try outcome.get()
    }

    private static func readEntryDirect(named entry: String, from archive: URL) throws -> Data? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        process.arguments = ["-p", archive.path, entry]
        let output = Pipe()
        let errors = Pipe()
        process.standardOutput = output
        process.standardError = errors

        do {
            try process.run()
        } catch {
            throw ZipError.launchFailed("/usr/bin/unzip")
        }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }   // 条目不存在
        return data.isEmpty ? nil : data
    }

    static func storeContents(folder: URL, to outputURL: URL) throws {
        try run(
            executable: "/usr/bin/zip",
            arguments: ["-r", "-0", "-y", outputURL.path, "."],
            currentDirectory: folder,
            describe: "打包 \(folder.lastPathComponent) 内容"
        )
    }

    // MARK: - 内部

    /// 运行外部压缩工具：捕获 stderr、设置超时，失败时抛出带原因的 ZipError
    private static func run(
        executable: String,
        arguments: [String],
        currentDirectory: URL?,
        describe: String
    ) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.currentDirectoryURL = currentDirectory

        let errorPipe = Pipe()
        process.standardError = errorPipe
        process.standardOutput = Pipe()

        do {
            try process.run()
        } catch {
            AppLog.error(AppLog.zip, "无法启动 \(executable)", error: error)
            throw ZipError.launchFailed(executable)
        }

        // 边跑边读 stderr：既不阻塞子进程写管道，也不跨线程共享可变状态
        let stderrHandle = errorPipe.fileHandleForReading
        let collector = StderrCollector()
        stderrHandle.readabilityHandler = { handle in
            let chunk = handle.availableData
            if !chunk.isEmpty { collector.append(chunk) }
        }

        // 超时保护：超过 timeout 仍未结束则终止进程
        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        let timedOut = process.isRunning

        if timedOut {
            process.terminate()
            // 给 terminate 一点时间，仍未退出则强制结束
            let killDeadline = Date().addingTimeInterval(3)
            while process.isRunning && Date() < killDeadline {
                Thread.sleep(forTimeInterval: 0.05)
            }
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        }

        process.waitUntilExit()
        stderrHandle.readabilityHandler = nil
        try? stderrHandle.close()

        let message = collector.text

        guard !timedOut else {
            AppLog.error(AppLog.zip, "\(describe) 超时（\(Int(timeout)) 秒）")
            throw ZipError.timedOut(describe)
        }

        guard process.terminationStatus == 0 else {
            AppLog.error(AppLog.zip, "\(describe) 失败（退出码 \(process.terminationStatus)）: \(message)")
            throw ZipError.commandFailed(status: process.terminationStatus, message: message)
        }

        if !message.isEmpty {
            // zip 会把「已存在同名条目」等信息写到 stderr，退出码为 0 时仅记录
            AppLog.zip.debug("\(describe, privacy: .public): \(message, privacy: .public)")
        }
    }
}

/// 线程安全的 stderr 收集器
nonisolated private final class StderrCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()

    func append(_ chunk: Data) {
        lock.lock()
        defer { lock.unlock() }
        data.append(chunk)
    }

    var text: String {
        lock.lock()
        defer { lock.unlock() }
        return String(data: data, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }
}

nonisolated enum ZipError: LocalizedError {
    case launchFailed(String)
    case timedOut(String)
    case commandFailed(status: Int32, message: String)

    var errorDescription: String? {
        switch self {
        case .launchFailed(let tool):
            return LF("无法启动 %@", tool)
        case .timedOut(let action):
            return LF("%@超时，已中止", action)
        case .commandFailed(let status, let message):
            if message.isEmpty {
                return LF("操作失败（退出码: %lld）", Int64(status))
            }
            return LF("操作失败（退出码: %lld）：%@", Int64(status), message)
        }
    }
}
