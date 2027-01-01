using System.Text;
using MousePointer.Core.Windows;

namespace MousePointer.Core.Linux;

public sealed record LinuxCursorRole(string Primary, string[] Aliases);

public static class LinuxCursorTheme
{
    public static readonly int[] NominalSizes = [24];
    public const string CursorsDirectoryName = "cursors";
    public const string IndexThemeFileName = "index.theme";

    private static readonly Dictionary<string, LinuxCursorRole> RolesByState = new(StringComparer.Ordinal)
    {
        ["Normal"] = new("left_ptr", ["default", "arrow", "top_left_arrow"]),
        ["Text"] = new("xterm", ["text", "ibeam"]),
        ["Busy"] = new("watch", ["wait"]),
        ["Precision"] = new("cross", ["crosshair"]),
        ["Alternate"] = new("up_arrow", ["center_ptr"]),
        ["Diagonal1"] = new("nwse-resize", ["top_left_corner", "fd_double_arrow"]),
        ["Diagonal2"] = new("nesw-resize", ["top_right_corner", "bd_double_arrow"]),
        ["Horizontal"] = new("ew-resize", ["sb_h_double_arrow", "h_double_arrow"]),
        ["Vertical"] = new("ns-resize", ["sb_v_double_arrow", "v_double_arrow"]),
        ["Move"] = new("fleur", ["move", "size_all"]),
        ["Unavailable"] = new("not-allowed", ["crossed_circle", "no-drop"]),
        ["Link"] = new("hand2", ["pointer", "hand"]),
        ["Working"] = new("progress", ["left_ptr_watch", "half-busy"]),
        ["Help"] = new("question_arrow", ["help", "whats_this"]),
        ["Location"] = new("pin", ["location"]),
        ["Person"] = new("person", []),
        ["Handwriting"] = new("pencil", ["draft", "pen"]),
        ["ZoomIn"] = new("zoom-in", []),
        ["ZoomOut"] = new("zoom-out", []),
        ["Copy"] = new("copy", []),
        ["Grab"] = new("openhand", ["grab"]),
        ["Grabbing"] = new("closedhand", ["grabbing"]),
        ["Cell"] = new("cell", ["plus", "cross_reverse"]),
        ["VerticalText"] = new("vertical-text", []),
    };

    public static LinuxCursorRole? RoleForState(string state)
    {
        if (RolesByState.TryGetValue(state, out var exact)) return exact;
        var normalized = WindowsCursorMapping.Normalize(state);
        foreach (var (key, role) in RolesByState)
            if (WindowsCursorMapping.Normalize(key) == normalized) return role;
        return null;
    }

    public static string SanitizedThemeDirectoryName(string raw)
    {
        var sb = new StringBuilder();
        foreach (var c in raw)
        {
            if (c is '/' or ':' || char.IsControl(c)) continue;
            sb.Append(c);
        }
        var cleaned = sb.ToString().Trim(' ', '.');
        while (cleaned.Length > 0 && (cleaned[0] == '.' || char.IsWhiteSpace(cleaned[0]))) cleaned = cleaned[1..];
        while (cleaned.Length > 0 && (cleaned[^1] == '.' || char.IsWhiteSpace(cleaned[^1]))) cleaned = cleaned[..^1];
        return cleaned.Length == 0 ? "MousePointerTheme" : cleaned;
    }

    public static string IndexThemeName(string raw, string fallback)
    {
        var single = raw.Replace("\r", " ").Replace("\n", " ").Replace("\t", " ").Trim();
        return single.Length == 0 ? fallback : single;
    }

    public static string IndexThemeContents(string displayName) =>
        $"[Icon Theme]\nName={displayName}\nComment=MousePointer cursor theme\nInherits=Adwaita\n";

    public static string InstallScriptContents(string themeDirectoryName)
    {
        var name = themeDirectoryName.Replace("'", "'\\''");
        return $$"""
        #!/bin/sh
        # MousePointer mouse pointer install script
        # Usage: bash install.sh (run inside the extracted Linux/ directory)
        set -eu

        SELF_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
        THEME_NAME='{{name}}'
        THEME_SRC="$SELF_DIR/$THEME_NAME"
        ICONS_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/icons"

        if [ -z "$THEME_NAME" ]; then
          echo "Theme name is empty." >&2
          exit 1
        fi
        if [ ! -d "$THEME_SRC" ]; then
          echo "Theme directory not found: $THEME_SRC" >&2
          exit 1
        fi

        mkdir -p "$ICONS_DIR"
        rm -rf "${ICONS_DIR:?}/$THEME_NAME"
        cp -R "$THEME_SRC" "$ICONS_DIR/"

        echo "Installed to: $ICONS_DIR/$THEME_NAME"
        echo ""
        echo "Choose the theme:"
        echo "  GNOME: GNOME Tweaks -> Appearance -> Cursors"
        echo "         or: gsettings set org.gnome.desktop.interface cursor-theme '$THEME_NAME'"
        echo "  KDE: System Settings -> Colors & Themes -> Cursors"

        xdg-open "$ICONS_DIR" >/dev/null 2>&1 || true
        """ + "\n";
    }
}
