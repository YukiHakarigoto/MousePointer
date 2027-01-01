using System.IO.Compression;
using System.Text.Json;
using MousePointer.Core.Models;

namespace MousePointer.Core.Services;

/// <summary>Small zip helpers for editing root metadata without touching payload entries.</summary>
public static class PoiArchive
{
    public static void RewriteProjectMetadata(string poiPath, Action<ThemeMetadata> mutate)
    {
        var full = Path.Combine(Path.GetDirectoryName(Path.GetFullPath(poiPath))!,
            Path.GetFileNameWithoutExtension(poiPath) + ".rewrite-" + Guid.NewGuid().ToString("N") + ".poi");
        try
        {
            using (var input = ZipFile.OpenRead(poiPath))
            using (var output = ZipFile.Open(full, ZipArchiveMode.Create))
            {
                var sawMetadata = false;
                foreach (var entry in input.Entries)
                {
                    var target = output.CreateEntry(entry.FullName, CompressionLevel.NoCompression);
                    using var dst = target.Open();
                    if (entry.FullName == PoiV2.ProjectFileName)
                    {
                        sawMetadata = true;
                        ThemeMetadata metadata;
                        using (var src = entry.Open()) metadata = JsonSerializer.Deserialize<ThemeMetadata>(src, PoiV2Store.JsonOptions) ?? new ThemeMetadata();
                        mutate(metadata);
                        JsonSerializer.Serialize(dst, metadata, PoiV2Store.JsonOptions);
                    }
                    else
                    {
                        using var src = entry.Open();
                        src.CopyTo(dst);
                    }
                }
                if (!sawMetadata) throw new InvalidDataException("项目里缺少 MousePointer.json。");
            }
            File.Move(full, poiPath, overwrite: true);
        }
        finally
        {
            try { if (File.Exists(full)) File.Delete(full); } catch { }
        }
    }

    public static void ExtractToDirectory(string poiPath, string destination)
    {
        Directory.CreateDirectory(destination);
        var root = Path.GetFullPath(destination) + Path.DirectorySeparatorChar;
        using var archive = ZipFile.OpenRead(poiPath);
        foreach (var entry in archive.Entries)
        {
            if (string.IsNullOrEmpty(entry.Name)) continue;
            var full = Path.GetFullPath(Path.Combine(destination, entry.FullName));
            if (!full.StartsWith(root, StringComparison.OrdinalIgnoreCase)) continue;
            Directory.CreateDirectory(Path.GetDirectoryName(full)!);
            entry.ExtractToFile(full, overwrite: true);
        }
    }

    /// <summary>Writes a complete v2 project folder as a store zip and atomically moves it to destination.</summary>
    public static void CreateFromDirectory(string folder, string destination)
    {
        var temp = destination + ".tmp-" + Guid.NewGuid().ToString("N");
        try
        {
            using (var zip = ZipFile.Open(temp, ZipArchiveMode.Create))
            {
                foreach (var file in Directory.EnumerateFiles(folder, "*", SearchOption.AllDirectories))
                {
                    var relative = Path.GetRelativePath(folder, file).Replace('\\', '/');
                    var entry = zip.CreateEntry(relative, CompressionLevel.NoCompression);
                    using var input = File.OpenRead(file);
                    using var output = entry.Open();
                    input.CopyTo(output);
                }
            }
            Directory.CreateDirectory(Path.GetDirectoryName(destination)!);
            File.Move(temp, destination, overwrite: true);
        }
        finally
        {
            try { if (File.Exists(temp)) File.Delete(temp); } catch { }
        }
    }
}
