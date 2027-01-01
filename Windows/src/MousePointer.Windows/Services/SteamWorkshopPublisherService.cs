using MousePointer.Core.Localization;
using MousePointer.Core.Models;
using MousePointer.Core.Services;
using Steamworks;

namespace MousePointer.Windows.Services;

public sealed class WorkshopPublishRequest
{
    public Action<ThemeWorkshopInfo>? PublicationSaved { get; init; }
    public required ThemeSummary Theme { get; init; }
    public string Title { get; init; } = "";
    public string Description { get; init; } = "";
    public string[] Tags { get; init; } = [];
    public string Visibility { get; init; } = "public";
    public string Version { get; init; } = "1.0";
    public string ChangeNote { get; init; } = "";
    public bool HasCustomCover { get; init; }
    public ulong? ExistingPublishedFileId { get; init; }
}

public sealed class WorkshopLegalAgreementException(ulong publishedFileId) : Exception("需要先在 Steam 同意创意工坊法律协议。")
{
    public ulong PublishedFileId { get; } = publishedFileId;
}

public sealed record WorkshopPublishResult(ulong PublishedFileId, bool IsNewItem, string Title);

/// <summary>Creates or updates a Workshop item. Never called automatically: only from an explicit user action.</summary>
public sealed class SteamWorkshopPublisherService
{
    private static readonly AppId_t App = new(4855690);
    private readonly List<object> _keepAlive = [];
    private static bool Available => SteamService.Shared.IsAvailable;

    public async Task<WorkshopPublishResult> PublishAsync(WorkshopPublishRequest request, Action<string>? progress = null)
    {
        if (!Available) throw new InvalidOperationException(SteamService.Shared.LastError ?? "Steam 不可用。");
        var title = request.Title.Trim();
        if (title.Length == 0) throw new InvalidOperationException("标题不能为空。");
        var work = Path.Combine(Path.GetTempPath(), "MousePointerPublish-" + Guid.NewGuid().ToString("N"));
        var content = Path.Combine(work, "content");
        Directory.CreateDirectory(content);
        try
        {
            progress?.Invoke("正在打包鼠标指针…");
            var pointerPoi = Path.Combine(content, WorkshopPackager.ContentFileName);
            await Task.Run(() => WorkshopPackager.StageContent(request.Theme, pointerPoi));
            progress?.Invoke("正在生成预览图…");
            var previewSet = await Task.Run(() => WorkshopPackager.StagePreviews(request.Theme, work));
            var preview = previewSet.Main;
            var additionalPreviews = previewSet.Additional.ToList();

            ulong publishedId;
            bool isNew;
            if (request.ExistingPublishedFileId is { } existing)
            {
                publishedId = existing;
                isNew = false;
            }
            else
            {
                progress?.Invoke("正在创建创意工坊作品…");
                var created = await AwaitCall<CreateItemResult_t>(SteamUGC.CreateItem(App, EWorkshopFileType.k_EWorkshopFileTypeCommunity));
                publishedId = created.m_nPublishedFileId.m_PublishedFileId;
                if (created.m_bUserNeedsToAcceptWorkshopLegalAgreement)
                {
                    if (publishedId != 0) SavePublication(request, title, publishedId, request.Version, false);
                    throw new WorkshopLegalAgreementException(publishedId);
                }
                if (created.m_eResult != EResult.k_EResultOK) throw new InvalidOperationException($"创建作品失败：{created.m_eResult}");
                if (publishedId == 0) throw new InvalidOperationException("创建成功但未返回作品 ID。");
                isNew = true;
                // Record the ID before uploading so retries update the same item instead of creating duplicates.
                SavePublication(request, title, publishedId, request.Version, false);
            }

            var handle = SteamUGC.StartItemUpdate(App, new PublishedFileId_t(publishedId));
            if (handle.m_UGCUpdateHandle == ulong.MaxValue) throw new InvalidOperationException("无法开始更新作品。");
            progress?.Invoke("正在上传配置与标题…");
            if (!SteamUGC.SetItemTitle(handle, title)) throw new InvalidOperationException("设置标题失败。");
            if (!SteamUGC.SetItemDescription(handle, request.Description)) throw new InvalidOperationException("设置说明失败。");
            if (request.Tags.Length > 0 && !SteamUGC.SetItemTags(handle, request.Tags, false)) throw new InvalidOperationException("设置标签失败。");
            var visibility = request.Visibility switch
            {
                "friends" => ERemoteStoragePublishedFileVisibility.k_ERemoteStoragePublishedFileVisibilityFriendsOnly,
                "private" => ERemoteStoragePublishedFileVisibility.k_ERemoteStoragePublishedFileVisibilityPrivate,
                _ => ERemoteStoragePublishedFileVisibility.k_ERemoteStoragePublishedFileVisibilityPublic,
            };
            if (!SteamUGC.SetItemVisibility(handle, visibility)) throw new InvalidOperationException(MousePointer.Core.Localization.Loc.T("设置可见性失败。"));
            SteamUGC.RemoveItemKeyValueTags(handle, "version");
            if (!string.IsNullOrWhiteSpace(request.Version)) SteamUGC.AddItemKeyValueTag(handle, "version", request.Version);
            SteamUGC.RemoveItemKeyValueTags(handle, "tags");
            var userTags = ProjectPublishing.UserTags(request.Tags);
            if (userTags.Length > 0) SteamUGC.AddItemKeyValueTag(handle, "tags", string.Join(",", userTags));
            SteamUGC.RemoveItemKeyValueTags(handle, "cover");
            SteamUGC.AddItemKeyValueTag(handle, "cover", request.HasCustomCover ? "custom" : "auto");
            SteamUGC.RemoveItemKeyValueTags(handle, "changenote");
            if (!string.IsNullOrWhiteSpace(request.ChangeNote)) SteamUGC.AddItemKeyValueTag(handle, "changenote", request.ChangeNote[..Math.Min(500, request.ChangeNote.Length)]);
            if (!SteamUGC.SetItemContent(handle, content)) throw new InvalidOperationException("设置作品内容失败。");
            if (!SteamUGC.SetItemPreview(handle, preview)) throw new InvalidOperationException("设置预览图失败。");
            var oldAdditionalCount = isNew ? 0u : await CountAdditionalPreviewsAsync(publishedId);
            for (var index = (int)oldAdditionalCount + 2; index >= 0; index--) SteamUGC.RemoveItemPreview(handle, (uint)index);
            foreach (var extraPreview in additionalPreviews)
                if (!SteamUGC.AddItemPreviewFile(handle, extraPreview, EItemPreviewType.k_EItemPreviewType_Image))
                    throw new InvalidOperationException("添加附加预览图失败。");
            progress?.Invoke("正在上传鼠标指针内容…");
            var submitTask = AwaitCall<SubmitItemUpdateResult_t>(SteamUGC.SubmitItemUpdate(handle, request.ChangeNote));
            while (!submitTask.IsCompleted)
            {
                var status = SteamUGC.GetItemUpdateProgress(handle, out var processed, out var total);
                if (total > 0) progress?.Invoke($"正在上传 {status}：{(int)(processed * 100 / total)}%");
                await Task.Delay(150);
            }
            var submitted = await submitTask;
            if (submitted.m_bUserNeedsToAcceptWorkshopLegalAgreement)
                throw new WorkshopLegalAgreementException(publishedId);
            if (submitted.m_eResult != EResult.k_EResultOK) throw new InvalidOperationException(Loc.F("提交失败（{0}）", submitted.m_eResult));
            SavePublication(request, title, publishedId, request.Version, true);
            progress?.Invoke("发布完成");
            return new WorkshopPublishResult(publishedId, isNew, title);
        }
        finally { try { if (Directory.Exists(work)) Directory.Delete(work, recursive: true); } catch { } }
    }

