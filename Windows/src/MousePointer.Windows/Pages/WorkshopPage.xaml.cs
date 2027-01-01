using System.Collections.ObjectModel;
using static MousePointer.Windows.Services.WorkshopImages;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Input;
using MousePointer.Core.Localization;
using MousePointer.Core.Services;
using MousePointer.Core.Windows;
using MousePointer.Windows.Helpers;
using MousePointer.Windows.Localization;
using MousePointer.Windows.Services;
using Windows.System;

namespace MousePointer.Windows.Pages;

public sealed partial class WorkshopPage : Page
{
    private readonly SteamWorkshopService _service = new();
    private enum WorkshopCardMode { BackgroundCover, AppCover, CursorStates }
    private readonly AppSettings _settings = AppSettingsStore.Load();
    private WorkshopCardMode _cardMode = WorkshopCardMode.BackgroundCover;
    private bool _uiReady;
    private WorkshopItemInfo? _selected;
    private readonly HashSet<WorkshopItemInfo> _loadingStates = [];
    private int _request;
    private ulong? _publishedId;
    private ulong? _authorId;
    private bool _changingScope;
    private readonly WorkshopAuthorService _authors = new();
    private readonly Microsoft.UI.Dispatching.DispatcherQueueTimer _searchTimer;
    private readonly Microsoft.UI.Dispatching.DispatcherQueueTimer _downloadTimer;
    private string? _tag;
    private bool _matchMetadata;
    private int _page;
    private int _sort;
    private bool _loading;
    private ulong? _returnItem;
    private bool _loaded;

    public ObservableCollection<WorkshopItemInfo> Items { get; } = [];

    public WorkshopPage()
    {
        InitializeComponent();
        _downloadTimer = DispatcherQueue.CreateTimer();
        _downloadTimer.Interval = TimeSpan.FromSeconds(1);
        _downloadTimer.Tick += (_, _) =>
        {
            if (!_loaded || _busy) return;
            foreach (var item in Items) item.RefreshDownloadState();
            UpdateBanner();
            RefreshActions();
        };
        _searchTimer = DispatcherQueue.CreateTimer();
        _searchTimer.IsRepeating = false;
        _searchTimer.Interval = TimeSpan.FromMilliseconds(420);
        _searchTimer.Tick += async (_, _) => await LoadAsync();
        Unloaded += (_, _) => { SteamService.Shared.StateChanged -= SteamChanged; _searchTimer.Stop(); _downloadTimer.Stop(); ++_request; _loaded = false; };
        _cardMode = _settings.WorkshopDisplayMode switch { 1 => WorkshopCardMode.AppCover, 2 => WorkshopCardMode.CursorStates, _ => WorkshopCardMode.BackgroundCover };
        WorkshopCardSizeSlider.Value = Math.Clamp(_settings.WorkshopCardWidth, WorkshopCardSizeSlider.Minimum, WorkshopCardSizeSlider.Maximum);
        DetailDescription.IsTextTrimmedChanged += (_, _) => UpdateDescriptionToggle();
        _uiReady = true;
        UpdateCardModeButtons();
        Loaded += WorkshopPage_Loaded;
        Loaded += (_, _) => UiLocalizer.Localize(this);
    }

    private async void WorkshopPage_Loaded(object sender, RoutedEventArgs e)
    {
        if (_loaded) return;
        _loaded = true;
        SteamService.Shared.StateChanged += SteamChanged;
        await LoadAsync();
    }

    private void SteamChanged()
    {
        if (_loaded && UnavailablePanel.Visibility == Visibility.Visible) _ = LoadAsync();
    }

    public void ShowWorks(ulong? publishedId, ulong? authorId, string? authorName, string? tag = null)
    {
        if (!string.IsNullOrWhiteSpace(tag)) { ChangeScope(0, tag); return; }
        if (authorId is > 0)
        {
            EnterAuthor(authorId.Value, authorName);
            return;
        }
        _publishedId = publishedId;
        if (publishedId != null) WorkshopImages.Refresh();
        ChangeScope(2);
    }

    private void ChangeScope(int index, string? tag = null)
    {
        _changingScope = true;
        _authorId = _returnItem = null;
        App.MainWindow?.UpdateWorkshopTitle(this);
        if (index != 2) _publishedId = null;
        ClearWorkshopSelection();
        ScopeCombo.SelectedIndex = index;
        SortCombo.SelectedIndex = _sort;
        _tag = tag;
        SearchBox.Text = tag ?? "";
        _changingScope = false;
        UpdateToolbar();
        if (_loaded) _ = LoadAsync();
    }

