//
//  CursorMappings.swift
//  MousePointer
//
//  鼠标指针名称映射与展示名称：
//  - CURSOR_TYPE_ALIASES / CURSOR_NAME_MAPPING / INF_MAP 依据各开发指南定义
//  - CURSOR_DISPLAY_NAMES 同时决定《鼠标指针状态展示指南》要求的展示顺序
//

import Foundation

// MARK: - Windows 鼠标指针名称映射
// 依据《inf 文件指南》的「可能的各种名称 → Windows 系统内名称」表

nonisolated let CURSOR_TYPE_ALIASES: [String: [String]] = [
    "Normal":       ["Normal", "Normal select", "Arrow", "Pointer"],
    "Text":         ["Text", "Text select", "IBeam"],
    "Busy":         ["Busy", "Wait"],
    "Precision":    ["Precision", "Precision select", "Crosshair", "Precisionhair"],
    "Alternate":    ["Alternate", "Alternate select", "UpArrow"],
    "Diagonal1":    ["Diagonal 1", "Diagonal resize 1", "Diagonal1", "SizeNWSE", "dgn1"],
    "Diagonal2":    ["Diagonal 2", "Diagonal resize 2", "Diagonal2", "SizeNESW", "dgn2"],
    "Horizontal":   ["Horizontal", "Horizontal resize", "SizeWE", "horz"],
    "Vertical":     ["Vertical", "Vertical resize", "SizeNS", "vert"],
    "Move":         ["Move", "SizeAll"],
    "Unavailable":  ["Unavailable", "No"],
    "Link":         ["Link", "Link select", "Hand"],
    "Working":      ["Working", "Working in background", "Work"],
    "Help":         ["Help", "Help select"],
    "Location":     ["Location", "Location select", "Pin"],
    "Person":       ["Person", "Person select"],
    // 《inf 文件指南》里 hand 只列在 Link 行，因此这里不写 "hand"：
    // 匹配忽略大小写与空格，若两行都写会导致 Hand/hand 归属随字典顺序漂移。
    // 手写笔仍可通过 NWPen / Handwriting 文件名，或 INF 里的 %hand% / %handwriting% 变量识别。
    "Handwriting":  ["Handwriting", "NWPen"],
    "ZoomIn":       ["ZoomIn", "Zoom In"],
    "ZoomOut":      ["ZoomOut", "Zoom Out"],
    "Copy":         ["Copy"],
    "Grab":         ["Grab", "Open hand"],
    "Grabbing":     ["Grabbing", "Close hand"],
    "Cell":         ["Cell", "Cell select"],
    "VerticalText": ["VerticalText"],
]

// MARK: 注册表角色名（INF 的 [Wreg] 里写的名字）
// 用于把鼠标指针文件识别回状态：正常由 INF 提供映射，
// 没有 INF 时靠这份表把注册表角色名还原成规范状态。

nonisolated let CURSOR_REGISTRY_ALIASES: [String: [String]] = [
    "Normal":       ["Arrow"],
    "Text":         ["IBeam"],
    "Busy":         ["Wait"],
    "Precision":    ["Crosshair", "Precisionhair"],
    "Alternate":    ["UpArrow"],
    "Diagonal1":    ["SizeNWSE"],
    "Diagonal2":    ["SizeNESW"],
    "Horizontal":   ["SizeWE"],
    "Vertical":     ["SizeNS"],
    "Move":         ["SizeAll"],
    "Unavailable":  ["No"],
    "Link":         ["Hand"],
    "Working":      ["AppStarting"],
    "Help":         ["Help"],
    "Location":     ["Pin"],
    "Person":       ["Person"],
    "Handwriting":  ["NWPen"],
    "Cell":         ["Cell"],
]

nonisolated private let registryRoleToType: [String: String] = {
    var map: [String: String] = [:]
    for (typeName, roles) in CURSOR_REGISTRY_ALIASES {
        for role in roles {
            map[normalizeName(role)] = typeName
        }
    }
    return map
}()

