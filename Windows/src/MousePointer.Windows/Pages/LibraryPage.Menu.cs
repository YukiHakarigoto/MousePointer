using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using MousePointer.Core.Localization;
using MousePointer.Core.Models;
using MousePointer.Core.Services;
using MousePointer.Windows.Services;
using MousePointer.Windows.ViewModels;
using Windows.ApplicationModel.DataTransfer;

namespace MousePointer.Windows.Pages;

public sealed partial class LibraryPage
{
    private readonly SteamWorkshopService _workshop = new();

    private static void ShowCardMore(object sender, bool show)
    {
        if (sender is FrameworkElement card && card.FindName("CardMore") is Button button)
            button.Opacity = show || button.FocusState == FocusState.Keyboard ? 1 : 0;
    }

    private void Card_Entered(object sender, PointerRoutedEventArgs e) => ShowCardMore(sender, true);
    private void Card_Exited(object sender, PointerRoutedEventArgs e) => ShowCardMore(sender, false);
    private void Card_Focused(object sender, RoutedEventArgs e) => ShowCardMore(sender, true);
    private void Card_Unfocused(object sender, RoutedEventArgs e) => ShowCardMore(sender, false);

    private void More_Click(object sender, RoutedEventArgs e)
    {
        if (sender is FrameworkElement anchor && (anchor.Tag as ThemeCardItem ?? _selected) is { } item)
            ShowMore(anchor, item);
    }

    private void CardMore_Tapped(object sender, RightTappedRoutedEventArgs e)
    {
        if (sender is not FrameworkElement { Tag: ThemeCardItem item } anchor) return;
        e.Handled = true;
        ShowMore(anchor, item);
    }

    // Capture the card that opened the menu. The inspector may have another project selected.
    private void ShowMore(FrameworkElement anchor, ThemeCardItem item)
    {
        var menu = new MenuFlyout();
        var theme = item.Theme;
        var origin = OriginOf(theme, CurrentSteamId);
        var mine = origin == LibraryOrigin.AuthoredByMe;
        var online = SteamService.Shared.IsAvailable;
        void Divider()
        {
            if (menu.Items.Count != 0) menu.Items.Add(new MenuFlyoutSeparator());
        }
        MenuFlyoutItem ActionItem(string title, Func<Task> action)
        {
            var entry = new MenuFlyoutItem { Text = Loc.T(title) };
            entry.Click += async (_, _) =>
            {
                try { await action(); }
                catch (Exception ex) { ShowStatus(entry.Text, ex.Message, InfoBarSeverity.Error); }
            };
            return entry;
        }

        if (!theme.IsReadOnly)
        {
            menu.Items.Add(ActionItem("重命名…", () => RenameDetailAsync(item)));
            menu.Items.Add(ActionItem("编辑项目", () => { App.OpenEditor(theme); return Task.CompletedTask; }));
            menu.Items.Add(ActionItem("复制项目", () => DuplicateDetailAsync(item)));
            Divider();
            var export = new MenuFlyoutSubItem { Text = Loc.T("导出") };
            export.Items.Add(ActionItem("导出为全平台鼠标指针", () => ExportPoiAsync(item)));
            export.Items.Add(ActionItem("导出为 Windows 鼠标指针", () => ExportWindowsAsync(item)));
            export.Items.Add(ActionItem("导出为 Linux 鼠标指针", () => ExportLinuxAsync(item)));
            menu.Items.Add(export);
        }
        else if (CurrentSteamId != 0 && theme.WorkshopOwnerSteamId == CurrentSteamId)
            menu.Items.Add(ActionItem("复制项目", () => DuplicateDetailAsync(item)));

        if ((theme.IsReadOnly || mine) && theme.WorkshopItemId is { } id)
        {
            Divider();
            var url = $"https://steamcommunity.com/sharedfiles/filedetails/?id={id}";
            menu.Items.Add(ActionItem("复制分享链接", () =>
            {
                var data = new DataPackage();
                data.SetText(url);
                Clipboard.SetContent(data);
                ShowStatus("已复制分享链接", "", InfoBarSeverity.Informational);
                return Task.CompletedTask;
            }));
            menu.Items.Add(ActionItem(online ? "在 Steam 中打开" : "在浏览器中打开", async () =>
            {
                if (online && await global::Windows.System.Launcher.LaunchUriAsync(new Uri($"steam://url/CommunityFilePage/{id}"))) return;
                await Helpers.ExternalLinkService.OpenAsync(url, XamlRoot, anchor);
            }));
            if (theme.WorkshopOwnerSteamId is { } owner && owner > 0)
            {
                var name = item.WorkshopAuthor ?? WorkshopPresentation.Persona(owner, theme.Author) ?? Loc.T("该作者");
                menu.Items.Add(ActionItem(Loc.F("查看「{0}」的更多作品", name), async () =>
                {
                    if (online) App.MainWindow?.ShowWorkshop(authorId: owner, authorName: name);
                    else await Helpers.ExternalLinkService.OpenAsync(
                        $"https://steamcommunity.com/profiles/{owner}/myworkshopfiles/?appid={SteamService.AppId}", XamlRoot, anchor);
                }));
            }
            Divider();
            menu.Items.Add(ActionItem(mine ? "从创意工坊下架此作品" : "取消订阅", () => RemoveWorkshopItemAsync(theme, id)));
        }
        else Divider();
        if (!theme.IsReadOnly) menu.Items.Add(ActionItem("删除", () => DeleteDetailAsync(item)));
        if (menu.Items.Count > 0) menu.ShowAt(anchor);
    }

