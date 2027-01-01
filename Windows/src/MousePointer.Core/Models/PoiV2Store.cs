using System.Drawing;
using System.Drawing.Imaging;
using System.Security.Cryptography;
using System.Text;
using System.Text.Encodings.Web;
using System.Text.Json;
using System.Text.Json.Serialization;
using MousePointer.Core.Windows;

namespace MousePointer.Core.Models;

public sealed record PoiV2StateContent(PoiV2StateMetadata Metadata, List<Bitmap> Frames);

/// <summary>Reads and writes the authoritative MousePointer/ folder of a v2 project.</summary>
public static partial class PoiV2Store
{
    public static readonly JsonSerializerOptions JsonOptions = new()
    {
        PropertyNamingPolicy = JsonNamingPolicy.CamelCase,
        PropertyNameCaseInsensitive = true,
        ReadCommentHandling = JsonCommentHandling.Skip,
        AllowTrailingCommas = true,
        WriteIndented = true,
        Encoder = JavaScriptEncoder.UnsafeRelaxedJsonEscaping,
        Converters = { new JsonStringEnumConverter(JsonNamingPolicy.CamelCase) },
    };

    public static string DataDirectory(string folder) => Path.Combine(folder, PoiV2.DataDirectoryName);
    public static string StateMetadataPath(string folder, string state) => Path.Combine(DataDirectory(folder), state + ".json");
    public static string SpriteSheetPath(string folder, string file)
    {
        if (string.IsNullOrWhiteSpace(file) || file != Path.GetFileName(file) || file is "." or ".." || file.Contains(':'))
            throw new InvalidDataException("精灵图文件名无效。");
        return Path.Combine(DataDirectory(folder), file);
    }

    /// <summary>State JSON files, sorted by filename for deterministic hashing and UI order.</summary>
    public static IReadOnlyList<string> StateMetadataFiles(string folder)
    {
        var dir = DataDirectory(folder);
        if (!Directory.Exists(dir)) return [];
        return Directory.EnumerateFiles(dir, "*.json", SearchOption.TopDirectoryOnly)
            .OrderBy(Path.GetFileName, StringComparer.Ordinal)
            .ToList();
    }

    public static PoiV2StateMetadata ReadStateMetadataFile(string path)
    {
        using var stream = File.OpenRead(path);
        return JsonSerializer.Deserialize<PoiV2StateMetadata>(stream, JsonOptions)
               ?? throw new InvalidDataException($"状态元数据无效：{Path.GetFileName(path)}");
    }

    public static PoiV2StateMetadata? TryReadStateMetadata(string folder, string state)
    {
        var path = StateMetadataPath(folder, state);
        if (!File.Exists(path)) return null;
        try { return ReadStateMetadataFile(path); }
        catch (Exception ex) when (ex is IOException or JsonException or InvalidDataException) { return null; }
    }

    /// <summary>Returns all readable states in display order (canonical states first, then alternates).</summary>
    public static IReadOnlyList<PoiV2StateContent> ReadAllStates(string folder, IReadOnlySet<string>? required = null)
    {
        var list = new List<PoiV2StateContent>();
        foreach (var file in StateMetadataFiles(folder))
        {
            try
            {
                var meta = ReadStateMetadataFile(file);
                if (required == null || required.Contains(meta.State))
                    list.Add(new PoiV2StateContent(meta, ReadStateFrames(folder, meta)));
            }
            catch (Exception ex) when (ex is IOException or JsonException or InvalidDataException or ArgumentException)
            {
                // A broken state must not hide the rest of the project.
            }
        }
        return list.OrderBy(s => StateSortIndex(s.Metadata.State)).ThenBy(s => s.Metadata.State, StringComparer.Ordinal).ToList();
    }

    private static int StateSortIndex(string state)
    {
        var normalized = WindowsCursorMapping.Normalize(state);
        for (var i = 0; i < WindowsCursorMapping.Roles.Count; i++)
        {
            var role = WindowsCursorMapping.Roles[i];
            if (WindowsCursorMapping.Normalize(role.StateId) == normalized) return i;
        }
        return 100;
    }

    public static List<Bitmap> ReadStateFrames(string folder, PoiV2StateMetadata metadata)
    {
        var frames = new List<Bitmap>();
        try
        {
            foreach (var sheet in metadata.SpriteSheets)
            {
                var path = SpriteSheetPath(folder, sheet.File);
                if (!File.Exists(path)) throw new InvalidDataException($"缺少精灵图：{sheet.File}");
                using var source = new Bitmap(path);
                frames.AddRange(SliceFrames(source, sheet, metadata.FrameWidth, metadata.FrameHeight));
            }
            if (frames.Count > metadata.FrameCount) frames.RemoveRange(metadata.FrameCount, frames.Count - metadata.FrameCount);
            if (frames.Count == 0) throw new InvalidDataException("这个鼠标指针状态没有可读取的帧。");
            return frames;
        }
        catch
        {
            foreach (var f in frames) f.Dispose();
            throw;
        }
    }