/// 注册表角色名 → 规范状态名（去空格、忽略大小写）
nonisolated func cursorType(forRegistryRoleNormalized roleNorm: String) -> String? {
    registryRoleToType[roleNorm]
}

/// 各鼠标指针类型在 INF 文件中的变量名与注册表角色名
nonisolated let INF_MAP: [String: (infVar: String, regNames: [String])] = [
    "Normal":       ("pointer",   ["Arrow"]),
    "Help":         ("help",      ["Help"]),
    "Working":      ("working",   ["AppStarting"]),
    "Busy":         ("busy",      ["Wait"]),
    "Precision":    ("precision", ["Crosshair", "Precisionhair"]),
    "Text":         ("text",      ["IBeam"]),
    "Handwriting":  ("hand",      ["NWPen"]),   // 指南里 %handwriting% 与 %hand% 都指手写
    "Unavailable":  ("unavailable", ["No"]),
    "Vertical":     ("vert",      ["SizeNS"]),
    "Horizontal":   ("horz",      ["SizeWE"]),
    "Diagonal1":    ("dgn1",      ["SizeNWSE"]),
    "Diagonal2":    ("dgn2",      ["SizeNESW"]),
    "Move":         ("move",      ["SizeAll"]),
    "Alternate":    ("alternate", ["UpArrow"]),
    "Link":         ("link",      ["Hand"]),
    "Location":     ("pin",       ["Pin"]),
    "Person":       ("person",    ["Person"]),
    "ZoomIn":       ("zoomin",    []),
    "ZoomOut":      ("zoomout",   []),
    "Copy":         ("copy",      []),
    "Grab":         ("grab",      []),
    "Grabbing":     ("grabbing",  []),
    "Cell":         ("cell",      ["Cell"]),
    "VerticalText": ("verticaltext", []),
]

/// 每个状态在注册表里的主角色名（INF_MAP 的第一个 regName）。
/// 解析 INF 时以主角色名为准，避免别名（如 Cell select）与其它状态（Cell）重名导致误判。
nonisolated func primaryRegistryName(for typeName: String) -> String? {
    INF_MAP[typeName]?.regNames.first
}

/// 把 [Scheme.Reg] 的顺序名换算成该状态的注册表角色名。
/// SCHEME_ORDER 里写的是注册表角色名（如 "Arrow"、"AppStarting"），
/// 其中 Help 位置对应的角色是 AppStarting；个别条目可能写成状态名，所以两种都接受。
nonisolated func primaryRegistryName(forRegistryRoleName orderName: String) -> String? {
    let norm = normalizeName(orderName)
    let typeName = cursorType(forRegistryRoleNormalized: norm) ?? orderName
    return primaryRegistryName(for: typeName)
}

/// 注册表角色名 → 规范状态名。
/// 先精确匹配主角色名，再匹配其它别名，最后做去空格的小写比较；
/// 结果与 INF_MAP 的遍历顺序无关。
nonisolated func cursorTypeName(forRegistryRole role: String) -> String? {
    for (typeName, info) in INF_MAP {
        if info.regNames.first == role { return typeName }
    }
    for (typeName, info) in INF_MAP {
        if info.regNames.contains(role) { return typeName }
    }
    let roleNorm = normalizeName(role)
    for (typeName, info) in INF_MAP {
        if info.regNames.contains(where: { normalizeName($0) == roleNorm }) { return typeName }
    }
    return nil
}

/// Windows 鼠标指针方案（Control Panel\Cursors\Schemes）里各鼠标指针变量的书写顺序。
/// 该顺序与「鼠标属性 → 指针」列表一致，Help（帮助选择）在第 2 位、
/// Working（在后台工作）在第 3 位；写错会把这两个状态互换。
/// 顺序与项目参考文件「参考资料/鼠标指针文件示例1/install.inf」完全一致。
nonisolated let SCHEME_ORDER: [String] = [
    "Arrow", "Help", "AppStarting", "Wait", "Crosshair",
    "IBeam", "NWPen", "No", "SizeNS", "SizeWE",
    "SizeNWSE", "SizeNESW", "SizeAll", "UpArrow", "Hand",
    "Pin", "Person",
]

