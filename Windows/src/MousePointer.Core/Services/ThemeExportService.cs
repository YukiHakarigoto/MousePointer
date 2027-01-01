using System.IO.Compression;
using MousePointer.Core.Linux;
using MousePointer.Core.Models;
using MousePointer.Core.Windows;

namespace MousePointer.Core.Services;

/// <summary>Exports a library theme to a destination folder chosen by the user.</summary>
public static class ThemeExportService
{
    public static string ExportPoi(ThemeSummary theme, string destinationDirectory)
    {
        using var prepared = ThemeEditorSession.PrepareMissingExports(theme);
        theme = prepared?.WorkingCopy ?? theme;
        Directory.CreateDirectory(destinationDirectory);
        var destination = UniqueFile(destinationDirectory, WindowsCursorThemeExporter.SanitizeFileComponent(theme.Name), ".poi");
        if (theme.StorageKind == ThemeStorageKind.Folder)
        {
            var temp = destination + ".tmp-" + Guid.NewGuid().ToString("N");
            try
            {
                using (var archive = ZipFile.Open(temp, ZipArchiveMode.Create))
                {
                    foreach (var file in Directory.EnumerateFiles(theme.StoragePath, "*", SearchOption.AllDirectories))
                    {
                        var relative = Path.GetRelativePath(theme.StoragePath, file).Replace('\\', '/');
                        if (relative.StartsWith("original/", StringComparison.OrdinalIgnoreCase)) continue;
                        var entry = archive.CreateEntry(relative, CompressionLevel.NoCompression);
                        using var input = File.OpenRead(file);
                        using var output = entry.Open();
                        input.CopyTo(output);
                    }
                }
                File.Move(temp, destination, overwrite: false);
            }
            finally { try { if (File.Exists(temp)) File.Delete(temp); } catch { } }
            return destination;
        }

        var tempPoi = destination + ".tmp-" + Guid.NewGuid().ToString("N");
        try
        {
            using (var input = ZipFile.OpenRead(theme.StoragePath))
            using (var output = ZipFile.Open(tempPoi, ZipArchiveMode.Create))
            {
                foreach (var entry in input.Entries)
                {
                    if (entry.FullName.Equals("original/", StringComparison.OrdinalIgnoreCase) ||
                        entry.FullName.StartsWith("original/", StringComparison.OrdinalIgnoreCase)) continue;
                    var dst = output.CreateEntry(entry.FullName, CompressionLevel.NoCompression);
                    using var src = entry.Open();
                    using var target = dst.Open();
                    src.CopyTo(target);
                }
            }
            File.Move(tempPoi, destination, overwrite: false);
            return destination;
        }
        finally { try { if (File.Exists(tempPoi)) File.Delete(tempPoi); } catch { } }
    }

    public static string ExportWindowsFolder(ThemeSummary theme, string destinationDirectory)
    {
        Directory.CreateDirectory(destinationDirectory);
        var destination = UniqueDirectory(destinationDirectory, WindowsCursorThemeExporter.SanitizeFileComponent(theme.Name));
        Directory.CreateDirectory(destination);
        try
        {
            // Rebuild from full-resolution frames, leaving the compact Windows/ payload untouched.
            if (theme.SchemaVersion == PoiV2.SchemaVersion && theme.StateCount > 0)
            {
                using var session = ThemeEditorSession.Open(theme);
                var states = PoiV2Store.ReadAllStates(session.WorkingDirectory);
                try
                {
                    if (states.Count == 0 || states.Count != PoiV2Store.StateMetadataFiles(session.WorkingDirectory).Count)
                        throw new InvalidDataException("无法读取状态");
                    WindowsCursorThemeExporter.WriteFiles(destination, states, session.Metadata.Name ?? theme.Name,
                        WindowsCursorThemeExporter.StandaloneSizes);
                }
                finally { foreach (var state in states) foreach (var frame in state.Frames) frame.Dispose(); }
            }
            else if (theme.StorageKind == ThemeStorageKind.Folder)
            {
                var windows = Path.Combine(theme.StoragePath, PoiV2.WindowsDirectoryName);
                if (!Directory.Exists(windows)) throw new InvalidDataException("这个主题没有可导出的 Windows 派生文件。");
                foreach (var file in Directory.EnumerateFiles(windows, "*", SearchOption.TopDirectoryOnly))
                    File.Copy(file, Path.Combine(destination, Path.GetFileName(file)), overwrite: true);
            }
            else
            {
                using var archive = ZipFile.OpenRead(theme.StoragePath);
                var count = 0;
                foreach (var entry in archive.Entries)
                {
                    if (!entry.FullName.StartsWith("Windows/", StringComparison.Ordinal) || string.IsNullOrEmpty(entry.Name)) continue;
                    entry.ExtractToFile(Path.Combine(destination, entry.Name), overwrite: true);
                    count++;
                }
                if (count == 0) throw new InvalidDataException("这个主题没有可导出的 Windows 派生文件。");
            }
            return destination;
        }
        catch
        {
            try { Directory.Delete(destination, recursive: true); } catch { }
            throw;
        }
    }


