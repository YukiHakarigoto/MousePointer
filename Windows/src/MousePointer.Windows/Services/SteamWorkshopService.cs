using System.ComponentModel;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using Steamworks;
using MousePointer.Core.Services;
using MousePointer.Core.Localization;

namespace MousePointer.Windows.Services;

internal sealed record WorkshopPreview(string Url, bool Video);

public enum WorkshopSort { Popular, Recent, MostSubscribed, RecentlyUpdated, TopRated }

public sealed class WorkshopItemInfo : INotifyPropertyChanged
{
    public event PropertyChangedEventHandler? PropertyChanged;
    private BitmapImage? _thumbnail;
    private BitmapImage? _appCover;
    private BitmapImage? _stateStrip;
    private BitmapImage? _cardImage;
    private void Notify(string name) => PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(name));

    public BitmapImage? Thumbnail
    {
        get => _thumbnail;
        set { if (ReferenceEquals(_thumbnail, value)) return; _thumbnail = value; Notify(nameof(Thumbnail)); }
    }
    /// <summary>Transparent App cover additional preview (falls back to Thumbnail in the page).</summary>
    public BitmapImage? AppCover
    {
        get => _appCover;
        set { if (ReferenceEquals(_appCover, value)) return; _appCover = value; Notify(nameof(AppCover)); }
    }
    /// <summary>The first three mouse pointer states cropped into a horizontal strip for display mode C.</summary>
    public BitmapImage? StateStrip
    {
        get => _stateStrip;
        set { if (ReferenceEquals(_stateStrip, value)) return; _stateStrip = value; Notify(nameof(StateStrip)); }
    }
    /// <summary>Selected by WorkshopPage according to the current card display mode.</summary>
    public BitmapImage? CardImage
    {
        get => _cardImage;
        set { if (ReferenceEquals(_cardImage, value)) return; _cardImage = value; Notify(nameof(CardImage)); Notify(nameof(MissingPreview)); }
    }

    private Visibility _selection = Visibility.Collapsed;
    public Visibility Selection
    {
        get => _selection;
        set { if (_selection == value) return; _selection = value; Notify(nameof(Selection)); }
    }

    private double _previewSide = 186;
    public double PreviewSide
    {
        get => _previewSide;
        set { _previewSide = value; PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(nameof(PreviewSide))); }
    }
    public ulong Id { get; set; }
    public string Title { get; set; } = "";
    public string DisplayTitle => string.IsNullOrWhiteSpace(Title) ? $"{Loc.T("未命名作品")} #{Id}" : Title;
    public Visibility MissingPreview => CardImage == null ? Visibility.Visible : Visibility.Collapsed;
    public global::Windows.Foundation.Rect StarClip => new(0, 0, 16 * WorkshopPresentation.Stars(VotesUp, VotesDown), 18);
    public bool CustomCover { get; set; }
    public string Description { get; set; } = "";
    public string BodyDescription { get; set; } = "";
    public string[] Tags { get; set; } = [];
    internal List<WorkshopPreview> Previews { get; init; } = [];
    public string LicenseUrl { get; set; } = "";
    public string? ItemVersion { get; set; }
    public string ChangeNote { get; set; } = "";
    public string LicenseText { get; set; } = "";
    public string AuthorUrl { get; set; } = "";
    public string ProjectUrl { get; set; } = "";
    public ulong OwnerSteamId { get; set; }
    public string? FallbackAuthor { get; set; }
    public bool IsPublishedByCurrentUser { get; set; }
    public uint VotesUp { get; set; }
    public uint VotesDown { get; set; }
    public float Score { get; set; }
    public uint Subscriptions { get; set; }
    public uint TimeCreated { get; set; }
    public uint TimeUpdated { get; set; }
    public string PreviewUrl { get; set; } = "";
    public string AppCoverUrl { get; set; } = "";
    public string StatesUrl { get; set; } = "";
    private uint _state;
    public uint State
    {
        get => _state;
        set
        {
            if (_state == value) return;
            _state = value;
            Notify(nameof(StateVisibility));
            Notify(nameof(StateGlyph));
            Notify(nameof(StateBrush));
            Notify(nameof(StateText));
        }
    }

    public void RefreshDownloadState()
    {
        if (IsDownloading && SteamService.Shared.IsAvailable)
            State = SteamUGC.GetItemState(new PublishedFileId_t(Id));
    }
    public bool IsSubscribed => (State & (uint)EItemState.k_EItemStateSubscribed) != 0;
    public bool IsInstalled => (State & (uint)EItemState.k_EItemStateInstalled) != 0;
    public bool NeedsUpdate => (State & (uint)EItemState.k_EItemStateNeedsUpdate) != 0;
    public bool IsDownloading => (State & (uint)EItemState.k_EItemStateDownloading) != 0;
    public string CreatedText => WorkshopPresentation.Created(TimeCreated);
    public string UpdatedText => WorkshopPresentation.Updated(TimeUpdated, DateTimeOffset.Now);
    public long VoteCount => (long)VotesUp + VotesDown;
    public double Rating => VoteCount > 0 ? VotesUp * 5.0 / VoteCount : 0;
    public string RatingHint => VoteCount == 0 ? Loc.T("暂无评分") :
        Loc.F("好评率 {0}% · {1} 赞 / {2} 踩", Math.Round(Rating * 20), VotesUp, VotesDown);
    public Visibility StateVisibility => IsSubscribed || IsDownloading ? Visibility.Visible : Visibility.Collapsed;
    public string SubscriberText => Subscriptions.ToString();
    public bool Updatable => IsSubscribed && IsInstalled && NeedsUpdate && !IsDownloading;
    public string StateText => IsDownloading ? Loc.T("下载中…") : IsInstalled ? (NeedsUpdate ? Loc.T("可更新") : Loc.T("已安装")) : IsSubscribed ? Loc.T("已订阅") : Loc.T("未订阅");
    public string StateGlyph => IsDownloading ? "\uE896" : IsInstalled ? (NeedsUpdate ? "\uE895" : "\uE73E") : IsSubscribed ? "\uE73E" : "\uE710";
    public SolidColorBrush StateBrush
    {
        get
        {
            byte r = 0x75, g = 0x75, b = 0x75;
            if (IsInstalled)
            {
                if (NeedsUpdate) { r = 0xCA; g = 0x50; b = 0x10; }
                else { r = 0x0F; g = 0x7B; b = 0x0F; }
            }
            else if (IsDownloading) { r = 0x00; g = 0x78; b = 0xD4; }
            else if (IsSubscribed) { r = 0x87; g = 0x64; b = 0xB8; }
            return new SolidColorBrush(global::Windows.UI.Color.FromArgb(255, r, g, b));
        }
    }
    private WorkshopAuthor? _author;
    public string AuthorText => _author?.Name ?? Loc.T("未知");
    public ImageSource? Avatar => _author?.Avatar;
    internal void SetAuthor(WorkshopAuthor author)
    {
        _author = author;
        Notify(nameof(AuthorText));
        Notify(nameof(Avatar));
    }
    public string Summary => BodyDescription.Length > 200 ? BodyDescription[..200] + "…" : BodyDescription;
    public override string ToString() => DisplayTitle;
}

