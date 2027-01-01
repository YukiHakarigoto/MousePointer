using System.Globalization;
using System.Text.Json;

namespace MousePointer.Core.Localization;

/// <summary>Small dictionary-based localization for the two first-release languages.</summary>
public static class Loc
{
    public static string Language { get; private set; } = "zh-Hans";
    public static bool IsEnglish => Language == "en";
    /// <summary>UI product name. In Chinese (as on macOS AppBrand.displayName) the app is called 鼠标指针.</summary>
    public static string BrandName => IsEnglish ? "MousePointer" : "鼠标指针";
    private static Dictionary<string, string> _english = new(StringComparer.Ordinal);

    public static void Initialize(string? savedLanguage)
    {
        var code = string.IsNullOrWhiteSpace(savedLanguage)
            ? (CultureInfo.CurrentUICulture.TwoLetterISOLanguageName == "zh" ? "zh-Hans" : "en")
            : savedLanguage.Trim();
        if (code.StartsWith("zh", StringComparison.OrdinalIgnoreCase)) code = "zh-Hans";
        else if (code.StartsWith("en", StringComparison.OrdinalIgnoreCase)) code = "en";
        Language = code;
        _english = new Dictionary<string, string>(StringComparer.Ordinal);
        if (Language != "en") return;
        foreach (var file in new[] { "en.json", "en-extra.json" })
        {
            try
            {
                var path = Path.Combine(AppContext.BaseDirectory, "Resources", file);
                if (!File.Exists(path)) continue;
                var values = JsonSerializer.Deserialize<Dictionary<string, string>>(File.ReadAllText(path));
                if (values is null) continue;
                foreach (var (key, value) in values) _english[key] = value;
            }
            catch (Exception ex) when (ex is IOException or JsonException) { }
        }
    }

    public static string T(string text)
    {
        if (Language == "en") return _english.TryGetValue(text, out var translation) ? translation : text;
        return text.Replace("MousePointer", BrandName);
    }

    /// <summary>Format a translated template. Templates in this app use .NET {0} placeholders.</summary>
    public static string F(string template, params object?[] args)
    {
        var translated = T(template);
        try { return string.Format(CultureInfo.CurrentCulture, translated, args); }
        catch (FormatException) { return translated; }
    }
}
