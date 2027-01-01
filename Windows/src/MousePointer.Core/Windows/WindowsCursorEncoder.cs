using System.Buffers.Binary;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;
using System.Text;

namespace MousePointer.Core.Windows;

public sealed class WindowsCursorEncodingException(string message) : Exception(message);

/// <summary>
/// Writes Windows .cur/.ani files from PNG-frame bitmaps. Output is deterministic and
/// stores straight BGRA and a fallback AND mask for fully transparent pixels.
/// </summary>
public static class WindowsCursorEncoder
{
    public const int MaxIconSide = 256;
    public static readonly int[] DefaultSizes = [32, 48, 64];
    private const double MillisecondsPerJiffy = 1000.0 / 60.0;

    public static int JiffyForMilliseconds(double ms)
    {
        if (double.IsNaN(ms) || double.IsInfinity(ms) || ms <= 0) return 1;
        var raw = Math.Min(Math.Round(ms / MillisecondsPerJiffy), 60_000);
        return Math.Max(1, (int)raw);
    }

    public static int[] JiffiesForDelays(IReadOnlyList<double> delays) => delays.Select(JiffyForMilliseconds).ToArray();

    public static int[] ResolvedSides(int canvasSide, IReadOnlyList<int> sizes)
    {
        var ordered = new List<int>();
        foreach (var size in sizes)
            if (size is > 0 and <= MaxIconSide && !ordered.Contains(size)) ordered.Add(size);
        if (canvasSide <= 0) return ordered.ToArray();
        var fitting = ordered.Where(s => s <= canvasSide).ToArray();
        return fitting.Length > 0 ? fitting : [Math.Min(canvasSide, MaxIconSide)];
    }

    private static int ScaledHotspot(int value, int canvasSide, int side)
    {
        if (side <= 0) return 0;
        if (canvasSide <= 0 || side == canvasSide) return Math.Clamp(value, 0, side - 1);
        var scaled = (int)Math.Round(value * (double)side / canvasSide, MidpointRounding.AwayFromZero);
        return Math.Clamp(scaled, 0, side - 1);
    }

    private static Bitmap Normalize(Bitmap source)
    {
        var bmp = new Bitmap(source.Width, source.Height, PixelFormat.Format32bppArgb);
        using var g = Graphics.FromImage(bmp);
        g.CompositingMode = CompositingMode.SourceCopy;
        g.InterpolationMode = InterpolationMode.NearestNeighbor;
        g.PixelOffsetMode = PixelOffsetMode.Half;
        g.DrawImage(source, 0, 0, source.Width, source.Height);
        return bmp;
    }

    private static Bitmap ScaleFrame(Bitmap source, int side, int canvasSide)
    {
        if (source.Width == side && source.Height == side) return Normalize(source);
        var bmp = new Bitmap(side, side, PixelFormat.Format32bppArgb);
        using var g = Graphics.FromImage(bmp);
        g.Clear(Color.Transparent);
        g.CompositingMode = CompositingMode.SourceCopy;
        g.InterpolationMode = side < canvasSide ? InterpolationMode.HighQualityBicubic : InterpolationMode.NearestNeighbor;
        g.PixelOffsetMode = PixelOffsetMode.Half;
        g.DrawImage(source, new Rectangle(0, 0, side, side), 0, 0, source.Width, source.Height, GraphicsUnit.Pixel);
        return bmp;
    }

    public static byte[] CurFile(Bitmap image, int hotspotX, int hotspotY, IReadOnlyList<int>? sizes = null)
    {
        var canvasSide = Math.Max(image.Width, image.Height);
        var resolved = ResolvedSides(canvasSide, sizes ?? DefaultSizes);
        if (resolved.Length == 0) throw new WindowsCursorEncodingException("没有可用的鼠标指针尺寸档。");
        var payloads = new List<IconPayload>();
        foreach (var side in resolved)
        {
            using var scaled = ScaleFrame(image, side, canvasSide);
            payloads.Add(MakeIconPayload(scaled,
                ScaledHotspot(hotspotX, canvasSide, side),
                ScaledHotspot(hotspotY, canvasSide, side)));
        }
        return AssembleCur(payloads);
    }

