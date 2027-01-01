namespace MousePointer.Core.Windows;

public sealed record CursorRole(string RegistryName, string StateId);

/// <summary>The 17 Windows mouse pointer registry roles used by MousePointer themes.</summary>
public static class WindowsCursorMapping
{
    public static readonly IReadOnlyList<CursorRole> Roles =
    [
        new("Arrow", "Normal"),
        new("Help", "Help"),
        new("AppStarting", "Working"),
        new("Wait", "Busy"),
        new("Crosshair", "Precision"),
        new("IBeam", "Text"),
        new("NWPen", "Handwriting"),
        new("No", "Unavailable"),
        new("SizeNS", "Vertical"),
        new("SizeWE", "Horizontal"),
        new("SizeNWSE", "Diagonal1"),
        new("SizeNESW", "Diagonal2"),
        new("SizeAll", "Move"),
        new("UpArrow", "Alternate"),
        new("Hand", "Link"),
        new("Pin", "Location"),
        new("Person", "Person"),
    ];

    /// <summary>State IDs and the file-name aliases MousePointer emits into its Windows directory.</summary>
    private static readonly Dictionary<string, string[]> Aliases = new(StringComparer.Ordinal)
    {
        ["Normal"] = ["Normal", "Normal select", "Arrow", "Pointer"],
        ["Text"] = ["Text", "Text select", "IBeam"],
        ["Busy"] = ["Busy", "Wait"],
        ["Precision"] = ["Precision", "Precision select", "Crosshair", "Precisionhair"],
        ["Alternate"] = ["Alternate", "Alternate select", "UpArrow"],
        ["Diagonal1"] = ["Diagonal 1", "Diagonal resize 1", "Diagonal1", "SizeNWSE", "dgn1"],
        ["Diagonal2"] = ["Diagonal 2", "Diagonal resize 2", "Diagonal2", "SizeNESW", "dgn2"],
        ["Horizontal"] = ["Horizontal", "Horizontal resize", "SizeWE", "horz"],
        ["Vertical"] = ["Vertical", "Vertical resize", "SizeNS", "vert"],
        ["Move"] = ["Move", "SizeAll"],
        ["Unavailable"] = ["Unavailable", "No"],
        ["Link"] = ["Link", "Link select", "Hand"],
        ["Working"] = ["Working", "Working in background", "Work"],
        ["Help"] = ["Help", "Help select"],
        ["Location"] = ["Location", "Location select", "Pin"],
        ["Person"] = ["Person", "Person select"],
        ["Handwriting"] = ["Handwriting", "NWPen"],
        ["ZoomIn"] = ["ZoomIn", "Zoom In"],
        ["ZoomOut"] = ["ZoomOut", "Zoom Out"],
        ["Copy"] = ["Copy"],
        ["Grab"] = ["Grab", "Open hand"],
        ["Grabbing"] = ["Grabbing", "Close hand"],
        ["Cell"] = ["Cell", "Cell select"],
        ["VerticalText"] = ["VerticalText"],
    };

    private static readonly Dictionary<string, string> AliasToState = BuildAliasMap();

    /// <summary>All known canonical states in the editor/list display order.</summary>
    public static IReadOnlyList<string> CanonicalStates { get; } = Aliases.Keys.ToList();

    public static string Normalize(string value)
    {
        Span<char> buffer = stackalloc char[value.Length];
        var n = 0;
        foreach (var c in value)
        {
            if (char.IsWhiteSpace(c) || c is '-' or '_') continue;
            buffer[n++] = char.ToLowerInvariant(c);
        }
        return new string(buffer[..n]);
    }

    private static Dictionary<string, string> BuildAliasMap()
    {
        var map = new Dictionary<string, string>(StringComparer.Ordinal);
        foreach (var (state, aliases) in Aliases)
            foreach (var alias in aliases)
                map[Normalize(alias)] = state;
        foreach (var role in Roles) map.TryAdd(Normalize(role.RegistryName), role.StateId);
        return map;
    }

    public static readonly IReadOnlyDictionary<string, string> StateTitles = new Dictionary<string, string>(StringComparer.Ordinal)
    {
        ["Normal"] = "正常选择", ["Text"] = "文本选择", ["Busy"] = "忙碌", ["Precision"] = "精度选择",
        ["Alternate"] = "备用选择", ["Diagonal1"] = "对角线调整大小 1", ["Diagonal2"] = "对角线调整大小 2",
        ["Horizontal"] = "水平调整大小", ["Vertical"] = "垂直调整大小", ["Move"] = "移动",
        ["Unavailable"] = "不可用", ["Link"] = "链接选择", ["Working"] = "在后台工作", ["Help"] = "帮助选择",
        ["Location"] = "位置选择", ["Person"] = "人员选择", ["Handwriting"] = "手写",
        ["ZoomIn"] = "放大", ["ZoomOut"] = "缩小", ["Copy"] = "复制", ["Grab"] = "拖拽",
        ["Grabbing"] = "拖拽中", ["Cell"] = "单元格选择", ["VerticalText"] = "竖排文本选择",
    };

    // 文件名识别与已生成的 Windows/ 文件映射分开，不能用推断结果安装备选状态。
    private static readonly Dictionary<string, string> FileStates = BuildFileStates();

