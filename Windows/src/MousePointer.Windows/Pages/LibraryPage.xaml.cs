using System.Collections.ObjectModel;
using System.Runtime.InteropServices.WindowsRuntime;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using MousePointer.Core.Localization;
using MousePointer.Core.Models;
using MousePointer.Core.Services;
using MousePointer.Core.Windows;
using MousePointer.Windows.ViewModels;
using MousePointer.Windows.Services;
using MousePointer.Windows.Localization;
using Windows.ApplicationModel.DataTransfer;
using Windows.Storage.Pickers;
using WinRT.Interop;

namespace MousePointer.Windows.Pages;

public sealed partial class LibraryPage : Page
{
    private readonly CursorLibraryService _library = CursorLibraryService.CreateDefault();
    private readonly CursorThemeImportService _importer = CursorThemeImportService.CreateDefault();
    private readonly WindowsCursorInstaller _installer = new();
    private readonly List<ThemeCardItem> _allThemes = [];
    private ThemeCardItem? _selected;
    private bool _loaded;
    private readonly ThemeRecencyStore _recency = new(AppPaths.RootDirectory);
    private IReadOnlyDictionary<string, DateTimeOffset> _lastUsed = new Dictionary<string, DateTimeOffset>();
    private bool _ready;
    private bool _updatingSelection;
    private readonly Microsoft.UI.Dispatching.DispatcherQueueTimer _animationTimer;
    private readonly Dictionary<string, PoiV2StateMetadata> _detailMetadata = new(StringComparer.Ordinal);
    private readonly System.Diagnostics.Stopwatch _animationClock = new();
    private string _sourceFilter = "all";
    private double _cardWidth = 220;
    public ObservableCollection<ThemeCardItem> Themes { get; } = [];
    public ObservableCollection<DetailStateItem> DetailStates { get; } = [];

    public LibraryPage()
    {
        InitializeComponent();
        // WinUI 会缓存选中项的显示文本，先翻译再选中默认排序。
        UiLocalizer.Localize(SortCombo);
        if (Loc.IsEnglish) SortCombo.Width = 174;
        SortCombo.SelectedIndex = 0;
        _cardWidth = Math.Clamp(AppSettingsStore.Load().LibraryCardWidth, 190, 300);
        CardSizeSlider.Value = _cardWidth;
        CardViewport.SizeChanged += (_, _) => ApplyCardWidth();
        _ready = true;
        _animationTimer = DispatcherQueue.CreateTimer();
        // 60fps clock + real elapsed time: a fixed 80ms tick made 116.7ms frames alternate 160/80ms (visible flicker).
        _animationTimer.Interval = TimeSpan.FromMilliseconds(16);
        _animationTimer.IsRepeating = true;
        _animationTimer.Tick += (_, _) => AdvanceAnimations();
        _animationTimer.Start();
        _animationClock.Start();
        Unloaded += (_, _) => { SteamService.Shared.StateChanged -= SteamChanged; _animationTimer.Stop(); _animationClock.Stop(); HidePopup(); };
        Loaded += LibraryPage_Loaded;
        Loaded += (_, _) => UiLocalizer.Localize(this);
    }

    private void AdvanceAnimations()
    {
        var elapsed = _animationClock.Elapsed.TotalMilliseconds;
        _animationClock.Restart();
        if (elapsed <= 0 || elapsed > 1000) elapsed = 16;
        foreach (var item in _allThemes) item.Advance(elapsed);
        if (DetailPanel.Visibility == Visibility.Visible)
            foreach (var preview in DetailStates) preview.Advance(elapsed);
        if (_selected is not null && DetailPanel.Visibility == Visibility.Visible &&
            !ReferenceEquals(DetailImage.Source, _selected.Preview))
            DetailImage.Source = _selected.Preview;
    }

    private void SteamChanged()
    {
        ApplyFilterAndSort();
        if (SteamService.Shared.IsAvailable)
            _ = LoadWorkshopItemsAsync(_allThemes.Where(item => item.Theme.HasWorkshopInfo).ToArray());
    }

    private async void LibraryPage_Loaded(object sender, RoutedEventArgs e)
    {
        SteamService.Shared.StateChanged += SteamChanged;
        _animationTimer.Start();
        _animationClock.Restart();
        if (_loaded) return;
        _loaded = true;
        await ReloadAsync();
        ApplyCardWidth();
    }

    private async Task ReloadAsync()
    {
        var loaded = await Task.Run(() => _library.ListThemes()
            .Select(theme => (Theme: theme, Preview: ThemePreviewService.TryReadPreviewPng(theme)))
            .ToList());
        _lastUsed = _recency.Read();
        _onlineItems.Clear();
        _allThemes.Clear();
        foreach (var (theme, previewPng) in loaded)
        {
            var item = new ThemeCardItem(theme);
            item.SetStaticPreview(await CreateBitmapAsync(previewPng));
            _allThemes.Add(item);
        }
        ApplyFilterAndSort();
        UpdateAppliedState();
        if (SteamService.Shared.IsAvailable)
            _ = LoadWorkshopItemsAsync(_allThemes.Where(i => i.Theme.WorkshopItemId.HasValue).ToArray());
        foreach (var item in _allThemes) _ = LoadAnimationAsync(item);
    }