// MARK: - macOS 鼠标指针标识符映射
// 以《macOS 鼠标指针应用到系统指南》为标准

nonisolated let CURSOR_NAME_MAPPING: [String: [String]] = [
    "Normal":       ["com.apple.coregraphics.Arrow", "com.apple.coregraphics.ArrowCtx", "com.apple.coregraphics.ArrowS"],
    // macOS 26+ 文本选择状态的鼠标指针另有 IBeamS 别名（system cursor ID 101），必须一并注册，否则文本输入场景仍是默认鼠标指针
    "Text":         ["com.apple.coregraphics.IBeam", "com.apple.coregraphics.IBeamXOR", "com.apple.coregraphics.IBeamS"],
    "Busy":         ["com.apple.coregraphics.Wait", "com.apple.cursor.4"],
    "Precision":    ["com.apple.cursor.20", "com.apple.cursor.41", "com.apple.cursor.7", "com.apple.cursor.8"],
    "Alternate":    ["com.apple.coregraphics.Alias"],
    "Diagonal1":    ["com.apple.cursor.29", "com.apple.cursor.34"],
    "Diagonal2":    ["com.apple.cursor.37", "com.apple.cursor.30"],
    "Horizontal":   ["com.apple.cursor.28"],
    "Vertical":     ["com.apple.cursor.32"],
    "Move":         ["com.apple.coregraphics.Move", "com.apple.cursor.39"],
    "Unavailable":  ["com.apple.cursor.25", "com.apple.cursor.3"],
    "Link":         ["com.apple.cursor.13"],
    "Working":      ["com.apple.coregraphics.Wait", "com.apple.cursor.4"],
    "Help":         ["com.apple.cursor.40"],
    "Handwriting":  ["com.apple.cursor.20"],
    "ZoomIn":       ["com.apple.cursor.42"],
    "ZoomOut":      ["com.apple.cursor.43"],
    "Copy":         ["com.apple.coregraphics.Copy"],
    "Grab":         ["com.apple.cursor.13"],
    "Grabbing":     ["com.apple.cursor.11"],
    "VerticalText": ["com.apple.cursor.20"],
]

nonisolated func macIdentifiers(for cursorType: String) -> [String] {
    CURSOR_NAME_MAPPING[cursorType] ?? []
}

// MARK: - 鼠标指针状态展示名称（依据《鼠标指针状态展示指南》）

/// 规范状态的展示顺序 = 《鼠标指针状态展示指南》表格的行序。
/// 显式写成数组（而不是依赖字典的书写顺序）以保证排序结果稳定可复现。
nonisolated let CURSOR_TYPE_DISPLAY_ORDER: [String] = [
    "Normal",
    "Text",
    "Busy",
    "Precision",
    "Alternate",
    "Diagonal1",
    "Diagonal2",
    "Horizontal",
    "Vertical",
    "Move",
    "Unavailable",
    "Link",
    "Working",
    "Help",
    "Location",
    "Person",
    "Handwriting",
    "ZoomIn",
    "ZoomOut",
    "Copy",
    "Grab",
    "Grabbing",
    "Cell",
    "VerticalText",
]

