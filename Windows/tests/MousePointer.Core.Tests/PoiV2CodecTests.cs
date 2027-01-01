using System.Drawing;
using System.Drawing.Imaging;
using System.IO.Compression;
using System.Text.Json;
using MousePointer.Core.Models;
using MousePointer.Core.Services;
using MousePointer.Core.Windows;

namespace MousePointer.Core.Tests;

public sealed class PoiV2CodecTests : IDisposable
{
    private readonly string _root = Path.Combine(Path.GetTempPath(), "MousePointerCodecTests-" + Guid.NewGuid().ToString("N"));

    [Theory]
    [InlineData("blue-Busy_02.png", "Busy")]
    [InlineData("Diagonal 1_04.png", "Diagonal1")]
    [InlineData("文本选择03.png", "Text")]
    [InlineData("Open hand.png", "Grab")]
    [InlineData("AppStarting.ani", "Working")]
    [InlineData("unknown.png", null)]
    public void Sidebar_drop_recognizes_state_and_frame_names(string file, string? expected)
        => Assert.Equal(expected, WindowsCursorMapping.StateForDrop(file));

    [Fact]
    public void Numbered_frames_follow_explorer_order()
        => Assert.True(NaturalNameOrder.Instance.Compare("Busy_2.png", "Busy_10.png") < 0);

    public PoiV2CodecTests() => Directory.CreateDirectory(_root);
    public void Dispose() { try { Directory.Delete(_root, recursive: true); } catch { } }

    private static Bitmap MakeFrame(Color color, int side = 32)
    {
        var bmp = new Bitmap(side, side, PixelFormat.Format32bppArgb);
        using var g = Graphics.FromImage(bmp);
        g.Clear(Color.Transparent);
        using var brush = new SolidBrush(color);
        g.FillRectangle(brush, side / 4, side / 4, side / 2, side / 2);
        return bmp;
    }

    [Fact]
    public void Cur_roundtrip_preserves_size_hotspot_and_transparency()
    {
        using var source = MakeFrame(Color.FromArgb(255, 240, 30, 20));
        var bytes = WindowsCursorEncoder.CurFile(source, 3, 5, [32]);
        var cursor = CursorBinaryParser.ParseCur(bytes, "Normal");
        try
        {
            Assert.Equal("CUR", cursor.FileType);
            Assert.Equal(32, cursor.Width);
            Assert.Equal(32, cursor.Height);
            Assert.Equal(3, cursor.HotspotX);
            Assert.Equal(5, cursor.HotspotY);
            Assert.Single(cursor.Frames);
            using var frame = cursor.Frames[0];
            Assert.Equal(0, frame.GetPixel(0, 0).A);
            var center = frame.GetPixel(16, 16);
            Assert.Equal(255, center.A);
            Assert.Equal(240, center.R);
            Assert.Equal(30, center.G);
        }
        finally { cursor.Frames.ForEach(f => f.Dispose()); }
    }

    [Fact]
    public void Cur_prefers_largest_valid_entry_with_its_own_hotspot_and_alpha()
    {
        using var frame = MakeFrame(Color.FromArgb(64, 255, 0, 0), 256);
        var bytes = WindowsCursorEncoder.CurFile(frame, 80, 40, [32, 256, 64]);
        var full = CursorBinaryParser.ParseCur(bytes, "Normal");
        using var image = Assert.Single(full.Frames);
        Assert.Equal((256, 80, 40), (full.Width, full.HotspotX, full.HotspotY));
        Assert.Equal(Color.FromArgb(64, 255, 0, 0).ToArgb(), image.GetPixel(128, 128).ToArgb());

        var largest = BitConverter.ToInt32(bytes, 6 + 16 + 12);
        Array.Clear(bytes, largest, 4);
        var fallback = CursorBinaryParser.ParseCur(bytes, "Normal");
        using var smaller = Assert.Single(fallback.Frames);
        Assert.Equal((64, 20, 10), (fallback.Width, fallback.HotspotX, fallback.HotspotY));
    }

