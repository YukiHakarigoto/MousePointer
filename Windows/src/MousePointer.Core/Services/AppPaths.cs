namespace MousePointer.Core.Services;

public static class AppPaths
{
    public static string RootDirectory =>
        Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "MousePointer");

    /// <summary>User library. The name matches the shared .poi location on macOS and leaves room for future Steam Auto-Cloud.</summary>
    public static string LibraryDirectory => Path.Combine(RootDirectory, "SteamCloud");

    public static string WorkshopThemesDirectory => Path.Combine(RootDirectory, "WorkshopThemes");

    public static string AppliedCursorsDirectory => Path.Combine(RootDirectory, "AppliedCursors");
    public static string CursorBackupFile => Path.Combine(RootDirectory, "CursorBackup.json");
    public static string AppliedThemeFile => Path.Combine(RootDirectory, "AppliedTheme.json");
    public static string SettingsFile => Path.Combine(RootDirectory, "settings.json");
}