/// 英文展示名
nonisolated let CURSOR_DISPLAY_NAMES: [String: String] = [
    "Normal":       "Normal select",
    "Text":         "Text select",
    "Busy":         "Busy",
    "Precision":    "Precision select",
    "Alternate":    "Alternate select",
    "Diagonal1":    "Diagonal resize 1",
    "Diagonal2":    "Diagonal resize 2",
    "Horizontal":   "Horizontal resize",
    "Vertical":     "Vertical resize",
    "Move":         "Move",
    "Unavailable":  "Unavailable",
    "Link":         "Link select",
    "Working":      "Working in background",
    "Help":         "Help select",
    "Location":     "Location select",
    "Person":       "Person select",
    "Handwriting":  "Handwriting",
    "ZoomIn":       "Zoom in",
    "ZoomOut":      "Zoom out",
    "Copy":         "Copy",
    "Grab":         "Grab",
    "Grabbing":     "Grabbing",
    "Cell":         "Cell select",
    "VerticalText": "Vertical text select",
]

nonisolated let CURSOR_DISPLAY_NAMES_CN: [String: String] = [
    "Normal":       "正常选择",
    "Text":         "文本选择",
    "Busy":         "忙碌",
    "Precision":    "精度选择",
    "Alternate":    "备用选择",
    "Diagonal1":    "对角线调整大小 1",
    "Diagonal2":    "对角线调整大小 2",
    "Horizontal":   "水平调整大小",
    "Vertical":     "垂直调整大小",
    "Move":         "移动",
    "Unavailable":  "不可用",
    "Link":         "链接选择",
    "Working":      "在后台工作",
    "Help":         "帮助选择",
    "Location":     "位置选择",
    "Person":       "人员选择",
    "Handwriting":  "手写",
    "ZoomIn":       "放大",
    "ZoomOut":      "缩小",
    "Copy":         "复制",
    "Grab":         "拖拽",
    "Grabbing":     "拖拽中",
    "Cell":         "单元格选择",
    "VerticalText": "竖排文本选择",
]

nonisolated func cursorDisplayName(for typeName: String) -> String {
    let isChinese = Locale.preferredLanguages.first?.hasPrefix("zh") ?? false
    if isChinese, let cn = CURSOR_DISPLAY_NAMES_CN[typeName] {
        return cn
    }
    return CURSOR_DISPLAY_NAMES[typeName] ?? typeName
}

// MARK: - 展示顺序

/// 规范状态顺序：与《鼠标指针状态展示指南》表格行序一致
nonisolated private let cursorTypeOrder: [String: Int] = {
    var order: [String: Int] = [:]
    for (index, key) in CURSOR_TYPE_DISPLAY_ORDER.enumerated() {
        order[key] = index
    }
    return order
}()

/// 未知状态统一排在已知状态之后
nonisolated let unknownCursorTypeSortIndex = 1000

nonisolated func cursorTypeSortIndex(_ typeName: String) -> Int {
    cursorTypeOrder[typeName] ?? unknownCursorTypeSortIndex
}