    private static Visibility Visible(bool visible) => visible ? Visibility.Visible : Visibility.Collapsed;

    private void UpdateToolbar()
    {
        var author = _authorId != null;
        var index = ScopeCombo.SelectedIndex;
        var compact = Browser.ActualWidth < (Loc.IsEnglish ? 652 : 514);
        Scopes.Visibility = Visible(!author && !compact);
        ScopeCombo.Visibility = Visible(!author && compact);
        AllScope.IsChecked = index == 0;
        SubscribedScope.IsChecked = index == 1;
        MineScope.IsChecked = index == 2;
        AuthorPanel.Visibility = BackButton.Visibility = Visible(author);
        SearchBox.Visibility = Visible(!author && index == 0);
        SortCombo.Visibility = Visible(author || index == 0);
        SortCombo.IsEnabled = author || string.IsNullOrWhiteSpace(SearchBox.Text);
        ToolTipService.SetToolTip(SortCombo, Loc.T(SortCombo.IsEnabled ? "排序方式" : "搜索时由 Steam 按相关度排序"));
        WorkshopCardSizeSlider.Width = Browser.ActualWidth < 435 ? 68 : 110;
    }

    private void Browser_SizeChanged(object sender, SizeChangedEventArgs args)
    {
        if (_uiReady) UpdateToolbar();
    }

    private double _width = 350;
    private void ResizeDetail()
    {
        DetailPanel.Width = Math.Clamp(_width, 300, Math.Clamp(Root.ActualWidth - 394, 300, 560));
    }

    private void Root_SizeChanged(object sender, SizeChangedEventArgs args)
    {
        if (_uiReady) ResizeDetail();
    }

    private void Splitter_DragDelta(object sender, DragDeltaEventArgs args)
    {
        _width = DetailPanel.Width - args.HorizontalChange;
        ResizeDetail();
    }

