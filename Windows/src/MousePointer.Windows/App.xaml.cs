#if STEAM_RESTART
using Steamworks;
#endif
using Microsoft.UI.Xaml;
using MousePointer.Core.Models;
using MousePointer.Core.Localization;
using MousePointer.Core.Services;
using MousePointer.Windows.Services;
using Microsoft.UI.Dispatching;

namespace MousePointer.Windows;

public partial class App : Application
{
#if STEAM_BUILD
    internal static string WindowTitle => $"{Loc.BrandName} {Loc.T("Steam 版")}";
#else
    internal static string WindowTitle => Loc.BrandName;
#endif

    public static MainWindow? MainWindow { get; private set; }
    private Microsoft.UI.Dispatching.DispatcherQueueTimer? _pendingImportTimer;

    private static List<string> GetImportableFileArguments()
    {
        return Environment.GetCommandLineArgs().Skip(1)
            .Where(a => !a.StartsWith("--", StringComparison.Ordinal) &&
                        File.Exists(a) && Path.GetExtension(a).ToLowerInvariant() is ".poi" or ".zip" or ".cur" or ".ani" or ".inf")
            .Select(a => Path.GetFullPath(a)).Distinct(StringComparer.OrdinalIgnoreCase).ToList();
    }

    public App()
    {
        Loc.Initialize(AppSettingsStore.Load().Language);
        InitializeComponent();
    }

    protected override void OnLaunched(LaunchActivatedEventArgs args)
    {
        var startupArgument = Environment.GetCommandLineArgs().Any(a => string.Equals(a, "--startup", StringComparison.OrdinalIgnoreCase));
#if STEAM_RESTART
        if (startupArgument && StartupService.RelaunchThroughSteamForStartup())
        {
            // 不带 --startup 交给 Steam 正常启动；新进程会读取一次性标记并只留托盘。
            Environment.Exit(0);
            return;
        }
        if (SteamAPI.RestartAppIfNecessary(new AppId_t(4855690))) return;
#endif
        var importFiles = GetImportableFileArguments();
        if (!SingleInstanceService.TryAcquire())
        {
            if (importFiles.Count > 0) SingleInstanceService.SendFiles(importFiles);
            Environment.Exit(0);
            return;
        }
        FileAssociationService.EnsureRegistered();
        var startHidden = importFiles.Count == 0 &&
            (startupArgument || StartupService.ConsumePendingSteamStartup());
        MainWindow = new MainWindow(startHidden);
        MainWindow.EnableTray();
        if (startHidden && AppSettingsStore.Load().ShowTrayIcon) MainWindow.StartHiddenToTray(); else MainWindow.Activate();
        var dispatcher = Microsoft.UI.Dispatching.DispatcherQueue.GetForCurrentThread();
        if (importFiles.Count > 0) dispatcher.TryEnqueue(() => MainWindow?.OpenImportFiles(importFiles));
        _pendingImportTimer = dispatcher.CreateTimer();
        _pendingImportTimer.Interval = TimeSpan.FromMilliseconds(600);
        _pendingImportTimer.IsRepeating = true;
        _pendingImportTimer.Tick += (_, _) =>
        {
            var pending = SingleInstanceService.DrainFiles();
            if (pending.Count > 0) dispatcher.TryEnqueue(() => MainWindow?.OpenImportFiles(pending));
        };
        _pendingImportTimer.Start();
#if STEAM_BUILD
        SteamService.Shared.Start(DispatcherQueue.GetForCurrentThread());
        MainWindow.Closed += (_, _) => SteamService.Shared.Shutdown();
#endif
        // Closing (not hiding to tray) must end the process; the pending-import timer otherwise keeps the dispatcher alive.
        MainWindow.Closed += (_, _) => Environment.Exit(0);
#if !STEAM_BUILD
        _ = UpdateManager.Shared.StartAsync();
#endif
    }

    internal static void MatchCaptionToTheme(Window window, FrameworkElement root)
    {
        void Apply()
        {
            var dark = root.ActualTheme == ElementTheme.Dark;
            var title = window.AppWindow.TitleBar;
            title.ButtonForegroundColor = dark ? Microsoft.UI.Colors.White : Microsoft.UI.Colors.Black;
            title.ButtonInactiveForegroundColor = dark ? Microsoft.UI.Colors.LightGray : Microsoft.UI.Colors.DimGray;
        }
        root.ActualThemeChanged += (_, _) => Apply();
        root.Loaded += (_, _) => Apply();
    }

    public static void Navigate(string key) => MainWindow?.NavigateTo(key);
    private static readonly List<EditorWindow> EditorWindows = [];

    public static void OpenEditor(ThemeSummary theme)
    {
        var window = EditorWindows.FirstOrDefault(w => string.Equals(w.StoragePath, theme.StoragePath, StringComparison.OrdinalIgnoreCase));
        if (window is null)
        {
            window = new EditorWindow(theme);
            EditorWindows.Add(window);
        }
        else window.Activate();
    }

    public static void EditorWindowClosed(EditorWindow window) => EditorWindows.Remove(window);

    public static async Task<bool> CloseEditorsAsync()
    {
        foreach (var window in EditorWindows.ToList())
            if (!await window.TryCloseAsync()) return false;
        return EditorWindows.Count == 0;
    }

}