    private async Task LoadAnimationAsync(ThemeCardItem item)
    {
        try
        {
            var data = await Task.Run(() => ThemeAnimationService.Load(item.Theme));
            if (data.Count == 0) return;
            var states = new List<CardAnimationState>();
            foreach (var state in data)
            {
                var frames = state.Frames.Select(frame => new CardAnimationFrame(frame.BgraPixels, frame.Width, frame.Height)).ToList();
                if (frames.Count > 0)
                    states.Add(new CardAnimationState(state.Name, frames, state.Frames.Select(f => f.DelayMs).ToList()));
            }
            if (_allThemes.Contains(item))
            {
                item.SetAnimationData(states);
                if (ReferenceEquals(_selected, item)) PopulateDetailStates(item);
            }
        }
        catch (Exception ex) when (ex is IOException or InvalidDataException or ArgumentException or InvalidOperationException or UnauthorizedAccessException) { }
    }

    private void UpdateAppliedState()
    {
        var current = _installer.CurrentAppliedTheme;
        foreach (var item in _allThemes)
            item.IsApplied = current is not null && PathsEqual(item.Theme.StoragePath, current.StoragePath);
        RestoreTopButton.Visibility = current is null ? Visibility.Collapsed : Visibility.Visible;
        if (_selected is not null) DetailApplyButton.Content = Loc.T(_selected.IsApplied ? "恢复" : "应用");
    }

    private static bool PathsEqual(string a, string b)
    {
        try
        {
            return string.Equals(Path.GetFullPath(a).TrimEnd(Path.DirectorySeparatorChar), Path.GetFullPath(b).TrimEnd(Path.DirectorySeparatorChar), StringComparison.OrdinalIgnoreCase);
        }
        catch (Exception ex) when (ex is ArgumentException or NotSupportedException or PathTooLongException) { return false; }
    }

    private void CardPreview_PointerMoved(object sender, PointerRoutedEventArgs e)
    {
        if (sender is FrameworkElement { Tag: ThemeCardItem item } element && element.ActualWidth > 0)
            item.ScrubTo(e.GetCurrentPoint(element).Position.X / element.ActualWidth);
    }

    private void CardPreview_PointerExited(object sender, PointerRoutedEventArgs e)
    {
        if (sender is FrameworkElement { Tag: ThemeCardItem item }) item.ResetAnimation();
    }

    private static async Task<BitmapImage?> CreateBitmapAsync(byte[]? png)
    {
        if (png is null) return null;
        try
        {
            using var stream = new MemoryStream(png);
            using var randomAccess = stream.AsRandomAccessStream();
            var image = new BitmapImage();
            await image.SetSourceAsync(randomAccess);
            return image;
        }
        catch (Exception ex) when (ex is IOException or ArgumentException or InvalidOperationException) { return null; }
    }

    private enum LibraryOrigin { Local, PossiblyWorkshop, AuthoredByMe, WorkshopSubscription }

    private static LibraryOrigin OriginOf(ThemeSummary theme, ulong currentSteamId)
    {
        if (theme.IsReadOnly) return LibraryOrigin.WorkshopSubscription;
        if (!theme.HasWorkshopInfo) return LibraryOrigin.Local;
        if (theme.WorkshopOwnerSteamId is { } owner && currentSteamId != 0 && owner == currentSteamId) return LibraryOrigin.AuthoredByMe;
        return LibraryOrigin.PossiblyWorkshop;
    }

    private static ulong CurrentSteamId
    {
        get { try { return SteamService.Shared.SteamId; } catch { return 0; } }
    }

