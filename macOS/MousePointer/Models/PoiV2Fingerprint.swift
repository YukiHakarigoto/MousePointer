//
//  PoiV2Fingerprint.swift
//  MousePointer
//
//  跨平台内容/派生指纹 v1。规范见 Shared/Format/Fingerprints-v1.md。
//

import Foundation
import CryptoKit

nonisolated extension PoiV2Store {
    /// 语义化内容指纹：只看 MousePointer/ 中的状态元数据与精灵图字节。
    static func contentFingerprint(folder: URL) throws -> String {
        var bytes = Data("MousePointer content fingerprint v1".utf8)
        bytes.append(0)
        let dataDir = PoiV2Paths.dataDirectory(in: folder)
        let files = stateMetadataFiles(folder: folder).sorted {
            $0.lastPathComponent.utf8.lexicographicallyPrecedes($1.lastPathComponent.utf8)
        }
        for url in files {
            let meta = try readMetadata(at: url)
            fpAppendString(&bytes, url.lastPathComponent)
            fpAppendInt32(&bytes, meta.schemaVersion)
            fpAppendString(&bytes, meta.state)
            fpAppendInt32(&bytes, meta.spriteSheets.count)
            for sheet in meta.spriteSheets {
                fpAppendString(&bytes, sheet.file)
                fpAppendString(&bytes, sheet.layout.rawValue)
                fpAppendInt32(&bytes, sheet.rows)
                fpAppendInt32(&bytes, sheet.columns)
            }
            fpAppendInt32(&bytes, meta.canvas.width)
            fpAppendInt32(&bytes, meta.canvas.height)
            fpAppendInt32(&bytes, meta.frameWidth)
            fpAppendInt32(&bytes, meta.frameHeight)
            fpAppendInt32(&bytes, meta.frameCount)
            fpAppendInt32(&bytes, meta.frameDelaysMs.count)
            for delay in meta.frameDelaysMs { fpAppendDouble(&bytes, delay) }
            fpAppendInt32(&bytes, meta.hotspot.x)
            fpAppendInt32(&bytes, meta.hotspot.y)
            if let source = meta.source {
                fpAppendBool(&bytes, true)
                fpAppendString(&bytes, source.file ?? "")
                fpAppendString(&bytes, source.format ?? "")
            } else {
                fpAppendBool(&bytes, false)
            }
            fpAppendInt32(&bytes, meta.spriteSheets.count)
            for sheet in meta.spriteSheets {
                fpAppendString(&bytes, sheet.file)
                let sheetURL = dataDir.appendingPathComponent(sheet.file)
                let sheetData = (try? Data(contentsOf: sheetURL)) ?? Data()
                fpAppendInt64(&bytes, sheetData.count)
                bytes.append(sheetData)
            }
        }
        return fpSha256Hex(bytes)
    }

    /// 派生指纹：内容 + 共享推导规范版本 + 线上预览图相关项目字段。
    /// 不含时间、实现版本、说明模板 revision、平台/路径信息。
    static func derivationHash(folder: URL) throws -> String {
        var bytes = Data("MousePointer derived fingerprint v1".utf8)
        bytes.append(0)
        bytes.append(contentsOf: try contentFingerprint(folder: folder).utf8)
        fpAppendInt32(&bytes, PoiV2.derivationSpecVersion)
        let project: ThemeProject? = try? {
            let data = try Data(contentsOf: PoiV2Paths.projectFile(in: folder))
            return ThemeProject.decode(from: data)
        }()
        if let background = project?.posterBackground {
            fpAppendBool(&bytes, true)
            fpAppendBool(&bytes, background.automatic)
            fpAppendDouble(&bytes, background.hue)
            fpAppendDouble(&bytes, background.saturation)
            fpAppendDouble(&bytes, background.lightness)
        } else {
            fpAppendBool(&bytes, false)
        }
        let coverFile = project?.workshop?.customPosterFile ?? ""
        if ThemeContentStore.isValidStateName(coverFile) {
            fpAppendBool(&bytes, true)
            fpAppendString(&bytes, coverFile)
            let coverData = (try? Data(contentsOf: folder.appendingPathComponent(coverFile))) ?? Data()
            fpAppendInt64(&bytes, coverData.count)
            bytes.append(coverData)
        } else {
            fpAppendBool(&bytes, false)
        }
        return fpSha256Hex(bytes)
    }

    // MARK: 内部编码

    private static func fpAppendInt32(_ data: inout Data, _ value: Int) {
        var big = UInt32(truncatingIfNeeded: value).bigEndian
        withUnsafeBytes(of: &big) { data.append(contentsOf: $0) }
    }

    private static func fpAppendInt64(_ data: inout Data, _ value: Int) {
        var big = UInt64(truncatingIfNeeded: value).bigEndian
        withUnsafeBytes(of: &big) { data.append(contentsOf: $0) }
    }

    private static func fpAppendDouble(_ data: inout Data, _ value: Double) {
        let normalized: Double = value == 0 ? 0.0 : value
        var big = normalized.bitPattern.bigEndian
        withUnsafeBytes(of: &big) { data.append(contentsOf: $0) }
    }

    private static func fpAppendBool(_ data: inout Data, _ value: Bool) {
        data.append(value ? 1 : 0)
    }

    private static func fpAppendString(_ data: inout Data, _ value: String) {
        let bytes = Data(value.utf8)
        fpAppendInt32(&data, bytes.count)
        data.append(bytes)
    }

    private static func fpSha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