    [Fact]
    public void Ani_uses_common_decodable_size_without_reordering_frames_or_delays()
    {
        using var red = MakeFrame(Color.Red, 64);
        using var blue = MakeFrame(Color.Blue, 64);
        var bytes = WindowsCursorEncoder.AniFile([red, blue], 20, 12, [50, 200], [32, 64, 48]);
        var second = bytes.AsSpan().LastIndexOf("icon"u8) + 8;
        var largest = second + BitConverter.ToInt32(bytes, second + 6 + 16 + 12);
        Array.Clear(bytes, largest, 4);
        var parsed = CursorBinaryParser.ParseAni(bytes, "Busy");
        try
        {
            Assert.Equal((48, 15, 9), (parsed.Width, parsed.HotspotX, parsed.HotspotY));
            Assert.Equal(new double[] { 50, 200 }, parsed.FrameDelaysMs);
            Assert.All(parsed.Frames, f => Assert.Equal(new Size(48, 48), f.Size));
            Assert.Equal(Color.Red.ToArgb(), parsed.Frames[0].GetPixel(24, 24).ToArgb());
            Assert.Equal(Color.Blue.ToArgb(), parsed.Frames[1].GetPixel(24, 24).ToArgb());
        }
        finally { parsed.Frames.ForEach(f => f.Dispose()); }
    }

    [Fact]
    public void Multi_size_ani_honors_repeated_sequence_and_per_step_rates()
    {
        using var red = MakeFrame(Color.Red, 64);
        using var blue = MakeFrame(Color.Blue, 64);
        var ani = WindowsCursorEncoder.AniFile([red, blue], 21, 15, [100, 100], [32, 64]);
        using var stream = new MemoryStream();
        using var writer = new BinaryWriter(stream);
        stream.Write(ani);
        writer.Write("seq "u8);
        writer.Write(12);
        foreach (int index in new[] { 1, 0, 1 }) writer.Write(index);
        writer.Write("rate"u8);
        writer.Write(12);
        foreach (int delay in new[] { 3, 6, 12 }) writer.Write(delay);
        stream.Position = 4;
        writer.Write((int)stream.Length - 8);
        stream.Position = 20 + 8;
        writer.Write(3); // anih.nSteps
        stream.Position = 20 + 32;
        writer.Write(3); // AF_ICON | AF_SEQUENCE

        var parsed = CursorBinaryParser.ParseAni(stream.ToArray(), "Busy");
        try
        {
            Assert.Equal((64, 21, 15), (parsed.Width, parsed.HotspotX, parsed.HotspotY));
            Assert.Equal(new double[] { 50, 100, 200 }, parsed.FrameDelaysMs);
            Assert.Equal(new byte[] { 255, 0, 255 }, parsed.Frames.Select(f => f.GetPixel(24, 24).B));
        }
        finally { foreach (var frame in parsed.Frames.Distinct()) frame.Dispose(); }
    }

    [Fact]
    public void Standalone_export_reads_full_frames_without_enlarging_or_rewriting_the_poi()
    {
        using var frame = MakeFrame(Color.Orange, 192);
        var path = Path.Combine(_root, "Arrow.cur");
        File.WriteAllBytes(path, WindowsCursorEncoder.CurFile(frame, 21, 36, [64, 96, 128, 192]));
        var theme = new CursorThemeImportService(_root).ImportAny(path).Theme;
        var original = File.ReadAllBytes(theme.StoragePath);
        using var archive = ZipFile.OpenRead(theme.StoragePath);
        using var inside = archive.GetEntry("Windows/Normal.cur")!.Open();
        using var buffer = new MemoryStream();
        inside.CopyTo(buffer);
        Assert.Equal(new int[] { 32, 48, 64 }, Widths(buffer.ToArray()));

        var folder = ThemeExportService.ExportWindowsFolder(theme, _root);
        var standalone = File.ReadAllBytes(Path.Combine(folder, "Normal.cur"));
        Assert.Equal(new int[] { 32, 48, 64, 96, 128, 192 }, Widths(standalone));
        var parsed = CursorBinaryParser.ParseCur(standalone, "Normal");
        using var image = Assert.Single(parsed.Frames);
        Assert.Equal((192, 21, 36), (parsed.Width, parsed.HotspotX, parsed.HotspotY));
        Assert.Equal(original, File.ReadAllBytes(theme.StoragePath));

        static int[] Widths(byte[] cur) => Enumerable.Range(0, BitConverter.ToUInt16(cur, 4))
            .Select(i => (int)cur[6 + i * 16]).ToArray();
    }

