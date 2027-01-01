using System.IO.Compression;
using System.Text.Json;
using MousePointer.Core.Models;
using MousePointer.Core.Windows;

namespace MousePointer.Core.Services;

public sealed record ThemeDetails(
    ThemeSummary Summary,
    ThemeMetadata Metadata,
    IReadOnlyList<PoiV2StateMetadata> States,
    byte[]? PreviewPng);

public static class ThemeDetailService
{
    public static ThemeDetails Read(ThemeSummary theme)
    {
        ThemeMetadata metadata;
        var states = new List<PoiV2StateMetadata>();
        if (theme.StorageKind == ThemeStorageKind.Folder)
        {
            metadata = PoiV2Store.ReadProject(theme.StoragePath);
            foreach (var file in PoiV2Store.StateMetadataFiles(theme.StoragePath))
            {
                try { states.Add(PoiV2Store.ReadStateMetadataFile(file)); }
                catch (Exception ex) when (ex is IOException or JsonException or InvalidDataException) { }
            }
        }
        else
        {
            using var archive = ZipFile.OpenRead(theme.StoragePath);
            var root = archive.GetEntry(PoiV2.ProjectFileName) ?? throw new InvalidDataException("项目里缺少 MousePointer.json。");
            using (var stream = root.Open())
                metadata = JsonSerializer.Deserialize<ThemeMetadata>(stream, PoiV2Store.JsonOptions)
                           ?? throw new InvalidDataException("MousePointer.json 无效。");
            foreach (var entry in archive.Entries)
            {
                if (!entry.FullName.StartsWith("MousePointer/", StringComparison.Ordinal) ||
                    !entry.FullName.EndsWith(".json", StringComparison.OrdinalIgnoreCase) ||
                    entry.FullName.Count(c => c == '/') != 1) continue;
                try
                {
                    using var stream = entry.Open();
                    var state = JsonSerializer.Deserialize<PoiV2StateMetadata>(stream, PoiV2Store.JsonOptions);
                    if (state is not null) states.Add(state);
                }
                catch (Exception ex) when (ex is IOException or JsonException or InvalidDataException) { }
            }
        }

        states = states.OrderBy(s => StateSortIndex(s.State)).ThenBy(s => s.State, StringComparer.Ordinal).ToList();
        return new ThemeDetails(theme, metadata, states, ThemePreviewService.TryReadPreviewPng(theme));
    }

    private static int StateSortIndex(string state)
    {
        for (var i = 0; i < WindowsCursorMapping.Roles.Count; i++)
            if (string.Equals(WindowsCursorMapping.Roles[i].StateId, state, StringComparison.OrdinalIgnoreCase)) return i;
        var normalized = WindowsCursorMapping.Normalize(state);
        for (var i = 0; i < WindowsCursorMapping.Roles.Count; i++)
            if (WindowsCursorMapping.Normalize(WindowsCursorMapping.Roles[i].StateId) == normalized) return i;
        return 100;
    }
}
