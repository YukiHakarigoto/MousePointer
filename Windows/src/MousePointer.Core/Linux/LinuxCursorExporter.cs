using System.Buffers.Binary;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;
using System.Text;
using MousePointer.Core.Models;
using MousePointer.Core.Windows;

namespace MousePointer.Core.Linux;

public sealed class LinuxCursorExportException(string message) : Exception(message);

/// <summary>Writes Linux/ (one Xcursor file per mapped state plus rolodex aliases) from v2 frames.</summary>
public static class LinuxCursorExporter
{
    private const uint ImageChunkType = 0xFFFD0002;
    private const uint XcursorVersion = 0x0001_0000;

    public static int Export(string folder, IReadOnlyList<PoiV2StateContent> states, string themeName, bool refreshOnly = false)
    {
        var directoryName = LinuxCursorTheme.SanitizedThemeDirectoryName(themeName);
        var linux = Path.Combine(folder, "Linux");
        if (!refreshOnly && Directory.Exists(linux)) Directory.Delete(linux, recursive: true);
        var themeDir = Path.Combine(linux, directoryName);
        var cursors = Path.Combine(themeDir, LinuxCursorTheme.CursorsDirectoryName);
        Directory.CreateDirectory(cursors);

        var writtenRoles = new HashSet<string>(StringComparer.Ordinal);
        var count = 0;
        foreach (var state in states
                     .Where(s => LinuxCursorTheme.RoleForState(s.Metadata.State) is not null && s.Frames.Count > 0)
                     .OrderBy(s => StateSortIndex(LinuxCursorTheme.RoleForState(s.Metadata.State)!.Primary))
                     .ThenBy(s => s.Metadata.State, StringComparer.Ordinal))
        {
            var role = LinuxCursorTheme.RoleForState(state.Metadata.State)!;
            if (!writtenRoles.Add(role.Primary)) continue;
            var data = XcursorFile(state.Frames, LinuxCursorTheme.NominalSizes, state.Metadata.Hotspot.X, state.Metadata.Hotspot.Y, state.Metadata.FrameDelaysMs);
            File.WriteAllBytes(Path.Combine(cursors, role.Primary), data);
            foreach (var alias in role.Aliases)
                File.WriteAllBytes(Path.Combine(cursors, alias), data); // portable hard copies; no symlink privileges needed on Windows
            count++;
        }

        if (refreshOnly) return count;
        var indexName = LinuxCursorTheme.IndexThemeName(themeName, directoryName);
        File.WriteAllText(Path.Combine(themeDir, LinuxCursorTheme.IndexThemeFileName), LinuxCursorTheme.IndexThemeContents(indexName), new UTF8Encoding(false));
        File.WriteAllText(Path.Combine(linux, "install.sh"), LinuxCursorTheme.InstallScriptContents(directoryName), new UTF8Encoding(false));
        File.WriteAllText(Path.Combine(linux, "安装说明.txt"),
            " MousePointer Linux 鼠标指针主题\n\n在解压出来的 Linux/ 目录中运行：\n  bash install.sh\n\n或手动把主题目录复制到 ~/.local/share/icons/，然后在系统设置里选择。\n",
            new UTF8Encoding(false));
        return count;
    }

    private static int StateSortIndex(string primary)
    {
        var order = new[] { "left_ptr", "xterm", "watch", "cross", "up_arrow", "nwse-resize", "nesw-resize", "ew-resize", "ns-resize", "fleur", "not-allowed", "hand2", "progress", "question_arrow", "pin", "person", "pencil", "zoom-in", "zoom-out", "copy", "openhand", "closedhand", "cell", "vertical-text" };
        var i = Array.IndexOf(order, primary);
        return i < 0 ? 100 : i;
    }

    public static byte[] XcursorFile(IReadOnlyList<Bitmap> frames, IReadOnlyList<int> nominalSizes, int hotspotX, int hotspotY, IReadOnlyList<double> delaysMs)
    {
        if (frames.Count == 0) throw new LinuxCursorExportException("没有可导出的鼠标指针帧。");
        var canvasWidth = frames[0].Width;
        var canvasHeight = frames[0].Height;
        if (canvasWidth <= 0 || canvasHeight <= 0) throw new LinuxCursorExportException("鼠标指针帧尺寸无效。");
        if (frames.Any(f => f.Width != canvasWidth || f.Height != canvasHeight)) throw new LinuxCursorExportException("同一个鼠标指针状态里的帧尺寸不一致。");

        var groups = new List<(int Nominal, List<Chunk> Images)>();
        foreach (var nominal in nominalSizes)
        {
            if (nominal <= 0 || nominal > 0x7FFF) throw new LinuxCursorExportException($"无效的 Xcursor 尺寸档：{nominal}。");
            var images = new List<Chunk>();
            var xhot = ScaledHotspot(hotspotX, canvasWidth, nominal);
            var yhot = ScaledHotspot(hotspotY, canvasHeight, nominal);
            for (var i = 0; i < frames.Count; i++)
            {
                var pixels = ScaleToPremultipliedBgra(frames[i], nominal);
                var rawDelay = i < delaysMs.Count ? delaysMs[i] : delaysMs.Count > 0 ? delaysMs[^1] : 100.0;
                images.Add(new Chunk(nominal, nominal, xhot, yhot, DelayMilliseconds(rawDelay), pixels));
            }
            groups.Add((nominal, images));
        }
        return AssembleXcursor(groups);
    }