    private static IEnumerable<Bitmap> SliceFrames(Bitmap source, PoiV2SpriteSheet sheet, int frameWidth, int frameHeight)
    {
        if (frameWidth <= 0 || frameHeight <= 0) throw new InvalidDataException("鼠标指针帧尺寸无效。");
        if (sheet.Layout == PoiV2Layout.Vertical)
        {
            var count = Math.Max(sheet.Rows, 1);
            for (var i = 0; i < count && (i + 1) * frameHeight <= source.Height; i++)
                yield return source.Clone(new Rectangle(0, i * frameHeight, frameWidth, frameHeight), PixelFormat.Format32bppArgb);
        }
        else
        {
            var count = Math.Max(sheet.Columns, 1);
            for (var i = 0; i < count && (i + 1) * frameWidth <= source.Width; i++)
                yield return source.Clone(new Rectangle(i * frameWidth, 0, frameWidth, frameHeight), PixelFormat.Format32bppArgb);
        }
    }

    /// <summary>
    /// Writes a state's frames as vertical PNG sprite sheets and updates state JSON.
    /// The caller owns/disposes the frames; this method does not mutate them.
    /// </summary>
    public static PoiV2StateMetadata WriteState(
        string folder,
        string state,
        IReadOnlyList<Bitmap> frames,
        IReadOnlyList<double>? frameDelaysMs = null,
        int hotspotX = 0,
        int hotspotY = 0,
        PoiV2Source? source = null,
        double fallbackDurationMs = 100.0)
    {
        if (frames.Count == 0) throw new InvalidDataException("没有可保存的帧。");
        var width = frames[0].Width;
        var height = frames[0].Height;
        if (width <= 0 || height <= 0) throw new InvalidDataException("鼠标指针帧尺寸无效。");
        if (frames.Any(f => f.Width != width || f.Height != height)) throw new InvalidDataException("同一个状态里的帧尺寸不一致。");

        var dataDir = DataDirectory(folder);
        Directory.CreateDirectory(dataDir);
        var existingMetadata = TryReadStateMetadata(folder, state);
        RemoveSpriteSheets(folder, state, existingMetadata);

        var ranges = PlannedSheetRanges(frames.Count, width, height);
        var sheets = new List<PoiV2SpriteSheet>();
        for (var i = 0; i < ranges.Count; i++)
        {
            var range = ranges[i];
            var sheetFrames = frames.Skip(range.Start).Take(range.End - range.Start).ToList();
            using var sheet = MakeVerticalSheet(sheetFrames);
            var fileName = ranges.Count == 1 ? state + ".png" : $"{state}-{i + 1}.png";
            sheet.Save(SpriteSheetPath(folder, fileName), ImageFormat.Png);
            sheets.Add(new PoiV2SpriteSheet { File = fileName, Layout = PoiV2Layout.Vertical, Rows = sheetFrames.Count, Columns = 1 });
        }

        var normalizedDelays = NormalizeDelays(frameDelaysMs, frames.Count, fallbackDurationMs);
        var metadata = new PoiV2StateMetadata
        {
            SchemaVersion = PoiV2.SchemaVersion,
            State = state,
            SpriteSheets = sheets,
            Canvas = new PoiV2Size { Width = width, Height = height },
            FrameWidth = width,
            FrameHeight = height,
            FrameCount = frames.Count,
            FrameDelaysMs = normalizedDelays,
            Hotspot = new PoiV2Point { X = hotspotX, Y = hotspotY },
            Source = source ?? existingMetadata?.Source,
        };
        File.WriteAllText(StateMetadataPath(folder, state), JsonSerializer.Serialize(metadata, JsonOptions));
        return metadata;
    }

    public static void RemoveState(string folder, string state)
    {
        var meta = TryReadStateMetadata(folder, state);
        RemoveSpriteSheets(folder, state, meta);
        var path = StateMetadataPath(folder, state);
        try { if (File.Exists(path)) File.Delete(path); } catch { }
    }

    private static void RemoveSpriteSheets(string folder, string state, PoiV2StateMetadata? metadata)
    {
        var dir = DataDirectory(folder);
        if (metadata is not null)
        {
            foreach (var sheet in metadata.SpriteSheets)
            {
                // Only allow plain child file names; never follow a path out of MousePointer/.
                if (sheet.File != Path.GetFileName(sheet.File)) continue;
                try { var path = Path.Combine(dir, sheet.File); if (File.Exists(path)) File.Delete(path); } catch { }
            }
            return;
        }
        if (!Directory.Exists(dir)) return;
        foreach (var path in Directory.EnumerateFiles(dir, "*.png", SearchOption.TopDirectoryOnly))
        {
            var stem = Path.GetFileNameWithoutExtension(path);
            if (stem == state || stem.StartsWith(state + "-", StringComparison.Ordinal))
                try { File.Delete(path); } catch { }
        }
    }