/// <summary>Steam Workshop browsing, subscription, download and install bridge.</summary>
public sealed class SteamWorkshopService
{
    private static readonly AppId_t App = new(4855690);
    private readonly List<object> _keepAlive = [];

    private static bool Available => SteamService.Shared.IsAvailable;
    private static Exception Unavailable() => new InvalidOperationException(SteamService.Shared.LastError ?? "Steam 不可用。");

    public async Task<IReadOnlyList<WorkshopItemInfo>> QueryAllAsync(WorkshopSort sort, string? search, string? requiredTag, int page = 1, Action<uint>? total = null)
    {
        if (!Available) throw Unavailable();
        var queryType = !string.IsNullOrWhiteSpace(search) ? EUGCQuery.k_EUGCQuery_RankedByTextSearch : sort switch
        {
            WorkshopSort.Recent => EUGCQuery.k_EUGCQuery_RankedByPublicationDate,
            WorkshopSort.MostSubscribed => EUGCQuery.k_EUGCQuery_RankedByTotalUniqueSubscriptions,
            WorkshopSort.RecentlyUpdated => EUGCQuery.k_EUGCQuery_RankedByLastUpdatedDate,
            WorkshopSort.TopRated => EUGCQuery.k_EUGCQuery_RankedByVotesUp,
            _ => EUGCQuery.k_EUGCQuery_RankedByTrend,
        };
        var handle = SteamUGC.CreateQueryAllUGCRequest(queryType, EUGCMatchingUGCType.k_EUGCMatchingUGCType_Items, App, App, (uint)page);
        try
        {
            SteamUGC.SetReturnLongDescription(handle, true);
            SteamUGC.SetReturnKeyValueTags(handle, true);
            SteamUGC.SetReturnAdditionalPreviews(handle, true);
            if (!string.IsNullOrWhiteSpace(search)) SteamUGC.SetSearchText(handle, search!);
            if (!string.IsNullOrWhiteSpace(requiredTag)) SteamUGC.AddRequiredTag(handle, requiredTag!);
            var call = SteamUGC.SendQueryUGCRequest(handle);
            var completed = await AwaitCall<SteamUGCQueryCompleted_t>(call);
            if (completed.m_eResult != EResult.k_EResultOK) throw new InvalidOperationException($"Steam 查询失败：{completed.m_eResult}");
            total?.Invoke(completed.m_unTotalMatchingResults);
            var result = DecodeQuery(handle, completed.m_unNumResultsReturned);
            try { Directory.CreateDirectory(Path.Combine(AppPaths.RootDirectory, "logs")); File.AppendAllText(Path.Combine(AppPaths.RootDirectory, "logs", "steam.log"), $"{DateTimeOffset.Now:HH:mm:ss} QueryAll sort={sort} search={search ?? ""} result={completed.m_eResult} returned={completed.m_unNumResultsReturned} total={completed.m_unTotalMatchingResults} decoded={result.Count}\n"); } catch { }
            return result;
        }
        finally { SteamUGC.ReleaseQueryUGCRequest(handle); }
    }

