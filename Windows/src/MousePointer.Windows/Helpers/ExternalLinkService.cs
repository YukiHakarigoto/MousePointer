using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using MousePointer.Core.Localization;
using Windows.System;

namespace MousePointer.Windows.Helpers;

/// <summary>Shows the actual destination and asks before opening a third-party link.
/// Uses a lightweight Flyout anchored to the clicked button (macOS popover equivalent).</summary>
public static class ExternalLinkService
{
    private static Flyout? _activeFlyout;

    public static async Task OpenAsync(string url, XamlRoot xamlRoot, FrameworkElement? anchor = null)
    {
        if (!Uri.TryCreate(url, UriKind.Absolute, out var uri) || (uri.Scheme != Uri.UriSchemeHttps && uri.Scheme != Uri.UriSchemeHttp))
            return;

        if (anchor is not null)
        {
            _activeFlyout?.Hide();
            var flyout = new Flyout { Placement = FlyoutPlacementMode.Top, Content = BuildPrompt(uri) };
            if (flyout.Content is FrameworkElement panel && panel.Tag is ValueTuple<Button, Button> buttons)
            {
                buttons.Item1.Click += (_, _) => flyout.Hide();
                buttons.Item2.Click += async (_, _) => { flyout.Hide(); await Launcher.LaunchUriAsync(uri); };
            }
            _activeFlyout = flyout;
            flyout.Closed += (_, _) => { if (ReferenceEquals(_activeFlyout, flyout)) _activeFlyout = null; };
            flyout.ShowAt(anchor);
            return;
        }

        // Fallback for callers without a visual anchor.
        var dialog = new ContentDialog
        {
            Title = Loc.T("打开外部链接？"),
            Content = BuildPanel(uri),
            PrimaryButtonText = Loc.T("打开链接"),
            CloseButtonText = Loc.T("取消"),
            DefaultButton = ContentDialogButton.Close,
            XamlRoot = xamlRoot,
        };
        if (await dialog.ShowAsync() == ContentDialogResult.Primary)
            await Launcher.LaunchUriAsync(uri);
    }

    private static FrameworkElement BuildPrompt(Uri uri)
    {
        var panel = BuildPanel(uri);
        var actions = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, HorizontalAlignment = HorizontalAlignment.Right };
        var cancel = new Button { Content = Loc.T("取消") };
        var open = new Button { Content = Loc.T("打开链接"), Style = (Style)Application.Current.Resources["AccentButtonStyle"] };
        actions.Children.Add(cancel);
        actions.Children.Add(open);
        panel.Children.Add(actions);
        panel.Tag = (cancel, open);
        return panel;
    }

    private static StackPanel BuildPanel(Uri uri)
    {
        var panel = new StackPanel { Spacing = 8, MinWidth = 400, MaxWidth = 440 };
        panel.Children.Add(new TextBlock { Text = Loc.T("打开外部链接？"), FontWeight = Microsoft.UI.Text.FontWeights.SemiBold });
        panel.Children.Add(new TextBlock
        {
            Text = Loc.F("将离开 {0}，在默认浏览器中打开。", Loc.BrandName),
            TextWrapping = TextWrapping.Wrap,
            Foreground = (Microsoft.UI.Xaml.Media.Brush)Application.Current.Resources["TextFillColorSecondaryBrush"],
        });
        panel.Children.Add(new TextBlock
        {
            Text = uri.AbsoluteUri,
            IsTextSelectionEnabled = true,
            TextWrapping = TextWrapping.Wrap,
            Foreground = (Microsoft.UI.Xaml.Media.Brush)Application.Current.Resources["TextFillColorSecondaryBrush"],
        });
        panel.Children.Add(new TextBlock
        {
            Text = Loc.T("无法验证第三方网站的内容与安全性，请确认链接来源可信后再继续。"),
            FontSize = 12,
            TextWrapping = TextWrapping.Wrap,
            Foreground = (Microsoft.UI.Xaml.Media.Brush)Application.Current.Resources["TextFillColorSecondaryBrush"],
        });
        return panel;
    }
}