    private void ApplyFilterAndSort()
    {
        if (!_ready) return;
        var query = SearchBox.Text.Trim();
        var sortTag = (SortCombo.SelectedItem as ComboBoxItem)?.Tag as string ?? "recent-imported";
        var currentSteamId = CurrentSteamId;
        var items = _allThemes.Where(item =>
            (_sourceFilter switch
            {
                "local" => OriginOf(item.Theme, currentSteamId) == LibraryOrigin.Local,
                "possibly" => OriginOf(item.Theme, currentSteamId) == LibraryOrigin.PossiblyWorkshop,
                "authored" => OriginOf(item.Theme, currentSteamId) == LibraryOrigin.AuthoredByMe,
                "subscription" => OriginOf(item.Theme, currentSteamId) == LibraryOrigin.WorkshopSubscription,
                _ => true,
            }) &&
            (query.Length == 0 || item.Name.Contains(query, StringComparison.CurrentCultureIgnoreCase) ||
            item.DisplayName.Contains(query, StringComparison.CurrentCultureIgnoreCase)));

        items = sortTag switch
        {
            "name-desc" => items.OrderByDescending(i => i.DisplayName, MousePointer.Core.Windows.NaturalNameOrder.Instance),
            "name-asc" => items.OrderBy(i => i.DisplayName, MousePointer.Core.Windows.NaturalNameOrder.Instance),
            "modified-desc" => items.OrderByDescending(i => File.GetLastWriteTime(i.Theme.StoragePath)).ThenBy(i => i.DisplayName, MousePointer.Core.Windows.NaturalNameOrder.Instance),
            "recent-used" => items.OrderByDescending(i => _lastUsed.GetValueOrDefault(i.Theme.StoragePath)).ThenBy(i => i.DisplayName, MousePointer.Core.Windows.NaturalNameOrder.Instance),
            _ => items.OrderByDescending(i => File.GetCreationTime(i.Theme.StoragePath)).ThenBy(i => i.DisplayName, MousePointer.Core.Windows.NaturalNameOrder.Instance),
        };

        UpdateFilterButtons(currentSteamId);
        var selectedPath = _selected?.Theme.StoragePath;
        _updatingSelection = true;
        Themes.Clear();
        foreach (var item in items) Themes.Add(item);
        var restore = selectedPath is null ? null : Themes.FirstOrDefault(t => t.Theme.StoragePath == selectedPath);
        ThemeList.SelectedItem = restore;
        _updatingSelection = false;
        if (restore is not null) ShowDetail(restore);
        else { HidePopup(); _selected = null; DetailPanel.Visibility = Visibility.Collapsed; }
        EmptyState.Visibility = Themes.Count == 0 ? Visibility.Visible : Visibility.Collapsed;
        EmptyState.Text = Loc.T(_allThemes.Count == 0
            ? "鼠标指针库还是空的。点击「+」导入文件或文件夹，也可以直接拖到这里。"
            : "没有找到匹配的鼠标指针。");
    }

    private void SearchBox_TextChanged(object sender, TextChangedEventArgs e) => ApplyFilterAndSort();
    private void SortCombo_SelectionChanged(object sender, SelectionChangedEventArgs e) => ApplyFilterAndSort();
    private void FilterAll_Click(object sender, RoutedEventArgs e) { _sourceFilter = "all"; ApplyFilterAndSort(); }
    private void FilterLocal_Click(object sender, RoutedEventArgs e) { _sourceFilter = "local"; ApplyFilterAndSort(); }
    private void FilterPossible_Click(object sender, RoutedEventArgs e) { _sourceFilter = "possibly"; ApplyFilterAndSort(); }
    private void FilterAuthored_Click(object sender, RoutedEventArgs e) { _sourceFilter = "authored"; ApplyFilterAndSort(); }
    private void FilterSubscription_Click(object sender, RoutedEventArgs e) { _sourceFilter = "subscription"; ApplyFilterAndSort(); }

    private void UpdateFilterButtons(ulong currentSteamId)
    {
        var counts = new Dictionary<LibraryOrigin, int>();
        foreach (var item in _allThemes)
        {
            var origin = OriginOf(item.Theme, currentSteamId);
            counts[origin] = counts.TryGetValue(origin, out var n) ? n + 1 : 1;
        }
        int Count(LibraryOrigin origin) => counts.TryGetValue(origin, out var n) ? n : 0;
        FilterAllButton.IsChecked = _sourceFilter == "all";
        FilterLocalButton.IsChecked = _sourceFilter == "local";
        FilterPossibleButton.IsChecked = _sourceFilter == "possibly";
        FilterAuthoredButton.IsChecked = _sourceFilter == "authored";
        FilterSubscriptionButton.IsChecked = _sourceFilter == "subscription";
        FilterAllButton.Content = $"{Loc.T("全部")} {_allThemes.Count}";
        FilterLocalButton.Content = $"{Loc.T("本地鼠标指针")} {Count(LibraryOrigin.Local)}";
        FilterPossibleButton.Content = $"{Loc.T("可能来自创意工坊")} {Count(LibraryOrigin.PossiblyWorkshop)}";
        FilterAuthoredButton.Content = $"{Loc.T("我创作的")} {Count(LibraryOrigin.AuthoredByMe)}";
        FilterSubscriptionButton.Content = $"{Loc.T("我的创意工坊订阅")} {Count(LibraryOrigin.WorkshopSubscription)}";
    }

    private void CardSize_ValueChanged(object sender, RangeBaseValueChangedEventArgs e)
    {
        if (!_ready) return;
        _cardWidth = e.NewValue;
        var settings = AppSettingsStore.Load();
        settings.LibraryCardWidth = _cardWidth;
        AppSettingsStore.Save(settings);
        ApplyCardWidth();
    }

    private void ApplyCardWidth()
    {
        // 详情展开后，单列卡片不能超过剩余宽度。收起后仍使用用户设置的大小。
        if (ThemeList.ItemsPanelRoot is ItemsWrapGrid grid && CardViewport.ActualWidth > 0)
            grid.ItemWidth = Math.Min(_cardWidth + 10, CardViewport.ActualWidth);
    }
    private async void Refresh_Click(object sender, RoutedEventArgs e) => await ReloadAsync();