    private static Dictionary<string, string> BuildFileStates()
    {
        var map = new Dictionary<string, string>(AliasToState, StringComparer.OrdinalIgnoreCase)
        {
            ["verticaltextselect"] = "VerticalText", ["竖排文本"] = "VerticalText",
            ["pen"] = "Handwriting", ["手写输入"] = "Handwriting",
            ["cross"] = "Precision", ["精确选择"] = "Precision",
            ["后台运行"] = "Working", ["后台工作"] = "Working", ["在后台运行"] = "Working",
            ["候选选择"] = "Alternate", ["垂直调整"] = "Vertical", ["水平调整"] = "Horizontal",
            ["对角调整一"] = "Diagonal1", ["对角调整二"] = "Diagonal2",
            ["对角线调整大小一"] = "Diagonal1", ["对角线调整大小二"] = "Diagonal2",
            ["leftptr"] = "Normal", ["notallowed"] = "Unavailable",
            ["nsresize"] = "Vertical", ["ewresize"] = "Horizontal",
            ["nwseresize"] = "Diagonal1", ["neswresize"] = "Diagonal2",
        };
        foreach (var (state, title) in StateTitles) map[Normalize(title)] = state;
        return map;
    }

    public static string? StateForDrop(string path) =>
        StateForFileStem(Path.GetFileNameWithoutExtension(path));

    public static string? StateForFileStem(string fileStem) =>
        MatchFileStem(fileStem).State;

    internal static (string? State, bool IsExact) MatchFileStem(string stem) =>
        FileStates.TryGetValue(stem.Trim().Replace(" ", ""), out var exact)
            ? (exact, true) : (InferFileState(stem), false);

    private static string? InferFileState(string stem)
    {
        // 对整个词组从左往右匹配。Open Hand 等长名称优先，矛盾的状态不猜测。
        var tokens = new List<string>();
        var start = 0;
        for (var i = 0; i <= stem.Length; i++)
        {
            if (i < stem.Length && !char.IsWhiteSpace(stem[i]) && !char.IsPunctuation(stem[i]) && stem[i] != '+') continue;
            if (i > start) tokens.Add(stem[start..i]);
            start = i + 1;
        }

        string? found = null;
        var confirmed = false;
        static bool Number(string word) => word.All(char.IsNumber);
        for (var i = 0; i < tokens.Count; i++)
        {
            for (var count = Math.Min(4, tokens.Count - i); count > 0; count--)
            {
                var key = string.Join("", tokens.Skip(i).Take(count)).ToLowerInvariant();
                if (count == 1 && !FileStates.ContainsKey(key))
                {
                    // 先查 Dgn2 等带数字的别名，再处理 01Arrow、Busy02。
                    var first = 0;
                    var end = key.Length;
                    while (first < end && char.IsDigit(key[first])) first++;
                    while (end > first && char.IsDigit(key[end - 1])) end--;
                    key = key[first..end];
                }
                if (!FileStates.TryGetValue(key, out var state)) continue;
                if (key == "copy" && tokens.Take(i).Any(t => !Number(t)) && tokens.Skip(i + count).All(Number))
                    return confirmed ? found : null;
                if (found != null && found != state) return null;
                confirmed = found != null || key is not ("no" or "work") || tokens.Skip(i + count).All(Number);
                found = state;
                i += count - 1;
                break;
            }
        }
        return confirmed ? found : null;
    }

    /// <summary>First alias used for the generated Windows/ file name, e.g. "Diagonal 1".</summary>
    public static string? CanonicalFileBaseName(string state) =>
        Aliases.TryGetValue(state, out var values) && values.Length > 0 ? values[0] : null;

    public static bool IsKnownState(string state) => Aliases.ContainsKey(state);

    /// <summary>Maps registry role names to mouse pointer files (file paths may be absolute or archive-relative).</summary>
    public static IReadOnlyDictionary<string, string> BuildRoleFileMap(IEnumerable<string> cursorFiles)
    {
        var byState = new Dictionary<string, string>(StringComparer.Ordinal);
        foreach (var file in cursorFiles)
        {
            var ext = Path.GetExtension(file);
            if (!ext.Equals(".cur", StringComparison.OrdinalIgnoreCase) &&
                !ext.Equals(".ani", StringComparison.OrdinalIgnoreCase)) continue;
            var state = AliasToState.GetValueOrDefault(Normalize(Path.GetFileNameWithoutExtension(file)));
            if (state is null) continue;
            if (!byState.ContainsKey(state)) byState[state] = file;
        }

        var result = new Dictionary<string, string>(StringComparer.Ordinal);
        foreach (var role in Roles)
            if (byState.TryGetValue(role.StateId, out var file))
                result[role.RegistryName] = file;
        return result;
    }
}

/// <summary>Use Explorer ordering for numbered frames and theme names.</summary>
public static class NaturalNameOrder
{
    [System.Runtime.InteropServices.DllImport("shlwapi.dll", CharSet = System.Runtime.InteropServices.CharSet.Unicode, ExactSpelling = true)]
    private static extern int StrCmpLogicalW(string left, string right);

    public static IComparer<string> Instance { get; } = Comparer<string>.Create(StrCmpLogicalW);
}
