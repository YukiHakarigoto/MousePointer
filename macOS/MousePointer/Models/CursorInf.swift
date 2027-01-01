//
//  CursorInf.swift
//  MousePointer
//
//  INF 文件的解析与生成（依据《inf 文件指南》《鼠标指针新建内容保存指南》）
//

import Foundation
import os

// MARK: - INF 解析

nonisolated func parseInfFile(_ infURL: URL, includeExtensions: Bool = false) throws -> [String: String] {
    let content = decodeInfText(try Data(contentsOf: infURL))
    let lines = content.components(separatedBy: .newlines)

    // [Wreg] 每条记录的结构：
    //   HKCU,"Control Panel\Cursors",<注册表角色>,<类型>,"<值>"
    // 值一般是 "%10%\%CUR_DIR%\%pointer%"：前两段是系统目录与主题目录占位符，
    // 最后一段才是 [Strings] 里的鼠标指针变量名。
    var wregEntries: [(role: String, path: String)] = []
    var wregIndex: [String: Int] = [:]

    // [Scheme.Reg] 补充 [Wreg] 未指定的角色。
    //   HKCU,"Control Panel\Cursors\Schemes","%SCHEME_NAME%",,"<17 个路径>"
    // 17 个路径按 Windows「鼠标属性 → 指针」列表顺序排列，靠位置还原角色名。
    var schemeEntries: [(role: String, path: String)] = []
    var schemeRoles = Set<String>()
    var didReadSchemeReg = false

    // [Strings]：变量名 → 文件路径。变量名按小写索引。
    var strings: [String: String] = [:]
    var section = ""

    for rawLine in lines {
        let line = rawLine.trimmingCharacters(in: .whitespaces)
        if line.isEmpty || line.hasPrefix(";") { continue }
        if line.hasPrefix("["), line.hasSuffix("]") {
            section = line.lowercased()
            continue
        }

        switch section {
        case "[wreg]":
            let fields = splitInfFields(line)
            guard fields.count >= 5, fields[0].uppercased().hasPrefix("HK"), !fields[2].isEmpty else { continue }

            // 同一角色重复定义时后写的值生效，角色位置保持首次出现的顺序
            let role = normalizeName(fields[2])
            if let index = wregIndex[role] {
                wregEntries[index].path = fields[4]
            } else {
                wregIndex[role] = wregEntries.count
                wregEntries.append((role: role, path: fields[4]))
            }

        case "[scheme.reg]":
            guard !didReadSchemeReg else { continue }
            let fields = splitInfFields(line)
            guard fields.count >= 5, fields[0].uppercased().hasPrefix("HK") else { continue }
            // 方案值只会出现在第一条 HK 记录里；后面是 Runonce 之类的记录
            didReadSchemeReg = true

            let schemePaths = fields[4].components(separatedBy: ",")
            for (position, path) in schemePaths.enumerated() where position < SCHEME_ORDER.count {
                guard let registryRole = primaryRegistryName(forRegistryRoleName: SCHEME_ORDER[position])
                else { continue }
                let role = normalizeName(registryRole)
                if schemeRoles.insert(role).inserted {
                    schemeEntries.append((role: role, path: path))
                }
            }

        case "[strings]":
            // 形如：pointer		= "Normal select.cur"
            guard let separator = line.firstIndex(of: "=") else { continue }
            let key = line[..<separator].trimmingCharacters(in: .whitespaces)
            guard !key.isEmpty,
                  key.allSatisfy({ $0.isLetter || $0.isNumber || "_-.".contains($0) }) else { continue }

            let valuePart = line[line.index(after: separator)...].trimmingCharacters(in: .whitespaces)
            let value: String
            if valuePart.hasPrefix("\"") {
                guard let end = valuePart.dropFirst().firstIndex(of: "\"") else { continue }
                value = String(valuePart[valuePart.index(after: valuePart.startIndex)..<end])
            } else {
                value = valuePart.prefix { $0 != ";" }.trimmingCharacters(in: .whitespaces)
            }
            strings[key.lowercased()] = value

        default:
            break
        }
    }

    // 先解析引用，再按角色补齐。一个文件被多个角色共用时保留第一个明确指定的角色。
    var result: [String: String] = [:]
    var assignedRoles = Set<String>()
    for entry in wregEntries + schemeEntries {
        guard let type = cursorTypeName(forRegistryRole: entry.role),
              let file = cursorInfFileName(path: entry.path, strings: strings),
              assignedRoles.insert(type).inserted else { continue }
        let key = normalizeName(includeExtensions ? file : (file as NSString).deletingPathExtension)
        if result[key] == nil { result[key] = type }
    }
    return result
}