    public async Task<IReadOnlyList<WorkshopItemInfo>> QueryUserAsync(bool subscribed, int page = 1, ulong? authorId = null, Action<uint>? total = null)
    {
        if (!Available) throw Unavailable();
        if (subscribed)
        {
            var ids = new List<PublishedFileId_t>();
            var count = SteamUGC.GetNumSubscribedItems();
            if (count > 0)
            {
                var buffer = new PublishedFileId_t[count];
                var n = SteamUGC.GetSubscribedItems(buffer, count);
                for (var i = 0; i < n; i++) ids.Add(buffer[i]);
            }
            var result = new List<WorkshopItemInfo>();
            foreach (var chunk in ids.Chunk(50))
                result.AddRange(await FetchDetailsAsync(chunk.Select(x => x.m_PublishedFileId).ToArray()));
            return result;
        }

        var account = authorId is { } id ? new CSteamID(id).GetAccountID() : SteamUser.GetSteamID().GetAccountID();
        var handle = SteamUGC.CreateQueryUserUGCRequest(account, EUserUGCList.k_EUserUGCList_Published,
            EUGCMatchingUGCType.k_EUGCMatchingUGCType_Items, EUserUGCListSortOrder.k_EUserUGCListSortOrder_CreationOrderDesc, App, App, (uint)page);
        try
        {
            SteamUGC.SetReturnLongDescription(handle, true);
            SteamUGC.SetReturnKeyValueTags(handle, true);
            SteamUGC.SetReturnAdditionalPreviews(handle, true);
            var completed = await AwaitCall<SteamUGCQueryCompleted_t>(SteamUGC.SendQueryUGCRequest(handle));
            if (completed.m_eResult != EResult.k_EResultOK) throw new InvalidOperationException($"Steam 查询失败：{completed.m_eResult}");
            total?.Invoke(completed.m_unTotalMatchingResults);
            return DecodeQuery(handle, completed.m_unNumResultsReturned);
        }
        finally { SteamUGC.ReleaseQueryUGCRequest(handle); }
    }

