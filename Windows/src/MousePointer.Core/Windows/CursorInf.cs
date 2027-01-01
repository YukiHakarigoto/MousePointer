using System.Text;

namespace MousePointer.Core.Windows;

/// <summary>Read role assignments as data only. Never execute an INF or follow paths from it.</summary>
public static class CursorInf
{
    private static readonly HashSet<string> LegacyVariables = new(StringComparer.OrdinalIgnoreCase)
    {
        "pointer", "help", "working", "busy", "precision", "text", "hand", "unavailable",
        "vert", "horz", "dgn1", "dgn2", "move", "alternate", "link", "pin", "person",
        "zoomin", "zoomout", "copy", "grab", "grabbing", "cell", "verticaltext"
    };

    internal static string Key(string file) => file.Trim().Replace(" ", "").ToLowerInvariant();

    public static Dictionary<string, string> Read(string path, bool includeExtensions = false)
    {
        var variables = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        var direct = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        string[]? scheme = null;
        var section = "";
        using var reader = new StringReader(ReadText(path));
        while (reader.ReadLine() is { } raw)
        {
            var line = raw.Trim();
            if (line.Length == 0 || line.StartsWith(';')) continue;
            if (line.StartsWith('[')) { section = line.ToLowerInvariant(); continue; }
            if (section == "[strings]")
            {
                var pair = line.Split('=', 2, StringSplitOptions.TrimEntries);
                if (pair.Length != 2 || pair[0].Length == 0 ||
                    pair[0].Any(c => !char.IsLetterOrDigit(c) && c is not ('_' or '-' or '.'))) continue;
                var value = pair[1];
                if (value.StartsWith('"'))
                {
                    var end = value.IndexOf('"', 1);
                    if (end < 0) continue;
                    value = value[1..end];
                }
                else value = value.Split(';')[0].Trim();
                variables[pair[0]] = value;
                continue;
            }
            if (section is not ("[wreg]" or "[scheme.reg]") || !line.StartsWith("HK", StringComparison.OrdinalIgnoreCase)) continue;
            var fields = Fields(line);
            if (fields.Count < 5) continue;
            if (section == "[scheme.reg]") scheme ??= fields[4].Split(',');
            else
            {
                var role = Key(fields[2]);
                var state = role switch
                {
                    "precisionhair" => "Precision",
                    "cell" => "Cell",
                    _ => WindowsCursorMapping.Roles.FirstOrDefault(r => Key(r.RegistryName) == role)?.StateId
                };
                if (state != null) direct[state] = fields[4];
            }
        }

        var result = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        var assigned = new HashSet<string>();
        void Assign(string state, string value)
        {
            var file = Path.GetFileName(value.Trim()).Trim();
            var allowBare = false;
            if (file.Length >= 2 && file.StartsWith('%') && file.EndsWith('%'))
            {
                var key = file[1..^1].ToLowerInvariant();
                if (key is "cur_dir" or "scheme_name" || key.All(char.IsNumber) ||
                    !variables.TryGetValue(key, out var resolved)) return;
                file = Path.GetFileName(resolved).Trim();
                allowBare = LegacyVariables.Contains(key);
            }

            var ext = Path.GetExtension(file).ToLowerInvariant();
            if (file.Length == 0 || !(ext is ".cur" or ".ani" || allowBare && ext.Length == 0)) return;
            if (assigned.Add(state))
                result.TryAdd(Key(includeExtensions ? file : Path.GetFileNameWithoutExtension(file)), state);
        }

        // 按角色补齐。无效的直接引用不能遮掉方案中同位置的有效值。
        foreach (var (state, value) in direct) Assign(state, value);
        if (scheme != null)
            for (var i = 0; i < Math.Min(scheme.Length, WindowsCursorMapping.Roles.Count); i++)
                Assign(WindowsCursorMapping.Roles[i].StateId, scheme[i]);
        return result;
    }

    private static List<string> Fields(string line)
    {
        var fields = new List<string>();
        var value = new StringBuilder();
        var quoted = false;
        foreach (var ch in line)
        {
            if (ch == '"') quoted = !quoted;
            else if (!quoted && ch == ';') break;
            else if (!quoted && ch == ',' && fields.Count < 4)
            {
                fields.Add(value.ToString().Trim());
                value.Clear();
            }
            else value.Append(ch);
        }
        fields.Add(value.ToString().Trim());
        return fields;
    }

    private static string ReadText(string path)
    {
        var bytes = File.ReadAllBytes(path);
        var sample = bytes.AsSpan(0, Math.Min(bytes.Length, 4096));
        var even = 0;
        var odd = 0;
        for (var i = 0; i < sample.Length; i++)
        {
            if (sample[i] != 0) continue;
            if (i % 2 == 0) even++; else odd++;
        }
        Encoding encoding = new UTF8Encoding(false, true);
        if (sample.Length >= 2 && Math.Max(even, odd) * 4 >= sample.Length / 2)
            encoding = odd >= even ? Encoding.Unicode : Encoding.BigEndianUnicode;
        using var reader = new StreamReader(new MemoryStream(bytes), encoding, detectEncodingFromByteOrderMarks: true);
        try { return reader.ReadToEnd(); }
        catch (DecoderFallbackException)
        {
            return CodePagesEncodingProvider.Instance.GetEncoding(1252)!.GetString(bytes);
        }
    }
}
