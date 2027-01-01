using MousePointer.Core.Models;

namespace MousePointer.Core.Services;

public static class ProjectPublishing
{
    public static ulong? LinkedId(ThemeMetadata project, ulong account) =>
        account != 0 && ulong.TryParse(project.Workshop?.SteamId, out var owner) && owner == account &&
        ulong.TryParse(project.Workshop.PublishedFileId, out var id) && id > 0 ? id : null;

    private static List<long> Parts(string raw)
    {
        var parts = raw.Trim().TrimStart('v', 'V').Split('.', StringSplitOptions.RemoveEmptyEntries)
            .Select(s => long.TryParse(s, out var n) ? Math.Max(0, n) : 0).ToList();
        if (parts.Count == 0) parts.Add(1);
        if (parts.Count == 1) parts.Add(0);
        return parts;
    }

    public static string Bump(string value, int minor, bool major = false)
    {
        var parts = Parts(value);
        if (major) return $"{Math.Min(parts[0], long.MaxValue - 1) + 1}.0";
        parts[1] = Math.Max(0, Math.Min(parts[1], long.MaxValue - 1) + minor);
        return string.Join(".", parts);
    }

    public static string ResolveVersion(string? current, string? published)
    {
        var value = string.IsNullOrWhiteSpace(current) ? "1.0" : current.Trim();
        if (string.IsNullOrWhiteSpace(published)) return value;
        var a = Parts(value);
        var b = Parts(published);
        for (var i = 0; i < Math.Max(a.Count, b.Count); i++)
        {
            var cmp = a.ElementAtOrDefault(i).CompareTo(b.ElementAtOrDefault(i));
            if (cmp > 0) return value;
            if (cmp < 0) break;
        }
        return Bump(published, 1);
    }

    public static bool ValidLink(string raw) => string.IsNullOrWhiteSpace(raw) ||
        (Uri.TryCreate(raw.Trim(), UriKind.Absolute, out var uri) && uri.Scheme is "http" or "https" && uri.Host.Length > 0);

    public static string[] UserTags(IEnumerable<string> tags) => tags.Select(t => t.Trim())
        .Where(t => t.Length > 0 && t.Replace(" ", "") != "鼠标指针")
        .Distinct(StringComparer.OrdinalIgnoreCase).ToArray();
}
