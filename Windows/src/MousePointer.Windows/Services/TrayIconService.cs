using System.Drawing;
using MousePointer.Core.Localization;

namespace MousePointer.Windows.Services;

/// <summary>System tray icon/menu. Created on the UI thread after Loc is initialized.</summary>
public sealed class TrayIconService : IDisposable
{
    private readonly System.Windows.Forms.NotifyIcon _icon;
    private readonly System.Windows.Forms.ContextMenuStrip _menu;
    private readonly System.Windows.Forms.ToolStripMenuItem _openItem;
    private readonly System.Windows.Forms.ToolStripMenuItem _exitItem;

    public event Action? OpenRequested;
    public event Action? AboutRequested;
    public event Action? ExitRequested;

    public TrayIconService()
    {
        _menu = new System.Windows.Forms.ContextMenuStrip();
        _openItem = new System.Windows.Forms.ToolStripMenuItem { Text = Loc.T("打开主窗口") };
        _openItem.Click += (_, _) => OpenRequested?.Invoke();
        _exitItem = new System.Windows.Forms.ToolStripMenuItem { Text = Loc.T("退出") };
        _exitItem.Click += (_, _) => ExitRequested?.Invoke();
        _menu.Items.Add(_openItem);
        _menu.Items.Add(Loc.T("关于 MousePointer"), null, (_, _) => AboutRequested?.Invoke());
        _menu.Items.Add(new System.Windows.Forms.ToolStripSeparator());
        _menu.Items.Add(_exitItem);
        Icon icon;
        try { icon = Icon.ExtractAssociatedIcon(Environment.ProcessPath ?? "") ?? SystemIcons.Application; }
        catch { icon = SystemIcons.Application; }
        _icon = new System.Windows.Forms.NotifyIcon
        {
            Icon = icon,
            Text = Loc.BrandName,
            ContextMenuStrip = _menu,
            Visible = true,
        };
        _icon.DoubleClick += (_, _) => OpenRequested?.Invoke();
    }

    public void SetVisible(bool visible)
    {
        try { _icon.Visible = visible; } catch { }
    }

    public void ShowHiddenNotification()
    {
        try
        {
            _icon.ShowBalloonTip(2000, Loc.BrandName, Loc.T("MousePointer 仍在后台运行。双击托盘图标可重新打开；右键可退出。"), System.Windows.Forms.ToolTipIcon.Info);
        }
        catch { }
    }

    public void Dispose()
    {
        try { _icon.Visible = false; } catch { }
        _icon.Dispose();
        _menu.Dispose();
    }
}
