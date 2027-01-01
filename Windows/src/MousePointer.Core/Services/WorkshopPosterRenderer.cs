using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using MousePointer.Core.Models;

namespace MousePointer.Core.Services;

/// <summary>macOS-style gallery previews: 4×4 poster (hero 3×3) and 3×6 state overview, opaque and transparent variants.</summary>
public static class WorkshopPosterRenderer
{
    public const int PosterPixelSize = 1024;
    public const int OverviewCellSize = 320;
    public const int OverviewRows = 3;
    public const int OverviewColumns = 6;
    private const double PosterMarginRatio = 0.02;
    private const double PosterGapRatio = 0.008;
    private static readonly string[] SmallStateOrder = ["Text", "Link", "Busy", "Precision", "Alternate", "Unavailable", "Move"];
    private static readonly string[] AdditionalNames =
    [
        "MousePointer-gallery-overview.png", "MousePointer-app-cover.png", "MousePointer-app-states.png",
    ];

    public static Color BackgroundColor(ThemePosterBackground settings) =>
        ToColor(Hsl(settings.Hue, settings.Saturation, settings.Lightness));

    public static byte[]? ReadCover(string root, string? file)
    {
        if (string.IsNullOrEmpty(file) || file != Path.GetFileName(file) ||
            !file.StartsWith("workshop-poster.", StringComparison.OrdinalIgnoreCase)) return null;
        var path = Path.Combine(root, file);
        return File.Exists(path) ? File.ReadAllBytes(path) : null;
    }

    public static (Bitmap Cover, Bitmap Overview, Color Background) Preview(
        IReadOnlyList<PoiV2StateContent> states, ThemePosterBackground background)
    {
        var palette = PaletteFor(states, background);
        var top = palette.Top;
        var bottom = palette.Bottom;
        var color = ToColor(new Rgb((top.R + bottom.R) / 2, (top.G + bottom.G) / 2, (top.B + bottom.B) / 2));
        return (MakePoster(states, palette, true), MakeOverview(states, palette, true), color);
    }

    public static (string Main, IReadOnlyList<string> Additional) Render(
        IReadOnlyList<PoiV2StateContent> states, string workDirectory, ThemePosterBackground? background, byte[]? customCover = null)
    {
        var usable = states.Where(s => s.Frames.Count > 0).ToList();
        if (usable.Count == 0) throw new InvalidDataException("无法生成预览图：没有可用状态。");
        Directory.CreateDirectory(workDirectory);
        var palette = PaletteFor(usable, background);
        var mainPath = Path.Combine(workDirectory, "preview.png");
        using var data = customCover == null ? null : new MemoryStream(customCover);
        using var poster = data == null ? MakePoster(usable, palette, opaque: true) : new Bitmap(data);
        poster.Save(mainPath, ImageFormat.Png);
        if (new FileInfo(mainPath).Length >= 1_000_000)
        {
            var jpegPath = Path.Combine(workDirectory, "preview.jpg");
            var codec = ImageCodecInfo.GetImageEncoders().First(c => c.FormatID == ImageFormat.Jpeg.Guid);
            using var enc = new EncoderParameters(1);
            enc.Param[0] = new EncoderParameter(System.Drawing.Imaging.Encoder.Quality, 88L);
            var scale = Math.Min(1, 1024.0 / Math.Max(poster.Width, poster.Height));
            do
            {
                using var smaller = new Bitmap(poster, Math.Max(1, (int)(poster.Width * scale)), Math.Max(1, (int)(poster.Height * scale)));
                smaller.Save(jpegPath, codec, enc);
                scale *= 0.75;
            } while (new FileInfo(jpegPath).Length >= 1_000_000);
            File.Delete(mainPath);
            mainPath = jpegPath;
        }
        var additional = new List<string>();
        using (var overview = MakeOverview(usable, palette, opaque: true))
        {
            var path = Path.Combine(workDirectory, AdditionalNames[0]); overview.Save(path, ImageFormat.Png); additional.Add(path);
        }
        using (var cover = MakePoster(usable, palette, opaque: false))
        {
            var path = Path.Combine(workDirectory, AdditionalNames[1]); cover.Save(path, ImageFormat.Png); additional.Add(path);
        }
        using (var appStates = MakeOverview(usable, palette, opaque: false))
        {
            var path = Path.Combine(workDirectory, AdditionalNames[2]); appStates.Save(path, ImageFormat.Png); additional.Add(path);
        }
        return (mainPath, additional);
    }

