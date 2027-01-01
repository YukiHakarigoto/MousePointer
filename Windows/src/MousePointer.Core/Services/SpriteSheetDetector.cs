using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;

namespace MousePointer.Core.Services;

public sealed record SpriteSheetCandidate(int Columns, int Rows, double Confidence);

/// <summary>Port of the macOS content-periodicity detector; results are only hints and must be confirmed.</summary>
public static class SpriteSheetDetector
{
    public static SpriteSheetCandidate? Detect(Bitmap source)
    {
        if (source.Width < 16 || source.Height < 16) return null;
        var scale = Math.Min(1.0, 768.0 / Math.Max(source.Width, source.Height));
        var sw = Math.Max(1, (int)Math.Round(source.Width * scale));
        var sh = Math.Max(1, (int)Math.Round(source.Height * scale));
        using var sample = new Bitmap(sw, sh, PixelFormat.Format32bppArgb);
        using (var g = Graphics.FromImage(sample))
        {
            g.Clear(Color.Transparent);
            g.CompositingMode = CompositingMode.SourceCopy;
            g.InterpolationMode = InterpolationMode.Low;
            g.PixelOffsetMode = PixelOffsetMode.Half;
            g.DrawImage(source, 0, 0, sw, sh);
        }
        var mask = MakeMask(sample);
        if (mask is null || mask.Mean <= 0.01) return null;
        var maxRows = Math.Min(12, sh / 8);
        var maxCols = Math.Min(24, sw / 8);
        if (maxRows < 1 || maxCols < 1) return null;

        double bestScore = 0, bestPeriod = 0;
        int bestCols = 0, bestRows = 0;
        for (var rows = 1; rows <= maxRows; rows++)
        {
            if (sh % rows != 0) continue;
            var cellH = sh / rows;
            if (cellH < 8 || (double)cellH / sw <= 0.02) continue;
            for (var cols = 1; cols <= maxCols; cols++)
            {
                if (sw % cols != 0) continue;
                var cellW = sw / cols;
                if (cellW < 8) continue;
                var frameCount = cols * rows;
                if (frameCount is < 2 or > 64) continue;
                var aspect = (double)cellW / cellH;
                if (aspect < 0.18 || aspect > 5.5) continue;
                var periodX = cols > 1 ? Correlation(mask.ColumnProfile, cellW) : 1;
                var periodY = rows > 1 ? Correlation(mask.RowProfile, cellH) : 1;
                if (cols > 1 && periodX < 0.35) continue;
                if (rows > 1 && periodY < 0.35) continue;
                var period = (periodX + periodY) / 2;
                var metrics = CellMetrics(mask, cols, rows, cellW, cellH);
                if (metrics is null) continue;
                var aspectScore = Math.Max(0, 1 - Math.Abs(Math.Log(aspect)) / Math.Log(5.5));
                var countScore = Math.Min(1.0, frameCount / 32.0);
                var boundaryScore = 1 - Math.Min(1, metrics.Value.BoundaryDensity * 2.2);
                var consistency = 1 - Math.Min(1, metrics.Value.Variation);
                var score = 0.48 * period + 0.20 * consistency + 0.12 * boundaryScore + 0.05 * aspectScore + 0.15 * countScore;
                if (score > bestScore) { bestScore = score; bestPeriod = period; bestCols = cols; bestRows = rows; }
            }
        }
        if (bestScore < 0.62 || bestPeriod < 0.42 || bestCols == 0) return null;
        return new SpriteSheetCandidate(bestCols, bestRows, Math.Min(1, bestScore));
    }

    private sealed record MaskInfo(int Width, int Height, byte[] Values, double[] ColumnProfile, double[] RowProfile, double Mean);
    private readonly record struct Metrics(double Variation, double BoundaryDensity);

    private static MaskInfo? MakeMask(Bitmap sample)
    {
        var w = sample.Width; var h = sample.Height;
        var rect = new Rectangle(0, 0, w, h);
        var bits = sample.LockBits(rect, ImageLockMode.ReadOnly, PixelFormat.Format32bppArgb);
        byte[] raw;
        try
        {
            var stride = Math.Abs(bits.Stride);
            raw = new byte[stride * h];
            Marshal.Copy(bits.Scan0, raw, 0, raw.Length);
            if (bits.Stride < 0) Array.Reverse(raw, 0, raw.Length);
        }
        finally { sample.UnlockBits(bits); }
        // The backing Bitmap drawn from a top-down Graphics is top-down; negative stride is handled above.
        var transparent = 0;
        for (var y = 0; y < h; y++) for (var x = 0; x < w; x++) if (raw[(y * w + x) * 4 + 3] < 245) transparent++;
        var useAlpha = transparent > w * h / 100;
        double bgR = 255, bgG = 255, bgB = 255;
        if (!useAlpha)
        {
            var corners = new[] { (0, 0), (w - 1, 0), (0, h - 1), (w - 1, h - 1) };
            var r = new double[4]; var g = new double[4]; var b = new double[4];
            for (var i = 0; i < 4; i++)
            {
                var (x, y) = corners[i]; var o = (y * w + x) * 4;
                b[i] = raw[o]; g[i] = raw[o + 1]; r[i] = raw[o + 2];
            }
            Array.Sort(r); Array.Sort(g); Array.Sort(b);
            bgR = (r[1] + r[2]) / 2; bgG = (g[1] + g[2]) / 2; bgB = (b[1] + b[2]) / 2;
        }
        var values = new byte[w * h];
        var colSums = new double[w]; var rowSums = new double[h]; var total = 0;
        for (var y = 0; y < h; y++)
        for (var x = 0; x < w; x++)
        {
            var o = (y * w + x) * 4;
            bool fg;
            if (useAlpha) fg = raw[o + 3] > 16;
            else
            {
                var dr = raw[o + 2] - bgR; var dg = raw[o + 1] - bgG; var db = raw[o] - bgB;
                fg = dr * dr + dg * dg + db * db > 24 * 24;
            }
            if (!fg) continue;
            values[y * w + x] = 1; colSums[x]++; rowSums[y]++; total++;
        }
        var colProfile = new double[w]; var rowProfile = new double[h];
        for (var x = 0; x < w; x++) colProfile[x] = colSums[x] / h;
        for (var y = 0; y < h; y++) rowProfile[y] = rowSums[y] / w;
        return new MaskInfo(w, h, values, colProfile, rowProfile, (double)total / (w * h));
    }

