using System.Buffers.Binary;
using System.Drawing;
using System.Drawing.Imaging;
using System.Text;

namespace MousePointer.Core.Windows;

public sealed class CursorParseException(string message) : Exception(message);

public sealed record ParsedCursor(
    string Name,
    List<Bitmap> Frames,
    int HotspotX,
    int HotspotY,
    double FrameDurationMs,
    string FileType,
    int Width,
    int Height)
{
    public IReadOnlyList<double>? FrameDelaysMs { get; init; }
}

/// <summary>Selects the largest decodable CUR image or common size across RIFF ANI frames.</summary>
public static class CursorBinaryParser
{
    private const int MaxDimension = 2048;
    private const int MaxAnimationFrames = 512;
    private const double DefaultAniFrameDurationMs = 50.0;

    public static ParsedCursor ParseFile(string path)
    {
        var data = File.ReadAllBytes(path);
        var name = Path.GetFileNameWithoutExtension(path);
        return Path.GetExtension(path).Equals(".ani", StringComparison.OrdinalIgnoreCase)
            ? ParseAni(data, name)
            : ParseCur(data, name);
    }

    private readonly record struct Entry(int Width, int Height, int HotspotX, int HotspotY, int Offset, int Length);

    private static Entry? ReadEntry(ReadOnlySpan<byte> data, int index, int directoryEnd)
    {
        var o = 6 + index * 16;
        if (o + 16 > data.Length) return null;
        var w = data[o] == 0 ? 256 : data[o];
        var h = data[o + 1] == 0 ? 256 : data[o + 1];
        var hx = BinaryPrimitives.ReadUInt16LittleEndian(data[(o + 4)..]);
        var hy = BinaryPrimitives.ReadUInt16LittleEndian(data[(o + 6)..]);
        var len = BinaryPrimitives.ReadUInt32LittleEndian(data[(o + 8)..]);
        var off = BinaryPrimitives.ReadUInt32LittleEndian(data[(o + 12)..]);
        if (len == 0 || off < directoryEnd || off > data.Length || len > data.Length - off) return null;
        return new Entry(w, h, hx, hy, (int)off, (int)len);
    }

    private static Entry[] DirectoryEntries(ReadOnlySpan<byte> data)
    {
        if (data.Length < 6) return [];
        var count = BinaryPrimitives.ReadUInt16LittleEndian(data[4..]);
        var directoryEnd = 6 + count * 16;
        if (directoryEnd > data.Length) return [];
        var entries = new List<Entry>();
        for (int i = 0; i < count; i++)
            if (ReadEntry(data, i, directoryEnd) is { } entry) entries.Add(entry);
        return entries.OrderByDescending(e => e.Width * e.Height).ThenByDescending(e => e.Width).ToArray();
    }

    private static (Entry Entry, Bitmap Image)? Decode(byte[] data, int start, Entry[] entries, Size? size = null)
    {
        foreach (var entry in entries)
        {
            if (size is { } wanted && (entry.Width != wanted.Width || entry.Height != wanted.Height)) continue;
            try
            {
                using var stream = new MemoryStream(data, start + entry.Offset, entry.Length, writable: false);
                var image = DecodeBmpCursorData(stream);
                if (image.Width == entry.Width && image.Height == entry.Height) return (entry, image);
                image.Dispose();
            }
            catch (Exception ex) when (ex is IOException or ArgumentException or CursorParseException)
            {
                // A corrupt high-resolution entry must not hide valid smaller ones.
            }
        }
        return null;
    }

    public static ParsedCursor ParseCur(byte[] data, string name)
    {
        if (data.Length < 22) throw new CursorParseException("CUR 文件太短");
        var (entry, bitmap) = Decode(data, 0, DirectoryEntries(data))
            ?? throw new CursorParseException("CUR 文件中没有有效图像");
        return new ParsedCursor(name, [bitmap], Math.Clamp(entry.HotspotX, 0, entry.Width - 1),
            Math.Clamp(entry.HotspotY, 0, entry.Height - 1), 100, "CUR", entry.Width, entry.Height);
    }