    private async Task<bool> VerifyOwnershipAsync(ThemeSummary theme)
    {
        if (theme.WorkshopItemId is { } id && await _workshop.FetchDetailAsync(id) is { IsPublishedByCurrentUser: true } detail
            && detail.Id == id && detail.OwnerSteamId == CurrentSteamId && CurrentSteamId != 0) return true;
        ShowStatus("无法确认作品归属", "", InfoBarSeverity.Error);
        return false;
    }

    private async Task RemoveWorkshopItemAsync(ThemeSummary theme, ulong id)
    {
        var unsubscribe = theme.IsReadOnly;
        var dialog = new ContentDialog
        {
            XamlRoot = XamlRoot,
            Title = Loc.T(unsubscribe ? "取消订阅？" : "从创意工坊下架？"),
            Content = theme.Name + "\n" + Loc.T(unsubscribe
                ? "取消订阅会移除本地的订阅副本，不会删除线上作品。"
                : "这会永久删除 Steam 创意工坊上的这个作品，无法恢复；本地项目会保留。"),
            PrimaryButtonText = Loc.T(unsubscribe ? "取消订阅" : "永久下架"),
            CloseButtonText = Loc.T("返回"),
            DefaultButton = ContentDialogButton.Close
        };
        if (await dialog.ShowAsync() != ContentDialogResult.Primary) return;
        if (unsubscribe) await _workshop.UnsubscribeAsync(id);
        else
        {
            if (!await VerifyOwnershipAsync(theme)) return;
            await _workshop.DeleteItemAsync(id);
            await Task.Run(() => CursorLibraryService.DetachWorkshopItem(theme, id));
        }
        _workshop.RemoveWorkshopLibraryCopy(id);
        await ReloadAsync();
        ShowStatus(Loc.F(unsubscribe ? "已取消订阅「{0}」" : "已从创意工坊下架「{0}」", theme.Name), "", InfoBarSeverity.Success);
    }

    private void State_Entered(object sender, PointerRoutedEventArgs e)
    {
        if (sender is not FrameworkElement { Tag: DetailStateItem state } tile || state.Metadata is not { } meta) return;
        PopupName.Text = state.Name;
        PopupImage.Source = state.Preview;
        var facts = new List<string> { Loc.T(meta.FrameCount > 1 ? "动态鼠标指针" : "静态鼠标指针") };
        if (meta.FrameCount > 1)
        {
            facts.Add(Loc.F("{0} 帧", meta.FrameCount));
            var delay = meta.FrameDelaysMs.Count == 0 ? 0 : meta.FrameDelaysMs.Average();
            if (delay > 0) facts.Add($"{1000 / delay:0.#} FPS · {delay:0.#} ms");
        }
        facts.Add($"{Loc.T("尺寸")}  {meta.FrameWidth} × {meta.FrameHeight} px");
        facts.Add($"{Loc.T("热点")}  ({meta.Hotspot.X}, {meta.Hotspot.Y})");
        PopupFacts.Text = string.Join("\n", facts);
        StatePopup.Visibility = Visibility.Visible;
        StatePopup.Measure(new global::Windows.Foundation.Size(StatePopup.Width, double.PositiveInfinity));
        var pos = tile.TransformToVisual(HoverLayer).TransformPoint(default);
        var height = StatePopup.DesiredSize.Height;
        var left = pos.X - StatePopup.Width - 10;
        Canvas.SetLeft(StatePopup, left < 0 ? pos.X + tile.ActualWidth + 10 : left);
        Canvas.SetTop(StatePopup, Math.Clamp(pos.Y + (tile.ActualHeight - height) / 2, 0, Math.Max(0, HoverLayer.ActualHeight - height)));
    }

    private void State_Exited(object sender, PointerRoutedEventArgs e) => HidePopup();
    private void DetailScroll_ViewChanged(object sender, ScrollViewerViewChangedEventArgs e) => HidePopup();

    private void HidePopup()
    {
        StatePopup.Visibility = Visibility.Collapsed;
        PopupImage.Source = null;
    }
}
