using System.Runtime.InteropServices;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Navigation;
using MousePointer.Core.Localization;
using MousePointer.Core.Models;
using MousePointer.Windows.Pages;
using Windows.Graphics;

namespace MousePointer.Windows;

/// <summary>Separate editor window, matching macOS openWindow(value:) behavior.</summary>
public sealed partial class EditorWindow : Window
{
    private readonly ThemeSummary _theme;
    private bool _allowClose;
    private bool _closing;
    private EditorPage? _page;

    [DllImport("user32.dll")]
    private static extern uint GetDpiForWindow(IntPtr hwnd);

    public EditorWindow(ThemeSummary theme)
    {
        _theme = theme;
        InitializeComponent();
        Title = $"{App.WindowTitle} — {theme.Name}";
        ExtendsContentIntoTitleBar = true;
        App.MatchCaptionToTheme(this, EditorFrame);
        if (App.MainWindow?.Content is FrameworkElement main) EditorFrame.RequestedTheme = main.RequestedTheme;
        try { AppWindow.SetIcon(Path.Combine(AppContext.BaseDirectory, "Assets", "AppIcon.ico")); } catch { }
        var hwnd = WinRT.Interop.WindowNative.GetWindowHandle(this);
        var scale = GetDpiForWindow(hwnd) / 96.0;
        var area = DisplayArea.GetFromWindowId(AppWindow.Id, DisplayAreaFallback.Primary).WorkArea;
        if (AppWindow.Presenter is OverlappedPresenter presenter)
        {
            presenter.PreferredMinimumWidth = Math.Min(area.Width, (int)(850 * scale));
            presenter.PreferredMinimumHeight = Math.Min(area.Height, (int)(530 * scale));
        }
        AppWindow.Resize(new SizeInt32(Math.Min(area.Width, (int)(1120 * scale)), Math.Min(area.Height, (int)(730 * scale))));
        CenterOnDisplay();
        EditorFrame.Navigated += EditorFrame_Navigated;
        AppWindow.Closing += EditorWindow_Closing;
        Closed += EditorWindow_Closed;
        EditorFrame.Navigate(typeof(EditorPage), theme);
        Activate();
    }

    public string StoragePath => _theme.StoragePath;

    private void CenterOnDisplay()
    {
        var display = DisplayArea.GetFromWindowId(AppWindow.Id, DisplayAreaFallback.Primary);
        if (display is null) return;
        var size = AppWindow.Size;
        var x = display.WorkArea.X + Math.Max(0, (display.WorkArea.Width - size.Width) / 2);
        var y = display.WorkArea.Y + Math.Max(0, (display.WorkArea.Height - size.Height) / 2);
        AppWindow.Move(new PointInt32(x, y));
    }

    private void EditorFrame_Navigated(object sender, NavigationEventArgs e)
    {
        if (EditorFrame.Content is EditorPage page)
        {
            _page = page;
            page.Owner = this;
            SetTitleBar(page.TitleBar);
        }
    }

    private async void EditorWindow_Closing(AppWindow sender, AppWindowClosingEventArgs args)
    {
        if (_allowClose) return;
        args.Cancel = true;
        if (_closing) return;
        _closing = true;
        try
        {
            var saved = _page is null || await _page.SaveBeforeCloseAsync();
            if (saved)
            {
                _allowClose = true;
                DispatcherQueue.TryEnqueue(Close);
            }
        }
        finally { _closing = false; }
    }

    private void EditorWindow_Closed(object sender, WindowEventArgs args)
    {
        if (_page is not null)
        {
            _page.CleanupForWindowClose();
            _page = null;
        }
        App.EditorWindowClosed(this);
        App.MainWindow?.RefreshLibraryAfterEditorChange();
    }

    public async Task<bool> TryCloseAsync()
    {
        if (_closing) return false;
        if (_page is not null && !await _page.SaveBeforeCloseAsync())
        {
            Activate();
            return false;
        }
        _allowClose = true;
        Close();
        return true;
    }
}