    private static List<(Entry Entry, Bitmap Image)?> DecodeAnimation(byte[] data, List<(int Offset, int Length)> icons)
    {
        var directories = icons.Select(i => DirectoryEntries(data.AsSpan(i.Offset, i.Length))).ToArray();
        var common = directories[0].Select(e => new Size(e.Width, e.Height)).ToHashSet();
        foreach (var entries in directories.Skip(1))
            common.IntersectWith(entries.Select(e => new Size(e.Width, e.Height)));

        var decoded = new List<(Entry Entry, Bitmap Image)?>(icons.Count);
        foreach (var size in common.OrderByDescending(s => s.Width * s.Height).ThenByDescending(s => s.Width))
        {
            for (int i = 0; i < icons.Count; i++)
            {
                if (Decode(data, icons[i].Offset, directories[i], size) is not { } frame) break;
                decoded.Add(frame);
            }
            if (decoded.Count == icons.Count) return decoded;
            foreach (var frame in decoded) frame?.Image.Dispose();
            decoded.Clear();
        }
        // Retain original indices for malformed or mixed-size legacy animations.
        for (int i = 0; i < icons.Count; i++)
            decoded.Add(Decode(data, icons[i].Offset, directories[i]));
        return decoded;
    }

    private static string FourCc(ReadOnlySpan<byte> data, int at) => Encoding.ASCII.GetString(data.Slice(at, 4));

    public static ParsedCursor ParseAni(byte[] data, string name)
    {
        if (data.Length < 12 || FourCc(data, 0) != "RIFF" || FourCc(data, 8) != "ACON")
            throw new CursorParseException("不是有效的 ANI 文件");
        double? anihDurationMs = null;
        var rates = new List<uint>();
        var sequence = new List<int>();
        var icons = new List<(int Offset, int Length)>();
        var pos = 12;
        while (pos + 8 <= data.Length)
        {
            var id = FourCc(data, pos);
            var size = (int)Math.Min(BinaryPrimitives.ReadUInt32LittleEndian(data.AsSpan(pos + 4)), (uint)int.MaxValue);
            var payload = pos + 8;
            if (size < 0 || size > data.Length - payload) break;
            if (id == "anih" && size >= 32)
            {
                var jiffies = BinaryPrimitives.ReadUInt32LittleEndian(data.AsSpan(payload + 28));
                if (jiffies > 0) anihDurationMs = jiffies * (1000.0 / 60.0);
            }
            else if (id == "rate" && size >= 4)
            {
                rates.Clear();
                for (var i = 0; i < Math.Min(size / 4, MaxAnimationFrames); i++)
                    rates.Add(BinaryPrimitives.ReadUInt32LittleEndian(data.AsSpan(payload + i * 4)));
            }
            else if (id == "seq " && size >= 4)
            {
                sequence.Clear();
                var n = Math.Min(size / 4, MaxAnimationFrames);
                for (var i = 0; i < n; i++) sequence.Add((int)BinaryPrimitives.ReadUInt32LittleEndian(data.AsSpan(payload + i * 4)));
            }
            else if (id == "LIST" && size >= 4 && FourCc(data, payload) == "fram")
                CollectIcons(data, payload + 4, payload + size, icons);

            pos = payload + size + (size % 2);
        }
        if (icons.Count == 0) throw new CursorParseException("ANI 文件中未找到帧数据");

        var decoded = DecodeAnimation(data, icons);
        var useSequence = sequence.Count > 0 && sequence.All(i => i >= 0 && i < decoded.Count && decoded[i] is not null);
        var indices = useSequence ? sequence : Enumerable.Range(0, decoded.Count).Where(i => decoded[i] != null).ToList();
        var frames = new List<Bitmap>();
        Entry? first = null;
        foreach (var index in indices)
        {
            if (decoded[index] is not { } d) continue;
            first ??= d.Entry;
            frames.Add(d.Image);
        }
        // A seq may reference the same icon more than once; avoid double-disposing shared bitmaps.
        var kept = frames.Distinct().ToHashSet();
        foreach (var d in decoded)
            if (d is { } x && !kept.Contains(x.Image)) x.Image.Dispose();
        if (first is null || frames.Count == 0) throw new CursorParseException("ANI 文件中所有帧解码失败");
        var delays = indices.Select((icon, step) => useSequence ? step : icon).Select(step =>
            step < rates.Count && rates[step] > 0 ? rates[step] * (1000.0 / 60.0)
                : anihDurationMs ?? DefaultAniFrameDurationMs).ToArray();
        return new ParsedCursor(name, frames, Math.Clamp(first.Value.HotspotX, 0, first.Value.Width - 1),
            Math.Clamp(first.Value.HotspotY, 0, first.Value.Height - 1), delays[0], "ANI", first.Value.Width, first.Value.Height) { FrameDelaysMs = delays };
    }