    public async Task<IReadOnlyList<WorkshopItemInfo>> FetchDetailsAsync(ulong[] ids)
    {
        if (ids.Length == 0) return [];
        if (!Available) throw Unavailable();
        var handle = SteamUGC.CreateQueryUGCDetailsRequest(ids.Select(id => new PublishedFileId_t(id)).ToArray(), (uint)ids.Length);
        try
        {
            SteamUGC.SetReturnLongDescription(handle, true);
            SteamUGC.SetReturnKeyValueTags(handle, true);
            SteamUGC.SetReturnAdditionalPreviews(handle, true);
            var completed = await AwaitCall<SteamUGCQueryCompleted_t>(SteamUGC.SendQueryUGCRequest(handle));
            if (completed.m_eResult != EResult.k_EResultOK) throw new InvalidOperationException($"Steam 查询失败：{completed.m_eResult}");
            return DecodeQuery(handle, completed.m_unNumResultsReturned);
        }
        finally { SteamUGC.ReleaseQueryUGCRequest(handle); }
    }

    public async Task<WorkshopItemInfo?> FetchDetailAsync(ulong id) => (await FetchDetailsAsync([id])).FirstOrDefault();

    private IReadOnlyList<WorkshopItemInfo> DecodeQuery(UGCQueryHandle_t handle, uint count)
    {
        var items = new List<WorkshopItemInfo>();
        for (uint i = 0; i < count; i++)
        {
            if (!SteamUGC.GetQueryUGCResult(handle, i, out var d) || d.m_eResult != EResult.k_EResultOK) continue;
            SteamUGC.GetQueryUGCPreviewURL(handle, i, out var url, 2048);
            SteamUGC.GetQueryUGCStatistic(handle, i, EItemStatistic.k_EItemStatistic_NumSubscriptions, out var subs);
            var state = SteamUGC.GetItemState(d.m_nPublishedFileId);
            string appCover = "", statesUrl = "";
            var previews = new List<WorkshopPreview>();
            var extraCount = SteamUGC.GetQueryUGCNumAdditionalPreviews(handle, i);
            for (uint p = 0; p < extraCount; p++)
            {
                if (!SteamUGC.GetQueryUGCAdditionalPreview(handle, i, p, out var extraUrl, 2048, out var fileName, 256, out var type)) continue;
                if (type == EItemPreviewType.k_EItemPreviewType_YouTubeVideo)
                {
                    previews.Add(new($"https://www.youtube.com/watch?v={Uri.EscapeDataString(extraUrl)}", true));
                    continue;
                }
                if (type != EItemPreviewType.k_EItemPreviewType_Image || string.IsNullOrWhiteSpace(extraUrl) || !ProjectPublishing.ValidLink(extraUrl)) continue;
                if (string.Equals(fileName, "MousePointer-app-cover.png", StringComparison.OrdinalIgnoreCase)) { appCover = extraUrl; continue; }
                if (string.Equals(fileName, "MousePointer-app-states.png", StringComparison.OrdinalIgnoreCase)) statesUrl = extraUrl;
                if (!string.Equals(fileName, "preview.png", StringComparison.OrdinalIgnoreCase) && extraUrl != url)
                    previews.Add(new(extraUrl, false));
            }
            var description = d.m_rgchDescription ?? "";
            var item = new WorkshopItemInfo
            {
                Id = d.m_nPublishedFileId.m_PublishedFileId,
                Title = d.m_rgchTitle ?? "",
                Description = description,
                OwnerSteamId = d.m_ulSteamIDOwner,
                IsPublishedByCurrentUser = d.m_ulSteamIDOwner != 0 && d.m_ulSteamIDOwner == SteamUser.GetSteamID().m_SteamID,
                VotesUp = d.m_unVotesUp,
                VotesDown = d.m_unVotesDown,
                Score = d.m_flScore,
                Subscriptions = (uint)Math.Min(subs, uint.MaxValue),
                TimeCreated = d.m_rtimeCreated,
                TimeUpdated = d.m_rtimeUpdated,
                PreviewUrl = url ?? "",
                AppCoverUrl = appCover,
                StatesUrl = statesUrl,
                State = state,
                Tags = ProjectPublishing.UserTags((d.m_rgchTags ?? "").Split(',')),
                Previews = previews,
            };
            ParseRemoteDescription(item);
            // Newer projects store these separately, older projects only have the description footer.
            var countTags = SteamUGC.GetQueryUGCNumKeyValueTags(handle, i);
            for (uint tag = 0; tag < countTags; tag++)
            {
                if (!SteamUGC.GetQueryUGCKeyValueTag(handle, i, tag, out var key, 128, out var value, 2048) ||
                    string.IsNullOrWhiteSpace(value)) continue;
                if (key == "version") item.ItemVersion = value.Trim().TrimStart('v', 'V');
                else if (key == "cover") item.CustomCover = value.Trim().Equals("custom", StringComparison.OrdinalIgnoreCase);
                else if (key == "changenote") item.ChangeNote = value.Trim();
                else if (key == "tags")
                    item.Tags = ProjectPublishing.UserTags(item.Tags.Concat(value.Split(',')));
            }
            items.Add(item);
        }
        return items;
    }