    public static byte[] AniFile(IReadOnlyList<Bitmap> frames, int hotspotX, int hotspotY,
        IReadOnlyList<double> delaysMs, IReadOnlyList<int>? sizes = null)
    {
        if (frames.Count == 0) throw new WindowsCursorEncodingException("没有可编码的鼠标指针帧。");
        var width = frames[0].Width;
        var height = frames[0].Height;
        if (frames.Any(f => f.Width != width || f.Height != height))
            throw new WindowsCursorEncodingException("同一个鼠标指针状态里的帧尺寸不一致。");
        var canvasSide = Math.Max(width, height);
        var resolved = ResolvedSides(canvasSide, sizes ?? DefaultSizes);
        if (resolved.Length == 0) throw new WindowsCursorEncodingException("没有可用的鼠标指针尺寸档。");
        var delays = delaysMs.Count == frames.Count ? delaysMs : Enumerable.Repeat(100.0, frames.Count).ToArray();
        var jiffies = JiffiesForDelays(delays);

        var frameCursors = new List<byte[]>();
        foreach (var frame in frames)
        {
            var payloads = new List<IconPayload>();
            foreach (var side in resolved)
            {
                using var scaled = ScaleFrame(frame, side, canvasSide);
                payloads.Add(MakeIconPayload(scaled,
                    ScaledHotspot(hotspotX, canvasSide, side),
                    ScaledHotspot(hotspotY, canvasSide, side)));
            }
            frameCursors.Add(AssembleCur(payloads));
        }
        return AssembleAni(frameCursors, jiffies);
    }

    private sealed record IconPayload(int Width, int Height, int HotspotX, int HotspotY, byte[] Data);

    private static IconPayload MakeIconPayload(Bitmap image, int hotspotX, int hotspotY)
    {
        var width = image.Width;
        var height = image.Height;
        if (width <= 0 || height <= 0 || width > MaxIconSide || height > MaxIconSide)
            throw new WindowsCursorEncodingException("无法编码鼠标指针图像。");
        var wxor = width * 4;
        var xand = ((width + 31) / 32) * 4;
        var xor = new byte[wxor * height];
        var and = new byte[xand * height];

        var rect = new Rectangle(0, 0, width, height);
        var bits = image.LockBits(rect, ImageLockMode.ReadOnly, PixelFormat.Format32bppArgb);
        try
        {
            var stride = Math.Abs(bits.Stride);
            var bytes = new byte[stride * height];
            Marshal.Copy(bits.Scan0, bytes, 0, bytes.Length);
            for (var y = 0; y < height; y++)
            {
                var srcRow = (bits.Stride < 0 ? height - 1 - y : y) * stride;
                var bmpRow = height - 1 - y;
                var xorRow = bmpRow * wxor;
                var andRow = bmpRow * xand;
                for (var x = 0; x < width; x++)
                {
                    var s = srcRow + x * 4;
                    var dst = xorRow + x * 4;
                    if (bytes[s + 3] == 0)
                        and[andRow + x / 8] |= (byte)(1 << (7 - x % 8));
                    else
                        bytes.AsSpan(s, 4).CopyTo(xor.AsSpan(dst, 4));
                }
            }
        }
        finally { image.UnlockBits(bits); }

        using var ms = new MemoryStream(40 + xor.Length + and.Length);
        using var w = new BinaryWriter(ms, Encoding.UTF8, leaveOpen: true);
        w.Write((uint)40);                 // biSize
        w.Write(width);                    // biWidth
        w.Write(height * 2);               // biHeight (XOR + AND)
        w.Write((ushort)1);                // biPlanes
        w.Write((ushort)32);               // biBitCount
        w.Write((uint)0);                  // BI_RGB
        w.Write((uint)0);                  // biSizeImage
        w.Write(0);                        // biXPelsPerMeter
        w.Write(0);                        // biYPelsPerMeter
        w.Write((uint)0);                  // biClrUsed
        w.Write((uint)0);                  // biClrImportant
        w.Write(xor); w.Write(and);
        w.Flush();
        return new IconPayload(width, height, Math.Clamp(hotspotX, 0, width - 1), Math.Clamp(hotspotY, 0, height - 1), ms.ToArray());
    }

