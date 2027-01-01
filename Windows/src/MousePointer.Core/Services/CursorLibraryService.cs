using System.IO.Compression;
using System.Text.Json;
using MousePointer.Core.Models;

namespace MousePointer.Core.Services;

/// <summary>Reads the .poi library. All file access is synchronous and can be called from a worker thread.</summary>
public sealed class CursorLibraryService
{
    private static readonly JsonSerializerOptions JsonOptions = new()
    {
        PropertyNameCaseInsensitive = true,
        ReadCommentHandling = JsonCommentHandling.Skip,
        AllowTrailingCommas = true,
    };

    public string LibraryDirectory { get; }
    public string WorkshopDirectory { get; }

    public CursorLibraryService(string libraryDirectory, string? workshopDirectory = null)
    {
        LibraryDirectory = Path.GetFullPath(libraryDirectory);
        WorkshopDirectory = Path.GetFullPath(workshopDirectory ?? AppPaths.WorkshopThemesDirectory);
    }

    public static CursorLibraryService CreateDefault() => new(AppPaths.LibraryDirectory);

    public IReadOnlyList<ThemeSummary> ListThemes()
    {
        Directory.CreateDirectory(LibraryDirectory);
        var results = new List<ThemeSummary>();
        results.AddRange(ScanDirectory(LibraryDirectory, readOnly: false));
        results.AddRange(ScanDirectory(WorkshopDirectory, readOnly: true));
        return results
            .OrderBy(t => t.Name, StringComparer.CurrentCultureIgnoreCase)
            .ThenBy(t => t.StoragePath, StringComparer.OrdinalIgnoreCase)
            .ToList();
    }

    private static IEnumerable<ThemeSummary> ScanDirectory(string directory, bool readOnly)
    {
        if (!Directory.Exists(directory)) yield break;
        foreach (var file in Directory.EnumerateFiles(directory, "*.poi", SearchOption.TopDirectoryOnly))
        {
            ThemeSummary? summary = null;
            try { summary = ReadPoi(file); }
            catch (Exception ex) when (ex is IOException or InvalidDataException or UnauthorizedAccessException or JsonException) { }
            if (summary is not null)
            {
                summary.IsReadOnly = readOnly;
                if (readOnly && ulong.TryParse(Path.GetFileNameWithoutExtension(summary.StoragePath), out var id) && id != 0)
                    summary.WorkshopItemId = id;
                yield return summary;
            }
        }
        foreach (var folder in Directory.EnumerateDirectories(directory, "*", SearchOption.TopDirectoryOnly))
        {
            ThemeSummary? summary = null;
            try { summary = ReadFolder(folder); }
            catch (Exception ex) when (ex is IOException or InvalidDataException or UnauthorizedAccessException or JsonException) { }
            if (summary is not null)
            {
                summary.IsReadOnly = readOnly;
                if (readOnly && ulong.TryParse(Path.GetFileNameWithoutExtension(summary.StoragePath), out var id) && id != 0)
                    summary.WorkshopItemId = id;
                yield return summary;
            }
        }
    }

    public ThemeSummary ImportTheme(string sourcePath)
    {
        var fullSource = Path.GetFullPath(sourcePath);
        if (!File.Exists(fullSource)) throw new FileNotFoundException("找不到要导入的鼠标指针项目。", fullSource);

        ThemeSummary source;
        try
        {
            source = ReadPoi(fullSource) ?? throw new InvalidDataException("这个文件不是有效的 .poi 鼠标指针项目。");
        }
        catch (InvalidDataException)
        {
            throw;
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or JsonException)
        {
            throw new InvalidDataException("无法读取这个鼠标指针项目。", ex);
        }

        Directory.CreateDirectory(LibraryDirectory);
        var stem = SanitizeFileName(source.Name);
        var destination = UniqueDestination(stem, ".poi");
        File.Copy(fullSource, destination, overwrite: false);
        return ReadPoi(destination) ?? source;
    }

    private string UniqueDestination(string stem, string extension)
    {
        var candidate = Path.Combine(LibraryDirectory, stem + extension);
        var i = 2;
        while (File.Exists(candidate) || Directory.Exists(candidate))
        {
            candidate = Path.Combine(LibraryDirectory, $"{stem} ({i}){extension}");
            i++;
        }
        return candidate;
    }

    /// <summary>Reads summary metadata from a .poi zip without extracting its image payload.</summary>
    public static ThemeSummary? ReadPoi(string path)
    {
        using var archive = ZipFile.OpenRead(path);
        var metadataEntry = archive.GetEntry("MousePointer.json");
        if (metadataEntry is null) return null;
        ThemeMetadata? metadata;
        using (var metadataStream = metadataEntry.Open())
        {
            metadata = ReadMetadata(metadataStream);
        }
        if (metadata is null) return null;

        var (states, frames) = CountStates(archive.Entries
            .Where(e => !string.IsNullOrEmpty(e.Name) && e.FullName.StartsWith("MousePointer/", StringComparison.Ordinal))
            .Where(e => e.FullName.EndsWith(".json", StringComparison.OrdinalIgnoreCase))
            .Select(e => e.Open()));

        return BuildSummary(path, ThemeStorageKind.Poi, metadata, states, frames);
    }