    /// <summary>Builds Linux/ from MousePointer/ and returns a zip containing the Linux/ folder.</summary>
    public static string ExportLinuxZip(ThemeSummary theme, string destinationDirectory)
    {
        Directory.CreateDirectory(destinationDirectory);
        var destination = UniqueFile(destinationDirectory, WindowsCursorThemeExporter.SanitizeFileComponent(theme.Name) + " Linux", ".zip");
        var work = Path.Combine(Path.GetTempPath(), "MousePointerLinuxExport-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(work);
        try
        {
            if (theme.StorageKind == ThemeStorageKind.Poi) PoiArchive.ExtractToDirectory(theme.StoragePath, work);
            else
            {
                foreach (var file in Directory.EnumerateFiles(theme.StoragePath, "*", SearchOption.AllDirectories))
                {
                    var relative = Path.GetRelativePath(theme.StoragePath, file);
                    var dest = Path.Combine(work, relative);
                    Directory.CreateDirectory(Path.GetDirectoryName(dest)!);
                    File.Copy(file, dest, overwrite: true);
                }
            }
            var metadata = PoiV2Store.ReadProject(work);
            var themeName = metadata.Name ?? theme.Name;
            var states = PoiV2Store.ReadAllStates(work);
            try { LinuxCursorExporter.Export(work, states, themeName); }
            finally { foreach (var s in states) foreach (var f in s.Frames) f.Dispose(); }
            var tempZip = destination + ".tmp-" + Guid.NewGuid().ToString("N");
            try
            {
                using (var archive = ZipFile.Open(tempZip, ZipArchiveMode.Create))
                {
                    var linux = Path.Combine(work, "Linux");
                    foreach (var file in Directory.EnumerateFiles(linux, "*", SearchOption.AllDirectories))
                    {
                        var relative = "Linux/" + Path.GetRelativePath(linux, file).Replace('\\', '/');
                        var entry = archive.CreateEntry(relative, CompressionLevel.Optimal);
                        using var input = File.OpenRead(file);
                        using var output = entry.Open();
                        input.CopyTo(output);
                    }
                }
                File.Move(tempZip, destination, overwrite: false);
            }
            finally { try { if (File.Exists(tempZip)) File.Delete(tempZip); } catch { } }
            return destination;
        }
        finally { try { if (Directory.Exists(work)) Directory.Delete(work, recursive: true); } catch { } }
    }

    private static string UniqueFile(string directory, string stem, string extension)
    {
        var candidate = Path.Combine(directory, stem + extension);
        var i = 2;
        while (File.Exists(candidate) || Directory.Exists(candidate)) candidate = Path.Combine(directory, $"{stem} ({i++}){extension}");
        return candidate;
    }

    private static string UniqueDirectory(string directory, string stem)
    {
        var candidate = Path.Combine(directory, stem);
        var i = 2;
        while (File.Exists(candidate) || Directory.Exists(candidate)) candidate = Path.Combine(directory, $"{stem} ({i++})");
        return candidate;
    }
}
