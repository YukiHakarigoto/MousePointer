using System.Drawing;
using System.IO.Compression;
using System.Text.Json;
using MousePointer.Core.Models;
using MousePointer.Core.Windows;
using MousePointer.Core.Linux;

namespace MousePointer.Core.Services;

public sealed record ThemeImportResult(ThemeSummary Theme, int StateCount, int SkippedFiles);

/// <summary>Creates v2 .poi projects from mouse pointer files, zip archives, or existing .poi files.</summary>
public sealed class CursorThemeImportService
{
    private readonly string _libraryDirectory;

    public CursorThemeImportService(string libraryDirectory) => _libraryDirectory = Path.GetFullPath(libraryDirectory);
    public static CursorThemeImportService CreateDefault() => new(AppPaths.LibraryDirectory);

    public ThemeImportResult ImportAny(string path, string? themeName = null)
    {
        var full = Path.GetFullPath(path);
        if (Directory.Exists(full))
            return ImportCursorFiles(Directory.GetFiles(full), themeName ?? new DirectoryInfo(full).Name, backup: full);
        if (!File.Exists(full)) throw new FileNotFoundException("找不到要导入的文件。", full);
        var ext = Path.GetExtension(full).ToLowerInvariant();
        if (ext == ".inf")
        {
            var folder = Path.GetDirectoryName(full)!;
            return ImportCursorFiles(Directory.GetFiles(folder), themeName ?? new DirectoryInfo(folder).Name, full, folder);
        }
        if (ext == ".poi")
        {
            var summary = new CursorLibraryService(_libraryDirectory).ImportTheme(full);
            return new ThemeImportResult(summary, summary.StateCount, 0);
        }
        if (ext == ".zip")
            return ImportZip(full, themeName);
        if (ext is ".cur" or ".ani")
            return ImportCursorFiles([full], themeName);
        throw new InvalidDataException("请选择 .poi、.zip、.inf、.cur 或 .ani 文件。");
    }