    private async Task LoadAsync(bool append = false)
    {
        _searchTimer.Stop();
        var request = ++_request;
        var scope = ScopeCombo.SelectedIndex;
        var author = _authorId;
        var publication = scope == 2 ? _publishedId : null;
        var search = SearchBox.Text.Trim();
        var sort = (WorkshopSort)SortCombo.SelectedIndex;
        var page = append ? _page + 1 : 1;
        var previous = _selected?.Id;
        _loading = true;
        UpdateToolbar();
        EmptyPanel.Visibility = Updates.Visibility = MoreButton.Visibility = Visibility.Collapsed;
        FooterText.Text = append ? Loc.T("正在加载更多…") : "";
        if (!append)
        {
            ScrollToTop();
            _matchMetadata = false;
            _page = 0;
            Items.Clear();
            SteamStatusText.Text = Loc.T("加载中…");
            if (author != null) ProfileCount.Text = SteamStatusText.Text;
        }
        if (!SteamService.Shared.IsAvailable)
        {
            _loading = false;
            SteamStatusText.Text = "";
            UnavailablePanel.Visibility = Visibility.Visible;
            UnavailableText.Text = SteamService.Shared.IsInitialized
                ? Loc.T("当前 Steam 账号没有 MousePointer 的使用授权。")
                : SteamService.Shared.LastError ?? Loc.T("正在连接 Steam…");
            return;
        }
        UnavailablePanel.Visibility = Visibility.Collapsed;
        try
        {
            uint total = 0;
            IReadOnlyList<WorkshopItemInfo> result;
            if (author != null)
            {
                var works = new List<WorkshopItemInfo>();
                do
                {
                    var batch = await _service.QueryUserAsync(false, page, author, n => total = n);
                    if (request != _request) return;
                    works.AddRange(batch.Where(item => item.OwnerSteamId == author));
                    if (batch.Count == 0 || page * 50 >= total || page >= 50) break;
                    page++;
                } while (true);
                result = SortWorks(works, sort);
            }
            else if (scope == 1) result = await _service.QueryUserAsync(true);
            else if (scope == 2) result = await _service.QueryUserAsync(false, page, total: n => total = n);
            else
            {
                var tag = _tag;
                result = _matchMetadata ? [] :
                    await _service.QueryAllAsync(sort, tag == null ? search : null, tag, page, n => total = n);
                if (request != _request) return;
                // Steam can return zero for tags present in the work's metadata. Match the same
                // tags the inspector shows, using only works returned by the current user's public query.
                if (tag != null && (_matchMetadata || (page == 1 && result.Count == 0 && total == 0)))
                {
                    _matchMetadata = true;
                    var matches = new List<WorkshopItemInfo>();
                    do
                    {
                        var batch = await _service.QueryAllAsync(sort, null, null, page, n => total = n);
                        if (request != _request) return;
                        matches.AddRange(batch.Where(work => WorkshopPresentation.HasTag(work.Tags, tag)));
                        if (batch.Count == 0 || page * 50 >= total || matches.Count > 0) break;
                        page++;
                    } while (true);
                    result = matches;
                }
            }
            if (request != _request) return;
            var more = (author != null || scope != 1) && result.Count > 0 && page * 50 < total;
            if (publication is { } id && !result.Any(item => item.Id == id))
            {
                // A new publication can still be unindexed, or an updated work can be on a later page.
                var fresh = await _service.FetchDetailAsync(id);
                if (request != _request) return;
                if (fresh?.Id != id || !fresh.IsPublishedByCurrentUser)
                    throw new InvalidOperationException(Loc.T("无法读取刚发布的作品，请刷新后重试。"));
                result = [fresh, .. result];
            }
            _publishedId = null;
            _page = page;
            if (append && author != null)
            {
                result = SortWorks(Items.Concat(result).DistinctBy(i => i.Id), sort);
                Items.Clear();
            }
            var known = Items.Select(item => item.Id).ToHashSet();
            foreach (var item in result.Where(item => known.Add(item.Id)))
            {
                Items.Add(item);
                _ = LoadAuthorAsync(item);
                _ = LoadThumbnailAsync(item);
            }
            ApplyWorkshopCardWidth();
            var target = Items.FirstOrDefault(item => item.Id == (publication ?? previous));
            if (target != null) ItemGrid.SelectedItem = target;
            var scroll = target ?? (author == null ? Items.FirstOrDefault(item => item.Id == _returnItem) : null);
            if (author == null) _returnItem = null;
            if (!append && scroll != null)
            {
                ItemGrid.UpdateLayout();
                ItemGrid.ScrollIntoView(scroll);
            }
            total = Math.Max(total, (uint)Items.Count);
            SteamStatusText.Text = Loc.F("共 {0} 个作品", total);
            if (_matchMetadata) total = (uint)Items.Count;
            if (author != null) ProfileCount.Text = SteamStatusText.Text;
            else if (scope == 1)
                SteamStatusText.Text = Items.Count == 0 ? Loc.T("还没有订阅作品") : Loc.F("已加载 {0} 个订阅作品", Items.Count);
            else if (scope == 0 && search.Length > 0)
                SteamStatusText.Text = Loc.F(_matchMetadata && more ? "「{0}」已加载 {1} 个结果" : "「{0}」共 {1} 个结果", search, total);
            UpdateBanner();
            MoreButton.Content = Loc.T("加载更多");
            MoreButton.Visibility = Visible(more);
            FooterText.Text = more || Items.Count == 0 ? "" : Loc.T("已经到底了");
            if (Items.Count == 0) ShowEmpty(scope, search);
        }
        catch (Exception ex) when (ex is InvalidOperationException or TimeoutException)
        {
            if (request != _request) return;
            if (!append) SteamStatusText.Text = "";
            FooterText.Text = Loc.T("读取创意工坊失败");
            MoreButton.Content = Loc.T("重试");
            MoreButton.Visibility = Visibility.Visible;
            ShowStatus(Loc.T("读取创意工坊失败"), ex.Message, InfoBarSeverity.Error);
        }
        finally { if (request == _request) _loading = false; }
    }

    private void ShowEmpty(int scope, string search)
    {
        if (_authorId != null) { FooterText.Text = Loc.T("该作者还没有发布作品"); return; }
        var (title, detail) = scope switch
        {
            0 when search.Length > 0 => (Loc.F("没有匹配「{0}」的作品", search), "换个关键词试试，或者清空搜索框浏览全部作品。"),
            1 => ("还没有订阅任何作品", "在「全部作品」里挑一个喜欢的，订阅并下载后会自动导入鼠标指针库。"),
            2 => ("你还没有发布过作品", "在编辑器里打开一套鼠标指针，点右上角「发布至创意工坊」即可。"),
            _ => ("创意工坊还没有作品", "如果确认已经发布过作品，请切到「我的作品」查看。")
        };
        EmptySymbol.Glyph = scope == 0 && search.Length > 0 ? "\uE721" : "\uE790";
        EmptyTitleText.Text = Loc.T(title);
        EmptyDetailText.Text = Loc.T(detail);
        EmptyPanel.Visibility = Visibility.Visible;
    }

