using System.Net;
using System.Text.RegularExpressions;
using System.Xml;
using System.Xml.Linq;
using MousePointer.Core.Localization;

namespace MousePointer.Core.Services;

public sealed record WorkshopProfile(string? Name, string Headline, string Summary, IReadOnlyList<Uri> Links, Uri? Avatar);

public static class WorkshopPresentation
{
    public static bool HasTag(IEnumerable<string> tags, string tag) =>
        tags.Any(value => string.Equals(value.Trim(), tag.Trim(), StringComparison.OrdinalIgnoreCase));

    public static string? Persona(ulong id, string? raw)
    {
        var name = raw?.Trim();
        if (string.IsNullOrEmpty(name) || name == id.ToString() || name == $"Steam 用户 {id}" ||
            name.Equals($"Steam user {id}", StringComparison.OrdinalIgnoreCase) ||
            name.Trim('[', ']').Equals("unknown", StringComparison.OrdinalIgnoreCase)) return null;
        return name;
    }

    private static readonly Regex Markup = new(
        @"\[/?(?:b|i|u|strike|h[1-3]|list|olist|\*|quote|spoiler|code|noparse|url|img|previewyoutube|table|tr|td|th)(?:=[^\]]*)?\]",
        RegexOptions.IgnoreCase | RegexOptions.NonBacktracking);
    private static readonly Regex Url = new(@"https?://[^\s<>""'\[\]，。]+", RegexOptions.IgnoreCase | RegexOptions.NonBacktracking);

    public static string Description(string text) => Markup.Replace(text, "").Trim();

    // Read only direct children. A Steam group also contains a summary, unrelated to the author.
    public static WorkshopProfile? ParseProfile(Stream stream, ulong id)
    {
        using var reader = XmlReader.Create(stream, new XmlReaderSettings
        {
            DtdProcessing = DtdProcessing.Prohibit, XmlResolver = null, MaxCharactersInDocument = 1024 * 1024
        });
        var root = XDocument.Load(reader).Root;
        if (root?.Name != "profile" || !ulong.TryParse(root.Element("steamID64")?.Value, out var owner) || owner != id) return null;
        string Field(string key) => root.Element(key)?.Value.Trim() ?? "";
        var visible = Field("privacyState") is "" or "public";
        var raw = visible ? WebUtility.HtmlDecode(Field("summary")) : "";
        var links = new List<Uri>();
        foreach (Match match in Url.Matches(raw))
        {
            if (!Uri.TryCreate(match.Value.TrimEnd('.', ',', ')'), UriKind.Absolute, out var link)) continue;
            if (link.Host == "steamcommunity.com" && link.AbsolutePath.TrimEnd('/') == "/linkfilter" && link.Query.Length > 0)
            {
                var parts = link.Query[1..].Split('=', 2);
                if (parts.Length != 2 || parts[0] is not ("u" or "url") ||
                    !Uri.TryCreate(WebUtility.UrlDecode(parts[1]), UriKind.Absolute, out link)) continue;
            }
            if (ProjectPublishing.ValidLink(link.AbsoluteUri) && !links.Contains(link)) links.Add(link);
            if (links.Count == 8) break;
        }
        var plain = Regex.Replace(raw, @"<br\s*/?>", "\n", RegexOptions.IgnoreCase | RegexOptions.NonBacktracking);
        plain = Regex.Replace(plain, "<[^>]*>", "", RegexOptions.NonBacktracking);
        Uri.TryCreate(Field("avatarFull"), UriKind.Absolute, out var avatar);
        return new WorkshopProfile(Persona(id, Field("steamID")), visible ? Field("headline") : "", Description(plain),
            links, avatar?.Scheme == "https" ? avatar : null);
    }

    public static double Stars(uint up, uint down)
    {
        var total = (long)up + down;
        return total == 0 ? 0 : Math.Round(up * 10.0 / total, MidpointRounding.AwayFromZero) / 2;
    }

    public static string Created(uint time) => time == 0 ? "—" :
        DateTimeOffset.FromUnixTimeSeconds(time).LocalDateTime.ToString(Loc.IsEnglish ? "MMM d, yyyy" : "yyyy年M月d日",
            System.Globalization.CultureInfo.InvariantCulture);

    public static string Updated(uint time, DateTimeOffset now)
    {
        if (time == 0) return "—";
        var age = now - DateTimeOffset.FromUnixTimeSeconds(time);
        if (age.TotalMinutes < 1) return Loc.T("刚刚");
        if (age.TotalHours < 1) return Loc.F("{0} 分钟前", (int)age.TotalMinutes);
        if (age.TotalDays < 1) return Loc.F("{0} 小时前", (int)age.TotalHours);
        if (age.TotalDays < 30) return Loc.F("{0} 天前", (int)age.TotalDays);
        return Created(time);
    }
}