    private static Bitmap MakePoster(IReadOnlyList<PoiV2StateContent> states, Palette palette, bool opaque)
    {
        var bmp = new Bitmap(PosterPixelSize, PosterPixelSize, PixelFormat.Format32bppArgb);
        using var g = Graphics.FromImage(bmp);
        Prepare(g, palette, opaque, PosterPixelSize, PosterPixelSize);
        var side = (float)PosterPixelSize;
        var margin = side * (float)PosterMarginRatio;
        var gap = side * (float)PosterGapRatio;
        var cell = (side - margin * 2 - gap * 3) / 4f;
        var heroSize = cell * 3 + gap * 2;
        DrawThumb(g, states[0].Frames[0], new RectangleF(margin, margin, heroSize, heroSize), 0.10f);

        var small = new PoiV2StateContent?[SmallStateOrder.Length];
        for (var i = 0; i < SmallStateOrder.Length; i++)
            small[i] = states.FirstOrDefault(s => BaseStateName(s.Metadata.State) == SmallStateOrder[i] && s.Frames.Count > 0);
        var used = new HashSet<string>(StringComparer.Ordinal) { states[0].Metadata.State };
        foreach (var item in small) if (item is not null) used.Add(item.Metadata.State);
        var spare = states.Skip(1).Where(s => !used.Contains(s.Metadata.State) && s.Frames.Count > 0).ToList();
        var spareIndex = 0;
        for (var i = 0; i < small.Length; i++)
        {
            if (small[i] is null && spareIndex < spare.Count) small[i] = spare[spareIndex++];
        }
        var slot = 0;
        for (var row = 0; row < 4; row++)
        for (var col = 0; col < 4; col++)
        {
            if (row < 3 && col < 3) continue;
            var item = slot < small.Length ? small[slot] : null;
            slot++;
            if (item is null) continue;
            var box = new RectangleF(margin + col * (cell + gap), margin + row * (cell + gap), cell, cell);
            DrawThumb(g, item.Frames[0], box, 0.16f);
        }
        return bmp;
    }

    private static Bitmap MakeOverview(IReadOnlyList<PoiV2StateContent> states, Palette palette, bool opaque)
    {
        var width = OverviewColumns * OverviewCellSize;
        var height = OverviewRows * OverviewCellSize;
        var bmp = new Bitmap(width, height, PixelFormat.Format32bppArgb);
        using var g = Graphics.FromImage(bmp);
        Prepare(g, palette, opaque, width, height);
        var capacity = OverviewRows * OverviewColumns;
        for (var index = 0; index < Math.Min(states.Count, capacity); index++)
        {
            var item = states[index];
            if (item.Frames.Count == 0) continue;
            var col = index % OverviewColumns;
            var row = index / OverviewColumns;
            var rect = new RectangleF(col * OverviewCellSize, row * OverviewCellSize, OverviewCellSize, OverviewCellSize);
            DrawThumb(g, item.Frames[0], rect, 0.10f);
        }
        return bmp;
    }

    private static void Prepare(Graphics g, Palette palette, bool opaque, int width, int height)
    {
        g.Clear(opaque ? ToColor(palette.Top) : Color.Transparent);
        if (opaque)
        {
            using var brush = new LinearGradientBrush(new PointF(0, 0), new PointF(0, height), ToColor(palette.Top), ToColor(palette.Bottom));
            g.FillRectangle(brush, 0, 0, width, height);
        }
        g.SmoothingMode = SmoothingMode.None;
        g.InterpolationMode = InterpolationMode.NearestNeighbor;
        g.PixelOffsetMode = PixelOffsetMode.Half;
        g.CompositingMode = CompositingMode.SourceOver;
        g.CompositingQuality = CompositingQuality.HighQuality;
    }

    private static void DrawThumb(Graphics g, Bitmap frame, RectangleF cell, float inset)
    {
        var box = RectangleF.Inflate(cell, -cell.Width * inset, -cell.Height * inset);
        var scale = Math.Min(box.Width / frame.Width, box.Height / frame.Height);
        var w = frame.Width * scale;
        var h = frame.Height * scale;
        var dest = new RectangleF(box.X + (box.Width - w) / 2, box.Y + (box.Height - h) / 2, w, h);
        var saved = g.Save();
        g.SetClip(cell);
        g.InterpolationMode = InterpolationMode.NearestNeighbor;
        g.PixelOffsetMode = PixelOffsetMode.Half;
        g.DrawImage(frame, dest);
        g.Restore(saved);
    }

    private static string BaseStateName(string state)
    {
        var i = state.Length;
        while (i > 0 && char.IsDigit(state[i - 1])) i--;
        if (i < state.Length && i > 0 && char.IsWhiteSpace(state[i - 1]))
        {
            while (i > 0 && char.IsWhiteSpace(state[i - 1])) i--;
            return state[..i];
        }
        return state;
    }

    // MARK: palette sampling (port of mac ThemeColorSampler)

    private readonly record struct Rgb(double R, double G, double B);
    private readonly record struct Palette(Rgb Top, Rgb Bottom);
    private static Color ToColor(Rgb c) => Color.FromArgb(
        (int)Math.Round(Math.Clamp(c.R, 0, 1) * 255),
        (int)Math.Round(Math.Clamp(c.G, 0, 1) * 255),
        (int)Math.Round(Math.Clamp(c.B, 0, 1) * 255));

