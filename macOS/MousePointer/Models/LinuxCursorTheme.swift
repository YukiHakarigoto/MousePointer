//
//  LinuxCursorTheme.swift
//  MousePointer
//
//  Linux 派生物（Xcursor 主题）的固定常量与文本模板：
//  - GNOME 五档 nominal 尺寸
//  - 鼠标指针状态 → Xcursor 角色文件名（主名 + 关键别名）
//  - 主题目录名清洗
//  - index.theme / install.sh / 安装说明.txt 的内容
//
//  依据《Shared/Format/POI-v2.md》。
//  这里只处理纯字符串/纯数据，不碰 AppKit，可在任意线程执行。
//

import Foundation

// MARK: - 角色

/// 一个鼠标指针状态在 Xcursor 主题里对应的一组文件名。
///
/// 主名 + 关键别名写**同样的字节**（硬拷贝，不用符号链接），
/// 这样无论用什么解压工具、什么文件系统都不会丢别名。
nonisolated struct LinuxCursorRole: Equatable, Sendable {
    /// 主文件名，如 `left_ptr`
    let primary: String
    /// 关键别名，如 `default`、`arrow`
    let aliases: [String]

    init(primary: String, aliases: [String] = []) {
        self.primary = primary
        self.aliases = aliases
    }

    /// 需要落盘的全部文件名（主名在前，顺序固定 → 输出确定）
    var fileNames: [String] { [primary] + aliases }
}

// MARK: - 主题常量与映射

