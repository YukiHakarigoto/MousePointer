using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using MousePointer.Core.Localization;
using MousePointer.Core.Services;
using MousePointer.Windows.Services;

namespace MousePointer.Windows;

public sealed partial class MainWindow
{
    /// <summary>Multi-step first-run onboarding aligned with macOS WelcomeView.</summary>
    private async Task ShowWelcomeAsync(AppSettings settings)
    {
        var step = 0;
        while (true)
        {
            FrameworkElement content;
            string primary;
            string secondary;
            string close;
            if (step == 0)
            {
                var panel = new StackPanel { Spacing = 12, MinWidth = 440 };
                panel.Children.Add(new Image { Source = new BitmapImage(new Uri("ms-appx:///Assets/AppIcon.png")), Width = 72, Height = 72, HorizontalAlignment = HorizontalAlignment.Left });
                panel.Children.Add(new TextBlock { Text = Loc.T("给你的 Windows 换一套喜欢的鼠标指针。"), Style = (Style)Application.Current.Resources["TitleTextBlockStyle"], TextWrapping = TextWrapping.Wrap });
                panel.Children.Add(new TextBlock { Text = Loc.T("从鼠标指针库挑选、导入或新建一套鼠标指针，一键应用；随时可以恢复系统默认。"), Style = (Style)Application.Current.Resources["BodyTextBlockStyle"], Foreground = (Microsoft.UI.Xaml.Media.Brush)Application.Current.Resources["TextFillColorSecondaryBrush"], TextWrapping = TextWrapping.Wrap });
                content = panel;
                primary = Loc.T("下一步"); secondary = ""; close = Loc.T("跳过");
            }
            else if (step == 1)
            {
                var panel = new StackPanel { Spacing = 12, MinWidth = 460 };
                panel.Children.Add(new TextBlock { Text = Loc.T("导入的鼠标指针项目可以整组应用到系统，随时恢复默认。这里先拿你库里的第一个鼠标指针项目当例子。"), Style = (Style)Application.Current.Resources["BodyTextBlockStyle"], Foreground = (Microsoft.UI.Xaml.Media.Brush)Application.Current.Resources["TextFillColorSecondaryBrush"], TextWrapping = TextWrapping.Wrap });
                panel.Children.Add(await BuildWelcomeProjectPreviewAsync());
                content = panel;
                primary = Loc.T("下一步"); secondary = Loc.T("上一步"); close = Loc.T("跳过");
            }
            else if (step == 2)
            {
                var panel = new StackPanel { Spacing = 12, MinWidth = 440 };
                panel.Children.Add(new TextBlock { Text = Loc.T("登录 Windows 后自动在后台待命；需要时从系统托盘或文件关联打开。"), Style = (Style)Application.Current.Resources["BodyTextBlockStyle"], Foreground = (Microsoft.UI.Xaml.Media.Brush)Application.Current.Resources["TextFillColorSecondaryBrush"], TextWrapping = TextWrapping.Wrap });
                var toggle = new ToggleSwitch { Header = Loc.T("登录时自动启动"), IsOn = StartupService.IsEnabled(), OnContent = Loc.T("开启"), OffContent = Loc.IsEnglish ? "Off" : "关闭" };
                toggle.Toggled += (_, _) => StartupService.SetEnabled(toggle.IsOn);
                panel.Children.Add(toggle);
                panel.Children.Add(new TextBlock { Text = Loc.T("登录时自动启动，启动后只在托盘中运行。"), Style = (Style)Application.Current.Resources["CaptionTextBlockStyle"], Foreground = (Microsoft.UI.Xaml.Media.Brush)Application.Current.Resources["TextFillColorTertiaryBrush"], TextWrapping = TextWrapping.Wrap });
                content = panel;
                primary = Loc.T("下一步"); secondary = Loc.T("上一步"); close = Loc.T("跳过");
            }
            else
            {
                var panel = new StackPanel { Spacing = 12, MinWidth = 440 };
                panel.Children.Add(new TextBlock { Text = Loc.T("准备就绪。接下来想去哪里？之后随时可以从左侧导航切换。"), Style = (Style)Application.Current.Resources["BodyTextBlockStyle"], Foreground = (Microsoft.UI.Xaml.Media.Brush)Application.Current.Resources["TextFillColorSecondaryBrush"], TextWrapping = TextWrapping.Wrap });
                panel.Children.Add(new TextBlock { Text = Loc.T("导入 .poi 可以通过库页的「导入…」或直接把文件拖进窗口。"), Style = (Style)Application.Current.Resources["CaptionTextBlockStyle"], Foreground = (Microsoft.UI.Xaml.Media.Brush)Application.Current.Resources["TextFillColorTertiaryBrush"], TextWrapping = TextWrapping.Wrap });
                content = panel;
                primary = Loc.T("打开鼠标指针库"); secondary = Loc.T("打开设置"); close = Loc.T("完成");
            }

            var dialog = new ContentDialog
            {
                Title = step switch
                {
                    0 => Loc.T("欢迎使用 MousePointer"),
                    1 => Loc.T("看看鼠标指针项目长什么样"),
                    2 => Loc.T("启动选项"),
                    _ => Loc.T("准备就绪"),
                },
                Content = content,
                PrimaryButtonText = primary,
                SecondaryButtonText = secondary,
                CloseButtonText = close,
                DefaultButton = ContentDialogButton.Primary,
                XamlRoot = Nav.XamlRoot,
            };
            var result = await dialog.ShowAsync();
            if (result == ContentDialogResult.Primary)
            {
                if (step == 3) { CompleteWelcome(settings); _ = NavigateAfterWelcomeAsync("library"); return; }
                step++;
                continue;
            }
            if (result == ContentDialogResult.Secondary)
            {
                if (step == 3) { CompleteWelcome(settings); _ = NavigateAfterWelcomeAsync("settings"); return; }
                if (step > 0) step--;
                continue;
            }
            CompleteWelcome(settings);
            return;
        }
    }