    private static void CollectIcons(ReadOnlySpan<byte> data, int start, int end, List<(int, int)> icons)
    {
        var cursor = start;
        while (cursor + 8 <= end)
        {
            var id = FourCc(data, cursor);
            var size = (int)Math.Min(BinaryPrimitives.ReadUInt32LittleEndian(data.Slice(cursor + 4, 4)), (uint)int.MaxValue);
            var payload = cursor + 8;
            if (size < 0 || size > end - payload) break;
            if (id == "icon")
            {
                if (icons.Count >= MaxAnimationFrames) break;
                icons.Add((payload, size));
            }
            cursor = payload + size + (size % 2);
        }
    }

    private static Bitmap DecodeBmpCursorData(Stream stream)
    {
        using var ms = new MemoryStream();
        stream.CopyTo(ms);
        var data = ms.ToArray();
        if (data.Length >= 8 && data[0] == 0x89 && data[1] == 0x50 && data[2] == 0x4E && data[3] == 0x47)
        {
            if (data.Length < 24 || BinaryPrimitives.ReadUInt32BigEndian(data.AsSpan(16)) is 0 or > MaxDimension ||
                BinaryPrimitives.ReadUInt32BigEndian(data.AsSpan(20)) is 0 or > MaxDimension)
                throw new CursorParseException("PNG 尺寸无效");
            using var pngStream = new MemoryStream(data);
            using var png = new Bitmap(pngStream);
            if (png.Width <= 0 || png.Height <= 0 || png.Width > MaxDimension || png.Height > MaxDimension)
                throw new CursorParseException("PNG 尺寸无效");
            return new Bitmap(png);
        }
        return DecodeDib(data);
    }

