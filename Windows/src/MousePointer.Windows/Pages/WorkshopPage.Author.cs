using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using MousePointer.Core.Localization;
using MousePointer.Core.Services;
using MousePointer.Windows.Helpers;
using MousePointer.Windows.Services;

namespace MousePointer.Windows.Pages;

public sealed partial class WorkshopPage
{
    private string _bio = "";
    private bool _expanded;
    private int _profileRequest;

    private static WorkshopItemInfo[] SortWorks(IEnumerable<WorkshopItemInfo> works, WorkshopSort sort) =>
        (sort switch
        {
            WorkshopSort.Popular => works.OrderByDescending(w => w.Score).ThenByDescending(w => w.VotesUp),
            WorkshopSort.MostSubscribed => works.OrderByDescending(w => w.Subscriptions),
            WorkshopSort.RecentlyUpdated => works.OrderByDescending(w => w.TimeUpdated),
            WorkshopSort.TopRated => works.OrderByDescending(w => w.VotesUp),
            _ => works.OrderByDescending(w => w.TimeCreated)
        }).ThenByDescending(w => w.TimeCreated).ToArray();

    private async Task LoadAuthorAsync(WorkshopItemInfo item)
    {
        var author = await _authors.AuthorAsync(item.OwnerSteamId);
        item.SetAuthor(author with { Name = author.Name ?? item.FallbackAuthor });
        if (_selected == item) ShowFacts(item);
    }

    private void Author_Click(object sender, RoutedEventArgs e)
    {
        if (_selected is { OwnerSteamId: > 0 } item)
            EnterAuthor(item.OwnerSteamId, item.AuthorText);
    }

    private void EnterAuthor(ulong id, string? name)
    {
        if (_authorId == id)
        {
            ClearWorkshopSelection();
            ScrollToTop();
            return;
        }
        _returnItem = _selected?.Id;
        _publishedId = null;
        _authorId = id;
        _changingScope = true;
        SortCombo.SelectedIndex = (int)WorkshopSort.Recent;
        _changingScope = false;
        ClearWorkshopSelection();
        ProfileName.Text = WorkshopPresentation.Persona(id, name) ?? Loc.T("未知");
        App.MainWindow?.UpdateWorkshopTitle(this, ProfileName.Text);
        ProfileAvatar.ProfilePicture = null;
        Bio.Visibility = Visibility.Collapsed;
        UpdateToolbar();
        _ = LoadProfileAsync(id);
        if (_loaded) _ = LoadAsync();
        ScrollToTop();
    }

    private async Task LoadProfileAsync(ulong id)
    {
        var request = ++_profileRequest;
        var profileTask = _authors.ProfileAsync(id);
        var author = await _authors.AuthorAsync(id);
        if (_authorId != id || request != _profileRequest) return;
        ProfileAvatar.ProfilePicture = author.Avatar;
        ProfileName.Text = author.Name ?? ProfileName.Text;
        App.MainWindow?.UpdateWorkshopTitle(this, ProfileName.Text);
        var profile = await profileTask;
        if (_authorId != id || request != _profileRequest) return;
        if (profile == null) { Bio.Visibility = Visibility.Collapsed; return; }
        if (author.Name == null && profile.Name != null) ProfileName.Text = profile.Name;
        Headline.Text = profile.Headline;
        Headline.Visibility = Visible(profile.Headline.Length != 0);
        _bio = profile.Summary;
        _expanded = false;
        RefreshBio();
        ProfileLinks.Children.Clear();
        foreach (var uri in profile.Links)
        {
            var button = new Button { Content = uri.Host, FontSize = 12, CornerRadius = new CornerRadius(14), Padding = new Thickness(10, 4, 10, 4) };
            ToolTipService.SetToolTip(button, uri.AbsoluteUri);
            button.Click += async (_, _) => await ExternalLinkService.OpenAsync(uri.AbsoluteUri, XamlRoot, button);
            ProfileLinks.Children.Add(button);
        }
        Bio.Visibility = Visible(_bio.Length > 0 || profile.Headline.Length > 0 || profile.Links.Count > 0);
    }

    private void RefreshBio()
    {
        Summary.Text = _bio.Length > 220 && !_expanded ? _bio[..(char.IsHighSurrogate(_bio[219]) ? 219 : 220)] + "…" : _bio;
        Summary.Visibility = Visible(_bio.Length > 0);
        ExpandBio.Content = Loc.T(_expanded ? "收起" : "展开");
        ExpandBio.Visibility = Visible(_bio.Length > 220);
    }

    private void ExpandBio_Click(object sender, RoutedEventArgs e)
    {
        _expanded = !_expanded;
        RefreshBio();
    }

    private async void Profile_Click(object sender, RoutedEventArgs e)
    {
        if (_authorId is { } id)
            await ExternalLinkService.OpenAsync($"https://steamcommunity.com/profiles/{id}", XamlRoot, (FrameworkElement)sender);
    }

    private void Back_Click(object sender, RoutedEventArgs e)
    {
        _authorId = null;
        App.MainWindow?.UpdateWorkshopTitle(this);
        _changingScope = true;
        SortCombo.SelectedIndex = _sort;
        _changingScope = false;
        ClearWorkshopSelection();
        _ = LoadAsync();
    }

    private void ScrollToTop()
    {
        if (ItemGrid.ItemsPanelRoot is not null)
            for (DependencyObject? parent = ItemGrid.ItemsPanelRoot; parent != null; parent = Microsoft.UI.Xaml.Media.VisualTreeHelper.GetParent(parent))
            {
                if (parent is not ScrollViewer scroll) continue;
                scroll.ChangeView(null, 0, null, true);
                break;
            }
    }
}