    private async Task NavigateAfterWelcomeAsync(string key)
    {
        await Task.Delay(180);
        NavigateTo(key);
    }

    private void CompleteWelcome(AppSettings settings)
    {
        settings.WelcomeCompleted = true;
        try { AppSettingsStore.Save(settings); } catch { }
    }

    private static async Task<FrameworkElement> BuildWelcomeProjectPreviewAsync()
    {
        var card = new Border
        {
            Style = (Style)Application.Current.Resources["CardBorderStyle"],
            Padding = new Thickness(14),
        };
        try
        {
            var (theme, previewPng) = await Task.Run(() =>
            {
                var service = CursorLibraryService.CreateDefault();
                var first = service.ListThemes().FirstOrDefault();
                return (first, first is null ? null : ThemePreviewService.TryReadPreviewPng(first));
            });
            var panel = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 14 };
            if (theme is null)
            {
                panel.Children.Add(new TextBlock
                {
                    Text = Loc.T("库里还没有鼠标指针项目；可以先导入或新建，之后就会出现在这里。"),
                    TextWrapping = TextWrapping.Wrap,
                    Foreground = (Microsoft.UI.Xaml.Media.Brush)Application.Current.Resources["TextFillColorSecondaryBrush"],
                });
            }
            else
            {
                BitmapImage? image = null;
                if (previewPng is not null)
                {
                    try
                    {
                        using var stream = new MemoryStream(previewPng);
                        using var random = stream.AsRandomAccessStream();
                        image = new BitmapImage();
                        await image.SetSourceAsync(random);
                    }
                    catch (Exception ex) when (ex is IOException or ArgumentException) { }
                }
                if (image is not null) panel.Children.Add(new Image { Source = image, Width = 76, Height = 76, Stretch = Stretch.Uniform });
                var info = new StackPanel { Spacing = 4, VerticalAlignment = VerticalAlignment.Center };
                info.Children.Add(new TextBlock { Text = theme.Name, Style = (Style)Application.Current.Resources["BodyStrongTextBlockStyle"] });
                info.Children.Add(new TextBlock { Text = Loc.F("{0} 个状态 · {1} 帧", theme.StateCount, theme.FrameCount), Style = (Style)Application.Current.Resources["CaptionTextBlockStyle"], Foreground = (Microsoft.UI.Xaml.Media.Brush)Application.Current.Resources["TextFillColorSecondaryBrush"] });
                info.Children.Add(new TextBlock { Text = Loc.T("在库里点击卡片，就能查看详情并应用。"), Style = (Style)Application.Current.Resources["CaptionTextBlockStyle"], Foreground = (Microsoft.UI.Xaml.Media.Brush)Application.Current.Resources["TextFillColorSecondaryBrush"], TextWrapping = TextWrapping.Wrap });
                panel.Children.Add(info);
            }
            card.Child = panel;
        }
        catch (Exception ex) when (ex is IOException or InvalidDataException or UnauthorizedAccessException)
        {
            card.Child = new TextBlock { Text = Loc.T("无法读取鼠标指针库中的示例，可跳过这一步。"), TextWrapping = TextWrapping.Wrap };
        }
        return card;
    }
}