    public static ThemeSummary? ReadFolder(string folder)
    {
        var metadataPath = Path.Combine(folder, "MousePointer.json");
        if (!File.Exists(metadataPath)) return null;
        using var metadataStream = File.OpenRead(metadataPath);
        var metadata = ReadMetadata(metadataStream);
        if (metadata is null) return null;

        var stateDir = Path.Combine(folder, "MousePointer");
        var streams = new List<Stream>();
        try
        {
            if (Directory.Exists(stateDir))
            {
                foreach (var f in Directory.EnumerateFiles(stateDir, "*.json", SearchOption.TopDirectoryOnly))
                    streams.Add(File.OpenRead(f));
            }
            var (states, frames) = CountStates(streams);
            return BuildSummary(folder, ThemeStorageKind.Folder, metadata, states, frames);
        }
        finally
        {
            foreach (var s in streams) s.Dispose();
        }
    }

    private static ThemeMetadata? ReadMetadata(Stream stream)
    {
        return JsonSerializer.Deserialize<ThemeMetadata>(stream, JsonOptions);
    }

    private static (int States, int Frames) CountStates(IEnumerable<Stream> streams)
    {
        var states = 0;
        var frames = 0;
        foreach (var stream in streams)
        {
            using (stream)
            {
                try
                {
                    var state = JsonSerializer.Deserialize<StateMetadata>(stream, JsonOptions);
                    if (state is not null)
                    {
                        states++;
                        frames += Math.Max(0, state.FrameCount ?? 0);
                    }
                }
                catch (JsonException)
                {
                    // One malformed state must not hide a valid theme.
                }
            }
        }
        return (states, frames);
    }

    private static ThemeSummary BuildSummary(string path, ThemeStorageKind kind, ThemeMetadata metadata, int states, int frames)
    {
        var fallback = Path.GetFileNameWithoutExtension(path);
        var name = string.IsNullOrWhiteSpace(metadata.Name) ? fallback : metadata.Name.Trim();
        ulong? owner = ulong.TryParse(metadata.Workshop?.SteamId, out var ownerId) && ownerId != 0 ? ownerId : null;
        return new ThemeSummary
        {
            StoragePath = path,
            StorageKind = kind,
            Name = name,
            Author = metadata.Author ?? "",
            Description = metadata.Description ?? "",
            Version = string.IsNullOrWhiteSpace(metadata.Version) ? "1.0" : metadata.Version.Trim(),
            WorkshopTitle = metadata.Workshop?.Title,
            WorkshopItemId = ulong.TryParse(metadata.Workshop?.PublishedFileId, out var id) && id != 0 ? id : null,
            WorkshopOwnerSteamId = owner,
            SchemaVersion = metadata.SchemaVersion ?? 0,
            StateCount = states > 0 ? states : metadata.States?.Count ?? 0,
            FrameCount = frames,
        };
    }

    private static string SanitizeFileName(string name)
    {
        var invalid = Path.GetInvalidFileNameChars();
        var chars = name.Trim().Select(c => invalid.Contains(c) || c < 32 ? '_' : c).ToArray();
        var result = new string(chars).TrimEnd(' ', '.');
        if (result.Length > 80) result = result[..80].TrimEnd(' ', '.');
        return string.IsNullOrEmpty(result) ? "cursor-theme" : result;
    }

    // MARK: - Library management

    public ThemeSummary RenameTheme(ThemeSummary theme, string newName)
    {
        if (theme.IsReadOnly) throw new InvalidDataException("这是从 Steam 创意工坊下载的只读鼠标指针。");

        var trimmed = newName.Trim();
        if (trimmed.Length == 0) throw new InvalidDataException("请填写鼠标指针名称。");
        if (trimmed.Contains('/') || trimmed.Contains(':') || trimmed.Contains('\\') || trimmed.StartsWith('.') ||
            trimmed.IndexOfAny(Path.GetInvalidFileNameChars()) >= 0)
            throw new InvalidDataException("名称不能包含 / : 等字符。");
        if (trimmed == theme.Name) return theme;
        var all = ListThemes();
        if (all.Any(t => !ReferenceEquals(t, theme) && string.Equals(t.Name, trimmed, StringComparison.OrdinalIgnoreCase)))
            throw new InvalidDataException($"已经存在名为「{trimmed}」的鼠标指针，请换一个名称。");

        var source = theme.StoragePath;
        var directory = Path.GetDirectoryName(source)!;
        var destination = theme.StorageKind == ThemeStorageKind.Poi
            ? Path.Combine(directory, trimmed + ".poi")
            : Path.Combine(directory, trimmed);
        if (!source.Equals(destination, StringComparison.OrdinalIgnoreCase) && (File.Exists(destination) || Directory.Exists(destination)))
            throw new InvalidDataException($"已经存在名为「{trimmed}」的鼠标指针，请换一个名称。");

        if (theme.StorageKind == ThemeStorageKind.Poi)
        {
            PoiArchive.RewriteProjectMetadata(source, m => m.Name = trimmed);
            if (!source.Equals(destination, StringComparison.OrdinalIgnoreCase)) File.Move(source, destination);
            return ReadPoi(destination) ?? throw new InvalidDataException("重命名后无法读取这个鼠标指针。");
        }

        // Folder theme: rename the folder and its internal project name.
        if (!source.Equals(destination, StringComparison.OrdinalIgnoreCase))
        {
            Directory.Move(source, destination);
            source = destination;
        }
        var project = PoiV2Store.ReadProject(source);
        project.Name = trimmed;
        PoiV2Store.WriteProject(source, project);
        return ReadFolder(source) ?? throw new InvalidDataException("重命名后无法读取这个鼠标指针。");
    }