    [Fact]
    public void Ani_roundtrip_has_all_frames_and_uses_rate_delay()
    {
        using var a = MakeFrame(Color.Red);
        using var b = MakeFrame(Color.Blue);
        var bytes = WindowsCursorEncoder.AniFile([a, b], 1, 2, [100, 100], [32]);
        var cursor = CursorBinaryParser.ParseAni(bytes, "Busy");
        try
        {
            Assert.Equal("ANI", cursor.FileType);
            Assert.Equal(2, cursor.Frames.Count);
            Assert.Equal(100, cursor.FrameDurationMs, precision: 3);
            Assert.Equal(1, cursor.HotspotX);
            Assert.Equal(2, cursor.HotspotY);
        }
        finally { cursor.Frames.ForEach(f => f.Dispose()); }
    }

    [Fact]
    public void WriteState_read_frames_and_delays_roundtrip()
    {
        using var a = MakeFrame(Color.Red);
        using var b = MakeFrame(Color.Green);
        var meta = PoiV2Store.WriteState(_root, "Normal", [a, b], [80, 120], 4, 6);
        Assert.Equal(2, meta.FrameCount);
        Assert.Equal("Normal.png", meta.SpriteSheets[0].File);
        Assert.Equal(2, meta.SpriteSheets[0].Rows);
        var read = PoiV2Store.ReadAllStates(_root);
        var state = Assert.Single(read);
        try
        {
            Assert.Equal("Normal", state.Metadata.State);
            Assert.Equal(2, state.Frames.Count);
            Assert.Equal(80, state.Metadata.FrameDelaysMs[0]);
            Assert.Equal(4, state.Metadata.Hotspot.X);
            Assert.Equal(255, state.Frames[0].GetPixel(16, 16).A);
        }
        finally { state.Frames.ForEach(f => f.Dispose()); }
    }

    [Fact]
    public void Planned_sheet_ranges_respect_limits()
    {
        Assert.Equal([(0, 3)], PoiV2Store.PlannedSheetRanges(3, 64, 64));
        var ranges = PoiV2Store.PlannedSheetRanges(100, 256, 256, maxSide: 16384, maxPixels: 64_000_000);
        Assert.True(ranges.Count > 1);
        Assert.Equal(0, ranges[0].Start);
        Assert.Equal(100, ranges[^1].End);
    }

    [Fact]
    public void Importing_cur_and_ani_creates_a_valid_poi_theme()
    {
        var sourceDir = Path.Combine(_root, "source");
        Directory.CreateDirectory(sourceDir);
        using (var normal = MakeFrame(Color.Red))
            File.WriteAllBytes(Path.Combine(sourceDir, "Normal.cur"), WindowsCursorEncoder.CurFile(normal, 0, 0));
        using (var a = MakeFrame(Color.Blue))
        using (var b = MakeFrame(Color.Green))
            File.WriteAllBytes(Path.Combine(sourceDir, "Busy.ani"), WindowsCursorEncoder.AniFile([a, b], 0, 0, [100, 100]));

        var service = new CursorThemeImportService(Path.Combine(_root, "library"));
        var result = service.ImportCursorFiles([Path.Combine(sourceDir, "Normal.cur"), Path.Combine(sourceDir, "Busy.ani")], "Imported");

        Assert.Equal(2, result.StateCount);
        Assert.True(File.Exists(result.Theme.StoragePath));
        Assert.Equal(2, result.Theme.StateCount);
        Assert.Equal(3, result.Theme.FrameCount);
        using var archive = ZipFile.OpenRead(result.Theme.StoragePath);
        Assert.NotNull(archive.GetEntry("MousePointer.json"));
        Assert.NotNull(archive.GetEntry("MousePointer/Normal.json"));
        Assert.NotNull(archive.GetEntry("Windows/Normal.cur"));
        Assert.NotNull(archive.GetEntry("Windows/Busy.ani"));
        Assert.NotNull(archive.GetEntry("Windows/install.inf"));
        Assert.NotNull(archive.GetEntry("original/Normal.cur"));
        var root = JsonDocument.Parse(archive.GetEntry("MousePointer.json")!.Open()).RootElement;
        Assert.Equal(2, root.GetProperty("schemaVersion").GetInt32());
        Assert.Equal(64, root.GetProperty("derived").GetProperty("sourceHash").GetString()!.Length);
    }