    private static double Correlation(double[] profile, int lag)
    {
        if (lag <= 0 || lag >= profile.Length) return 0;
        var count = profile.Length - lag;
        if (count <= 2) return 0;
        double meanA = 0, meanB = 0;
        for (var i = 0; i < count; i++) { meanA += profile[i]; meanB += profile[i + lag]; }
        meanA /= count; meanB /= count;
        double cov = 0, varA = 0, varB = 0;
        for (var i = 0; i < count; i++)
        {
            var a = profile[i] - meanA; var b = profile[i + lag] - meanB;
            cov += a * b; varA += a * a; varB += b * b;
        }
        var den = Math.Sqrt(varA * varB);
        return den <= 0.000_001 ? 0 : cov / den;
    }

    private static Metrics? CellMetrics(MaskInfo mask, int columns, int rows, int cellW, int cellH)
    {
        var occ = new List<double>(); var widths = new List<double>(); var heights = new List<double>();
        var centersX = new List<double>(); var centersY = new List<double>(); var empty = 0;
        for (var row = 0; row < rows; row++)
        for (var col = 0; col < columns; col++)
        {
            var x0 = col * cellW; var y0 = row * cellH;
            var x1 = Math.Min(mask.Width, x0 + cellW); var y1 = Math.Min(mask.Height, y0 + cellH);
            if (x1 <= x0 || y1 <= y0) return null;
            var count = 0; var minX = cellW; var minY = cellH; var maxX = -1; var maxY = -1;
            for (var y = y0; y < y1; y++)
            for (var x = x0; x < x1; x++)
                if (mask.Values[y * mask.Width + x] != 0)
                {
                    count++; var lx = x - x0; var ly = y - y0;
                    minX = Math.Min(minX, lx); minY = Math.Min(minY, ly); maxX = Math.Max(maxX, lx); maxY = Math.Max(maxY, ly);
                }
            occ.Add((double)count / ((x1 - x0) * (y1 - y0)));
            if (maxX < minX || maxY < minY) { empty++; widths.Add(0); heights.Add(0); centersX.Add(0.5); centersY.Add(0.5); continue; }
            widths.Add((maxX - minX + 1.0) / cellW); heights.Add((maxY - minY + 1.0) / cellH);
            centersX.Add((minX + maxX) / 2.0 / cellW); centersY.Add((minY + maxY) / 2.0 / cellH);
        }
        if (empty > Math.Max(1, columns * rows / 3) || occ.Sum() <= 0.02) return null;
        var variation = 0.42 * CoefVar(occ) + 0.20 * CoefVar(widths) + 0.20 * CoefVar(heights) + 0.09 * CoefVar(centersX) + 0.09 * CoefVar(centersY);
        var boundary = new List<double>();
        for (var col = 1; col < columns; col++)
        {
            var x = col * cellW; if (x <= 0 || x >= mask.Width) continue;
            var lo = Math.Max(0, x - 1); var hi = Math.Min(mask.Width, x + 2);
            double count = 0;
            for (var y = 0; y < mask.Height; y++) for (var xx = lo; xx < hi; xx++) if (mask.Values[y * mask.Width + xx] != 0) count++;
            boundary.Add(count / (mask.Height * (hi - lo)));
        }
        for (var row = 1; row < rows; row++)
        {
            var y = row * cellH; if (y <= 0 || y >= mask.Height) continue;
            var lo = Math.Max(0, y - 1); var hi = Math.Min(mask.Height, y + 2);
            double count = 0;
            for (var yy = lo; yy < hi; yy++) for (var x = 0; x < mask.Width; x++) if (mask.Values[yy * mask.Width + x] != 0) count++;
            boundary.Add(count / (mask.Width * (hi - lo)));
        }
        var density = boundary.Count == 0 ? 0 : boundary.Average();
        return new Metrics(variation, density);
    }

    private static double CoefVar(List<double> values)
    {
        var nz = values.Where(v => v > 0.000_001).ToList();
        if (nz.Count == 0) return 1;
        var mean = nz.Average(); if (mean <= 0.000_001) return 1;
        var variance = nz.Sum(v => (v - mean) * (v - mean)) / nz.Count;
        return Math.Sqrt(variance) / mean;
    }
}
