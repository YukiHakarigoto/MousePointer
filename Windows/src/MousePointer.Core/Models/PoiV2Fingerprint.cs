using System.Buffers.Binary;
using System.Security.Cryptography;
using System.Text;

namespace MousePointer.Core.Models;

/// <summary>Cross-platform semantic content / derivation fingerprint v1. See Shared/Format/Fingerprints-v1.md.</summary>
public static partial class PoiV2Store
{
    public static string ContentFingerprint(string folder)
    {
        using var hash = IncrementalHash.CreateHash(HashAlgorithmName.SHA256);
        var dataDir = DataDirectory(folder);
        var files = Directory.Exists(dataDir)
            ? Directory.EnumerateFiles(dataDir, "*.json", SearchOption.TopDirectoryOnly)
                .OrderBy(f => Path.GetFileName(f) ?? string.Empty, Utf8NameComparer.Instance).ToList()
            : [];
        var header = Encoding.UTF8.GetBytes("MousePointer content fingerprint v1");
        hash.AppendData(header); hash.AppendData([0]);
        var scratch = new byte[8];
        foreach (var file in files)
        {
            var meta = ReadStateMetadataFile(file);
            AppendString(hash, Path.GetFileName(file));
            AppendInt32(hash, meta.SchemaVersion);
            AppendString(hash, meta.State);
            AppendInt32(hash, meta.SpriteSheets.Count);
            foreach (var sheet in meta.SpriteSheets)
            {
                AppendString(hash, sheet.File);
                AppendString(hash, sheet.Layout == PoiV2Layout.Horizontal ? "horizontal" : "vertical");
                AppendInt32(hash, sheet.Rows);
                AppendInt32(hash, sheet.Columns);
            }
            AppendInt32(hash, meta.Canvas.Width);
            AppendInt32(hash, meta.Canvas.Height);
            AppendInt32(hash, meta.FrameWidth);
            AppendInt32(hash, meta.FrameHeight);
            AppendInt32(hash, meta.FrameCount);
            AppendInt32(hash, meta.FrameDelaysMs.Count);
            foreach (var delay in meta.FrameDelaysMs) AppendDouble(hash, delay);
            AppendInt32(hash, meta.Hotspot.X);
            AppendInt32(hash, meta.Hotspot.Y);
            AppendBool(hash, meta.Source is not null);
            if (meta.Source is not null)
            {
                AppendString(hash, meta.Source.File ?? "");
                AppendString(hash, meta.Source.Format ?? "");
            }
            AppendInt32(hash, meta.SpriteSheets.Count);
            foreach (var sheet in meta.SpriteSheets)
            {
                AppendString(hash, sheet.File);
                var sheetPath = SpriteSheetPath(folder, sheet.File);
                byte[] sheetBytes;
                try { sheetBytes = File.Exists(sheetPath) ? File.ReadAllBytes(sheetPath) : []; }
                catch (IOException) { sheetBytes = []; }
                catch (UnauthorizedAccessException) { sheetBytes = []; }
                BinaryPrimitives.WriteInt64BigEndian(scratch, sheetBytes.LongLength);
                hash.AppendData(scratch.AsSpan(0, 8));
                hash.AppendData(sheetBytes);
            }
        }
        return Convert.ToHexString(hash.GetHashAndReset()).ToLowerInvariant();
    }

    public static string DerivationFingerprint(string folder)
    {
        using var hash = IncrementalHash.CreateHash(HashAlgorithmName.SHA256);
        var header = Encoding.UTF8.GetBytes("MousePointer derived fingerprint v1");
        hash.AppendData(header); hash.AppendData([0]);
        hash.AppendData(Encoding.UTF8.GetBytes(ContentFingerprint(folder)));
        AppendInt32(hash, PoiV2.DerivationSpecVersion);
        ThemeMetadata? project = null;
        try
        {
            if (File.Exists(Path.Combine(folder, PoiV2.ProjectFileName))) project = ReadProject(folder);
        }
        catch (Exception ex) when (ex is IOException or System.Text.Json.JsonException or InvalidDataException) { }
        if (project?.PosterBackground is { } background)
        {
            AppendBool(hash, true);
            AppendBool(hash, background.Automatic);
            AppendDouble(hash, background.Hue);
            AppendDouble(hash, background.Saturation);
            AppendDouble(hash, background.Lightness);
        }
        else AppendBool(hash, false);
        var coverFile = project?.Workshop?.CustomPosterFile ?? "";
        if (!string.IsNullOrEmpty(coverFile))
        {
            AppendBool(hash, true);
            AppendString(hash, coverFile);
            byte[] coverBytes;
            try { var path = Path.Combine(folder, coverFile); coverBytes = File.Exists(path) ? File.ReadAllBytes(path) : []; }
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException) { coverBytes = []; }
            var length = new byte[8]; BinaryPrimitives.WriteInt64BigEndian(length, coverBytes.LongLength);
            hash.AppendData(length); hash.AppendData(coverBytes);
        }
        else AppendBool(hash, false);
        return Convert.ToHexString(hash.GetHashAndReset()).ToLowerInvariant();
    }

    // MARK: canonical encoding helpers

    private static void AppendInt32(IncrementalHash hash, int value)
    {
        Span<byte> buf = stackalloc byte[4];
        BinaryPrimitives.WriteInt32BigEndian(buf, value);
        hash.AppendData(buf);
    }

    private static void AppendDouble(IncrementalHash hash, double value)
    {
        Span<byte> buf = stackalloc byte[8];
        BinaryPrimitives.WriteInt64BigEndian(buf, BitConverter.DoubleToInt64Bits(value == 0 ? 0.0 : value));
        hash.AppendData(buf);
    }

    private static void AppendBool(IncrementalHash hash, bool value) => hash.AppendData([value ? (byte)1 : (byte)0]);

    private static void AppendString(IncrementalHash hash, string value)
    {
        var bytes = Encoding.UTF8.GetBytes(value);
        AppendInt32(hash, bytes.Length);
        hash.AppendData(bytes);
    }

    /// <summary>Filenames sorted by UTF-8 byte lexicographic order (not UTF-16 / not locale).</summary>
    private sealed class Utf8NameComparer : IComparer<string>
    {
        public static readonly Utf8NameComparer Instance = new();
        public int Compare(string? x, string? y)
        {
            var a = Encoding.UTF8.GetBytes(x ?? "");
            var b = Encoding.UTF8.GetBytes(y ?? "");
            var n = Math.Min(a.Length, b.Length);
            for (var i = 0; i < n; i++)
            {
                if (a[i] != b[i]) return a[i].CompareTo(b[i]);
            }
            return a.Length.CompareTo(b.Length);
        }
    }
}
