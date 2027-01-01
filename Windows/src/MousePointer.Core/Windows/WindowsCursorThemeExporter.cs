using System.Text;
using MousePointer.Core.Models;
using MousePointer.Core.Services;

namespace MousePointer.Core.Windows;

/// <summary>Regenerates the Windows/ folder from the MousePointer/ state data.</summary>
public static class WindowsCursorThemeExporter
{
    public static readonly int[] DefaultSizes = WindowsCursorEncoder.DefaultSizes;
    // Keep the larger variants out of the compact Windows/ directory inside .poi.
    internal static readonly int[] StandaloneSizes = [.. DefaultSizes, 96, 128, 192, 256];

    private static readonly Dictionary<string, string> InfVariables = new(StringComparer.Ordinal)
    {
        ["Normal"] = "pointer", ["Help"] = "help", ["Working"] = "working", ["Busy"] = "busy",
        ["Precision"] = "precision", ["Text"] = "text", ["Handwriting"] = "hand", ["Unavailable"] = "unavailable",
        ["Vertical"] = "vert", ["Horizontal"] = "horz", ["Diagonal1"] = "dgn1", ["Diagonal2"] = "dgn2",
        ["Move"] = "move", ["Alternate"] = "alternate", ["Link"] = "link", ["Location"] = "pin", ["Person"] = "person",
    };

    private static readonly Dictionary<string, string> StateByRole = WindowsCursorMapping.Roles
        .ToDictionary(r => r.RegistryName, r => r.StateId, StringComparer.Ordinal);

    public static IReadOnlyList<string> Export(string folder, IReadOnlyList<PoiV2StateContent> states, string themeName,
        IReadOnlyList<int>? sizes = null, bool refreshOnly = false)
    {
        sizes ??= DefaultSizes;
        var windows = Path.Combine(folder, PoiV2.WindowsDirectoryName);
        if (!refreshOnly && Directory.Exists(windows)) Directory.Delete(windows, recursive: true);
        Directory.CreateDirectory(windows);

        return WriteFiles(windows, states, themeName, sizes, refreshOnly);
    }

    internal static IReadOnlyList<string> WriteFiles(string windows, IReadOnlyList<PoiV2StateContent> states,
        string themeName, IReadOnlyList<int> sizes, bool refreshOnly = false)
    {
        var written = new Dictionary<string, string>(StringComparer.Ordinal); // state -> filename
        var fileNames = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        foreach (var state in states.OrderBy(s => StateSortIndex(s.Metadata.State)).ThenBy(s => s.Metadata.State, StringComparer.Ordinal))
        {
            if (state.Frames.Count == 0) continue;
            var baseName = WindowsCursorMapping.CanonicalFileBaseName(state.Metadata.State) ?? state.Metadata.State;
            baseName = SanitizeFileComponent(baseName);
            if (string.IsNullOrEmpty(baseName)) baseName = "Cursor";
            if (!fileNames.Add(baseName)) continue;
            var animated = state.Frames.Count > 1;
            var fileName = baseName + (animated ? ".ani" : ".cur");
            byte[] bytes = animated
                ? WindowsCursorEncoder.AniFile(state.Frames, state.Metadata.Hotspot.X, state.Metadata.Hotspot.Y, state.Metadata.FrameDelaysMs, sizes)
                : WindowsCursorEncoder.CurFile(state.Frames[0], state.Metadata.Hotspot.X, state.Metadata.Hotspot.Y, sizes);
            File.WriteAllBytes(Path.Combine(windows, fileName), bytes);
            written[state.Metadata.State] = fileName;
        }

        if (refreshOnly) return written.Values.ToList();
        WriteInstallInf(windows, written, SanitizeSchemeName(themeName));
        File.WriteAllText(Path.Combine(windows, "README.txt"),
            "MousePointer — Windows mouse pointers\r\n\r\nRight-click install.inf and choose Install (requires administrator),\r\nor open Settings > Bluetooth & devices > Mouse > Additional mouse settings > Pointers\r\nand choose the files from this folder.\r\n", Encoding.UTF8);
        return written.Values.ToList();
    }

    private static int StateSortIndex(string state)
    {
        for (var i = 0; i < WindowsCursorMapping.Roles.Count; i++)
            if (WindowsCursorMapping.Roles[i].StateId == state) return i;
        return 100;
    }