/// 按 INF 的逗号分隔规则切分一行，双引号内的逗号不当作分隔符；引号本身不保留。
nonisolated func splitInfFields(_ line: String) -> [String] {
    var fields: [String] = []
    var current = ""
    var inQuotes = false

    for character in line {
        switch character {
        case "\"":
            inQuotes.toggle()
        case "," where !inQuotes:
            fields.append(current.trimmingCharacters(in: .whitespaces))
            current = ""
        default:
            current.append(character)
        }
    }
    fields.append(current.trimmingCharacters(in: .whitespaces))
    return fields
}

/// 内置变量允许省略文件扩展名。自定义变量需明确指向 CUR 或 ANI。
nonisolated func isCursorInfVariable(_ name: String) -> Bool {
    cursorInfVariables.contains(name.lowercased())
}

/// 只解析路径末段。变量名由作者自定，状态取决于注册表角色或方案位置。
nonisolated private func cursorInfFileName(path: String, strings: [String: String]) -> String? {
    func leaf(_ value: String) -> String {
        value.components(separatedBy: CharacterSet(charactersIn: "\\/")).last?
            .trimmingCharacters(in: .whitespaces) ?? ""
    }
    var file = leaf(path)
    var allowBareName = false
    if file.hasPrefix("%"), file.hasSuffix("%") {
        let key = file.dropFirst().dropLast().lowercased()
        guard !key.isEmpty, !key.allSatisfy(\.isNumber), key != "cur_dir", key != "scheme_name",
              let value = strings[key] else { return nil }
        file = leaf(value)
        allowBareName = isCursorInfVariable(key)
    }
    let ext = (file as NSString).pathExtension.lowercased()
    guard !file.isEmpty, ext == "cur" || ext == "ani" || (allowBareName && ext.isEmpty) else { return nil }
    return file
}

nonisolated private let cursorInfVariables: Set<String> = {
    Set(INF_MAP.values.map { $0.infVar.lowercased() })
}()

// MARK: - 编码探测

/// INF 没有强制编码：Windows 生成的 install.inf 是 UTF-16LE + BOM，
/// 第三方主题常见无 BOM 的 ANSI（CP1252）或 UTF-8。
///
/// 顺序必须是「BOM → NUL 字节密度 → UTF-8 → CP1252」。
/// 不能先试 UTF-16LE：无 BOM 的 ASCII/UTF-8 也会被它成功解码，
/// 解出的乱码非空且没有换行，后面的 UTF-8 / CP1252 分支永远走不到。
nonisolated private func decodeInfText(_ data: Data) -> String {
    if data.count >= 2 {
        if data[0] == 0xFF, data[1] == 0xFE {
            return String(data: data.dropFirst(2), encoding: .utf16LittleEndian) ?? ""
        }
        if data[0] == 0xFE, data[1] == 0xFF {
            return String(data: data.dropFirst(2), encoding: .utf16BigEndian) ?? ""
        }
    }
    if data.count >= 3, data[0] == 0xEF, data[1] == 0xBB, data[2] == 0xBF {
        return String(data: data.dropFirst(3), encoding: .utf8) ?? ""
    }
    if let text = decodeBOMLessUTF16(data) { return text }
    if let text = String(data: data, encoding: .utf8) { return text }
    return String(data: data, encoding: .windowsCP1252) ?? ""
}

/// 无 BOM 的 UTF-16 判定。
/// INF 的语法字符（[ ] = " , HKCU 等）都是 ASCII，在 UTF-16 里高字节为 0：
/// LE 的 0 落在奇数位，BE 的 0 落在偶数位；ASCII / UTF-8 文本没有 0 字节。
/// 只统计前 4 KB；0 字节占码元数 1/4 以上才按 UTF-16 处理，
/// 0 字节较多的一侧决定字节序。
nonisolated private func decodeBOMLessUTF16(_ data: Data) -> String? {
    let sample = data.prefix(4096)
    guard sample.count >= 2 else { return nil }

    var evenZeros = 0
    var oddZeros = 0
    for (offset, byte) in sample.enumerated() where byte == 0 {
        if offset.isMultiple(of: 2) {
            evenZeros += 1
        } else {
            oddZeros += 1
        }
    }

    let codeUnits = sample.count / 2
    guard codeUnits > 0, max(evenZeros, oddZeros) * 4 >= codeUnits else { return nil }

    let encoding: String.Encoding = oddZeros >= evenZeros ? .utf16LittleEndian : .utf16BigEndian
    guard let text = String(data: data, encoding: encoding) else { return nil }
    return text
}

// MARK: - INF 生成

