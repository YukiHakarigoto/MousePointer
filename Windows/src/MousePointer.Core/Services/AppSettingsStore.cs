using System.Text.Json;

namespace MousePointer.Core.Services;

public sealed class AppSettings
{
    /// <summary>0 = follow system, 1 = light, 2 = dark.</summary>
    public int Appearance { get; set; }
    /// <summary>0 = Mica, 1 = Acrylic (default), 2 = standard.</summary>
    public int WindowEffect { get; set; } = 1;
    /// <summary>"tutorial", "library" or "workshop". macOS defaults to opening the library.</summary>
    public string StartPage { get; set; } = "library";
    /// <summary>"zh-Hans", "en", or empty for system language.</summary>
    public string Language { get; set; } = "";
    public bool WelcomeCompleted { get; set; }
    /// <summary>Show the notification-area (tray) icon. When off, closing the main window exits instead of hiding.</summary>
    public bool ShowTrayIcon { get; set; } = true;
    /// <summary>0 = background cover, 1 = transparent App cover, 2 = first three mouse pointer states.</summary>
    public int WorkshopDisplayMode { get; set; }
    public double WorkshopCardWidth { get; set; } = 220;
    public double LibraryCardWidth { get; set; } = 220;
}

public static class AppSettingsStore
{
    private static readonly JsonSerializerOptions Options = new() { WriteIndented = true, PropertyNameCaseInsensitive = true };

    public static AppSettings Load()
    {
        try
        {
            if (!File.Exists(AppPaths.SettingsFile)) return new AppSettings();
            return JsonSerializer.Deserialize<AppSettings>(File.ReadAllText(AppPaths.SettingsFile), Options) ?? new AppSettings();
        }
        catch (Exception ex) when (ex is IOException or JsonException or UnauthorizedAccessException) { return new AppSettings(); }
    }

    public static void Save(AppSettings settings)
    {
        Directory.CreateDirectory(AppPaths.RootDirectory);
        File.WriteAllText(AppPaths.SettingsFile, JsonSerializer.Serialize(settings, Options));
    }
}
