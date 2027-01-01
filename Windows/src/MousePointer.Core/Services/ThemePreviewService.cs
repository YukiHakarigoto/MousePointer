using System.IO.Compression;
using MousePointer.Core.Models;

namespace MousePointer.Core.Services;

/// <summary>Loads a small PNG preview for a library card without extracting the whole project.</summary>
public static class ThemePreviewService
{
    private const int MaxPreviewBytes = 12_000_000;
    private static readonly string[] PreferredNames = ["Details.png", "Cover.png", "MousePointer/Normal.png"];

    public static byte[]? TryReadPreviewPng(ThemeSummary theme)
    {
        try
        {
            if (theme.StorageKind == ThemeStorageKind.Folder)
            {
                foreach (var relative in PreferredNames)
                {
                    var path = Path.Combine(theme.StoragePath, relative.Replace('/', Path.DirectorySeparatorChar));
                    if (File.Exists(path) && new FileInfo(path).Length <= MaxPreviewBytes) return File.ReadAllBytes(path);
                }
                var stateDir = Path.Combine(theme.StoragePath, "MousePointer");
                if (Directory.Exists(stateDir))
                {
                    var first = Directory.EnumerateFiles(stateDir, "*.png", SearchOption.TopDirectoryOnly)
                        .OrderBy(Path.GetFileName, StringComparer.Ordinal).FirstOrDefault();
                    if (first is not null && new FileInfo(first).Length <= MaxPreviewBytes) return File.ReadAllBytes(first);
                }
                return null;
            }

            using var archive = ZipFile.OpenRead(theme.StoragePath);
            foreach (var relative in PreferredNames)
            {
                var entry = archive.GetEntry(relative);
                if (entry is not null && entry.Length is > 0 and <= MaxPreviewBytes) return ReadAll(entry);
            }
            var firstEntry = archive.Entries
                .Where(e => e.FullName.StartsWith("MousePointer/", StringComparison.Ordinal) && e.FullName.EndsWith(".png", StringComparison.OrdinalIgnoreCase))
                .OrderBy(e => e.FullName, StringComparer.Ordinal).FirstOrDefault();
            return firstEntry is not null && firstEntry.Length <= MaxPreviewBytes ? ReadAll(firstEntry) : null;
        }
        catch (Exception ex) when (ex is IOException or InvalidDataException or UnauthorizedAccessException)
        {
            return null;
        }
    }

    private static byte[] ReadAll(ZipArchiveEntry entry)
    {
        using var stream = entry.Open();
        using var ms = new MemoryStream();
        stream.CopyTo(ms);
        return ms.ToArray();
    }
}