    private void Scope_Click(object sender, RoutedEventArgs e) =>
        ChangeScope(int.Parse((string)((ToggleButton)sender).Tag));

    private void Scope_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_loaded && !_changingScope) ChangeScope(ScopeCombo.SelectedIndex);
    }

    private void Sort_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (!_loaded || _changingScope) return;
        if (_authorId == null) _sort = SortCombo.SelectedIndex;
        _ = LoadAsync();
    }

    private async void Refresh_Click(object sender, RoutedEventArgs e)
    {
        _authors.Refresh();
        WorkshopImages.Refresh();
        if (_authorId is { } id) _ = LoadProfileAsync(id);
        await LoadAsync();
    }

    private async void More_Click(object sender, RoutedEventArgs e)
    {
        if (!_loading) await LoadAsync(_page != 0);
    }

    private void SearchBox_TextChanged(object sender, TextChangedEventArgs e)
    {
        if (!_loaded || _changingScope || _authorId != null || SearchBox.Text == _tag) return;
        _tag = null;
        _searchTimer.Stop();
        ++_request;
        _searchTimer.Start();
    }

    private async void SearchBox_KeyDown(object sender, KeyRoutedEventArgs e)
    {
        if (e.Key == VirtualKey.Enter) await LoadAsync();
    }

    private async void RetrySteam_Click(object sender, RoutedEventArgs e)
    {
        if (SteamService.Shared.IsInitialized) { await LoadAsync(); return; }
        SteamService.Shared.Retry(Microsoft.UI.Dispatching.DispatcherQueue.GetForCurrentThread());
        UnavailableText.Text = Loc.T("正在连接 Steam…");
    }

    private void ApplyWorkshopCardWidth()
    {
        if (ItemGrid?.ItemsPanelRoot is ItemsWrapGrid grid && WorkshopCardSizeSlider is not null)
        {
            var height = WorkshopCardSizeSlider.Value - 30;
            if (_cardMode == WorkshopCardMode.CursorStates) height /= 3;
            foreach (var item in Items) item.PreviewSide = height;
            grid.ItemWidth = WorkshopCardSizeSlider.Value;
            grid.ItemHeight = height + 104;
        }
    }

    private void WorkshopCardSize_ValueChanged(object sender, RangeBaseValueChangedEventArgs e)
    {
        ApplyWorkshopCardWidth();
        if (!_uiReady) return;
        _settings.WorkshopCardWidth = e.NewValue;
        AppSettingsStore.Save(_settings);
    }

    private void BackgroundCover_Click(object sender, RoutedEventArgs e) => SetWorkshopCardMode(WorkshopCardMode.BackgroundCover);
    private void AppCover_Click(object sender, RoutedEventArgs e) => SetWorkshopCardMode(WorkshopCardMode.AppCover);
    private void CursorStates_Click(object sender, RoutedEventArgs e) => SetWorkshopCardMode(WorkshopCardMode.CursorStates);

    private void SetWorkshopCardMode(WorkshopCardMode mode)
    {
        _cardMode = mode;
        _settings.WorkshopDisplayMode = mode switch { WorkshopCardMode.AppCover => 1, WorkshopCardMode.CursorStates => 2, _ => 0 };
        AppSettingsStore.Save(_settings);
        UpdateCardModeButtons();
        ApplyWorkshopCardWidth();
        foreach (var item in Items)
        {
            RefreshCardImage(item);
            if (mode == WorkshopCardMode.CursorStates) _ = LoadStatesPreviewAsync(item);
            if (mode == WorkshopCardMode.AppCover && item.AppCover == null) _ = LoadAppCoverAsync(item);
        }
    }

    private void UpdateCardModeButtons()
    {
        BackgroundCoverButton.IsChecked = _cardMode == WorkshopCardMode.BackgroundCover;
        AppCoverButton.IsChecked = _cardMode == WorkshopCardMode.AppCover;
        CursorStatesButton.IsChecked = _cardMode == WorkshopCardMode.CursorStates;
    }

    private void RefreshCardImage(WorkshopItemInfo item)
    {
        item.CardImage = _cardMode switch
        {
            WorkshopCardMode.AppCover => item.AppCover ?? item.Thumbnail,
            WorkshopCardMode.CursorStates => item.StateStrip ?? item.Thumbnail,
            _ => item.Thumbnail ?? item.AppCover,
        };
    }

    private void ItemList_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_selected != null) _selected.Selection = Visibility.Collapsed;
        _selected = ItemGrid.SelectedItem as WorkshopItemInfo;
        DetailPanel.Visibility = Splitter.Visibility = CollapseButton.Visibility = Visible(_selected != null);
        if (_selected == null) return;
        _selected.Selection = Visibility.Visible;
        ResizeDetail();
        DetailTitle.Text = _selected.DisplayTitle;
        DetailScroll.ChangeView(null, 0, null, true);
        _ = ShowPreviewAsync(0);
        AuthorLink.Visibility = LinkVisibility(_selected.AuthorUrl);
        ProjectLink.Visibility = LinkVisibility(_selected.ProjectUrl);
        DetailDescription.MaxLines = 7;
        DetailDescription.Text = _selected.BodyDescription;
        DescriptionSection.Visibility = DetailDescription.Text.Length > 0 ? Visibility.Visible : Visibility.Collapsed;
        UpdateDescriptionToggle();
        DetailNote.Text = _selected.ChangeNote;
        NoteSection.Visibility = DetailNote.Text.Length > 0 ? Visibility.Visible : Visibility.Collapsed;
        ShowFacts(_selected);
        ShowTags(_selected.Tags);
        _ = LoadLocalMetadataAsync(_selected);
        RefreshActions();
        ShowCover(_selected);
    }

    private void ShowCover(WorkshopItemInfo item)
    {
        if (item != _selected) return;
        PreviewImage.Source = item.Thumbnail ?? item.AppCover;
        PreviewPlaceholder.Visibility = Visible(PreviewImage.Source == null);
        CropCover(HeroCrop, item.CustomCover);
    }

    private static Visibility LinkVisibility(string url) =>
        !string.IsNullOrWhiteSpace(url) && ProjectPublishing.ValidLink(url) ? Visibility.Visible : Visibility.Collapsed;

    private void UpdateDescriptionToggle()
    {
        var expanded = DetailDescription.MaxLines == 0;
        MoreDescription.Visibility = expanded || DetailDescription.IsTextTrimmed ? Visibility.Visible : Visibility.Collapsed;
        MoreDescription.Content = Loc.T(expanded ? "收起" : "更多");
    }

    private void MoreDescription_Click(object sender, RoutedEventArgs e)
    {
        DetailDescription.MaxLines = DetailDescription.MaxLines == 0 ? 7 : 0;
        UpdateDescriptionToggle();
    }

    private async void AuthorLink_Click(object sender, RoutedEventArgs e)
    {
        if (_selected != null) await ExternalLinkService.OpenAsync(_selected.AuthorUrl, XamlRoot, (FrameworkElement)sender);
    }

    private async void ProjectLink_Click(object sender, RoutedEventArgs e)
    {
        if (_selected != null) await ExternalLinkService.OpenAsync(_selected.ProjectUrl, XamlRoot, (FrameworkElement)sender);
    }

    private void CopyLink_Click(object sender, RoutedEventArgs e)
    {
        if (_selected == null) return;
        var data = new global::Windows.ApplicationModel.DataTransfer.DataPackage();
        data.SetText($"https://steamcommunity.com/sharedfiles/filedetails/?id={_selected.Id}");
        global::Windows.ApplicationModel.DataTransfer.Clipboard.SetContent(data);
        ShowStatus(Loc.T("已复制分享链接"), "", InfoBarSeverity.Informational);
    }

    /// <summary>Mac mode C crops the first three cells of the 3×6 app-states overview.
    /// Keep the strip short, without square padding.</summary>
    private static byte[] CropWorkshopStateStrip(byte[] png)
    {
        using var input = new MemoryStream(png);
        using var source = new System.Drawing.Bitmap(input);
        if (source.Width <= 0 || source.Height <= 0) return png;
        var cellW = source.Width / 6;
        var cellH = source.Height / 3;
        var side = Math.Min(cellW, cellH);
        var gap = Math.Max(4, side / 12);
        var size = side * 3 + gap * 2;
        using var output = new System.Drawing.Bitmap(size, side, System.Drawing.Imaging.PixelFormat.Format32bppArgb);
        using (var g = System.Drawing.Graphics.FromImage(output))
        {
            g.Clear(System.Drawing.Color.Transparent);
            g.InterpolationMode = System.Drawing.Drawing2D.InterpolationMode.HighQualityBicubic;
            g.PixelOffsetMode = System.Drawing.Drawing2D.PixelOffsetMode.HighQuality;
            const int top = 0;
            for (var i = 0; i < 3; i++)
                g.DrawImage(source, new System.Drawing.Rectangle(i * (side + gap), top, side, side),
                    new System.Drawing.Rectangle((i % 6) * cellW, (i / 6) * cellH, cellW, cellH), System.Drawing.GraphicsUnit.Pixel);
        }
        using var ms = new MemoryStream();
        output.Save(ms, System.Drawing.Imaging.ImageFormat.Png);
        return ms.ToArray();
    }

    private async Task LoadThumbnailAsync(WorkshopItemInfo item)
    {
        try
        {
            var image = await LoadBitmapAsync(item.PreviewUrl);
            if (image is not null)
            {
                item.Thumbnail = image;
                RefreshCardImage(item);
                ShowCover(item);
            }
        }
        catch (Exception ex) when (ImageError(ex)) { }
        if (_cardMode == WorkshopCardMode.CursorStates) await LoadStatesPreviewAsync(item);
        if (_cardMode == WorkshopCardMode.AppCover || item.Thumbnail == null) await LoadAppCoverAsync(item);
    }

    private async Task LoadAppCoverAsync(WorkshopItemInfo item)
    {
        try
        {
            if (!string.IsNullOrWhiteSpace(item.AppCoverUrl))
                item.AppCover = await LoadBitmapAsync(item.AppCoverUrl);
            else item.AppCover = item.Thumbnail;
        }
        catch (Exception ex) when (ImageError(ex)) { item.AppCover = item.Thumbnail; }
        ShowCover(item);
        RefreshCardImage(item);
    }

    private async Task LoadStatesPreviewAsync(WorkshopItemInfo item)
    {
        if (string.IsNullOrWhiteSpace(item.StatesUrl) || !_loadingStates.Add(item)) return;
        try
        {
            // Decode the sheet only for the three-state display mode.
            if (item.StateStrip == null)
            {
                var bytes = await DownloadAsync(item.StatesUrl);
                var composed = await Task.Run(() => CropWorkshopStateStrip(bytes));
                item.StateStrip = await MakeBitmapAsync(composed);
                RefreshCardImage(item);
            }
        }
        catch (Exception ex) when (ImageError(ex)) { }
        finally { _loadingStates.Remove(item); }
    }

    private void ClearWorkshopSelection()
    {
        ItemGrid.SelectedItem = null;
        _selected = null;
        DetailPanel.Visibility = Visibility.Collapsed;
    }

    private readonly WindowsCursorInstaller _installer = new();
    private bool _busy;

    private WorkshopAction _displayedAction;

    private WorkshopAction CurrentAction(WorkshopItemInfo item)
    {
        var path = SteamWorkshopService.LibraryPath(item.Id);
        var applied = string.Equals(_installer.CurrentAppliedTheme?.StoragePath, path, StringComparison.OrdinalIgnoreCase);
        return WorkshopActions.ForItem(item.IsSubscribed, item.IsInstalled, item.NeedsUpdate, File.Exists(path), applied);
    }

    private static string ActionTitle(WorkshopAction action) => Loc.T(action switch
    {
        WorkshopAction.Subscribe => "订阅",
        WorkshopAction.Download => "下载",
        WorkshopAction.Update => "更新",
        WorkshopAction.Import => "导入到鼠标指针库",
        WorkshopAction.Apply => "应用",
        WorkshopAction.Restore => "恢复",
        _ => throw new ArgumentOutOfRangeException(nameof(action))
    });

    private void RefreshActions()
    {
        if (_selected is not { } item) return;
        _displayedAction = CurrentAction(item);
        PrimaryAction.Content = item.IsDownloading ? Loc.T("下载中…") : ActionTitle(_displayedAction);
        PrimaryAction.IsEnabled = !_busy && !item.IsDownloading;
        UpdateAll.IsEnabled = !_busy;
        UnsubscribeButton.Visibility = item.IsSubscribed ? Visibility.Visible : Visibility.Collapsed;
        RemoveSeparator.Visibility = Visible(item.IsPublishedByCurrentUser || item.IsSubscribed);
        DeleteButton.Visibility = item.IsPublishedByCurrentUser ? Visibility.Visible : Visibility.Collapsed;
        DeleteButton.IsEnabled = UnsubscribeButton.IsEnabled = !_busy;
    }

    private async void PrimaryAction_Click(object sender, RoutedEventArgs e)
    {
        if (_busy || _selected is not { } item) return;
        var action = CurrentAction(item);
        // The library can change while this page is open. Never perform a different action from the label.
        if (_displayedAction != action) { RefreshActions(); return; }
        _busy = true;
        RefreshActions();
        PrimaryAction.Content = Loc.T(action switch
        {
            WorkshopAction.Subscribe => "订阅中…",
            WorkshopAction.Download or WorkshopAction.Update => "下载中…",
            WorkshopAction.Import => "导入中…",
            _ => "处理中…"
        });
        try
        {
            if (action == WorkshopAction.Restore)
            {
                var result = await Task.Run(() => _installer.RestoreSystemDefaults());
                if (!result.Success) throw new InvalidOperationException(result.Error);
                StatusBar.Restored(result, InfoBarSeverity.Informational);
            }
            else if (action == WorkshopAction.Apply)
            {
                var (result, name) = await Task.Run(() =>
                {
                    var theme = CursorLibraryService.ReadPoi(SteamWorkshopService.LibraryPath(item.Id))
                        ?? throw new InvalidDataException(Loc.T("无法读取工坊里的 .poi 项目。"));
                    return (_installer.Apply(theme), theme.Name);
                });
                if (!result.Success) throw new InvalidOperationException(result.Error);
                StatusBar.Applied(name, result.AppliedRoles);
            }
            else
            {
                var path = await ImportItemAsync(item, action);
                var name = await Task.Run(() => CursorLibraryService.ReadPoi(path)?.Name) ?? item.DisplayTitle;
                ShowStatus(Loc.F("已导入「{0}」", name), action == WorkshopAction.Import
                    ? Loc.F("来自创意工坊的「{0}」", item.DisplayTitle)
                    : Loc.F("「{0}」已经出现在鼠标指针库里", name), InfoBarSeverity.Success);
            }
        }
        catch (Exception ex)
        {
            ShowStatus(action switch
            {
                WorkshopAction.Apply => Loc.F("应用「{0}」失败", item.DisplayTitle),
                WorkshopAction.Restore => Loc.T("恢复失败"),
                WorkshopAction.Import => Loc.T("导入失败"),
                _ => Loc.T("下载失败")
            }, ex.Message, InfoBarSeverity.Error);
        }
        finally
        {
            DownloadProgress.Visibility = Visibility.Collapsed;
            _busy = false;
            UpdateAll.IsEnabled = true;
            RefreshActions();
        }
    }

    private async Task<string> ImportItemAsync(WorkshopItemInfo item, WorkshopAction action)
    {
        var fresh = item;
        if (action != WorkshopAction.Import)
        {
            DownloadProgress.Visibility = Visibility.Visible;
            DownloadProgress.IsIndeterminate = true;
            var progress = new Progress<double>(value => { DownloadProgress.IsIndeterminate = false; DownloadProgress.Value = value; });
            fresh = await _service.SubscribeAndDownloadAsync(item.Id, progress)
                ?? await _service.FetchDetailAsync(item.Id) ?? throw new InvalidOperationException(Loc.T("下载失败"));
        }
        var path = await _service.ImportInstalledToWorkshopLibraryAsync(item.Id)
            ?? throw new InvalidDataException(Loc.T("Steam 下载目录中没有找到鼠标指针项目。"));
        var index = Items.IndexOf(item);
        if (index >= 0 && fresh != item)
        {
            var selected = _selected == item;
            fresh.PreviewSide = item.PreviewSide;
            Items[index] = fresh;
            _ = LoadAuthorAsync(fresh);
            _ = LoadThumbnailAsync(fresh);
            if (selected) ItemGrid.SelectedItem = fresh;
        }
        UpdateBanner();
        return path;
    }

    private void UpdateBanner()
    {
        if (_loaded && Items.Any(i => i.IsDownloading)) _downloadTimer.Start();
        else _downloadTimer.Stop();
        var count = Items.Count(i => i.Updatable);
        Updates.Visibility = Visible(count > 0 && _authorId == null);
        UpdateCount.Text = Loc.F("有 {0} 个已订阅作品可以更新", count);
    }

    private async void UpdateAll_Click(object sender, RoutedEventArgs e)
    {
        if (_busy) return;
        var pending = Items.Where(i => i.Updatable).ToArray();
        if (pending.Length == 0) return;
        _busy = true;
        UpdateAll.IsEnabled = false;
        UpdateAll.Content = Loc.T("更新中…");
        RefreshActions();
        var failed = new List<string>();
        try
        {
            foreach (var item in pending)
            {
                try { await ImportItemAsync(item, WorkshopAction.Update); }
                catch (Exception) { failed.Add(item.DisplayTitle); }
            }
            if (failed.Count > 0)
                ShowStatus(Loc.F("更新完成，{0} 个失败", failed.Count), string.Join(Loc.IsEnglish ? ", " : "、", failed), InfoBarSeverity.Error);
            else ShowStatus(Loc.F("已更新 {0} 个作品", pending.Length), "", InfoBarSeverity.Success);
        }
        finally
        {
            DownloadProgress.Visibility = Visibility.Collapsed;
            UpdateAll.Content = Loc.T("全部更新");
            _busy = false;
            UpdateAll.IsEnabled = true;
            RefreshActions();
        }
    }

    private async void Unsubscribe_Click(object sender, RoutedEventArgs e)
    {
        if (_selected is not { IsSubscribed: true } item || _busy) return;
        var dialog = new ContentDialog
        {
            Title = Loc.T("取消订阅？"),
            Content = Loc.T("取消订阅会移除本地的订阅副本，不会删除线上作品。"),
            PrimaryButtonText = Loc.T("取消订阅"),
            CloseButtonText = Loc.T("返回"),
            DefaultButton = ContentDialogButton.Close,
            XamlRoot = XamlRoot,
        };
        if (await dialog.ShowAsync() != ContentDialogResult.Primary) return;
        try
        {
            var id = item.Id;
            await _service.UnsubscribeAsync(id);
            var path = SteamWorkshopService.LibraryPath(id);
            var existed = File.Exists(path);
            _service.RemoveWorkshopLibraryCopy(id);
            var failed = File.Exists(path);
            ShowStatus(Loc.F("已取消订阅「{0}」", item.DisplayTitle), failed ? "本地鼠标指针删除失败" :
                existed ? "本地鼠标指针已一并删除" : "本地没有找到对应的鼠标指针", failed ? InfoBarSeverity.Warning : InfoBarSeverity.Success);
            await LoadAsync();
        }
        catch (Exception ex) when (ex is InvalidOperationException or TimeoutException) { ShowStatus(Loc.T("取消订阅失败"), ex.Message, InfoBarSeverity.Error); }
    }

    private async void DeleteItem_Click(object sender, RoutedEventArgs e)
    {
        if (_selected is not { IsPublishedByCurrentUser: true } || _selected.OwnerSteamId != SteamService.Shared.SteamId) return;
        var id = _selected.Id;
        var name = _selected.DisplayTitle;
        var dialog = new ContentDialog
        {
            Title = Loc.T("从创意工坊下架？"),
            Content = Loc.T("这会永久删除 Steam 创意工坊上的这个作品，无法恢复；本地项目会保留。"),
            PrimaryButtonText = Loc.T("永久下架"),
            CloseButtonText = Loc.T("取消"),
            DefaultButton = ContentDialogButton.Close,
            XamlRoot = XamlRoot,
        };
        if (await dialog.ShowAsync() != ContentDialogResult.Primary) return;
        try
        {
            await _service.DeleteItemAsync(id);
            _service.RemoveWorkshopLibraryCopy(id);
            ShowStatus(Loc.F("已删除「{0}」", name), "该作品已从创意工坊移除", InfoBarSeverity.Success);
            ClearWorkshopSelection();
            await LoadAsync();
        }
        catch (Exception ex) when (ex is InvalidOperationException or TimeoutException) { ShowStatus(Loc.T("下架失败"), ex.Message, InfoBarSeverity.Error); }
    }

    private async void OpenPage_Click(object sender, RoutedEventArgs e)
    {
        if (_selected is not { } item) return;
        if (SteamService.Shared.IsAvailable && await Launcher.LaunchUriAsync(new Uri($"steam://url/CommunityFilePage/{item.Id}"))) return;
        await ExternalLinkService.OpenAsync($"https://steamcommunity.com/sharedfiles/filedetails/?id={item.Id}", XamlRoot, DetailTitle);
    }

    private void CloseDetail_Click(object sender, RoutedEventArgs e)
    {
        ClearWorkshopSelection();
    }

    private void ShowStatus(string title, string message, InfoBarSeverity severity)
    {
        StatusBar.Show(title, message, severity);
    }
}
