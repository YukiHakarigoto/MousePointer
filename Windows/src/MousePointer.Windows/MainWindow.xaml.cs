using MousePointer.Core.Models;
using MousePointer.Core.Services;
using MousePointer.Core.Localization;
using MousePointer.Windows.Localization;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using MousePointer.Windows.Helpers;
using MousePointer.Windows.Pages;
using Windows.Graphics;
using System.Runtime.InteropServices;

namespace MousePointer.Windows;

public sealed partial class MainWindow : Window
{
    private string _currentKey = "tutorial";
    private readonly bool _startHidden;
    private MousePointer.Windows.Services.TrayIconService? _tray;
    private bool _trayEnabled = true;
    private bool _trayClosingHooked;
    private bool _reallyExit;
    private IntPtr _hwnd;

    [DllImport("user32.dll")]
    private static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);

    [DllImport("user32.dll")]
    private static extern bool SetForegroundWindow(IntPtr hWnd);

    public MainWindow(bool startHidden = false)
    {
        _startHidden = startHidden;
        InitializeComponent();
        ExtendsContentIntoTitleBar = true;
        SetTitleBar(AppTitleBar);
        App.MatchCaptionToTheme(this, AppTitleBar);

        AppTitleBar.Title = App.WindowTitle;
        AppWindow.SetIcon(Path.Combine(AppContext.BaseDirectory, "Assets", "AppIcon.ico"));
        var hwnd = WinRT.Interop.WindowNative.GetWindowHandle(this);
        _hwnd = hwnd;
        var scale = GetDpiForWindow(hwnd) / 96.0;
        AppWindow.Resize(new SizeInt32((int)Math.Round(1180 * scale), (int)Math.Round(760 * scale)));
        CenterOnDisplay();

        var settings = AppSettingsStore.Load();
        ApplyAppearance(settings);
#if !STEAM_BUILD
        WorkshopItem.Visibility = Visibility.Collapsed;
        var updates = MousePointer.Windows.Services.UpdateManager.Shared;
        updates.Changed += () =>
        {
            UpdateItem.Visibility = updates.Available ? Visibility.Visible : Visibility.Collapsed;
            UpdateItem.Content = updates.Installing ? updates.Message : Loc.T("发现新版本");
        };
#endif
        BrandNameText.Text = Loc.IsEnglish ? "MousePointer" : "鼠标指针";
        LocalizeChrome();
        var openLibrary = settings.StartPage != "tutorial";
        try { openLibrary = openLibrary && CursorLibraryService.CreateDefault().ListThemes().Count > 0; }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException) { /* Let Library display its error. */ }
        NavigateTo(settings.StartPage == "workshop" && WorkshopItem.Visibility == Visibility.Visible
            ? "workshop" : openLibrary ? "library" : "tutorial");
        ContentFrame.Navigated += (_, _) =>
            DispatcherQueue.TryEnqueue(() => { if (ContentFrame.Content is DependencyObject d) UiLocalizer.Localize(d); });
        Nav.Loaded += Nav_Loaded;
    }

    private bool _welcomeShown;
    // 用户要求初次引导目前先不自动弹出；保留 ShowWelcomeAsync 供以后重新启用。
    private const bool AutoShowWelcomeOnLaunch = false;

    private async void Nav_Loaded(object sender, RoutedEventArgs e)
    {
        if (!AutoShowWelcomeOnLaunch || _welcomeShown || _startHidden) return;
        _welcomeShown = true;
        var settings = AppSettingsStore.Load();
        if (settings.WelcomeCompleted) return;
        await ShowWelcomeAsync(settings);
    }

    private void LocalizeChrome()
    {
        foreach (var item in Nav.MenuItems.Concat(Nav.FooterMenuItems))
            if (item is NavigationViewItem { Content: string s } nav) nav.Content = Loc.T(s);
    }

    public void ApplyAppearance(AppSettings settings)
    {
        if (Content is FrameworkElement root)
        {
            root.RequestedTheme = settings.Appearance switch
            {
                1 => ElementTheme.Light,
                2 => ElementTheme.Dark,
                _ => ElementTheme.Default,
            };
        }
        SystemBackdrop = settings.WindowEffect switch
        {
            0 => new MicaBackdrop(),
            1 => new DesktopAcrylicBackdrop(),
            _ => null,
        };
    }

    [DllImport("user32.dll")]
    private static extern uint GetDpiForWindow(IntPtr hwnd);

    /// <summary>Creates the tray icon (if enabled) and intercepts window close to hide instead of exit.</summary>
    public void EnableTray()
    {
        if (!_trayClosingHooked)
        {
            AppWindow.Closing += AppWindow_Closing;
            _trayClosingHooked = true;
        }
        SetTrayVisible(AppSettingsStore.Load().ShowTrayIcon);
    }

    public void SetTrayVisible(bool visible)
    {
        _trayEnabled = visible;
        if (visible)
        {
            if (_tray is not null) return;
            _tray = new MousePointer.Windows.Services.TrayIconService();
            _tray.OpenRequested += ShowFromTray;
            _tray.AboutRequested += () =>
            {
                ShowFromTray();
                NavigateTo("about");
            };
            _tray.ExitRequested += ExitFromTray;
        }
        else if (_tray is not null)
        {
            _tray.Dispose();
            _tray = null;
        }
    }

    public void StartHiddenToTray()
    {
        ShowWindow(_hwnd, 0); // SW_HIDE; startup launch stays in the tray without a visible window
    }

    private void AppWindow_Closing(AppWindow sender, AppWindowClosingEventArgs args)
    {
        if (_reallyExit) return;
        args.Cancel = true;
        if (_trayEnabled) HideToTray();
        else DispatcherQueue.TryEnqueue(ExitFromTray);
    }

    private void HideToTray(bool notify = false)
    {
        ShowWindow(_hwnd, 0);
        if (notify) _tray?.ShowHiddenNotification();
    }

    public void ShowFromTray()
    {
        ShowWindow(_hwnd, 9); // SW_RESTORE
        SetForegroundWindow(_hwnd);
        Activate();
    }

    /// <summary>Brings the window back and imports .poi files handed over by a file association/second launch.</summary>
    public async void OpenImportFiles(IReadOnlyList<string> paths)
    {
        try
        {
            ShowFromTray();
            NavigateTo("library");
            if (ContentFrame.Content is MousePointer.Windows.Pages.LibraryPage library)
                await library.ImportExternalFilesAsync(paths);
        }
        catch (Exception ex) when (ex is IOException or InvalidDataException or UnauthorizedAccessException)
        {
            // The library page reports import errors in its InfoBar; this is only a UI-navigation safety net.
        }
    }

    public void HideToTrayFromUserAction() => HideToTray(notify: true);