/// 为鼠标指针文件夹生成 install.inf。
/// 同名文件映射到同一状态时按「规范名优先，其次文件名顺序」确定唯一候选，结果稳定可复现。
nonisolated func generateInf(cursors: Set<String>, schemeName: String, outputDir: URL) throws {
    var roleToVariable: [String: String] = [:]
    var variableToFile: [String: String] = [:]

    // 按类型名排序遍历，保证多候选时结果与文件系统枚举顺序无关
    for (typeName, info) in INF_MAP.sorted(by: { $0.key < $1.key }) {
        let candidates = cursors.filter {
            cursorTypeName(for: ($0 as NSString).deletingPathExtension, infMap: nil) == typeName
        }
        guard let matchedFile = preferredInfFile(from: candidates, typeName: typeName) else { continue }
        variableToFile[info.infVar] = matchedFile
        for regName in info.regNames { roleToVariable[regName] = info.infVar }
    }

    // [Scheme.Reg] 的 17 个位置固定；缺失的状态留空但仍占位，否则后面的状态会串位
    let schemeValue = SCHEME_ORDER.map { role -> String in
        guard let variable = roleToVariable[role] else { return "" }
        return "%10%\\%CUR_DIR%\\%\(variable)%"
    }.joined(separator: ",")

    var lines: [String] = []
    lines.append("[Version]")
    lines.append("signature=\"$CHICAGO$\"")
    lines.append("")
    lines.append("[DefaultInstall]")
    lines.append("CopyFiles = Scheme.Cur")
    lines.append("AddReg    = Scheme.Reg,Wreg")
    lines.append("")
    lines.append("[DestinationDirs]")
    lines.append("Scheme.Cur = 10,\"%CUR_DIR%\"")
    lines.append("")
    lines.append("[Scheme.Reg]")
    lines.append("HKCU,\"Control Panel\\Cursors\\Schemes\",\"%SCHEME_NAME%\",,\"\(schemeValue)\"")
    lines.append("")

    lines.append("[Wreg]")
    lines.append("HKCU,\"Control Panel\\Cursors\",,0x00020000,\"%SCHEME_NAME%\"")
    for role in SCHEME_ORDER {
        guard let variable = roleToVariable[role] else { continue }
        lines.append("HKCU,\"Control Panel\\Cursors\",\(role),0x00020000,\"%10%\\%CUR_DIR%\\%\(variable)%\"")
    }
    lines.append("HKLM,\"SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\Runonce\\Setup\\\",\"\",,\"rundll32.exe shell32.dll,Control_RunDLL main.cpl @0,1\"")
    lines.append("")

    // 未被任何状态映射的文件仍写入 [Scheme.Cur]，保持文件清单完整
    lines.append("[Scheme.Cur]")
    for fname in cursors.sorted() { lines.append("\"\(fname)\"") }
    lines.append("")

    lines.append("[Strings]")
    lines.append("CUR_DIR         = \"Cursors\\\\\(schemeName)\"")
    lines.append("SCHEME_NAME     = \"\(schemeName)\"")
    for (variable, fname) in variableToFile.sorted(by: { $0.key < $1.key }) {
        lines.append("\(variable)\t\t= \"\(fname)\"")
    }

    let infPath = outputDir.appendingPathComponent("install.inf")
    let content = lines.joined(separator: "\r\n")
    guard let utf16Data = content.data(using: .utf16LittleEndian) else {
        throw MousePointerError.archiveFailed("install.inf 编码失败")
    }
    var bomData = Data([0xFF, 0xFE])
    bomData.append(utf16Data)
    try bomData.write(to: infPath, options: .atomic)
    AppLog.parser.info("已生成 install.inf: \(infPath.path, privacy: .public)")
}

/// 从同一状态的多个候选文件里挑唯一代表：
/// 1. 名字本身就是规范名（无重复序号）的优先
/// 2. 别名精确匹配优先于 INF / 前缀匹配
/// 3. 名字更短、字典序更小者优先 —— 保证结果确定
nonisolated func preferredInfFile(from candidates: Set<String>, typeName: String) -> String? {
    guard !candidates.isEmpty else { return nil }
    let aliases = Set((CURSOR_TYPE_ALIASES[typeName] ?? []).map(normalizeName))
    let canonical = CURSOR_DISPLAY_NAMES[typeName].map(normalizeName)

    func rank(_ file: String) -> (Int, Int, Int, String) {
        let base = (file as NSString).deletingPathExtension
        let baseNorm = normalizeName(base)
        let exactAlias = (aliases.contains(baseNorm) || baseNorm == canonical) ? 0 : 1
        let duplicatePenalty = hasDuplicateSuffix(base) ? 1 : 0
        let lengthPenalty = base.count
        return (duplicatePenalty, exactAlias, lengthPenalty, file)
    }

    return candidates.min { lhs, rhs in
        let l = rank(lhs), r = rank(rhs)
        if l.0 != r.0 { return l.0 < r.0 }
        if l.1 != r.1 { return l.1 < r.1 }
        if l.2 != r.2 { return l.2 < r.2 }
        return l.3 < r.3
    }
}