    public ThemeImportResult ImportCursorFiles(IReadOnlyList<string> sourceFiles, string? themeName = null, string? selectedInf = null, string? backup = null)
    {
        var candidates = sourceFiles.Where(f => Path.GetExtension(f).ToLowerInvariant() is ".cur" or ".ani").ToList();
        if (candidates.Count == 0) throw new InvalidDataException("没有找到 .cur 或 .ani 鼠标指针文件。");

        var chosen = new Dictionary<string, (string Path, ParsedCursor Parsed, string SourceName)>(StringComparer.OrdinalIgnoreCase);
        var manifests = sourceFiles.Where(f => Path.GetExtension(f).Equals(".inf", StringComparison.OrdinalIgnoreCase))
            .GroupBy(f => Path.GetDirectoryName(f) ?? "", StringComparer.OrdinalIgnoreCase)
            .ToDictionary(g => g.Key, g => g.OrderByDescending(f => Path.GetFileName(f).Equals("install.inf", StringComparison.OrdinalIgnoreCase))
                .ThenBy(Path.GetFileName, StringComparer.Ordinal).First(), StringComparer.OrdinalIgnoreCase);
        if (selectedInf != null) manifests[Path.GetDirectoryName(selectedInf) ?? ""] = selectedInf;
        var assignments = manifests.ToDictionary(pair => pair.Key, pair => CursorInf.Read(pair.Value, includeExtensions: true),
            StringComparer.OrdinalIgnoreCase);

        // 先确定每个状态的主文件，再为其余文件分配备选名称。
        (string File, string State, int Priority) Resolve(string file)
        {
            var stem = Path.GetFileNameWithoutExtension(file).Trim();
            var mapping = assignments.GetValueOrDefault(Path.GetDirectoryName(file) ?? "");
            var specified = mapping?.GetValueOrDefault(CursorInf.Key(Path.GetFileName(file)))
                ?? mapping?.GetValueOrDefault(CursorInf.Key(stem));
            if (specified != null) return (file, specified, 0);
            var match = WindowsCursorMapping.MatchFileStem(stem);
            return (file, match.State ?? stem, match.IsExact ? 1 : 2);
        }

        var skipped = 0;
        foreach (var entry in candidates.Select(Resolve).OrderBy(e => e.Priority)
                     .ThenBy(e => Path.GetFileName(e.File), StringComparer.Ordinal).ThenBy(e => e.File, StringComparer.Ordinal))
        {
            var file = entry.File;
            var state = entry.State;
            if (!ThemeEditorSession.ValidStateName(state)) { skipped++; continue; }
            var baseState = state;
            for (var n = 2; chosen.ContainsKey(state); n++) state = $"{baseState} {n}";
            try
            {
                var parsed = CursorBinaryParser.ParseFile(file);
                chosen[state] = (file, parsed, Path.GetFileName(file));
            }
            catch (Exception ex) when (ex is IOException or InvalidDataException or CursorParseException or ArgumentException)
            {
                skipped++;
            }
        }
        if (chosen.Count == 0) throw new InvalidDataException("没有识别出可导入的鼠标指针状态。支持 Normal、Text、Busy 等 MousePointer 状态名称。");

        if (string.IsNullOrWhiteSpace(themeName))
        {
            var firstDir = Path.GetDirectoryName(candidates[0]);
            var folderName = firstDir is null ? null : new DirectoryInfo(firstDir).Name;
            themeName = !string.IsNullOrWhiteSpace(folderName) && !folderName.StartsWith("MousePointerImport-", StringComparison.Ordinal)
                ? folderName
                : Path.GetFileNameWithoutExtension(candidates[0]);
        }
        themeName = themeName!.Trim();
        if (themeName.Length == 0) themeName = "Imported Theme";

        var staging = Path.Combine(Path.GetTempPath(), "MousePointerImport-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(staging);
        var contents = new List<PoiV2StateContent>();
        try
        {
            var orderedStates = chosen.Keys
                .OrderBy(StateSortIndex)
                .ThenBy(s => s, StringComparer.Ordinal).ToList();
            var originalDir = Path.Combine(staging, "original");
            Directory.CreateDirectory(originalDir);
            if (backup != null)
            {
                var archiveName = Directory.Exists(backup) ? new DirectoryInfo(backup).Name + ".zip" : Path.GetFileName(backup);
                var archivePath = Path.Combine(originalDir, archiveName);
                if (Directory.Exists(backup))
                {
                    // Keep replacement variants in the backup, not among the active states.
                    using var zip = ZipFile.Open(archivePath, ZipArchiveMode.Create);
                    var options = new EnumerationOptions { RecurseSubdirectories = true, AttributesToSkip = FileAttributes.ReparsePoint };
                    var backupFiles = selectedInf == null ? Directory.EnumerateFiles(backup, "*", options) : candidates.Append(selectedInf);
                    foreach (var file in backupFiles)
                    {
                        if (file.StartsWith(staging + Path.DirectorySeparatorChar, StringComparison.OrdinalIgnoreCase)) continue;
                        zip.CreateEntryFromFile(file, Path.GetRelativePath(backup, file).Replace('\\', '/'));
                    }
                }
                else File.Copy(backup, archivePath);
            }
            foreach (var state in orderedStates)
            {
                var item = chosen[state];
                var originalName = WindowsCursorThemeExporter.SanitizeFileComponent(item.SourceName);
                if (string.IsNullOrEmpty(originalName)) originalName = item.SourceName;
                var originalPath = Path.Combine(originalDir, originalName);
                if (File.Exists(originalPath)) originalPath = Path.Combine(originalDir, Guid.NewGuid().ToString("N") + "_" + originalName);
                if (backup == null) File.Copy(item.Path, originalPath, overwrite: false);

                var delays = item.Parsed.FrameDelaysMs ?? Enumerable.Repeat(item.Parsed.FrameDurationMs > 0 ? item.Parsed.FrameDurationMs : 100.0, item.Parsed.Frames.Count).ToList();
                var meta = PoiV2Store.WriteState(staging, state, item.Parsed.Frames, delays,
                    item.Parsed.HotspotX, item.Parsed.HotspotY,
                    new PoiV2Source { File = Path.GetFileName(originalPath), Format = item.Parsed.FileType });
                contents.Add(new PoiV2StateContent(meta, item.Parsed.Frames));
            }

            WindowsCursorThemeExporter.Export(staging, contents, themeName);
            LinuxCursorExporter.Export(staging, contents, themeName);
            var now = DateTimeOffset.UtcNow.ToString("o");
            var root = new ThemeMetadata
            {
                SchemaVersion = PoiV2.SchemaVersion,
                Name = themeName,
                Author = "",
                Description = "",
                Version = "1.0",
                Tags = [],
                Category = "cursor",
                License = "allRightsReserved",
                AuthorUrl = "",
                ProjectUrl = "",
                States = orderedStates,
                AlternativeStates = orderedStates.Where(s => !WindowsCursorMapping.IsKnownState(s)).ToList(),
                Derived = new PoiV2Derived
                {
                    SourceHash = PoiV2Store.DerivationFingerprint(staging),
                    FingerprintVersion = PoiV2.DerivationSpecVersion,
                    ConverterVersion = PoiV2.ConverterVersion,
                    GeneratedAt = now,
                    Windows = new PoiV2DerivedTarget { Sizes = [32, 48, 64], GeneratedAt = now },
                    Linux = new PoiV2DerivedTarget { Sizes = [24], GeneratedAt = now },
                },
            };
            PoiV2Store.WriteProject(staging, root);

            Directory.CreateDirectory(_libraryDirectory);
            var destination = UniqueDestination(WindowsCursorThemeExporter.SanitizeFileComponent(themeName));
            PoiArchive.CreateFromDirectory(staging, destination);
            var summary = CursorLibraryService.ReadPoi(destination) ?? throw new InvalidDataException("导入后的 .poi 无法读取。");
            return new ThemeImportResult(summary, chosen.Count, skipped);
        }
        catch
        {
            try { if (Directory.Exists(staging)) Directory.Delete(staging, recursive: true); } catch { }
            throw;
        }
        finally
        {
            foreach (var item in chosen.Values) item.Parsed.Frames.Distinct().ToList().ForEach(f => f.Dispose());
            try { if (Directory.Exists(staging)) Directory.Delete(staging, recursive: true); } catch { }
        }
    }

    public ThemeImportResult ImportZip(string zipPath, string? themeName = null)
    {
        var temp = Path.Combine(Path.GetTempPath(), "MousePointerZip-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(temp);
        try
        {
            using var archive = ZipFile.OpenRead(zipPath);
            var root = Path.GetFullPath(temp) + Path.DirectorySeparatorChar;
            foreach (var entry in archive.Entries)
            {
                if (Path.GetExtension(entry.Name).ToLowerInvariant() is not (".ani" or ".cur" or ".inf")) continue;
                var destination = Path.GetFullPath(Path.Combine(temp, entry.FullName));
                if (!destination.StartsWith(root, StringComparison.OrdinalIgnoreCase)) continue; // zip-slip guard
                Directory.CreateDirectory(Path.GetDirectoryName(destination)!);
                entry.ExtractToFile(destination, overwrite: true);
            }
            var payload = temp;
            while (!Directory.EnumerateFiles(payload).Any() && Directory.GetDirectories(payload) is [var only])
                payload = only;
            return ImportCursorFiles(Directory.GetFiles(payload), themeName ?? Path.GetFileNameWithoutExtension(zipPath), backup: zipPath);
        }
        finally
        {
            try { if (Directory.Exists(temp)) Directory.Delete(temp, recursive: true); } catch { }
        }
    }

    private static int StateSortIndex(string state)
    {
        for (var i = 0; i < WindowsCursorMapping.Roles.Count; i++)
            if (WindowsCursorMapping.Roles[i].StateId == state) return i;
        return 100;
    }

    private string UniqueDestination(string stem)
    {
        var candidate = Path.Combine(_libraryDirectory, stem + ".poi");
        var i = 2;
        while (File.Exists(candidate) || Directory.Exists(candidate))
            candidate = Path.Combine(_libraryDirectory, $"{stem} ({i++}).poi");
        return candidate;
    }


}