    private void ThemeList_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_updatingSelection) return;
        var item = ThemeList.SelectedItem as ThemeCardItem;
        _selected = item;
        if (item is null) { DetailPanel.Visibility = Visibility.Collapsed; return; }
        ShowDetail(item);
    }

    private static readonly Dictionary<string, int> StateOrder = WindowsCursorMapping.CanonicalStates
        .Select((name, index) => (name, index)).ToDictionary(pair => pair.name, pair => pair.index);

    private void PopulateDetailStates(ThemeCardItem item, IReadOnlyList<PoiV2StateMetadata>? metadata = null)
    {
        HidePopup();
        if (metadata != null)
            foreach (var state in metadata) _detailMetadata[state.State] = state;
        DetailStates.Clear();
        if (item.AnimationStates.Count > 0)
        {
            foreach (var state in item.AnimationStates.OrderBy(s => StateOrder.GetValueOrDefault(s.Name, int.MaxValue)))
            {
                var preview = new DetailStateItem { Name = EditorStateItem.TitleFor(state.Name), Metadata = _detailMetadata.GetValueOrDefault(state.Name) };
                preview.SetAnimationData([state]);
                DetailStates.Add(preview);
            }
        }
        else if (metadata is not null)
        {
            foreach (var state in metadata.OrderBy(s => StateOrder.GetValueOrDefault(s.State, int.MaxValue)))
                DetailStates.Add(new DetailStateItem { Name = EditorStateItem.TitleFor(state.State), Metadata = state });
        }
    }

    private void PopulateDetailLinks(ThemeMetadata project)
    {
        static void Link(Button target, string? url)
        {
            target.Tag = url;
            target.Visibility = !string.IsNullOrWhiteSpace(url) && ProjectPublishing.ValidLink(url)
                ? Visibility.Visible : Visibility.Collapsed;
        }
        Link(AuthorLink, project.AuthorUrl);
        Link(ProjectLink, project.ProjectUrl);
        Link(WorkshopLink, _selected?.Theme.WorkshopItemId is { } id
            ? $"https://steamcommunity.com/sharedfiles/filedetails/?id={id}" : null);
        DetailLinks.Visibility = DetailLinks.Children.Any(link => link.Visibility == Visibility.Visible)
            ? Visibility.Visible : Visibility.Collapsed;
    }

    private async void DetailLink_Click(object sender, RoutedEventArgs e)
    {
        if (ReferenceEquals(sender, WorkshopLink) && _detailWorkshop != null)
        {
            OpenLibraryWorkshop(sender, e);
            return;
        }
        if (sender is Button { Tag: string url } button)
            await Helpers.ExternalLinkService.OpenAsync(url, XamlRoot, button);
    }

    private void PopulateDetailTags(string[] tags)
    {
        DetailTagsSection.Visibility = tags.Length == 0 ? Visibility.Collapsed : Visibility.Visible;
        DetailTagsGrid.SetTags(tags, SteamService.Shared.IsAvailable ? tag => App.MainWindow?.ShowWorkshop(tag: tag) : null);
    }

    private async void ShowDetail(ThemeCardItem item)
    {
        _selected = item;
        var theme = item.Theme;
        _detailMetadata.Clear();
        DetailPanel.Visibility = Visibility.Visible;
        // 先翻译固定标签，避免将恰好与界面文案相同的项目名、作者和简介也翻译掉。
        DetailPanel.UpdateLayout();
        UiLocalizer.Localize(DetailPanel);
        DetailScroll.ChangeView(null, 0, null, true);
        DetailApplyButton.Content = Loc.T(item.IsApplied ? "恢复" : "应用");
        DetailName.Text = theme.Name;
        LocalStats.Visibility = LocalFacts.Visibility = theme.HasWorkshopInfo ? Visibility.Collapsed : Visibility.Visible;
        RemoteStats.Visibility = RemoteFacts.Visibility = Visibility.Collapsed;
        _detailProject = null;
        _detailWorkshop = null;
        WorkshopCover.Source = null;
        DetailImage.Visibility = Visibility.Visible;
        UpdateSection.Visibility = Visibility.Collapsed;
        DetailByline.Text = (string.IsNullOrWhiteSpace(theme.Author) ? Loc.T("未知作者") : theme.Author.Trim()) +
                            (theme.IsReadOnly ? " · " + Loc.T("Steam 创意工坊") : "");
        var editable = !theme.IsReadOnly;
        DetailEditButton.Visibility = editable ? Visibility.Visible : Visibility.Collapsed;
        ReadOnlyBadge.Visibility = editable ? Visibility.Collapsed : Visibility.Visible;
        DetailAuthorText.Text = string.IsNullOrWhiteSpace(theme.Author) ? Loc.T("未知") : theme.Author.Trim();
        var origin = OriginOf(theme, CurrentSteamId);
        DetailOriginText.Text = origin switch
        {
            LibraryOrigin.WorkshopSubscription => Loc.T("Steam 创意工坊"),
            LibraryOrigin.AuthoredByMe => Loc.T("本地项目 · 已发布到创意工坊"),
            LibraryOrigin.PossiblyWorkshop => Loc.T("本地项目 · 工坊来源待确认"),
            _ => Loc.T("本地鼠标指针"),
        };
        DetailVersionText.Text = "v" + theme.Version;
        DetailStatStates.Text = theme.StateCount.ToString();
        DetailStatAnimated.Text = "—";
        DetailStatStatic.Text = "—";
        DetailImage.Source = item.Preview;
        DetailDescription.Text = string.IsNullOrWhiteSpace(theme.Description) ? Loc.T("没有填写说明。") : theme.Description;
        DetailDescriptionSection.Visibility = Visibility.Visible;
        DetailTagsSection.Visibility = DetailLinks.Visibility = Visibility.Collapsed;
        PopulateDetailStates(item);
        try
        {
            var details = await Task.Run(() => ThemeDetailService.Read(theme));
            if (!ReferenceEquals(_selected, item)) return;
            DetailDescription.Text = string.IsNullOrWhiteSpace(details.Metadata.Description) ? Loc.T("没有填写说明。") : details.Metadata.Description;
            DetailDescriptionSection.Visibility = Visibility.Visible;
            DetailAuthorText.Text = string.IsNullOrWhiteSpace(details.Metadata.Author) ? Loc.T("未知") : details.Metadata.Author.Trim();
            DetailVersionText.Text = "v" + (string.IsNullOrWhiteSpace(details.Metadata.Version) ? theme.Version : details.Metadata.Version);
            var states = details.States;
            var animated = states.Count(s => s.FrameCount > 1);
            DetailStatStates.Text = states.Count.ToString();
            DetailStatAnimated.Text = animated.ToString();
            DetailStatStatic.Text = Math.Max(0, states.Count - animated).ToString();
            PopulateDetailLinks(details.Metadata);
            PopulateDetailTags(ProjectPublishing.UserTags(details.Metadata.Tags ?? []));
            if (theme.HasWorkshopInfo)
            {
                _detailProject = details.Metadata;
                ShowWorkshopDetails(item, details.Metadata);
            }
            PopulateDetailStates(item, states);
            if (details.PreviewPng is not null && DetailImage.Source is null)
            {
                var image = await CreateBitmapAsync(details.PreviewPng);
                if (_selected == item) DetailImage.Source = image;
            }
        }
        catch (Exception ex) when (ex is IOException or InvalidDataException or System.Text.Json.JsonException)
        {
            if (_selected != item) return;
            DetailDescription.Text = Loc.F("无法读取项目详情：{0}", ex.Message);
            DetailDescriptionSection.Visibility = Visibility.Visible;
        }
    }

    private async void Share_Click(object sender, RoutedEventArgs e)
    {
        if (_selected is not { } item || App.MainWindow is null) return;
        try
        {
            var package = new DataPackage();
            package.Properties.Title = item.Name;
            if (item.Theme.WorkshopItemId is { } id)
            {
                var url = new Uri($"https://steamcommunity.com/sharedfiles/filedetails/?id={id}");
                package.SetWebLink(url);
                package.SetText(url.AbsoluteUri);
            }
            else
            {
                var path = item.Theme.StoragePath;
                if (item.Theme.StorageKind == ThemeStorageKind.Folder)
                    path = await Task.Run(() => ThemeExportService.ExportPoi(item.Theme, Path.Combine(Path.GetTempPath(), "MousePointerShare")));
                package.SetStorageItems([await global::Windows.Storage.StorageFile.GetFileFromPathAsync(path)]);
            }
            var hwnd = WindowNative.GetWindowHandle(App.MainWindow);
            var manager = DataTransferManagerInterop.GetForWindow(hwnd);
            void OnRequest(DataTransferManager source, DataRequestedEventArgs request)
            {
                source.DataRequested -= OnRequest;
                request.Request.Data = package;
            }
            manager.DataRequested += OnRequest;
            try { DataTransferManagerInterop.ShowShareUIForWindow(hwnd); }
            catch { manager.DataRequested -= OnRequest; throw; }
        }
        catch (Exception ex) { ShowStatus(Loc.T("分享失败"), ex.Message, InfoBarSeverity.Error); }
    }

    private void CloseDetail_Click(object sender, RoutedEventArgs e)
    {
        HidePopup();
        _selected = null;
        ThemeList.SelectedItem = null;
        DetailPanel.Visibility = Visibility.Collapsed;
    }

    private void ShowStatus(string title, string message, InfoBarSeverity severity)
    {
        StatusBar.Show(title, message, severity);
    }

    private async void ImportFiles_Click(object sender, RoutedEventArgs e)
    {
        try
        {
            var picker = new FileOpenPicker { SuggestedStartLocation = PickerLocationId.DocumentsLibrary };
            foreach (var ext in new[] { ".poi", ".zip", ".inf", ".cur", ".ani" }) picker.FileTypeFilter.Add(ext);
            picker.CommitButtonText = Loc.T("导入");
            var ownerWindow = App.MainWindow;
            if (ownerWindow is not null)
                InitializeWithWindow.Initialize(picker, WindowNative.GetWindowHandle(ownerWindow));
            var files = await picker.PickMultipleFilesAsync();
            if (files is null || files.Count == 0) return;
            await ImportPathsAsync(files.Select(f => f.Path).ToList());
        }
        catch (Exception ex) { ShowStatus("导入失败", ex.Message, InfoBarSeverity.Error); }
    }

    /// <summary>External .poi/import file handoff from the command line or a second instance.</summary>
    public async Task ImportExternalFilesAsync(IReadOnlyList<string> paths)
    {
        if (!_loaded) { _loaded = true; await ReloadAsync(); }
        try { await ImportPathsAsync(paths.ToList()); }
        catch (Exception ex) { ShowStatus(Loc.T("导入失败"), ex.Message, InfoBarSeverity.Error); }
    }

    private async void ImportFolder_Click(object sender, RoutedEventArgs e)
    {
        try
        {
            var picker = new FolderPicker { SuggestedStartLocation = PickerLocationId.DocumentsLibrary };
            picker.FileTypeFilter.Add("*");
            picker.CommitButtonText = Loc.T("导入");
            var ownerWindow = App.MainWindow;
            if (ownerWindow is not null)
                InitializeWithWindow.Initialize(picker, WindowNative.GetWindowHandle(ownerWindow));
            var folder = await picker.PickSingleFolderAsync();
            if (folder is null) return;
            await ImportPathsAsync([folder.Path]);
        }
        catch (Exception ex) { ShowStatus("导入失败", ex.Message, InfoBarSeverity.Error); }
    }

    public async Task RefreshAfterEditorChangeAsync() => await ReloadAsync();

    private void Root_DragOver(object sender, DragEventArgs e)
    {
        if (!e.DataView.Contains(StandardDataFormats.StorageItems)) return;
        e.AcceptedOperation = DataPackageOperation.Copy;
        e.DragUIOverride.Caption = Loc.T("导入到鼠标指针库");
        e.DragUIOverride.IsContentVisible = true;
    }

    private async void Root_Drop(object sender, DragEventArgs e)
    {
        if (!e.DataView.Contains(StandardDataFormats.StorageItems)) return;
        try
        {
            var items = await e.DataView.GetStorageItemsAsync();
            var paths = items.Select(i => i.Path).Where(p => File.Exists(p) || Directory.Exists(p)).ToList();
            if (paths.Count > 0) await ImportPathsAsync(paths);
        }
        catch (Exception ex) { ShowStatus("导入失败", ex.Message, InfoBarSeverity.Error); }
    }

    private async Task ImportPathsAsync(List<string> paths)
    {
        var files = paths.Where(File.Exists).ToArray();
        var manifests = files.Where(p => Path.GetExtension(p).Equals(".inf", StringComparison.OrdinalIgnoreCase))
            .DistinctBy(Path.GetDirectoryName, StringComparer.OrdinalIgnoreCase).ToList();
        var covered = manifests.Select(Path.GetDirectoryName).ToHashSet(StringComparer.OrdinalIgnoreCase);
        var folders = paths.Where(p => Directory.Exists(p) && !covered.Contains(Path.TrimEndingDirectorySeparator(p))).ToArray();
        covered.UnionWith(folders.Select(Path.TrimEndingDirectorySeparator));
        var cursorPaths = files.Where(p => !covered.Contains(Path.GetDirectoryName(p)) &&
            Path.GetExtension(p).ToLowerInvariant() is ".cur" or ".ani").ToList();
        var projects = files.Where(p => Path.GetExtension(p).ToLowerInvariant() is ".poi" or ".zip");
        var results = new List<ThemeImportResult>();
        var skipped = new List<string>();
        await Task.Run(() =>
        {
            void Import(Func<ThemeImportResult> action, string name)
            {
                try { results.Add(action()); }
                catch (Exception ex) when (ex is IOException or InvalidDataException or InvalidOperationException
                    or UnauthorizedAccessException or ArgumentException or System.Text.Json.JsonException)
                {
                    skipped.Add($"{name} ({ex.Message})");
                }
            }
            foreach (var path in manifests.Concat(folders).Concat(projects).Distinct(StringComparer.OrdinalIgnoreCase))
                Import(() => _importer.ImportAny(path), Path.GetFileName(path));
            if (cursorPaths.Count > 0)
                Import(() => _importer.ImportCursorFiles(cursorPaths), Path.GetFileName(cursorPaths[0]));
        });
        var separator = Loc.IsEnglish ? ", " : "、";
        if (results.Count == 0)
        {
            if (skipped.Count > 0) ShowStatus("导入失败", string.Join(separator, skipped), InfoBarSeverity.Error);
            else ShowStatus("未找到可导入的鼠标指针文件", "支持 inf / 文件夹 / zip / poi / cur / ani", InfoBarSeverity.Informational);
            return;
        }
        await ReloadAsync();
        var names = string.Join(separator, results.Select(r => r.Theme.Name));
        if (skipped.Count > 0)
            ShowStatus(Loc.F("已导入 {0} 个鼠标指针，部分失败", results.Count), string.Join(separator, skipped), InfoBarSeverity.Error);
        else ShowStatus(Loc.F("已导入 {0} 个鼠标指针", results.Count), names, InfoBarSeverity.Success);
        if (results.Count == 1)
        {
            var result = results[0];
            var item = _allThemes.FirstOrDefault(i => i.Theme.StoragePath == result.Theme.StoragePath);
            if (item is not null) { _updatingSelection = true; ThemeList.SelectedItem = Themes.Contains(item) ? item : null; _updatingSelection = false; if (Themes.Contains(item)) ShowDetail(item); }
        }
    }

    private async void ApplyTheme_Click(object sender, RoutedEventArgs e)
    {
        ThemeSummary? theme = null;
        Button? button = null;
        if (sender is Button { Tag: ThemeCardItem item }) { theme = item.Theme; button = sender as Button; }
        else if (_selected is not null) { theme = _selected.Theme; button = sender as Button; }
        if (theme is null) return;
        var current = _installer.CurrentAppliedTheme;
        if (current is not null && PathsEqual(current.StoragePath, theme.StoragePath))
        {
            await RestoreSystemCursorsAsync();
            return;
        }
        if (button is not null) button.IsEnabled = false;
        try
        {
            var result = await Task.Run(() => _installer.Apply(theme));
            if (result.Success)
            {
                StatusBar.Applied(theme.Name, result.AppliedRoles);
                _lastUsed = _recency.Read();
                if ((SortCombo.SelectedItem as ComboBoxItem)?.Tag as string == "recent-used") ApplyFilterAndSort();
                UpdateAppliedState();
            }
            else ShowStatus(Loc.F("应用「{0}」失败", theme.Name), result.Error ?? "无法应用这个鼠标指针主题。", InfoBarSeverity.Error);
        }
        catch (Exception ex) { ShowStatus(Loc.F("应用「{0}」失败", theme.Name), ex.Message, InfoBarSeverity.Error); }
        finally { if (button is not null) button.IsEnabled = true; }
    }

    private async void Restore_Click(object sender, RoutedEventArgs e) => await RestoreSystemCursorsAsync();

    private async Task RestoreSystemCursorsAsync()
    {
        try
        {
            var result = await Task.Run(() => _installer.RestoreSystemDefaults());
            if (result.Success)
            {
                StatusBar.Restored(result);
                UpdateAppliedState();
            }
            else ShowStatus("恢复失败", result.Error ?? "无法恢复系统默认鼠标指针。", InfoBarSeverity.Error);
        }
        catch (Exception ex) { ShowStatus("恢复失败", ex.Message, InfoBarSeverity.Error); }
    }

    private void EditDetail_Click(object sender, RoutedEventArgs e)
    {
        if (_selected is null) return;
        App.OpenEditor(_selected.Theme);
    }

    private async void NewTheme_Click(object sender, RoutedEventArgs e)
    {
        var nameBox = new TextBox { PlaceholderText = Loc.T("鼠标指针名称（必填）"), MaxLength = 80 };
        var authorBox = new TextBox { PlaceholderText = Loc.T("作者（选填）"), MaxLength = 80 };
        var descriptionBox = new TextBox { PlaceholderText = Loc.T("说明（选填）"), AcceptsReturn = true, TextWrapping = TextWrapping.Wrap, Height = 90, MaxLength = 500 };
        var panel = new StackPanel { Spacing = 10 };
        panel.Children.Add(new TextBlock { Text = Loc.T("名称"), Style = (Style)Application.Current.Resources["CaptionTextBlockStyle"] });
        panel.Children.Add(nameBox);
        panel.Children.Add(new TextBlock { Text = Loc.T("作者"), Style = (Style)Application.Current.Resources["CaptionTextBlockStyle"] });
        panel.Children.Add(authorBox);
        panel.Children.Add(new TextBlock { Text = Loc.T("说明"), Style = (Style)Application.Current.Resources["CaptionTextBlockStyle"] });
        panel.Children.Add(descriptionBox);
        var dialog = new ContentDialog
        {
            Title = Loc.T("新建鼠标指针"),
            Content = panel,
            PrimaryButtonText = Loc.T("创建并编辑"),
            CloseButtonText = Loc.T("取消"),
            DefaultButton = ContentDialogButton.Primary,
            XamlRoot = XamlRoot,
        };
        if (await dialog.ShowAsync() != ContentDialogResult.Primary) return;
        try
        {
            var name = nameBox.Text;
            var author = authorBox.Text;
            var description = descriptionBox.Text;
            var theme = await Task.Run(() => CursorThemeBuilder.CreateBlankTheme(AppPaths.LibraryDirectory, name, author, description));
            await ReloadAsync();
            ShowStatus(Loc.F("已新建鼠标指针「{0}」", theme.Name), "", InfoBarSeverity.Success);
            App.OpenEditor(theme);
        }
        catch (Exception ex) { ShowStatus("创建失败", ex.Message, InfoBarSeverity.Error); }
    }

    private async Task RenameDetailAsync(ThemeCardItem item)
    {
        var box = new TextBox { Text = item.Theme.Name, SelectionStart = item.Theme.Name.Length, MaxLength = 80 };
        var dialog = new ContentDialog
        {
            Title = Loc.T("重命名鼠标指针"),
            Content = box,
            PrimaryButtonText = Loc.T("重命名"),
            CloseButtonText = Loc.T("取消"),
            DefaultButton = ContentDialogButton.Primary,
            XamlRoot = XamlRoot,
        };
        if (await dialog.ShowAsync() != ContentDialogResult.Primary) return;
        try
        {
            var old = item.Theme;
            var name = box.Text;
            var renamed = await Task.Run(() => _library.RenameTheme(old, name));
            _recency.Move(old.StoragePath, renamed.StoragePath);
            await ReloadAsync();
            ShowStatus(Loc.F("已重命名为「{0}」", renamed.Name), "", InfoBarSeverity.Success);
            SelectThemePath(renamed.StoragePath);
        }
        catch (Exception ex) { ShowStatus("重命名失败", ex.Message, InfoBarSeverity.Error); }
    }

    private async Task DuplicateDetailAsync(ThemeCardItem item)
    {
        try
        {
            var original = item.Theme;
            var owner = CurrentSteamId;
            if (original.IsReadOnly && !await VerifyOwnershipAsync(original)) return;
            var copy = await Task.Run(() => _library.DuplicateTheme(original, owner));
            await ReloadAsync();
            ShowStatus(Loc.F("已复制为「{0}」", copy.Name), "", InfoBarSeverity.Success);
            SelectThemePath(copy.StoragePath);
        }
        catch (Exception ex) { ShowStatus("复制失败", ex.Message, InfoBarSeverity.Error); }
    }

    private void SelectThemePath(string path)
    {
        var item = Themes.FirstOrDefault(t => t.Theme.StoragePath == path);
        if (item is null) return;
        _updatingSelection = true;
        ThemeList.SelectedItem = item;
        _updatingSelection = false;
        _selected = item;
        ShowDetail(item);
        ThemeList.ScrollIntoView(item);
    }

    private async Task<string?> PickExportFolderAsync()
    {
        var picker = new FolderPicker { SuggestedStartLocation = PickerLocationId.DocumentsLibrary };
        picker.FileTypeFilter.Add("*");
        picker.CommitButtonText = "导出到此文件夹";
        var window = App.MainWindow;
        if (window is not null) InitializeWithWindow.Initialize(picker, WindowNative.GetWindowHandle(window));
        var folder = await picker.PickSingleFolderAsync();
        return folder?.Path;
    }

    private async Task ExportPoiAsync(ThemeCardItem item)
    {
        try
        {
            var folder = await PickExportFolderAsync();
            if (folder is null) return;
            var theme = item.Theme;
            var path = await Task.Run(() => ThemeExportService.ExportPoi(theme, folder));
            ShowStatus(Loc.F("已导出「{0}」", Path.GetFileName(path)), "", InfoBarSeverity.Success);
        }
        catch (Exception ex) { ShowStatus("导出失败", ex.Message, InfoBarSeverity.Error); }
    }

    private async Task ExportWindowsAsync(ThemeCardItem item)
    {
        try
        {
            var folder = await PickExportFolderAsync();
            if (folder is null) return;
            var theme = item.Theme;
            var path = await Task.Run(() => ThemeExportService.ExportWindowsFolder(theme, folder));
            ShowStatus(Loc.F("已导出「{0}」", Path.GetFileName(path)), File.Exists(Path.Combine(path, "install.inf")) ? "包含 install.inf，可直接在 Windows 使用" : "", InfoBarSeverity.Success);
        }
        catch (Exception ex) { ShowStatus("导出失败", ex.Message, InfoBarSeverity.Error); }
    }

    private async Task ExportLinuxAsync(ThemeCardItem item)
    {
        try
        {
            var folder = await PickExportFolderAsync();
            if (folder is null) return;
            var theme = item.Theme;
            var path = await Task.Run(() => ThemeExportService.ExportLinuxZip(theme, folder));
            ShowStatus(Loc.F("已导出「{0}」", Path.GetFileName(path)), "含 Xcursor 主题、install.sh 与安装说明", InfoBarSeverity.Success);
        }
        catch (Exception ex) { ShowStatus("导出失败", ex.Message, InfoBarSeverity.Error); }
    }

    private async Task DeleteDetailAsync(ThemeCardItem item)
    {
        var name = item.Theme.Name;
        var dialog = new ContentDialog
        {
            Title = Loc.T("删除鼠标指针？"),
            Content = Loc.F("「{0}」会从鼠标指针库中永久删除，无法恢复。", name),
            PrimaryButtonText = Loc.T("删除"),
            CloseButtonText = Loc.T("取消"),
            DefaultButton = ContentDialogButton.Close,
            XamlRoot = XamlRoot,
        };
        if (await dialog.ShowAsync() != ContentDialogResult.Primary) return;
        try
        {
            var theme = item.Theme;
            await Task.Run(() => _library.DeleteTheme(theme));
            _recency.Move(theme.StoragePath);
            if (ReferenceEquals(_selected, item)) CloseDetail_Click(this, new RoutedEventArgs());
            await ReloadAsync();
            ShowStatus(Loc.F("已删除「{0}」", name), "", InfoBarSeverity.Success);
        }
        catch (Exception ex) { ShowStatus("删除失败", ex.Message, InfoBarSeverity.Error); }
    }
}