    private static void WriteInstallInf(string windowsDir, Dictionary<string, string> written, string schemeName)
    {
        var roleToVariable = new Dictionary<string, string>(StringComparer.Ordinal);
        var variableToFile = new Dictionary<string, string>(StringComparer.Ordinal);
        foreach (var role in WindowsCursorMapping.Roles)
        {
            if (!written.TryGetValue(role.StateId, out var file)) continue;
            if (!InfVariables.TryGetValue(role.StateId, out var variable)) continue;
            roleToVariable[role.RegistryName] = variable;
            variableToFile[variable] = file;
        }
        var schemeValue = string.Join(",", WindowsCursorMapping.Roles.Select(r =>
            roleToVariable.TryGetValue(r.RegistryName, out var v) ? $"%10%\\%CUR_DIR%\\%{v}%" : ""));

        var lines = new List<string>
        {
            "[Version]", "signature=\"$CHICAGO$\"", "",
            "[DefaultInstall]", "CopyFiles = Scheme.Cur", "AddReg    = Scheme.Reg,Wreg", "",
            "[DestinationDirs]", "Scheme.Cur = 10,\"%CUR_DIR%\"", "",
            "[Scheme.Reg]", $"HKCU,\"Control Panel\\Cursors\\Schemes\",\"%SCHEME_NAME%\",,\"{schemeValue}\"", "",
            "[Wreg]", "HKCU,\"Control Panel\\Cursors\",,0x00020000,\"%SCHEME_NAME%\"",
        };
        foreach (var role in WindowsCursorMapping.Roles)
            if (roleToVariable.TryGetValue(role.RegistryName, out var variable))
                lines.Add($"HKCU,\"Control Panel\\Cursors\",{role.RegistryName},0x00020000,\"%10%\\%CUR_DIR%\\%{variable}%\"");
        lines.Add("HKLM,\"SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\Runonce\\Setup\\\",\"\",,\"rundll32.exe shell32.dll,Control_RunDLL main.cpl @0,1\"");
        lines.AddRange(["", "[Scheme.Cur]"]);
        foreach (var file in written.Values.Distinct().OrderBy(f => f, StringComparer.OrdinalIgnoreCase)) lines.Add($"\"{file}\"");
        lines.AddRange(["", "[Strings]", $"CUR_DIR         = \"Cursors\\\\{schemeName}\"", $"SCHEME_NAME     = \"{schemeName}\""]);
        foreach (var (variable, file) in variableToFile.OrderBy(p => p.Key, StringComparer.Ordinal)) lines.Add($"{variable}\t\t= \"{file}\"");
        var content = string.Join("\r\n", lines) + "\r\n";
        var bytes = new byte[2 + Encoding.Unicode.GetByteCount(content)];
        bytes[0] = 0xFF; bytes[1] = 0xFE;
        Encoding.Unicode.GetBytes(content, 0, content.Length, bytes, 2);
        File.WriteAllBytes(Path.Combine(windowsDir, "install.inf"), bytes);
    }

    public static string SanitizeFileComponent(string raw)
    {
        var reserved = new HashSet<string>(StringComparer.OrdinalIgnoreCase) { "CON", "PRN", "AUX", "NUL", "COM1", "COM2", "COM3", "COM4", "COM5", "COM6", "COM7", "COM8", "COM9", "LPT1", "LPT2", "LPT3", "LPT4", "LPT5", "LPT6", "LPT7", "LPT8", "LPT9" };
        var sb = new StringBuilder();
        var lastInvalid = false;
        foreach (var c in raw.Trim())
        {
            var invalid = c < 32 || "\\/:*?\"<>|\r\n".Contains(c);
            if (invalid) { if (!lastInvalid) sb.Append('-'); lastInvalid = true; continue; }
            sb.Append(c); lastInvalid = false;
        }
        var result = sb.ToString().TrimEnd(' ', '.');
        if (reserved.Contains(result)) result = "_" + result;
        return result.Length > 100 ? result[..100].TrimEnd(' ', '.') : result;
    }

    private static string SanitizeSchemeName(string raw)
    {
        var cleaned = raw.Replace("\"", "").Replace("\\", "").Trim();
        return string.IsNullOrEmpty(cleaned) ? "MousePointer" : cleaned;
    }
}