#if !STEAM_BUILD
    internal void RestartForUpdate()
    {
        _reallyExit = true;
        _tray?.Dispose();
        _tray = null;
        Close();
    }
#endif

    private bool _exiting;
    private async void ExitFromTray()
    {
        if (_exiting) return;
        _exiting = true;
        try
        {
            if (!await App.CloseEditorsAsync()) return;
            _reallyExit = true;
            _tray?.Dispose();
            _tray = null;
            Close();
        }
        finally { _exiting = false; }
    }

    private async void SidebarBilibili_Click(object sender, RoutedEventArgs e)
    {
        await ExternalLinkService.OpenAsync("https://space.bilibili.com/3099872", Nav.XamlRoot, sender as FrameworkElement);
    }

    private void CenterOnDisplay()
    {
        var display = DisplayArea.GetFromWindowId(AppWindow.Id, DisplayAreaFallback.Primary);
        if (display is null) return;
        var size = AppWindow.Size;
        var x = display.WorkArea.X + Math.Max(0, (display.WorkArea.Width - size.Width) / 2);
        var y = display.WorkArea.Y + Math.Max(0, (display.WorkArea.Height - size.Height) / 2);
        AppWindow.Move(new PointInt32(x, y));
    }

    private void Nav_SelectionChanged(NavigationView sender, NavigationViewSelectionChangedEventArgs args)
    {
        if (args.SelectedItemContainer?.Tag is string key)
            NavigateTo(key, fromSelection: true);
    }

    public void RefreshLibraryAfterEditorChange()
    {
        if (ContentFrame.Content is LibraryPage library) _ = library.RefreshAfterEditorChangeAsync();
    }

    internal void UpdateWorkshopTitle(WorkshopPage page, string? name = null)
    {
        if (!ReferenceEquals(ContentFrame.Content, page)) return;
        AppTitleBar.Subtitle = name ?? Loc.T("创意工坊");
        AppWindow.Title = $"{App.WindowTitle} — {AppTitleBar.Subtitle}";
    }

    public void ShowWorkshop(ulong? publishedId = null, ulong? authorId = null, string? authorName = null, string? tag = null)
    {
        ShowFromTray();
        NavigateTo("workshop");
        if (ContentFrame.Content is WorkshopPage workshop)
            workshop.ShowWorks(publishedId, authorId, authorName, tag);
    }

    public void NavigateTo(string key, bool fromSelection = false)
    {
#if !STEAM_BUILD
        if (key == "workshop") key = "library";
#endif
        if (!fromSelection)
        {
            Nav.SelectedItem = key switch
            {
                "library" => LibraryItem,
                "workshop" => WorkshopItem,
                "about" => AboutItem,
                "settings" => SettingsItem,
                _ => TutorialItem,
            };
        }

        var windowTitle = key switch
        {
            "library" => Loc.T("库"),
            "workshop" => Loc.T("创意工坊"),
            "about" => Loc.T("关于 MousePointer"),
            "settings" => Loc.T("设置"),
            _ => Loc.T("教程"),
        };
        AppTitleBar.Subtitle = windowTitle;
        AppWindow.Title = $"{App.WindowTitle} — {windowTitle}";
        if (_currentKey == key && ContentFrame.Content is not null) return;
        _currentKey = key;

        var pageType = key switch
        {
            "library" => typeof(LibraryPage),
            "workshop" => typeof(WorkshopPage),
            "about" => typeof(AboutPage),
            "settings" => typeof(SettingsPage),
            _ => typeof(TutorialPage),
        };
        ContentFrame.Navigate(pageType);
    }
}