    private static byte[] AssembleCur(IReadOnlyList<IconPayload> payloads)
    {
        var total = 6 + payloads.Count * 16 + payloads.Sum(p => p.Data.Length);
        var output = new byte[total];
        var span = output.AsSpan();
        BinaryPrimitives.WriteUInt16LittleEndian(span, 0);
        BinaryPrimitives.WriteUInt16LittleEndian(span[2..], 2);
        BinaryPrimitives.WriteUInt16LittleEndian(span[4..], (ushort)payloads.Count);
        var entry = 6;
        var offset = 6 + payloads.Count * 16;
        foreach (var p in payloads)
        {
            output[entry] = p.Width < 256 ? (byte)p.Width : (byte)0;
            output[entry + 1] = p.Height < 256 ? (byte)p.Height : (byte)0;
            output[entry + 2] = 0; output[entry + 3] = 0;
            BinaryPrimitives.WriteUInt16LittleEndian(span[(entry + 4)..], (ushort)p.HotspotX);
            BinaryPrimitives.WriteUInt16LittleEndian(span[(entry + 6)..], (ushort)p.HotspotY);
            BinaryPrimitives.WriteUInt32LittleEndian(span[(entry + 8)..], (uint)p.Data.Length);
            BinaryPrimitives.WriteUInt32LittleEndian(span[(entry + 12)..], (uint)offset);
            p.Data.CopyTo(output, offset);
            offset += p.Data.Length;
            entry += 16;
        }
        return output;
    }

    private static byte[] AssembleAni(IReadOnlyList<byte[]> frameCursors, IReadOnlyList<int> jiffies)
    {
        var anih = new byte[36];
        var s = anih.AsSpan();
        BinaryPrimitives.WriteUInt32LittleEndian(s, 36);
        BinaryPrimitives.WriteUInt32LittleEndian(s[4..], (uint)frameCursors.Count);
        BinaryPrimitives.WriteUInt32LittleEndian(s[8..], (uint)frameCursors.Count);
        BinaryPrimitives.WriteUInt32LittleEndian(s[12..], 0);
        BinaryPrimitives.WriteUInt32LittleEndian(s[16..], 0);
        BinaryPrimitives.WriteUInt32LittleEndian(s[20..], 0);
        BinaryPrimitives.WriteUInt32LittleEndian(s[24..], 0);
        BinaryPrimitives.WriteUInt32LittleEndian(s[28..], (uint)(jiffies.Count > 0 ? jiffies[0] : 1));
        BinaryPrimitives.WriteUInt32LittleEndian(s[32..], 1); // ICON

        using var chunks = new MemoryStream();
        WriteFourCc(chunks, "anih"); WriteU32(chunks, (uint)anih.Length); chunks.Write(anih);
        if (jiffies.Distinct().Count() > 1)
        {
            WriteFourCc(chunks, "rate"); WriteU32(chunks, (uint)(jiffies.Count * 4));
            foreach (var j in jiffies) WriteU32(chunks, (uint)Math.Max(1, j));
        }
        using var list = new MemoryStream();
        WriteFourCc(list, "fram");
        foreach (var cursor in frameCursors)
        {
            WriteFourCc(list, "icon"); WriteU32(list, (uint)cursor.Length); list.Write(cursor);
            if ((cursor.Length & 1) == 1) list.WriteByte(0);
        }
        WriteFourCc(chunks, "LIST"); WriteU32(chunks, (uint)list.Length); chunks.Write(list.ToArray());

        using var result = new MemoryStream();
        WriteFourCc(result, "RIFF"); WriteU32(result, (uint)(4 + chunks.Length));
        WriteFourCc(result, "ACON"); chunks.Position = 0; chunks.CopyTo(result);
        return result.ToArray();
    }

    private static void WriteFourCc(Stream s, string fourcc) => s.Write(Encoding.ASCII.GetBytes(fourcc));
    private static void WriteU32(Stream s, uint value) { Span<byte> b = stackalloc byte[4]; BinaryPrimitives.WriteUInt32LittleEndian(b, value); s.Write(b); }
}
