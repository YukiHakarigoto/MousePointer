using System.Diagnostics;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using MousePointer.Windows.Localization;
using MousePointer.Core.Localization;
using MousePointer.Core.Services;
using MousePointer.Windows.Services;

namespace MousePointer.Windows.Pages;

public sealed partial class SettingsPage : Page
{
    private readonly AppSettings _settings = AppSettingsStore.Load();
    private bool _loading = true;

    public SettingsPage()
    {
        InitializeComponent();
#if !STEAM_BUILD
        UpdateSection.Visibility = Visibility.Visible;
        Loaded += (_, _) =>
        {
            UpdateManager.Shared.Changed += RenderUpdates;
            RenderUpdates();
        };
        Unloaded += (_, _) => UpdateManager.Shared.Changed -= RenderUpdates;
#endif
        AppearanceCombo.SelectedIndex = Math.Clamp(_settings.Appearance, 0, 2);
        // Persisted effect IDs are independent of the display order.
        var effect = Math.Clamp(_settings.WindowEffect, 0, 2);
        EffectCombo.SelectedItem = EffectCombo.Items.OfType<ComboBoxItem>().First(item => item.Tag as string == effect.ToString());
#if STEAM_BUILD
        StartPageCombo.Items.Add(new ComboBoxItem { Content = Loc.T("创意工坊") });
#endif
        StartPageCombo.SelectedIndex = _settings.StartPage switch
        {
            "tutorial" => 0,
            "workshop" when StartPageCombo.Items.Count > 2 => 2,
            _ => 1
        };
        LanguageCombo.SelectedIndex = (_settings.Language == "" ? Loc.Language : _settings.Language) == "en" ? 1 : 0;
        StartupToggle.IsOn = StartupService.IsEnabled();
        TrayIconToggle.IsOn = _settings.ShowTrayIcon;
        UpdateAssociationStatus();
        _loading = false;
        Loaded += (_, _) => UiLocalizer.Localize(this);
    }

    private void CheckUpdates_Click(object sender, RoutedEventArgs e)
    {
#if !STEAM_BUILD
        _ = UpdateManager.Shared.CheckAsync(true);
#endif
    }

    private void InstallUpdate_Click(object sender, RoutedEventArgs e)
    {
#if !STEAM_BUILD
        _ = UpdateManager.Shared.InstallAsync();
#endif
    }

    private void AutoUpdate_Toggled(object sender, RoutedEventArgs e)
    {
#if !STEAM_BUILD
        if (IsLoaded) UpdateManager.Shared.Enable(AutoUpdateToggle.IsOn);
#endif
    }

#if !STEAM_BUILD
    private void RenderUpdates()
    {
        var state = UpdateManager.Shared;
        InstalledVersionText.Text = Loc.F("当前版本 {0}", state.Installed.ToString(3));
        UpdateStatusText.Text = state.Message;
        AutoUpdateToggle.IsOn = state.Automatic;
        AutoUpdateToggle.IsEnabled = !state.Installing;
        CheckUpdatesButton.IsEnabled = !state.Busy;
        ReleasePageLink.NavigateUri = state.Page;
        InstallUpdateButton.Visibility = state.CanInstall ? Visibility.Visible : Visibility.Collapsed;
        InstallUpdateButton.IsEnabled = !state.Busy;
    }
#endif

    private void Appearance_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_loading) return;
        _settings.Appearance = Math.Clamp(AppearanceCombo.SelectedIndex, 0, 2);
        AppSettingsStore.Save(_settings);
        App.MainWindow?.ApplyAppearance(_settings);
    }

    private void Effect_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_loading) return;
        if (EffectCombo.SelectedItem is not ComboBoxItem { Tag: string id } || !int.TryParse(id, out var effect)) return;
        _settings.WindowEffect = effect;
        AppSettingsStore.Save(_settings);
        App.MainWindow?.ApplyAppearance(_settings);
    }

    private void StartPage_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_loading) return;
        _settings.StartPage = StartPageCombo.SelectedIndex switch { 0 => "tutorial", 2 => "workshop", _ => "library" };
        AppSettingsStore.Save(_settings);
    }

    private void TrayIcon_Toggled(object sender, RoutedEventArgs e)
    {
        if (_loading) return;
        _settings.ShowTrayIcon = TrayIconToggle.IsOn;
        AppSettingsStore.Save(_settings);
        App.MainWindow?.SetTrayVisible(_settings.ShowTrayIcon);
    }

    private async void OpenCursorSettings_Click(object sender, RoutedEventArgs e)
    {
        try { await global::Windows.System.Launcher.LaunchUriAsync(new Uri("ms-settings:easeofaccess-mousepointer")); } catch { }
    }

    private async void Language_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_loading) return;
        var selected = LanguageCombo.SelectedIndex == 1 ? "en" : "zh-Hans";
        if (selected == (_settings.Language == "" ? Loc.Language : _settings.Language)) return;
        _settings.Language = selected;
        AppSettingsStore.Save(_settings);
        if (selected == Loc.Language) return;
        var dialog = new ContentDialog
        {
            Title = Loc.T("界面语言已更改"),
            Content = Loc.T("语言将在重新启动 MousePointer 后生效。"),
            PrimaryButtonText = Loc.T("立即重启"),
            CloseButtonText = Loc.T("稍后"),
            DefaultButton = ContentDialogButton.Primary,
            XamlRoot = XamlRoot,
        };
        if (await dialog.ShowAsync() == ContentDialogResult.Primary && await App.CloseEditorsAsync())
        {
            // A successful restart terminates this process. Keep the window open on failure.
            try
            {
                var reason = Microsoft.Windows.AppLifecycle.AppInstance.Restart(string.Empty);
                if (reason == global::Windows.ApplicationModel.Core.AppRestartFailureReason.RestartPending) return;
                System.Diagnostics.Debug.WriteLine($"Restart failed: {reason}");
            }
            catch (Exception ex) { System.Diagnostics.Debug.WriteLine(ex); }

            await new ContentDialog
            {
                Title = Loc.T("无法自动重启"),
                Content = Loc.T("语言设置已保存。请退出并重新打开 MousePointer。"),
                CloseButtonText = Loc.T("关闭"),
                XamlRoot = XamlRoot,
            }.ShowAsync();
        }
    }



    private void UpdateAssociationStatus()
    {
        FileAssociationStatusText.Text = FileAssociationService.IsRegistered()
            ? Loc.T("已登记 .poi 打开方式")
            : Loc.T("尚未登记 .poi 打开方式");
    }

    private void Associate_Click(object sender, RoutedEventArgs e)
    {
        if (FileAssociationService.Register(setDefault: true)) UpdateAssociationStatus();
        else FileAssociationStatusText.Text = Loc.T("无法登记 .poi 打开方式，请检查权限。");
    }

    private void Startup_Toggled(object sender, RoutedEventArgs e)
    {
        if (_loading) return;
        if (StartupService.SetEnabled(StartupToggle.IsOn))
        {
            StartupHintText.Text = Loc.T("登录 Windows 后自动启动，启动后只在托盘中运行。");
        }
        else
        {
            _loading = true;
            StartupToggle.IsOn = StartupService.IsEnabled();
        TrayIconToggle.IsOn = _settings.ShowTrayIcon;
        UpdateAssociationStatus();
            _loading = false;
            StartupHintText.Text = Loc.T("无法修改开机启动设置。");
        }
    }
}