    private static Bitmap DecodeDib(byte[] data)
    {
        if (data.Length < 40) throw new CursorParseException("BMP 数据太短");
        var headerSize = (int)BinaryPrimitives.ReadUInt32LittleEndian(data);
        if (headerSize < 40 || headerSize > data.Length) throw new CursorParseException("BMP 头无效");
        var width = BinaryPrimitives.ReadInt32LittleEndian(data.AsSpan(4));
        var rawHeight = BinaryPrimitives.ReadInt32LittleEndian(data.AsSpan(8));
        var bitCount = BinaryPrimitives.ReadUInt16LittleEndian(data.AsSpan(14));
        if (width <= 0 || rawHeight <= 0 || rawHeight % 2 != 0 || width > MaxDimension || rawHeight > MaxDimension * 2)
            throw new CursorParseException("BMP 尺寸无效");
        var height = rawHeight / 2;
        if (!new[] { 1, 4, 8, 24, 32 }.Contains(bitCount)) throw new CursorParseException($"不支持的 BMP 位深: {bitCount}");

        var palette = new (byte R, byte G, byte B)[bitCount <= 8 ? 1 << bitCount : 0];
        if (palette.Length * 4 > data.Length - headerSize) throw new CursorParseException("BMP 调色板无效");
        if (bitCount <= 8)
            for (var i = 0; i < palette.Length; i++)
            {
                var o = headerSize + i * 4;
                if (o + 4 > data.Length) break;
                palette[i] = (data[o + 2], data[o + 1], data[o]);
            }
        var xorRowSize = ((width * bitCount + 31) / 32) * 4;
        var andRowSize = ((width + 31) / 32) * 4;
        var xorOffset = headerSize + palette.Length * 4;
        if (xorOffset > data.Length || (long)xorRowSize * height > data.Length - xorOffset)
            throw new CursorParseException("BMP 像素数据不完整");
        var andOffset = xorOffset + xorRowSize * height;
        if ((long)andRowSize * height > data.Length - andOffset)
            throw new CursorParseException("BMP 像素数据不完整");

        var hasAlpha = false;
        if (bitCount == 32)
            for (var row = 0; row < height && !hasAlpha; row++)
                for (var x = 0; x < width; x++)
                    if (data[xorOffset + row * xorRowSize + x * 4 + 3] != 0) { hasAlpha = true; break; }

        var bmp = new Bitmap(width, height, PixelFormat.Format32bppArgb);
        try
        {
            var rect = new Rectangle(0, 0, width, height);
            var bits = bmp.LockBits(rect, ImageLockMode.WriteOnly, PixelFormat.Format32bppArgb);
            try
            {
                var rowBytes = width * 4;
                var buffer = new byte[rowBytes];
                var stride = bits.Stride;
                for (var y = 0; y < height; y++)
                {
                    var sourceRow = height - 1 - y;
                    var xorRow = xorOffset + sourceRow * xorRowSize;
                    var andRow = andOffset + sourceRow * andRowSize;
                    for (var x = 0; x < width; x++)
                    {
                        byte r = 0, g = 0, b = 0, a = 255;
                        switch (bitCount)
                        {
                            case 32:
                                var o = xorRow + x * 4; b = data[o]; g = data[o + 1]; r = data[o + 2]; a = hasAlpha ? data[o + 3] : (byte)255; break;
                            case 24:
                                var o24 = xorRow + x * 3; b = data[o24]; g = data[o24 + 1]; r = data[o24 + 2]; break;
                            case 8:
                                var idx8 = data[xorRow + x]; if (idx8 < palette.Length) (r, g, b) = (palette[idx8].R, palette[idx8].G, palette[idx8].B); break;
                            case 4:
                                var packed = data[xorRow + x / 2]; var idx4 = (x & 1) == 0 ? (packed >> 4) & 0x0F : packed & 0x0F;
                                if (idx4 < palette.Length) (r, g, b) = (palette[idx4].R, palette[idx4].G, palette[idx4].B); break;
                            case 1:
                                var idx1 = (data[xorRow + x / 8] >> (7 - x % 8)) & 1;
                                if (idx1 < palette.Length) (r, g, b) = (palette[idx1].R, palette[idx1].G, palette[idx1].B); break;
                        }
                        if (!hasAlpha && ((data[andRow + x / 8] >> (7 - x % 8)) & 1) == 1) a = 0;
                        var p = x * 4;
                        buffer[p] = b; buffer[p + 1] = g; buffer[p + 2] = r; buffer[p + 3] = a;
                    }
                    var targetRow = stride < 0 ? height - 1 - y : y;
                    System.Runtime.InteropServices.Marshal.Copy(buffer, 0, IntPtr.Add(bits.Scan0, targetRow * Math.Abs(stride)), buffer.Length);
                }
            }
            finally { bmp.UnlockBits(bits); }
            return bmp;
        }
        catch { bmp.Dispose(); throw; }
    }
}