    private sealed record Chunk(int Width, int Height, int Xhot, int Yhot, uint Delay, byte[] Pixels);

    private static int ScaledHotspot(int value, int canvasSide, int nominal)
    {
        if (canvasSide <= 0 || nominal <= 0) return 0;
        var scaled = (int)Math.Round(value * (double)nominal / canvasSide, MidpointRounding.AwayFromZero);
        return Math.Clamp(scaled, 0, nominal - 1);
    }

    private static uint DelayMilliseconds(double value)
    {
        if (double.IsNaN(value) || double.IsInfinity(value)) return 1;
        var rounded = Math.Round(value, MidpointRounding.AwayFromZero);
        if (rounded < 1) return 1;
        return (uint)Math.Min(rounded, uint.MaxValue);
    }

    private static byte[] ScaleToPremultipliedBgra(Bitmap source, int side)
    {
        using var scaled = new Bitmap(side, side, PixelFormat.Format32bppArgb);
        using (var g = Graphics.FromImage(scaled))
        {
            g.Clear(Color.Transparent);
            g.CompositingMode = CompositingMode.SourceCopy;
            g.InterpolationMode = side < source.Width || side < source.Height ? InterpolationMode.HighQualityBicubic : InterpolationMode.NearestNeighbor;
            g.PixelOffsetMode = PixelOffsetMode.Half;
            g.DrawImage(source, new Rectangle(0, 0, side, side), 0, 0, source.Width, source.Height, GraphicsUnit.Pixel);
        }
        var output = new byte[side * side * 4];
        var rect = new Rectangle(0, 0, side, side);
        var bits = scaled.LockBits(rect, ImageLockMode.ReadOnly, PixelFormat.Format32bppArgb);
        try
        {
            var stride = Math.Abs(bits.Stride);
            var raw = new byte[stride * side];
            Marshal.Copy(bits.Scan0, raw, 0, raw.Length);
            for (var y = 0; y < side; y++)
            {
                var srcRow = (bits.Stride < 0 ? side - 1 - y : y) * stride;
                var dstRow = y * side * 4;
                for (var x = 0; x < side; x++)
                {
                    var s = srcRow + x * 4;
                    var d = dstRow + x * 4;
                    var a = raw[s + 3];
                    output[d] = (byte)(raw[s] * a / 255);
                    output[d + 1] = (byte)(raw[s + 1] * a / 255);
                    output[d + 2] = (byte)(raw[s + 2] * a / 255);
                    output[d + 3] = a;
                }
            }
        }
        finally { scaled.UnlockBits(bits); }
        return output;
    }

    private static byte[] AssembleXcursor(IReadOnlyList<(int Nominal, List<Chunk> Images)> groups)
    {
        const int fileHeader = 16, tocEntry = 12, imageHeader = 36;
        var tocCount = groups.Sum(g => g.Images.Count);
        using var ms = new MemoryStream();
        using var w = new BinaryWriter(ms, Encoding.ASCII, leaveOpen: true);
        WriteFourCc(w, "Xcur");
        w.Write((uint)fileHeader); w.Write(XcursorVersion); w.Write((uint)tocCount);
        var position = (uint)(fileHeader + tocCount * tocEntry);
        foreach (var group in groups)
            foreach (var image in group.Images)
            {
                w.Write(ImageChunkType); w.Write((uint)group.Nominal); w.Write(position);
                position += (uint)(imageHeader + image.Pixels.Length);
            }
        foreach (var group in groups)
            foreach (var image in group.Images)
            {
                w.Write((uint)imageHeader); w.Write(ImageChunkType); w.Write((uint)group.Nominal); w.Write(1u);
                w.Write((uint)image.Width); w.Write((uint)image.Height); w.Write((uint)image.Xhot); w.Write((uint)image.Yhot); w.Write(image.Delay);
                w.Write(image.Pixels);
            }
        w.Flush();
        return ms.ToArray();
    }

    private static void WriteFourCc(BinaryWriter w, string s) => w.Write(Encoding.ASCII.GetBytes(s));
}