    internal static void ParseRemoteDescription(WorkshopItemInfo item)
    {
        var lines = item.Description.Replace("\r\n", "\n").Split('\n');
        var body = new List<string>();
        var footer = false;
        var version = "";
        var license = "";
        foreach (var raw in lines)
        {
            var line = raw.Trim();
            if (!footer && (line.StartsWith("作者主页：", StringComparison.Ordinal) || line.StartsWith("作者主页:", StringComparison.Ordinal) ||
                            line.StartsWith("作品宣传页：", StringComparison.Ordinal) || line.StartsWith("作品宣传页:", StringComparison.Ordinal) ||
                            line.StartsWith("MousePointer 版本：", StringComparison.Ordinal) || line.StartsWith("MousePointer 版本:", StringComparison.Ordinal) ||
                            line.StartsWith("许可证：", StringComparison.Ordinal) || line.StartsWith("许可证:", StringComparison.Ordinal) ||
                            line.StartsWith("Creator page:", StringComparison.Ordinal) || line.StartsWith("Item page:", StringComparison.Ordinal) ||
                            line.StartsWith("MousePointer version:", StringComparison.Ordinal) || line.StartsWith("License:", StringComparison.Ordinal)))
                footer = true;
            if (!footer) { body.Add(raw); continue; }
            string Value(string a, string b) => line.StartsWith(a, StringComparison.Ordinal) ? line[a.Length..].Trim() : line.StartsWith(b, StringComparison.Ordinal) ? line[b.Length..].Trim() : "";
            var authorUrl = Value("作者主页：", "作者主页:"); if (authorUrl.Length == 0) authorUrl = Value("Creator page:", "Creator page:");
            var projectUrl = Value("作品宣传页：", "作品宣传页:"); if (projectUrl.Length == 0) projectUrl = Value("Item page:", "Item page:");
            var v = Value("MousePointer 版本：", "MousePointer 版本:"); if (v.Length == 0) v = Value("MousePointer version:", "MousePointer version:");
            var l = Value("许可证：", "许可证:"); if (l.Length == 0) l = Value("License:", "License:");
            if (authorUrl.Length > 0) item.AuthorUrl = authorUrl;
            if (projectUrl.Length > 0) item.ProjectUrl = projectUrl;
            if (v.Length > 0) version = v.TrimStart('v', 'V');
            if (l.Length > 0) license = l;
            else if (license.Length > 0 && line.Length > 0 && ProjectPublishing.ValidLink(line)) item.LicenseUrl = line;
        }
        item.BodyDescription = WorkshopPresentation.Description(string.Join("\n", body));
        item.ItemVersion = string.IsNullOrWhiteSpace(version) ? null : version;
        item.LicenseText = string.IsNullOrWhiteSpace(license) ? Loc.T("保留所有权利（All Rights Reserved）") : license;
    }

    private async Task<T> AwaitCall<T>(SteamAPICall_t call)
    {
        var tcs = new TaskCompletionSource<T>(TaskCreationOptions.RunContinuationsAsynchronously);
        CallResult<T>? result = null;
        result = CallResult<T>.Create((data, ioFailure) =>
        {
            if (result is not null) _keepAlive.Remove(result);
            if (ioFailure) tcs.TrySetException(new InvalidOperationException("Steam API 调用失败。"));
            else tcs.TrySetResult(data);
        });
        _keepAlive.Add(result);
        result.Set(call);
        return await tcs.Task;
    }

