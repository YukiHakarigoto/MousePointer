using System.Drawing;
using System.IO.Compression;
using MousePointer.Core.Models;
using MousePointer.Core.Windows;

namespace MousePointer.Core.Services;

/// <summary>Creates blank v2 projects and reusable parsed-image results for the editor.</summary>
public static class CursorThemeBuilder
{
    public static ThemeSummary CreateBlankTheme(string libraryDirectory, string name, string author = "", string description = "")
    {
        var trimmed = name.Trim();
        if (trimmed.Length == 0) throw new InvalidDataException("请填写鼠标指针名称。");
        if (trimmed.Contains('/') || trimmed.Contains(':') || trimmed.Contains('\\') || trimmed.StartsWith('.') ||
            trimmed.IndexOfAny(Path.GetInvalidFileNameChars()) >= 0)
            throw new InvalidDataException("名称不能包含 / : 等字符。");
        Directory.CreateDirectory(libraryDirectory);
        var existing = new CursorLibraryService(libraryDirectory).ListThemes();
        if (existing.Any(t => string.Equals(t.Name, trimmed, StringComparison.OrdinalIgnoreCase)) ||
            File.Exists(Path.Combine(libraryDirectory, trimmed + ".poi")) ||
            Directory.Exists(Path.Combine(libraryDirectory, trimmed)))
            throw new InvalidDataException($"已经存在名为「{trimmed}」的鼠标指针，请换一个名称。");

        var staging = Path.Combine(Path.GetTempPath(), "MousePointerNew-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(staging);
        try
        {
            var metadata = new ThemeMetadata
            {
                SchemaVersion = PoiV2.SchemaVersion,
                Name = trimmed,
                Author = author.Trim(),
                Description = description.Trim(),
                Version = "1.0",
                Tags = [],
                Category = "cursor",
                License = "allRightsReserved",
                AuthorUrl = "",
                ProjectUrl = "",
                States = [],
            };
            PoiV2Store.WriteProject(staging, metadata);
            var destination = Path.Combine(libraryDirectory, trimmed + ".poi");
            PoiArchive.CreateFromDirectory(staging, destination);
            return CursorLibraryService.ReadPoi(destination) ?? throw new InvalidDataException("无法读取新建的鼠标指针。");
        }
        finally
        {
            try { if (Directory.Exists(staging)) Directory.Delete(staging, recursive: true); } catch { }
        }
    }
}

public sealed record LoadedFrameSet(List<Bitmap> Frames, int HotspotX, int HotspotY, List<double> DelaysMs, string Format)
{
    // ANI 自带逐帧时长。仅无时间信息的素材沿用已有动画的速度。
    public LoadedFrameSet WithFallbackTiming(IReadOnlyList<double> previous) =>
        Format == "ANI" || previous.Count <= 1 ? this
            : this with { DelaysMs = Enumerable.Repeat(previous.Average(), Frames.Count).ToList() };

    public LoadedFrameSet ForReplacement(PoiV2StateMetadata? previous)
    {
        if (previous is null) return this;
        var result = Frames.Count > 1 ? WithFallbackTiming(previous.FrameDelaysMs) : this;
        return Format == "IMAGE"
            ? result with { HotspotX = previous.Hotspot.X, HotspotY = previous.Hotspot.Y }
            : result;
    }
}

/// <summary>Loads PNG/JPEG/BMP/TIFF/GIF images and CUR/ANI files as editable frame sets.</summary>
public static class FrameImportService
{
    public static LoadedFrameSet Load(IReadOnlyList<string> files)
    {
        if (files.Count == 0) throw new InvalidDataException("没有选择图片。");
        var frames = new List<Bitmap>();
        var delays = new List<double>();
        var hotspotFrame = -1;
        var x = 0;
        var y = 0;
        double? firstTiming = null;
        try
        {
            foreach (var file in files)
            {
                if (Path.GetExtension(file).ToLowerInvariant() is ".cur" or ".ani")
                {
                    var parsed = CursorBinaryParser.ParseFile(file);
                    if (hotspotFrame < 0)
                    {
                        hotspotFrame = frames.Count;
                        x = parsed.HotspotX;
                        y = parsed.HotspotY;
                    }
                    frames.AddRange(parsed.Frames);
                    if (parsed.FrameDelaysMs is { Count: > 0 } timing)
                    {
                        firstTiming ??= timing.Average();
                        delays.AddRange(timing);
                    }
                    else delays.AddRange(Enumerable.Repeat(0.0, parsed.Frames.Count));
                }
                else
                {
                    using var image = Image.FromFile(file);
                    frames.Add(new Bitmap(image));
                    delays.Add(0);
                }
            }
            for (var i = 0; i < delays.Count; i++)
                if (delays[i] <= 0) delays[i] = firstTiming ?? 100;
            var format = firstTiming != null ? "ANI" : hotspotFrame >= 0 ? "CUR" : "IMAGE";
            return NormalizeSquare(frames, x, y, delays, format, Math.Max(0, hotspotFrame));
        }
        catch
        {
            foreach (var f in frames) f.Dispose();
            throw;
        }
    }

    /// <summary>Center frames on a transparent square canvas without resampling (new imports only).</summary>
    public static LoadedFrameSet NormalizeSquare(List<Bitmap> frames, int hotspotX, int hotspotY, List<double> delays, string format, int hotspotFrame = 0)
    {
        var maxW = frames.Max(f => f.Width);
        var maxH = frames.Max(f => f.Height);
        if (frames.All(f => f.Width == maxW && f.Height == maxH && f.Width == f.Height))
            return new LoadedFrameSet(frames, hotspotX, hotspotY, delays, format);
        var side = Math.Max(maxW, maxH);
        var output = new List<Bitmap>();
        try
        {
            for (var i = 0; i < frames.Count; i++)
            {
                var frame = frames[i];
                var square = new Bitmap(side, side, System.Drawing.Imaging.PixelFormat.Format32bppArgb);
                using (var g = Graphics.FromImage(square))
                {
                    g.Clear(Color.Transparent);
                    g.DrawImage(frame, new Rectangle((side - frame.Width) / 2, (side - frame.Height) / 2, frame.Width, frame.Height),
                        0, 0, frame.Width, frame.Height, GraphicsUnit.Pixel);
                }
                if (i == hotspotFrame) { hotspotX += (side - frame.Width) / 2; hotspotY += (side - frame.Height) / 2; }
                output.Add(square);
            }
            foreach (var f in frames) f.Dispose();
            return new LoadedFrameSet(output, hotspotX, hotspotY, delays, format);
        }
        catch
        {
            foreach (var f in output) f.Dispose();
            throw;
        }
    }
}