    [Fact]
    public void Import_inf_uses_role_assignments_preserves_unknown_states_and_per_step_timing()
    {
        var dir = Directory.CreateDirectory(Path.Combine(_root, "source")).FullName;
        using var a = MakeFrame(Color.Red);
        using var b = MakeFrame(Color.Blue);
        var file = Path.Combine(dir, "custom.ani");
        File.WriteAllBytes(file, WindowsCursorEncoder.AniFile([a, b], 0, 0, [50, 200]));
        File.WriteAllBytes(Path.Combine(dir, "extra.cur"), WindowsCursorEncoder.CurFile(a, 0, 0));
        var inf = Path.Combine(dir, "install.inf");
        File.WriteAllText(inf, """
            [Scheme.Reg]
            HKCU,"Control Panel\Cursors\Schemes","test",,"%10%\%dir%\%other%,%10%\%dir%\%pointer%"
            [Wreg]
            HKCU,"Control Panel\Cursors",Wait,0x00020000,"%10%\%dir%\%pointer%"
            [Strings]
            pointer = "custom.ani"
            """, System.Text.Encoding.Unicode);
        var result = new CursorThemeImportService(Path.Combine(_root, "library")).ImportAny(inf);
        var details = ThemeDetailService.Read(result.Theme);
        Assert.Contains("extra", details.Metadata.AlternativeStates!);
        var state = Assert.Single(details.States, s => s.State == "Busy");
        Assert.Equal([50, 200], state.FrameDelaysMs);
        var frames = FrameImportService.Load([file]);
        try { Assert.Equal([50, 200], frames.DelaysMs); }
        finally { foreach (var frame in frames.Frames) frame.Dispose(); }
    }

    [Fact]
    public void Scheme_only_inf_keeps_missing_role_positions()
    {
        var path = Path.Combine(_root, "scheme.inf");
        File.WriteAllText(path, """
            [Scheme.Reg]
            HKCU,"Control Panel\Cursors\Schemes","Name",,",,%10%\%dir%\%busy%"
            [Strings]
            BUSY="有任务.ani"
            """);
        Assert.Equal("Working", CursorInf.Read(path)["有任务"]);
        Assert.Equal("Working", WindowsCursorMapping.StateForFileStem("AppStarting"));
    }

    [Fact]
    public void Recent_use_survives_reload_and_rename_and_is_removed_on_delete()
    {
        var store = new ThemeRecencyStore(_root);
        var time = DateTimeOffset.UtcNow;
        store.Mark("original.poi", time);
        store.Move("ORIGINAL.poi", "new.poi");
        var reloaded = new ThemeRecencyStore(_root);
        Assert.Equal(time, reloaded.Read()["New.poi"]);
        Assert.Single(reloaded.Read());
        reloaded.Move("new.poi");
        Assert.Empty(store.Read());
    }

    [Fact]
    public void Importing_an_unknown_file_is_rejected()
    {
        var service = new CursorThemeImportService(Path.Combine(_root, "library"));
        Assert.Throws<InvalidDataException>(() => service.ImportCursorFiles([Path.Combine(_root, "missing.cur")]));
    }

    [Fact]
    public void Source_hash_matches_reference_poi_when_present()
    {
        var reference = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
            "MousePointer", "SteamCloud", "default.poi");
        if (!File.Exists(reference)) return;
        var extract = Path.Combine(_root, "reference");
        ZipFile.ExtractToDirectory(reference, extract);
        // The reference file's derived.sourceHash is a derivationHash (includes templates/cover);
        // this checks the raw sourceHash that the macOS PoiV2Store.sourceHash returns for the same files.
        Assert.Equal("c5416e37d65093a78fec799ff75334c3ef770b78b4c8c634b327ea5bf73f8159", PoiV2Store.SourceHash(extract));
    }
}
