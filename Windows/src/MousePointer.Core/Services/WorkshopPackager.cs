using System.Drawing;
using System.Drawing.Imaging;
using System.IO.Compression;
using System.Text.Json;
using MousePointer.Core.Models;

namespace MousePointer.Core.Services;

/// <summary>Builds the trimmed pointer.poi and a compressed main preview for Steam upload.</summary>
public static class WorkshopPackager
{
    public const string ContentFileName = "pointer.poi";
    public const string PreviewFileName = "preview";

    /// <summary>Steam delivers only source data. Build locally before replacing the last usable library copy.</summary>
    public static void InstallContent(string sourcePoi, string destinationPoi)
    {
        var theme = CursorLibraryService.ReadPoi(sourcePoi);
        if (theme == null || theme.SchemaVersion != PoiV2.SchemaVersion || theme.StateCount == 0)
            throw new InvalidDataException("无法读取工坊里的 .poi 项目。");
        using var session = ThemeEditorSession.Open(theme);
        if (PoiV2Store.StateMetadataFiles(session.WorkingDirectory).Count == 0)
            throw new InvalidDataException("鼠标指针项目中没有可发布的状态。");
        session.BuildDerived();
        Directory.CreateDirectory(Path.GetDirectoryName(Path.GetFullPath(destinationPoi))!);
        PoiArchive.CreateFromDirectory(session.WorkingDirectory, destinationPoi);
    }

    /// <summary>Creates pointer.poi containing only MousePointer.json and MousePointer/.</summary>
    public static void StageContent(ThemeSummary theme, string destinationPoi)
    {
        Directory.CreateDirectory(Path.GetDirectoryName(destinationPoi)!);
        string? temp = null;
        try
        {
            string root;
            if (theme.StorageKind == ThemeStorageKind.Poi)
            {
                temp = Path.Combine(Path.GetTempPath(), "MousePointerPublish-" + Guid.NewGuid().ToString("N"));
                PoiArchive.ExtractToDirectory(theme.StoragePath, temp);
                root = temp;
            }
            else root = theme.StoragePath;

            var metadata = PoiV2Store.ReadProject(root);
            metadata.Derived = null;
            metadata.SchemaVersion = PoiV2.SchemaVersion;
            metadata.Workshop = null;
            metadata.States = PoiV2Store.StateMetadataFiles(root)
                .Select(PoiV2Store.ReadStateMetadataFile).Select(s => s.State).Distinct().ToList();
            if (metadata.States.Count == 0) throw new InvalidDataException("鼠标指针项目中没有可发布的状态。");
            var rootJson = JsonSerializer.SerializeToUtf8Bytes(metadata, PoiV2Store.JsonOptions);

            using var zip = ZipFile.Open(destinationPoi, ZipArchiveMode.Create);
            var rootEntry = zip.CreateEntry(PoiV2.ProjectFileName, CompressionLevel.NoCompression);
            using (var s = rootEntry.Open()) s.Write(rootJson);
            var dataDir = Path.Combine(root, PoiV2.DataDirectoryName);
            foreach (var file in Directory.EnumerateFiles(dataDir, "*", SearchOption.AllDirectories))
            {
                var relative = "MousePointer/" + Path.GetRelativePath(dataDir, file).Replace('\\', '/');
                var entry = zip.CreateEntry(relative, CompressionLevel.NoCompression);
                using var input = File.OpenRead(file);
                using var output = entry.Open();
                input.CopyTo(output);
            }
        }
        finally { try { if (temp is not null && Directory.Exists(temp)) Directory.Delete(temp, recursive: true); } catch { } }
    }

    public static IReadOnlyList<PoiV2StateContent> ReadPreviewStates(string root, ThemeMetadata project)
    {
        var states = PoiV2Store.ReadAllStates(root);
        if (project.States is { Count: > 0 } declared)
        {
            var order = declared.Select((name, index) => (name, index)).GroupBy(p => p.name).ToDictionary(g => g.Key, g => g.First().index);
            states = states.OrderBy(s => order.TryGetValue(s.Metadata.State, out var i) ? i : int.MaxValue)
                .ThenBy(s => s.Metadata.State, StringComparer.Ordinal).ToList();
        }
        return states;
    }

    public sealed record PreviewSet(string Main, IReadOnlyList<string> Additional);

    public static readonly string[] AdditionalPreviewNames =
    [
        "MousePointer-gallery-overview.png", "MousePointer-app-cover.png", "MousePointer-app-states.png",
    ];

    /// <summary>
    /// Renders macOS-style previews: opaque 4×4 poster (main), opaque 3×6 overview,
    /// transparent App cover and transparent App state overview.
    /// </summary>
    public static PreviewSet StagePreviews(ThemeSummary theme, string workDirectory)
    {
        string? temp = null;
        try
        {
            string root;
            if (theme.StorageKind == ThemeStorageKind.Poi)
            {
                temp = Path.Combine(Path.GetTempPath(), "MousePointerPreviews-" + Guid.NewGuid().ToString("N"));
                PoiArchive.ExtractToDirectory(theme.StoragePath, temp);
                root = temp;
            }
            else root = theme.StoragePath;
            var project = PoiV2Store.ReadProject(root);
            var states = ReadPreviewStates(root, project);
            try
            {
                var (main, additional) = WorkshopPosterRenderer.Render(states, workDirectory, project.PosterBackground,
                    WorkshopPosterRenderer.ReadCover(root, project.Workshop?.CustomPosterFile));
                return new PreviewSet(main, additional);
            }
            finally
            {
                foreach (var state in states) foreach (var frame in state.Frames) frame.Dispose();
            }
        }
        finally
        {
            try { if (temp is not null && Directory.Exists(temp)) Directory.Delete(temp, recursive: true); } catch { }
        }
    }

    /// <summary>Compatibility wrapper: renders all previews and returns the main preview path.</summary>
    public static string StagePreview(ThemeSummary theme, string workDirectory) => StagePreviews(theme, workDirectory).Main;

    /// <summary>Compatibility wrapper: returns the three named additional previews after rendering the full set.</summary>
    public static List<string> StageAdditionalPreviews(ThemeSummary theme, string workDirectory, string mainPreviewPath)
        => StagePreviews(theme, workDirectory).Additional.ToList();

}