    public async Task<WorkshopItemInfo?> SubscribeAndDownloadAsync(ulong id, IProgress<double>? progress = null, CancellationToken ct = default)
    {
        if (!Available) throw Unavailable();
        var published = new PublishedFileId_t(id);
        var state = SteamUGC.GetItemState(published);
        if ((state & (uint)EItemState.k_EItemStateSubscribed) == 0)
        {
            var call = SteamUGC.SubscribeItem(published);
            var subscribed = await AwaitCall<RemoteStorageSubscribePublishedFileResult_t>(call);
            if (subscribed.m_eResult != EResult.k_EResultOK) throw new InvalidOperationException($"订阅失败：{subscribed.m_eResult}");
        }
        var deadline = DateTime.UtcNow + TimeSpan.FromSeconds(120);
        SteamUGC.DownloadItem(published, true);
        while (DateTime.UtcNow < deadline)
        {
            ct.ThrowIfCancellationRequested();
            state = SteamUGC.GetItemState(published);
            if ((state & (uint)EItemState.k_EItemStateInstalled) != 0 && (state & (uint)EItemState.k_EItemStateNeedsUpdate) == 0)
                break;
            if (SteamUGC.GetItemDownloadInfo(published, out var downloaded, out var total) && total > 0)
                progress?.Report((double)downloaded / total);
            if ((state & ((uint)EItemState.k_EItemStateDownloading | (uint)EItemState.k_EItemStateDownloadPending)) == 0)
                SteamUGC.DownloadItem(published, true);
            await Task.Delay(250, ct);
        }
        state = SteamUGC.GetItemState(published);
        if ((state & (uint)EItemState.k_EItemStateInstalled) == 0 || (state & (uint)EItemState.k_EItemStateNeedsUpdate) != 0)
            throw new TimeoutException("Steam 下载超时。");
        var item = await FetchDetailAsync(id);
        if (item is not null) { item.State = state; }
        return item;
    }

    public async Task UnsubscribeAsync(ulong id)
    {
        if (!Available) throw Unavailable();
        var call = SteamUGC.UnsubscribeItem(new PublishedFileId_t(id));
        var result = await AwaitCall<RemoteStorageUnsubscribePublishedFileResult_t>(call);
        if (result.m_eResult != EResult.k_EResultOK) throw new InvalidOperationException($"取消订阅失败：{result.m_eResult}");
    }

    public async Task DeleteItemAsync(ulong id)
    {
        if (!Available) throw Unavailable();
        var call = SteamUGC.DeleteItem(new PublishedFileId_t(id));
        var result = await AwaitCall<DeleteItemResult_t>(call);
        if (result.m_eResult != EResult.k_EResultOK) throw new InvalidOperationException($"下架失败：{result.m_eResult}");
    }

    public string? GetInstallFolder(ulong id)
    {
        if (!Available) return null;
        return SteamUGC.GetItemInstallInfo(new PublishedFileId_t(id), out _, out var folder, 4096, out _) ? folder : null;
    }

    public static string? FindPoiInFolder(string folder)
    {
        if (string.IsNullOrWhiteSpace(folder) || !Directory.Exists(folder)) return null;
        foreach (var preferred in new[] { "pointer.poi", "cursor.poi" })
        {
            var candidate = Directory.EnumerateFiles(folder, "*.poi", SearchOption.AllDirectories)
                .FirstOrDefault(f => Path.GetFileName(f).Equals(preferred, StringComparison.OrdinalIgnoreCase));
            if (candidate is not null) return candidate;
        }
        var all = Directory.EnumerateFiles(folder, "*.poi", SearchOption.AllDirectories).ToList();
        return all.Count == 1 ? all[0] : null;
    }

    /// <summary>Copies the installed pointer.poi into a separate read-only Workshop library.</summary>
    public static string LibraryPath(ulong id) => Path.Combine(AppPaths.WorkshopThemesDirectory, id + ".poi");

    public async Task<string?> ImportInstalledToWorkshopLibraryAsync(ulong id)
    {
        var folder = GetInstallFolder(id);
        var poi = folder is null ? null : FindPoiInFolder(folder);
        if (poi is null) return null;
        Directory.CreateDirectory(AppPaths.WorkshopThemesDirectory);
        var destination = LibraryPath(id);
        await Task.Run(() => WorkshopPackager.InstallContent(poi, destination));
        return destination;
    }

    public void RemoveWorkshopLibraryCopy(ulong id)
    {
        try
        {
            var path = LibraryPath(id);
            if (File.Exists(path)) File.Delete(path);
            new ThemeRecencyStore(AppPaths.RootDirectory).Move(path);
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException) { }
    }

}