    public static Bitmap MakeVerticalSheet(IReadOnlyList<Bitmap> frames)
    {
        if (frames.Count == 0) throw new InvalidDataException("没有可保存的帧。");
        var width = frames[0].Width;
        var height = frames[0].Height;
        if (frames.Any(f => f.Width != width || f.Height != height)) throw new InvalidDataException("同一个状态里的帧尺寸不一致。");
        var sheet = new Bitmap(width, height * frames.Count, PixelFormat.Format32bppArgb);
        try
        {
            using var g = Graphics.FromImage(sheet);
            g.CompositingMode = System.Drawing.Drawing2D.CompositingMode.SourceCopy;
            g.InterpolationMode = System.Drawing.Drawing2D.InterpolationMode.NearestNeighbor;
            g.PixelOffsetMode = System.Drawing.Drawing2D.PixelOffsetMode.Half;
            for (var i = 0; i < frames.Count; i++)
                g.DrawImage(frames[i], new Rectangle(0, i * height, width, height),
                    0, 0, width, height, GraphicsUnit.Pixel);
            return sheet;
        }
        catch { sheet.Dispose(); throw; }
    }

    public static List<double> NormalizeDelays(IReadOnlyList<double>? delays, int count, double fallbackDurationMs = 100.0)
    {
        if (count <= 0) return [];
        if (delays is not null && delays.Count == count)
            return delays.Select(d => Math.Max(d, 1.0)).ToList();
        var fallback = fallbackDurationMs > 0 ? fallbackDurationMs : 100.0;
        return Enumerable.Repeat(Math.Max(fallback, 1.0), count).ToList();
    }

    /// <summary>Port of the macOS sheet splitting rule (frame count vs sheet side/pixel limits).</summary>
    public static IReadOnlyList<(int Start, int End)> PlannedSheetRanges(
        int frameCount, int frameWidth, int frameHeight,
        int maxSide = PoiV2.MaxSheetSide, long maxPixels = PoiV2.MaxSheetPixels)
    {
        if (frameCount <= 0 || frameWidth <= 0 || frameHeight <= 0) return [];
        long singlePixels = (long)frameWidth * frameHeight * frameCount;
        long singleHeight = (long)frameHeight * frameCount;
        if (singlePixels <= maxPixels && singleHeight <= maxSide && frameWidth <= maxSide)
            return [(0, frameCount)];
        var byHeight = (singleHeight + maxSide - 1) / maxSide;
        var byPixels = (singlePixels + maxPixels - 1) / maxPixels;
        var sheetCount = Math.Max(2, Math.Max(byHeight, byPixels));
        var perSheet = (frameCount + sheetCount - 1) / sheetCount;
        var ranges = new List<(int, int)>();
        for (var start = 0; start < frameCount; start += (int)perSheet)
            ranges.Add((start, Math.Min(start + (int)perSheet, frameCount)));
        return ranges;
    }

    /// <summary>SHA-256 of state JSON files and their sprite sheets, ported from PoiV2Store.sourceHash.</summary>
    public static string SourceHash(string folder)
    {
        using var hash = IncrementalHash.CreateHash(HashAlgorithmName.SHA256);
        foreach (var file in StateMetadataFiles(folder))
        {
            var json = File.ReadAllBytes(file);
            hash.AppendData(Encoding.UTF8.GetBytes(Path.GetFileName(file)));
            hash.AppendData(json);
            try
            {
                var meta = ReadStateMetadataFile(file);
                foreach (var sheet in meta.SpriteSheets)
                {
                    if (sheet.File != Path.GetFileName(sheet.File)) continue;
                    var sheetPath = SpriteSheetPath(folder, sheet.File);
                    hash.AppendData(Encoding.UTF8.GetBytes(sheet.File));
                    hash.AppendData(File.Exists(sheetPath) ? File.ReadAllBytes(sheetPath) : []);
                }
            }
            catch (Exception ex) when (ex is IOException or JsonException or InvalidDataException) { }
        }
        return Convert.ToHexString(hash.GetHashAndReset()).ToLowerInvariant();
    }

    public static ThemeMetadata ReadProject(string folder)
    {
        var path = Path.Combine(folder, PoiV2.ProjectFileName);
        using var stream = File.OpenRead(path);
        return JsonSerializer.Deserialize<ThemeMetadata>(stream, JsonOptions)
               ?? throw new InvalidDataException("MousePointer.json 无效。");
    }

    public static void WriteProject(string folder, ThemeMetadata project)
    {
        Directory.CreateDirectory(folder);
        File.WriteAllText(Path.Combine(folder, PoiV2.ProjectFileName), JsonSerializer.Serialize(project, JsonOptions));
    }
}
