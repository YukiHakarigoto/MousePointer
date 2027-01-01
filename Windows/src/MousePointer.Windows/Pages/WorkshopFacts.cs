using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using MousePointer.Core.Localization;
using MousePointer.Core.Services;
using MousePointer.Windows.Helpers;
using MousePointer.Windows.Services;

namespace MousePointer.Windows.Pages;

internal static class WorkshopFacts
{
    public static void Populate(StackPanel panel, WorkshopItemInfo item, RoutedEventHandler author,
        RoutedEventHandler openPage, string? source = null)
    {
        var root = panel.XamlRoot;
        static bool HasLink(string url) => !string.IsNullOrWhiteSpace(url) && ProjectPublishing.ValidLink(url);
        RoutedEventHandler Link(string url) => async (sender, _) =>
            await ExternalLinkService.OpenAsync(url, root, (FrameworkElement)sender);

        panel.Children.Clear();
        AddFact("作者", item.AuthorText, item.OwnerSteamId == 0 ? null : author);
        if (source != null) AddFact("来源", source);
        AddFact("类别", Loc.T("鼠标指针"));
        AddFact("作品 ID", item.Id.ToString());
        AddFact("发布时间", item.CreatedText);
        AddFact("最近更新", item.UpdatedText);
        AddFact("项目版本", item.ItemVersion is { } version ? "v" + version : Loc.T("未知"));
        AddFact("版权", string.IsNullOrWhiteSpace(item.LicenseText) ? Loc.T("保留所有权利（All Rights Reserved）") : item.LicenseText,
            HasLink(item.LicenseUrl) ? Link(item.LicenseUrl) : null);
        if (item.VoteCount > 0) AddFact("评价", Loc.F("{0} 赞 · {1} 踩", item.VotesUp, item.VotesDown));
        AddFact("创意工坊页面", Loc.T("在 Steam 查看"), openPage);
        if (HasLink(item.AuthorUrl)) AddFact("作者主页", Loc.T("打开"), Link(item.AuthorUrl));
        if (HasLink(item.ProjectUrl)) AddFact("作品宣传页", Loc.T("打开"), Link(item.ProjectUrl));

        void AddFact(string key, string value, RoutedEventHandler? click = null)
        {
            var row = new Grid { ColumnSpacing = 14, MinHeight = 36, Padding = new Thickness(0, 5, 0, 5),
                BorderThickness = new Thickness(0, 0, 0, 1), BorderBrush = (Brush)Application.Current.Resources["DividerStrokeColorDefaultBrush"] };
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            row.Children.Add(new TextBlock { Text = Loc.T(key), VerticalAlignment = VerticalAlignment.Center, FontSize = 13,
                Foreground = (Brush)Application.Current.Resources["TextFillColorSecondaryBrush"] });
            var text = new TextBlock { Text = value, TextWrapping = TextWrapping.Wrap, TextAlignment = TextAlignment.Right,
                IsTextSelectionEnabled = click == null, FontSize = 13 };
            FrameworkElement element = text;
            if (click != null)
            {
                var button = new HyperlinkButton { Content = text, Padding = new Thickness(0), MinHeight = 24 };
                button.Click += click;
                element = button;
            }
            element.HorizontalAlignment = HorizontalAlignment.Right;
            element.VerticalAlignment = VerticalAlignment.Center;
            Grid.SetColumn(element, 1);
            row.Children.Add(element);
            panel.Children.Add(row);
        }
    }
}