    private static Palette PaletteFor(IReadOnlyList<PoiV2StateContent> states, ThemePosterBackground? background)
    {
        if (background is { Automatic: false })
        {
            var h = Math.Clamp(background.Hue, 0, 1);
            var s = Math.Clamp(background.Saturation, 0, 1);
            var l = Math.Clamp(background.Lightness, 0.04, 0.96);
            return new Palette(Hsl(h, s, Math.Min(0.98, l + 0.02)), Hsl(h, s, Math.Min(0.98, Math.Max(0.04, l - 0.02))));
        }
        var hueWeights = new double[36];
        double luminanceSum = 0, saturationSum = 0, totalWeight = 0;
        foreach (var state in states)
        foreach (var frame in state.Frames.Take(2))
        {
            using var sample = new Bitmap(24, 24, PixelFormat.Format32bppArgb);
            using (var g = Graphics.FromImage(sample))
            {
                g.Clear(Color.Transparent);
                g.InterpolationMode = InterpolationMode.NearestNeighbor;
                g.PixelOffsetMode = PixelOffsetMode.Half;
                g.DrawImage(frame, 0, 0, 24, 24);
            }
            for (var y = 0; y < 24; y++)
            for (var x = 0; x < 24; x++)
            {
                var c = sample.GetPixel(x, y);
                if (c.A <= 38) continue; // alpha ~0.15
                var alpha = c.A / 255.0;
                var r = c.R / 255.0; var gg = c.G / 255.0; var b = c.B / 255.0;
                var max = Math.Max(r, Math.Max(gg, b)); var min = Math.Min(r, Math.Min(gg, b));
                var lightness = (max + min) / 2;
                double sat, hue = 0;
                if (max - min < 1e-9) sat = 0;
                else
                {
                    sat = (max - min) / (1 - Math.Abs(2 * lightness - 1));
                    var d = max - min;
                    if (max == r) hue = ((gg - b) / d + (gg < b ? 6 : 0)) / 6;
                    else if (max == gg) hue = ((b - r) / d + 2) / 6;
                    else hue = ((r - gg) / d + 4) / 6;
                }
                var weight = alpha * (0.2 + sat);
                totalWeight += weight;
                luminanceSum += RelativeLuminance(r, gg, b) * weight;
                saturationSum += sat * weight;
                var bucket = Math.Min(35, Math.Max(0, (int)(hue * 36)));
                hueWeights[bucket] += weight;
            }
        }
        var cursorLuminance = totalWeight > 0 ? luminanceSum / totalWeight : 0.5;
        var averageSaturation = totalWeight > 0 ? saturationSum / totalWeight : 0;
        double? dominantHue = null;
        var peak = hueWeights.Max();
        if (peak > 0.5 && totalWeight > 1)
            dominantHue = (Array.IndexOf(hueWeights, peak) + 0.5) / 36;
        const double darkL = 0.16, lightL = 0.88;
        var useLight = Math.Abs(lightL - cursorLuminance) > Math.Abs(cursorLuminance - darkL);
        var baseLightness = useLight ? lightL : darkL;
        var bgSat = 0.0;
        if (dominantHue is not null)
        {
            bgSat = Math.Min(0.42, Math.Max(0.12, averageSaturation * 0.55));
            if (useLight) bgSat = Math.Min(bgSat, 0.32);
        }
        var hh = dominantHue ?? 0;
        return new Palette(Hsl(hh, bgSat, Math.Clamp(baseLightness + 0.02, 0.04, 0.98)), Hsl(hh, bgSat, Math.Clamp(baseLightness - 0.02, 0.04, 0.98)));
    }

    private static double RelativeLuminance(double r, double g, double b)
    {
        static double Linear(double v) => v <= 0.04045 ? v / 12.92 : Math.Pow((v + 0.055) / 1.055, 2.4);
        return 0.2126 * Linear(r) + 0.7152 * Linear(g) + 0.0722 * Linear(b);
    }

    private static Rgb Hsl(double h, double s, double l)
    {
        h = Math.Clamp(h, 0, 1); s = Math.Clamp(s, 0, 1); l = Math.Clamp(l, 0, 1);
        if (s <= 0) return new Rgb(l, l, l);
        var q = l < 0.5 ? l * (1 + s) : l + s - l * s;
        var p = 2 * l - q;
        double Channel(double t)
        {
            if (t < 0) t += 1; if (t > 1) t -= 1;
            if (t < 1.0 / 6) return p + (q - p) * 6 * t;
            if (t < 0.5) return q;
            if (t < 2.0 / 3) return p + (q - p) * (2.0 / 3 - t) * 6;
            return p;
        }
        return new Rgb(Channel(h + 1.0 / 3), Channel(h), Channel(h - 1.0 / 3));
    }
}