    private async Task<uint> CountAdditionalPreviewsAsync(ulong id)
    {
        var query = SteamUGC.CreateQueryUGCDetailsRequest([new PublishedFileId_t(id)], 1);
        try
        {
            SteamUGC.SetReturnAdditionalPreviews(query, true);
            var completed = await AwaitCall<SteamUGCQueryCompleted_t>(SteamUGC.SendQueryUGCRequest(query));
            if (completed.m_eResult != EResult.k_EResultOK || completed.m_unNumResultsReturned == 0) return 0;
            return SteamUGC.GetQueryUGCNumAdditionalPreviews(query, 0);
        }
        finally { SteamUGC.ReleaseQueryUGCRequest(query); }
    }

    private static void SavePublication(WorkshopPublishRequest request, string title, ulong id, string version, bool submitted)
    {
        var now = DateTimeOffset.UtcNow.ToString("yyyy-MM-ddTHH:mm:ssZ");
        ThemeWorkshopInfo? previous = null;
        try { previous = ReadWorkshop(request.Theme); } catch { }
        var info = new ThemeWorkshopInfo
        {
            SchemaVersion = 1,
            PublishedFileId = id.ToString(),
            SteamId = SteamService.Shared.SteamId.ToString(),
            AuthorName = SteamService.Shared.PersonaName,
            Title = title,
            RemoteDescription = request.Description,
            RemoteTags = request.Tags.ToList(),
            Visibility = request.Visibility,
            LastPublishedVersion = submitted ? version : previous?.PublishedFileId == id.ToString() ? previous.LastPublishedVersion : null,
            CustomPosterFile = previous?.CustomPosterFile,
            CreatedAt = previous?.PublishedFileId == id.ToString() ? previous.CreatedAt ?? now : now,
            UpdatedAt = now,
            WorkshopUrl = $"https://steamcommunity.com/sharedfiles/filedetails/?id={id}",
        };
        if (request.Theme.StorageKind == ThemeStorageKind.Poi)
            PoiArchive.RewriteProjectMetadata(request.Theme.StoragePath, m => m.Workshop = info);
        else
        {
            var metadata = PoiV2Store.ReadProject(request.Theme.StoragePath);
            metadata.Workshop = info;
            PoiV2Store.WriteProject(request.Theme.StoragePath, metadata);
        }
        request.PublicationSaved?.Invoke(info);
    }

    private static ThemeWorkshopInfo? ReadWorkshop(ThemeSummary theme)
    {
        if (theme.StorageKind == ThemeStorageKind.Poi)
        {
            using var archive = System.IO.Compression.ZipFile.OpenRead(theme.StoragePath);
            var entry = archive.GetEntry(PoiV2.ProjectFileName);
            if (entry is null) return null;
            using var stream = entry.Open();
            return System.Text.Json.JsonSerializer.Deserialize<ThemeMetadata>(stream, PoiV2Store.JsonOptions)?.Workshop;
        }
        return PoiV2Store.ReadProject(theme.StoragePath).Workshop;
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
}