/// 去掉「名称 + 重复序号」后缀，得到原始状态名
/// （如 "Normal 2" → "Normal"；"Normal select" 这种含空格的规范名不会被误伤）
nonisolated func baseCursorTypeName(_ id: String) -> String {
    guard let range = id.range(of: #"\s\d+$"#, options: .regularExpression) else { return id }
    return String(id[id.startIndex..<range.lowerBound])
}

/// 判断 id 是否带重复序号后缀（"Normal 2" 是，"Text select" 不是）
nonisolated func hasDuplicateSuffix(_ id: String) -> Bool {
    baseCursorTypeName(id) != id
}

// MARK: - 名称规范化与匹配

nonisolated func normalizeName(_ s: String) -> String {
    s.trimmingCharacters(in: .whitespaces)
     .lowercased()
     .replacingOccurrences(of: " ", with: "")
}

/// 文件名 → 规范鼠标指针状态名。
/// 先看 INF 里的显式声明，再看内置别名表，都匹配不到时保留原名。
nonisolated func cursorTypeName(for filename: String, infMap: [String: String]?) -> String {
    let fnNorm = normalizeName(filename)
    if let infMap, let typeName = infMap[fnNorm] { return typeName }
    if let known = aliasCursorTypeName(for: fnNorm) { return known }
    return filename
}

/// 仅按别名表匹配（不做 INF 回退）。
/// 同时查文件别名表与注册表角色名表，因此 "AppStarting" 这类角色名也能识别。
nonisolated func aliasCursorTypeName(for normalizedName: String) -> String? {
    for (typeName, aliases) in CURSOR_TYPE_ALIASES {
        for alias in aliases where normalizeName(alias) == normalizedName {
            return typeName
        }
    }
    return cursorType(forRegistryRoleNormalized: normalizedName)
}

// MARK: - 导入时识别源文件名

/// 只推断外部素材。项目已经保存的状态名、备选项和文件删除逻辑仍按原 ID 精确查找。
nonisolated enum CursorFilenameMatcher {
    private static let names: [String: String] = {
        var table: [String: String] = [
            "pen": "Handwriting", "手写输入": "Handwriting",
            "cross": "Precision", "精确选择": "Precision",
            "后台运行": "Working", "后台工作": "Working", "在后台运行": "Working",
            "候选选择": "Alternate", "垂直调整": "Vertical", "水平调整": "Horizontal",
            "对角调整一": "Diagonal1", "对角调整二": "Diagonal2",
            "对角线调整大小一": "Diagonal1", "对角线调整大小二": "Diagonal2",
            "leftptr": "Normal", "notallowed": "Unavailable",
            "nsresize": "Vertical", "ewresize": "Horizontal",
            "nwseresize": "Diagonal1", "neswresize": "Diagonal2",
        ]
        for state in CURSOR_TYPE_DISPLAY_ORDER {
            let labels = [CURSOR_DISPLAY_NAMES_CN[state], CURSOR_DISPLAY_NAMES[state]].compactMap { $0 }
            let aliases = (CURSOR_TYPE_ALIASES[state] ?? []) + (CURSOR_REGISTRY_ALIASES[state] ?? [])
            for name in aliases + labels {
                table[normalizeName(name)] = state
            }
        }
        return table
    }()

    static func exactState(for stem: String) -> String? {
        names[normalizeName(stem)]
    }

    /// 文件名不含扩展名。仅匹配有边界的词，编号本身不代表 Windows 方案中的位置。
    static func state(for stem: String) -> String? {
        exactState(for: stem) ?? inferredState(for: stem)
    }

    static func inferredState(for stem: String) -> String? {
        let tokens = stem.lowercased().split {
            $0.isWhitespace || $0.isPunctuation || $0 == "+"
        }

        // 先尝试长词组，避免将 Open Hand 认成 Hand、Vertical Text 认成 Vertical 或 Text。
        var result: String?
        var confirmed = false
        var index = 0
        while index < tokens.count {
            var end = min(index + 4, tokens.count)
            while end > index {
                var key = tokens[index..<end].joined()
                // 也识别 01Arrow / Busy02。先保留 Diagonal1、Dgn2 等本身带数字的别名。
                if end == index + 1, names[key] == nil {
                    key = key.trimmingCharacters(in: .decimalDigits)
                }
                if let state = names[key] {
                    // Busy - Copy (2) 里的 Copy 是副本标记。独立的 Copy 仍是复制状态。
                    if key == "copy", tokens[..<index].contains(where: { !$0.allSatisfy(\.isNumber) }),
                       tokens[end...].allSatisfy({ $0.allSatisfy(\.isNumber) }) {
                        return confirmed ? result : nil
                    }
                    if let result, result != state { return nil }
                    // No Name、Work In Progress 等短语不能仅凭首词认定状态。
                    let weak = key == "no" || key == "work"
                    confirmed = result != nil || !weak || tokens[end...].allSatisfy { $0.allSatisfy(\.isNumber) }
                    result = state
                    break
                }
                end -= 1
            }
            index = max(index + 1, end)
        }
        return confirmed ? result : nil
    }
}