    public ThemeSummary DuplicateTheme(ThemeSummary theme, ulong currentSteamId = 0)
    {
        if (theme.IsReadOnly && (currentSteamId == 0 || theme.WorkshopOwnerSteamId != currentSteamId)) throw new InvalidDataException("这是从 Steam 创意工坊下载的只读鼠标指针。");

        var baseName = string.Concat(theme.Name.Select(c => Path.GetInvalidFileNameChars().Contains(c) ? '_' : c)) + " 副本";
        var name = baseName;
        var index = 2;
        var existing = ListThemes().Select(t => t.Name).ToHashSet(StringComparer.OrdinalIgnoreCase);
        while (existing.Contains(name)) name = $"{baseName} {index++}";
        var directory = theme.IsReadOnly ? LibraryDirectory : Path.GetDirectoryName(theme.StoragePath)!;
        var destination = theme.StorageKind == ThemeStorageKind.Poi
            ? Path.Combine(directory, name + ".poi")
            : Path.Combine(directory, name);
        if (File.Exists(destination) || Directory.Exists(destination)) throw new InvalidDataException("目标已存在。");

        if (theme.StorageKind == ThemeStorageKind.Poi)
        {
            File.Copy(theme.StoragePath, destination);
            PoiArchive.RewriteProjectMetadata(destination, m =>
            {
                m.Name = name;
                m.Workshop = null;
                m.Extra?.Remove("workshop");
            });
            return ReadPoi(destination) ?? throw new InvalidDataException("复制后无法读取这个鼠标指针。");
        }

        CopyDirectory(theme.StoragePath, destination);
        try
        {
            var project = PoiV2Store.ReadProject(destination);
            project.Name = name;
            project.Workshop = null;
            project.Extra?.Remove("workshop");
            PoiV2Store.WriteProject(destination, project);
            return ReadFolder(destination) ?? throw new InvalidDataException("复制后无法读取这个鼠标指针。");
        }
        catch
        {
            try { Directory.Delete(destination, recursive: true); } catch { }
            throw;
        }
    }

    public static void DetachWorkshopItem(ThemeSummary theme, ulong id)
    {
        if (theme.IsReadOnly || theme.WorkshopItemId != id) return;
        void Unlink(ThemeMetadata data)
        {
            if (data.Workshop?.PublishedFileId == id.ToString()) data.Workshop = null;
        }
        if (theme.StorageKind == ThemeStorageKind.Poi) PoiArchive.RewriteProjectMetadata(theme.StoragePath, Unlink);
        else
        {
            var data = PoiV2Store.ReadProject(theme.StoragePath);
            Unlink(data);
            PoiV2Store.WriteProject(theme.StoragePath, data);
        }
    }

    public void DeleteTheme(ThemeSummary theme)
    {
        if (theme.IsReadOnly) throw new InvalidDataException("这是从 Steam 创意工坊下载的只读鼠标指针。");

        if (theme.StorageKind == ThemeStorageKind.Poi)
        {
            if (File.Exists(theme.StoragePath)) File.Delete(theme.StoragePath);
        }
        else if (Directory.Exists(theme.StoragePath))
        {
            Directory.Delete(theme.StoragePath, recursive: true);
        }
    }

    private static void CopyDirectory(string source, string destination)
    {
        Directory.CreateDirectory(destination);
        foreach (var dir in Directory.EnumerateDirectories(source, "*", SearchOption.AllDirectories))
            Directory.CreateDirectory(Path.Combine(destination, Path.GetRelativePath(source, dir)));
        foreach (var file in Directory.EnumerateFiles(source, "*", SearchOption.AllDirectories))
            File.Copy(file, Path.Combine(destination, Path.GetRelativePath(source, file)), overwrite: false);
    }
}
