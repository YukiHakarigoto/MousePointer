using Microsoft.UI.Xaml;
using MousePointer.Core.Localization;
using MousePointer.Core.Models;
using MousePointer.Core.Services;
using MousePointer.Windows.Helpers;
using MousePointer.Windows.Services;
using MousePointer.Windows.ViewModels;
using Windows.System;

namespace MousePointer.Windows.Pages;

public sealed partial class LibraryPage
{
    private readonly WorkshopAuthorService _authors = new();
    private readonly Dictionary<ThemeCardItem, WorkshopItemInfo> _onlineItems = [];
    private ThemeMetadata? _detailProject;
    private WorkshopItemInfo? _detailWorkshop;

    private async Task LoadWorkshopItemsAsync(ThemeCardItem[] items)
    {
        foreach (var batch in items.GroupBy(i => i.Theme.WorkshopItemId!.Value).Chunk(50))
        {
            try
            {
                var works = await _workshop.FetchDetailsAsync(batch.Select(group => group.Key).ToArray());
                var changed = false;
                foreach (var group in batch)
                {
                    if (works.FirstOrDefault(work => work.Id == group.Key) is not { } online) continue;
                    foreach (var item in group)
                    {
                        if (!_allThemes.Contains(item)) continue;
                        if (item.Theme.IsReadOnly) item.Theme.WorkshopOwnerSteamId = online.OwnerSteamId;
                        var previous = item.DisplayName;
                        item.SetWorkshopTitle(online.Title);
                        changed |= previous != item.DisplayName;
                        _onlineItems[item] = online;
                        _ = ResolveAuthorAsync(item, online);
                    }
                }
                if (changed) ApplyFilterAndSort();
            }
            catch (Exception ex) when (ex is InvalidOperationException or TimeoutException) { }
        }
    }

    private async Task ResolveAuthorAsync(ThemeCardItem item, WorkshopItemInfo work)
    {
        var author = await _authors.AuthorAsync(work.OwnerSteamId);
        if (!_onlineItems.TryGetValue(item, out var current) || current != work) return;
        work.SetAuthor(author);
        item.SetWorkshopAuthor(author.Name);
        if (_selected == item && _detailProject != null) ShowWorkshopDetails(item, _detailProject);
    }

    private void ShowWorkshopDetails(ThemeCardItem item, ThemeMetadata project)
    {
        if (_selected != item || item.Theme.WorkshopItemId is not { } id) return;
        var local = project.Workshop;
        if (!_onlineItems.TryGetValue(item, out var work))
        {
            work = new WorkshopItemInfo
            {
                Id = id, OwnerSteamId = item.Theme.WorkshopOwnerSteamId ?? 0, Title = local?.Title ?? "",
                Description = local?.RemoteDescription ?? "", Tags = local?.RemoteTags?.ToArray() ?? []
            };
            SteamWorkshopService.ParseRemoteDescription(work);
            work.ItemVersion ??= local?.LastPublishedVersion ?? project.Version;
            work.AuthorUrl = work.AuthorUrl.Length > 0 ? work.AuthorUrl : project.AuthorUrl ?? "";
            work.ProjectUrl = work.ProjectUrl.Length > 0 ? work.ProjectUrl : project.ProjectUrl ?? "";
        }
        if (work.AuthorText == Loc.T("未知"))
        {
            var name = WorkshopPresentation.Persona(work.OwnerSteamId, local?.AuthorName)
                ?? WorkshopPresentation.Persona(work.OwnerSteamId, project.Author);
            work.SetAuthor(new WorkshopAuthor(name, work.Avatar));
        }
        _detailWorkshop = work;
        RemoteStats.Visibility = RemoteFacts.Visibility = Visibility.Visible;
        RemoteStats.SetItem(work, library: true);
        WorkshopFacts.Populate(RemoteFacts, work, OpenLibraryAuthor, OpenLibraryWorkshop, DetailOriginText.Text);
        DetailName.Text = string.IsNullOrWhiteSpace(work.Title) ? item.Name : work.Title;
        DetailByline.Text = work.AuthorText;
        UpdateSection.Visibility = string.IsNullOrWhiteSpace(work.ChangeNote) ? Visibility.Collapsed : Visibility.Visible;
        UpdateText.Text = work.ChangeNote;
        if (!string.IsNullOrWhiteSpace(work.PreviewUrl)) _ = LoadWorkshopCoverAsync(work);
        if (work.BodyDescription.Length != 0) DetailDescription.Text = work.BodyDescription;
        PopulateDetailTags(ProjectPublishing.UserTags(work.Tags.Concat(project.Tags ?? [])));
        PopulateDetailLinks(new ThemeMetadata { AuthorUrl = work.AuthorUrl, ProjectUrl = work.ProjectUrl });
    }

    private async Task LoadWorkshopCoverAsync(WorkshopItemInfo work)
    {
        try
        {
            var image = await WorkshopImages.LoadBitmapAsync(work.PreviewUrl);
            if (_detailWorkshop != work || image == null) return;
            WorkshopImages.CropCover(HeroCrop, work.CustomCover);
            WorkshopCover.Source = image;
            DetailImage.Visibility = Visibility.Collapsed;
        }
        catch (Exception ex) when (WorkshopImages.ImageError(ex)) { /* Keep the local preview. */ }
    }

    private async void OpenLibraryAuthor(object sender, RoutedEventArgs e)
    {
        if (_detailWorkshop is not { OwnerSteamId: > 0 } item) return;
        if (SteamService.Shared.IsAvailable)
            App.MainWindow?.ShowWorkshop(authorId: item.OwnerSteamId, authorName: item.AuthorText);
        else
            await ExternalLinkService.OpenAsync($"https://steamcommunity.com/profiles/{item.OwnerSteamId}/myworkshopfiles/?appid={SteamService.AppId}", XamlRoot, (FrameworkElement)sender);
    }

    private async void OpenLibraryWorkshop(object sender, RoutedEventArgs e)
    {
        if (_detailWorkshop is not { } item) return;
        if (SteamService.Shared.IsAvailable && await Launcher.LaunchUriAsync(new Uri($"steam://url/CommunityFilePage/{item.Id}"))) return;
        await ExternalLinkService.OpenAsync($"https://steamcommunity.com/sharedfiles/filedetails/?id={item.Id}", XamlRoot, (FrameworkElement)sender);
    }
}
