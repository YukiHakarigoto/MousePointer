using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using MousePointer.Core.Localization;
using MousePointer.Core.Windows;

namespace MousePointer.Windows.Pages;

public sealed partial class AppToast : UserControl
{
    private readonly Microsoft.UI.Dispatching.DispatcherQueueTimer _timer;

    public AppToast()
    {
        InitializeComponent();
        Surface.Translation = new(0, 0, 24);
        _timer = DispatcherQueue.CreateTimer();
        _timer.IsRepeating = false;
        _timer.Tick += (_, _) => Surface.Visibility = Visibility.Collapsed;
        Unloaded += (_, _) => { _timer.Stop(); Surface.Visibility = Visibility.Collapsed; };
    }

    public void Show(string title, string detail, InfoBarSeverity severity)
    {
        _timer.Stop();
        Heading.Text = Loc.T(title);
        Detail.Text = Loc.T(detail);
        Detail.Visibility = string.IsNullOrWhiteSpace(detail) ? Visibility.Collapsed : Visibility.Visible;
        var (glyph, brush) = severity switch
        {
            InfoBarSeverity.Success => ("\uE73E", "SystemFillColorSuccessBrush"),
            InfoBarSeverity.Warning => ("\uE7BA", "SystemFillColorCautionBrush"),
            InfoBarSeverity.Error => ("\uEA39", "SystemFillColorCriticalBrush"),
            _ => ("\uE946", "AccentTextFillColorPrimaryBrush")
        };
        Symbol.Glyph = glyph;
        Symbol.Foreground = (Brush)Application.Current.Resources[brush];
        Surface.Visibility = Visibility.Visible;
        _timer.Interval = TimeSpan.FromSeconds(severity is InfoBarSeverity.Error or InfoBarSeverity.Warning ? 4 : 2.4);
        _timer.Start();
    }

    public void Applied(string name, int count) =>
        Show(Loc.F("已应用「{0}」", name), Loc.F("{0} 个鼠标指针状态已生效", count), InfoBarSeverity.Success);

    public void Restored(CursorApplyResult result, InfoBarSeverity severity = InfoBarSeverity.Success)
    {
        if (result.Error is { Length: > 0 } error)
            Show(result.Success ? "没有找到需要恢复的鼠标指针备份" : "恢复失败", result.Success ? "" : error, InfoBarSeverity.Warning);
        else Show("已恢复系统默认鼠标指针", "", severity);
    }
}
