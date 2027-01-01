using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using MousePointer.Core.Localization;
using MousePointer.Core.Services;
using MousePointer.Windows.Helpers;
using MousePointer.Windows.Services;
using static MousePointer.Windows.Services.WorkshopImages;

namespace MousePointer.Windows.Pages;

public sealed partial class WorkshopPage
{
    private int _previewIndex;

    private async Task LoadLocalMetadataAsync(WorkshopItemInfo item)
    {
        var path = SteamWorkshopService.LibraryPath(item.Id);
        if (!File.Exists(path)) return;
        try
        {
            var metadata = await Task.Run(() => CursorLibraryService.ReadPoi(path) is { } theme ? ThemeDetailService.Read(theme).Metadata : null);
            if (metadata == null || _selected != item) return;
            item.Tags = ProjectPublishing.UserTags(item.Tags.Concat(metadata.Tags ?? []));
            ShowTags(item.Tags);
            item.FallbackAuthor = WorkshopPresentation.Persona(item.OwnerSteamId, metadata.Author);
            if (item.AuthorText == Loc.T("未知")) await LoadAuthorAsync(item);
        }
        catch (Exception ex) when (ex is IOException or InvalidDataException or UnauthorizedAccessException or System.Text.Json.JsonException) { }
    }

    private void ShowFacts(WorkshopItemInfo item)
    {
        Stats.SetItem(item);
        WorkshopFacts.Populate(Facts, item, Author_Click, OpenPage_Click);
    }

    private void ShowTags(string[] tags)
    {
        TagSection.Visibility = Visible(tags.Length > 0);
        Tags.SetTags(tags, tag => ChangeScope(0, tag));
    }

    private async Task ShowPreviewAsync(int index)
    {
        var item = _selected;
        if (item == null) return;
        Gallery.Visibility = Visible(item.Previews.Count > 0);
        if (index < 0 || index >= item.Previews.Count) return;
        _previewIndex = index;
        Previous.IsEnabled = index > 0;
        Next.IsEnabled = index < item.Previews.Count - 1;
        var preview = item.Previews[index];
        OverviewImage.Source = null;
        PreviewButton.IsEnabled = preview.Video;
        GalleryStatus.Text = Loc.T(preview.Video ? "观看视频" : "加载中…");
        ToolTipService.SetToolTip(PreviewButton, Loc.T(preview.Video ? "观看视频" : "放大预览"));
        if (preview.Video) return;
        try
        {
            var bitmap = await LoadBitmapAsync(preview.Url);
            if (_selected != item || index != _previewIndex) return;
            OverviewImage.Source = bitmap;
            GalleryStatus.Text = "";
            PreviewButton.IsEnabled = bitmap != null;
        }
        catch (Exception ex) when (ImageError(ex))
        {
            if (_selected == item && index == _previewIndex) GalleryStatus.Text = Loc.T("预览加载失败");
        }
    }

    private async void Previous_Click(object sender, RoutedEventArgs e) => await ShowPreviewAsync(_previewIndex - 1);
    private async void Next_Click(object sender, RoutedEventArgs e) => await ShowPreviewAsync(_previewIndex + 1);
    private async void Preview_Click(object sender, RoutedEventArgs e)
    {
        if (_selected is not { } item || _previewIndex >= item.Previews.Count) return;
        var preview = item.Previews[_previewIndex];
        if (preview.Video) { await ExternalLinkService.OpenAsync(preview.Url, XamlRoot, PreviewButton); return; }
        if (OverviewImage.Source == null) return;
        var dialog = new ContentDialog
        {
            XamlRoot = XamlRoot, Title = item.DisplayTitle, CloseButtonText = Loc.T("关闭"),
            Content = new ScrollViewer
            {
                ZoomMode = ZoomMode.Enabled, MaxZoomFactor = 5, HorizontalScrollBarVisibility = ScrollBarVisibility.Auto,
                Content = new Image { Source = OverviewImage.Source, Stretch = Stretch.Uniform, Width = Math.Min(900, XamlRoot.Size.Width * .75) }
            }
        };
        dialog.Resources["ContentDialogMaxWidth"] = Math.Min(980, XamlRoot.Size.Width * .85);
        await dialog.ShowAsync();
    }
}