nonisolated enum LinuxCursorTheme {

    /// GNOME 的五档 nominal 尺寸。§6.4：全部生成，不做精简。
    /// 只生成 GNOME 默认尺寸（24）。
    /// Linux 分发包只是 .poi 的"够用"附加价值，不为此扩大项目体积；
    /// 追求完美尺寸体验请用 App 应用鼠标指针。
    static let nominalSizes: [Int] = [24]

    /// 主题目录内的固定文件名/目录名
    static let indexThemeFileName = "index.theme"
    static let cursorsDirectoryName = "cursors"
    static let installScriptFileName = "install.sh"
    static let installInstructionsFileName = "安装说明.txt"

    /// 主题名清洗后为空时的兜底目录名（Linux 文件名不能为空）
    static let fallbackThemeDirectoryName = "MousePointerTheme"

    // MARK: 状态 → 角色

    /// 状态名 → 角色文件组。
    ///
    /// 与《设计-poi-v2格式》§9 的表一致：主名 + 关键别名。
    /// 无对应角色的状态不写文件（由导出器跳过）。
    /// 用字典字面量维护，方便以后补别名；查询结果与遍历顺序无关。
    private static let rolesByState: [String: LinuxCursorRole] = [
        "Normal":       LinuxCursorRole(primary: "left_ptr",
                                        aliases: ["default", "arrow", "top_left_arrow"]),
        "Text":         LinuxCursorRole(primary: "xterm",
                                        aliases: ["text", "ibeam"]),
        "Busy":         LinuxCursorRole(primary: "watch",
                                        aliases: ["wait"]),
        "Precision":    LinuxCursorRole(primary: "cross",
                                        aliases: ["crosshair"]),
        "Alternate":    LinuxCursorRole(primary: "up_arrow",
                                        aliases: ["center_ptr"]),
        "Diagonal1":    LinuxCursorRole(primary: "nwse-resize",
                                        aliases: ["top_left_corner", "fd_double_arrow"]),
        "Diagonal2":    LinuxCursorRole(primary: "nesw-resize",
                                        aliases: ["top_right_corner", "bd_double_arrow"]),
        "Horizontal":   LinuxCursorRole(primary: "ew-resize",
                                        aliases: ["sb_h_double_arrow", "h_double_arrow"]),
        "Vertical":     LinuxCursorRole(primary: "ns-resize",
                                        aliases: ["sb_v_double_arrow", "v_double_arrow"]),
        "Move":         LinuxCursorRole(primary: "fleur",
                                        aliases: ["move", "size_all"]),
        "Unavailable":  LinuxCursorRole(primary: "not-allowed",
                                        aliases: ["crossed_circle", "no-drop"]),
        "Link":         LinuxCursorRole(primary: "hand2",
                                        aliases: ["pointer", "hand"]),
        "Working":      LinuxCursorRole(primary: "progress",
                                        aliases: ["left_ptr_watch", "half-busy"]),
        "Help":         LinuxCursorRole(primary: "question_arrow",
                                        aliases: ["help", "whats_this"]),
        "Location":     LinuxCursorRole(primary: "pin",
                                        aliases: ["location"]),
        "Person":       LinuxCursorRole(primary: "person",
                                        aliases: []),
        "Handwriting":  LinuxCursorRole(primary: "pencil",
                                        aliases: ["draft", "pen"]),
        "ZoomIn":       LinuxCursorRole(primary: "zoom-in",
                                        aliases: []),
        "ZoomOut":      LinuxCursorRole(primary: "zoom-out",
                                        aliases: []),
        "Copy":         LinuxCursorRole(primary: "copy",
                                        aliases: []),
        "Grab":         LinuxCursorRole(primary: "openhand",
                                        aliases: ["grab"]),
        "Grabbing":     LinuxCursorRole(primary: "closedhand",
                                        aliases: ["grabbing"]),
        "Cell":         LinuxCursorRole(primary: "cell",
                                        aliases: ["plus", "cross_reverse"]),
        "VerticalText": LinuxCursorRole(primary: "vertical-text",
                                        aliases: []),
    ]

    /// 状态 → Xcursor 角色；没有映射时返回 nil。
    ///
    /// 依次尝试：
    /// 1. 精确匹配（v2 里的规范状态名，如 `Normal`）；
    /// 2. 去掉重复序号后缀（`Normal 2` → `Normal`）；
    /// 3. 按别名表/注册表角色名反查（导入的旧主题可能写成 `Normal select`、`IBeam`、`SizeAll` 等）。
    static func role(forState state: String) -> LinuxCursorRole? {
        if let role = rolesByState[state] { return role }
        let base = baseCursorTypeName(state)
        if let role = rolesByState[base] { return role }
        if let canonical = aliasCursorTypeName(for: normalizeName(base)) {
            return rolesByState[canonical]
        }
        return nil
    }

    // MARK: 主题目录名清洗

    /// 清洗主题目录名。
    ///
    /// 规则：去掉路径分隔符 `/`、冒号 `:` 与控制字符（换行/制表/NUL 等），
    /// 再修掉首尾的空白与点号（`.foo`、`foo.` 在部分文件系统/共享目录里是隐藏或不可访问的名字）。
    /// 清洗后为空时退回 `MousePointerTheme`。
    static func sanitizedThemeDirectoryName(_ rawName: String) -> String {
        var cleaned = ""
        cleaned.reserveCapacity(rawName.count)
        for character in rawName {
            if character == "/" || character == ":" { continue }
            // 纯控制字符（含换行、制表）会让 shell 脚本 / INI 行错位，直接丢
            if character.unicodeScalars.allSatisfy({ CharacterSet.controlCharacters.contains($0) }) {
                continue
            }
            cleaned.append(character)
        }
        while let first = cleaned.first, first == "." || first.isWhitespace {
            cleaned.removeFirst()
        }
        while let last = cleaned.last, last == "." || last.isWhitespace {
            cleaned.removeLast()
        }
        return cleaned.isEmpty ? fallbackThemeDirectoryName : cleaned
    }

    // MARK: 文本文件内容

    /// index.theme 的 `Name` 值。
    ///
    /// §8：保留用户输入的原主题名；只把会破坏 INI 行结构的换行/制表换成空格。
    /// 全空白时退回清洗后的目录名。
    static func indexThemeName(_ rawName: String, fallback: String) -> String {
        let singleLine = rawName
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\t", with: " ")
        return singleLine.trimmingCharacters(in: .whitespaces).isEmpty ? fallback : singleLine
    }

    /// index.theme 内容（INI，末尾带换行）
    static func indexThemeContents(displayName: String) -> String {
        "[Icon Theme]\n"
            + "Name=\(displayName)\n"
            + "Comment=MousePointer cursor theme\n"
            + "Inherits=Adwaita\n"
    }

    /// install.sh 内容。
    ///
    /// 脚本放在 `Linux/` 根目录，主题目录是它的同级目录；
    /// 用 `dirname "$0"` 定位自身，所以从任何当前目录执行都能找到主题。
    /// 依赖只用 POSIX sh + coreutils 常见命令（cp/mkdir/rm），`xdg-open` 失败不影响安装。
    static func installScriptContents(themeDirectoryName: String) -> String {
        let quotedName = shellSingleQuoted(themeDirectoryName)
        return """
        #!/bin/sh
        # MousePointer 鼠标指针安装脚本
        # 用法：bash install.sh（在解压出来的 Linux/ 目录里执行）
        set -eu

        # 用脚本自身的位置定位主题目录，允许从任意当前目录执行
        SELF_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
        THEME_NAME=\(quotedName)
        THEME_SRC="$SELF_DIR/$THEME_NAME"
        ICONS_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/icons"

        if [ -z "$THEME_NAME" ]; then
            echo "主题名为空，无法安装。" >&2
            exit 1
        fi
        if [ ! -d "$THEME_SRC" ]; then
            echo "找不到主题目录：$THEME_SRC" >&2
            exit 1
        fi

        mkdir -p "$ICONS_DIR"
        # 先清掉同名旧主题，避免上次安装残留的别名文件与新主题混在一起
        rm -rf "${ICONS_DIR:?}/$THEME_NAME"
        cp -R "$THEME_SRC" "$ICONS_DIR/"

        echo "已安装到：$ICONS_DIR/$THEME_NAME"
        echo ""
        echo "选择主题："
        echo "  GNOME：在 GNOME Tweaks 的「外观」中选择鼠标指针"
        echo "         或执行：gsettings set org.gnome.desktop.interface cursor-theme '$THEME_NAME'"
        echo "  KDE：在「系统设置 → 颜色与主题」中选择鼠标指针"

        # 打开图标目录方便手动选择；没有图形环境时失败也无妨
        xdg-open "$ICONS_DIR" >/dev/null 2>&1 || true
        """ + "\n"
    }

    // MARK: - 辅助

    /// 单引号包裹 shell 字符串，内部单引号转义为 `'\''`。
    private static func shellSingleQuoted(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
