using System.Drawing;
using System.IO.Compression;
using MousePointer.Core.Services;
using MousePointer.Core.Windows;

namespace MousePointer.Core.Tests;

public sealed class CursorAlignmentTests : IDisposable
{
    private readonly string _root = Directory.CreateTempSubdirectory("PointerTests-").FullName;
    private sealed record Sample(string File, string State);
    private Bitmap? _frame;
    private string Library => Path.Combine(_root, "library");
    private string Input => Directory.CreateDirectory(Path.Combine(_root, "input")).FullName;

    public void Dispose()
    {
        _frame?.Dispose();
        Directory.Delete(_root, recursive: true);
    }

    private string Write(string name, int x = 1, params double[] delays)
    {
        // 文件名匹配用例不依赖 GDI+。需要合成图像时再创建测试帧。
        if (_frame is null)
        {
            _frame = new Bitmap(32, 32);
            using var g = Graphics.FromImage(_frame);
            g.Clear(Color.DeepSkyBlue);
        }
        var path = Path.Combine(Input, name);
        File.WriteAllBytes(path, delays.Length == 0
            ? WindowsCursorEncoder.CurFile(_frame, x, 5, [32])
            : WindowsCursorEncoder.AniFile(Enumerable.Repeat(_frame, delays.Length).ToList(), x, 5, delays, [32]));
        return path;
    }

    [Fact]
    public void Folder_zip_files_and_editor_use_the_same_mixed_language_names()
    {
        var path = Path.Combine(AppContext.BaseDirectory, "Fixtures", "PointerNames.json");
        var samples = System.Text.Json.JsonSerializer.Deserialize<Sample[]>(File.ReadAllBytes(path),
            new System.Text.Json.JsonSerializerOptions { PropertyNameCaseInsensitive = true })!;
        Assert.NotEmpty(samples);
        var files = new List<string>();
        for (var i = 0; i < samples.Length; i++)
        {
            var (name, state) = samples[i];
            var file = Write(name, i, name.EndsWith(".ani") ? Enumerable.Repeat(100.0, i + 2).ToArray() : []);
            files.Add(file);
            Assert.Equal(state, WindowsCursorMapping.StateForDrop(file));
        }

        var importer = new CursorThemeImportService(Library);
        var zip = Path.Combine(_root, "input.zip");
        ZipFile.CreateFromDirectory(Input, zip);
        foreach (var result in new[] { importer.ImportAny(Input), importer.ImportAny(zip, "Zip"),
                     importer.ImportCursorFiles(files, "Multiple") })
        {
            var states = ThemeDetailService.Read(result.Theme).States.ToDictionary(s => s.State);
            Assert.Equal(samples.Length, states.Count);
            for (var i = 0; i < samples.Length; i++)
            {
                var state = states[samples[i].State];
                Assert.Equal(i, state.Hotspot.X);
                Assert.Equal(samples[i].File.EndsWith(".ani") ? i + 2 : 1, state.FrameCount);
            }
        }
        foreach (var file in files)
        {
            var result = importer.ImportAny(file, Path.GetFileNameWithoutExtension(file));
            Assert.Equal(WindowsCursorMapping.StateForDrop(file), Assert.Single(ThemeDetailService.Read(result.Theme).States).State);
        }
    }

    [Theory]
    [InlineData("夜航.app_starting.v2", "Working")]
    [InlineData("27_up_arrow_浅灰", "Alternate")]
    [InlineData("网格 [size_nwse] 3", "Diagonal1")]
    [InlineData("工坊练习.pen.描边", "Handwriting")]
    [InlineData("01-Open-Hand", "Grab")]
    [InlineData("theme_vertical_text_select_2", "VerticalText")]
    [InlineData("01.手写输入", "Handwriting")]
    [InlineData("后台运行", "Working")]
    [InlineData("07_精确选择", "Precision")]
    [InlineData("IDC_IBEAM", "Text")]
    [InlineData("Hand_链接选择_雾面", "Link")]
    [InlineData("03_Copy", "Copy")]
    [InlineData("01Arrow", "Normal")]
    [InlineData("Busy02", "Busy")]
    [InlineData("04_dgn2", "Diagonal2")]
    [InlineData("Busy - Copy (2)", "Busy")]
    [InlineData("01", null)]
    [InlineData("24-MyArtwork", null)]
    [InlineData("Moonlight", null)]
    [InlineData("No Name", null)]
    [InlineData("Work In Progress", null)]
    [InlineData("Arrow-Help", null)]
    [InlineData("No-Help", null)]
    [InlineData("手写输入-Hand", null)]
    [InlineData("NotBusy", null)]
    [InlineData("MyArtwork - Copy (2)", null)]
    public void Match_complete_phrases_without_guessing_conflicting_states(string stem, string? expected)
    {
        Assert.Equal(expected, WindowsCursorMapping.StateForFileStem(stem));
        Assert.Equal(expected, WindowsCursorMapping.StateForDrop(stem + ".cur"));
    }

    [Fact]
    public void Partial_inf_overrides_per_role_then_exact_names_precede_inferred_names()
    {
        File.WriteAllText(Path.Combine(Input, "Install.inf"), """
            [Scheme.Reg]
            HKCU,"Control Panel\Cursors\Schemes","%SCHEME_NAME%",,"%10%\%CUR_DIR%\%my-file%,%helper%,%slot_C%,,%aimMark%,,%inkTool%,%lock.v2%"
            [Wreg]
            HKCU,"Control Panel\Cursors",Help,0x00020000,"%10%\%CUR_DIR%\forced.cur"
            HKCU,"Control Panel\Cursors",AppStarting,,"%unknown%"
            [Strings]
            CUR_DIR="Cursors\Theme"
            SCHEME_NAME="DoNotMap"
            my-file="Busy.cur"
            helper="ignored.cur"
            slot_C="unknown1.ani"
            aimMark="unknown2.cur"
            inkTool="unknown3.cur"
            lock.v2=unknown4.cur
            """);
        Write("Busy.cur", 9);
        Write("草图_Arrow_4.cur", 3);
        Write("Arrow.cur", 6);
        Write("forced.cur", 4);
        Write("正文_IBeam_5.cur");
        Write("Hand-Arrow.cur");
        Write("unknown1.ani", 8, 50, 200);
        foreach (var n in new[] { 2, 3, 4 }) Write($"unknown{n}.cur", n);

        var result = new CursorThemeImportService(Library).ImportAny(Input);
        var details = ThemeDetailService.Read(result.Theme);
        var states = details.States.ToDictionary(s => s.State);
        Assert.Equal(10, states.Count);
        Assert.Equal(9, states["Normal"].Hotspot.X);
        Assert.Equal(6, states["Normal 2"].Hotspot.X);
        Assert.Equal(3, states["Normal 3"].Hotspot.X);
        Assert.Equal(4, states["Help"].Hotspot.X);
        Assert.Equal([50, 200], states["Working"].FrameDelaysMs);
        Assert.Equal(2, states["Precision"].Hotspot.X);
        Assert.Equal(3, states["Handwriting"].Hotspot.X);
        Assert.Equal(4, states["Unavailable"].Hotspot.X);
        Assert.Contains("Text", states.Keys);
        Assert.Contains("Hand-Arrow", details.Metadata.AlternativeStates!);
        Assert.Contains("Normal 2", details.Metadata.AlternativeStates!);
        Assert.Empty(WindowsCursorMapping.BuildRoleFileMap(["Normal 2.cur", "草图_Arrow_4.cur", "Hand-Arrow.cur"]));
    }

    [Fact]
    public void Selected_inf_swaps_sibling_cur_and_ani_and_export_preserves_the_selection()
    {
        Write("Icon.cur", 4);
        Write("Icon.ani", 7, 50, 200);
        foreach (var alternate in new[] { true, false })
            File.WriteAllText(Path.Combine(Input, alternate ? "Alternate.inf" : "Install.inf"), $"""
                [Wreg]
                HKCU,"Control Panel\Cursors",Arrow,,"Icon.{(alternate ? "ani" : "cur")}"
                HKCU,"Control Panel\Cursors",Wait,,"Icon.{(alternate ? "cur" : "ani")}"
                """, new System.Text.UnicodeEncoding(false, false));
        var importer = new CursorThemeImportService(Library);
        foreach (var alternate in new[] { false, true })
        {
            var path = alternate ? Path.Combine(Input, "Alternate.inf") : Input;
            var theme = importer.ImportAny(path, alternate ? "Selected" : "Default").Theme;
            var states = ThemeDetailService.Read(theme).States.ToDictionary(s => s.State);
            var animated = alternate ? "Normal" : "Busy";
            var still = alternate ? "Busy" : "Normal";
            Assert.Equal(2, states[animated].FrameCount);
            Assert.Equal(4, states[still].Hotspot.X);
            var folder = ThemeExportService.ExportWindowsFolder(theme, _root);
            Assert.True(File.Exists(Path.Combine(folder, still + ".cur")));
            CheckAnimation(Path.Combine(folder, animated + ".ani"), 7);
        }
    }

    private static void CheckAnimation(string file, int x)
    {
        var cursor = CursorBinaryParser.ParseFile(file);
        try
        {
            Assert.Equal([50, 200], cursor.FrameDelaysMs);
            Assert.Equal((x, 5), (cursor.HotspotX, cursor.HotspotY));
        }
        finally { cursor.Frames.ForEach(f => f.Dispose()); }
    }

    [Fact]
    public void Replacing_animation_and_editing_only_the_hotspot_survive_reopening_and_export()
    {
        var theme = new CursorThemeImportService(Library).ImportAny(Write("Busy.ani", 2, 100, 100), "自定义 · 旧名称").Theme;
        var previous = Assert.Single(ThemeDetailService.Read(theme).States);
        var frames = FrameImportService.Load([Write("New.ani", 7, 50, 200)]).ForReplacement(previous);
        try
        {
            Assert.Equal([50, 200], frames.WithFallbackTiming(previous.FrameDelaysMs).DelaysMs);
            using var session = ThemeEditorSession.Open(theme);
            session.SaveState("Busy", frames.Frames, frames.DelaysMs, frames.HotspotX, frames.HotspotY);
            session.Save();
        }
        finally { frames.Frames.ForEach(f => f.Dispose()); }
        foreach (var x in new[] { 7, 9 })
        {
            if (x == 9)
            {
                using var session = ThemeEditorSession.Open(theme);
                Assert.True(session.UpdateParameters("Busy", x, 5));
                session.Save();
            }
            theme = Assert.Single(TestLibrary.Create(Library).ListThemes());
            Assert.Equal("自定义 · 旧名称", theme.Name);
            var saved = Assert.Single(ThemeDetailService.Read(theme).States);
            Assert.Equal([50, 200], saved.FrameDelaysMs);
            Assert.Equal(x, saved.Hotspot.X);
            CheckAnimation(Path.Combine(ThemeExportService.ExportWindowsFolder(theme, _root), "Busy.ani"), x);
        }
    }

    [Fact]
    public void Bare_legacy_variables_and_ansi_filenames_work_without_conflating_separators()
    {
        Write("café-bleu.cur", 3);
        Write("café_bleu.cur", 8);
        Write("Busy.cur", 7);
        var path = Path.Combine(Input, "Install.inf");
        File.WriteAllText(path, """
            [Wreg]
            HKCU,"Control Panel\Cursors",Arrow,,"%pointer%"
            HKCU,"Control Panel\Cursors",Help,,"café_bleu.cur"
            HKCU,"Control Panel\Cursors",Wait,,"%SCHEME_NAME%"
            [Strings]
            pointer="café-bleu"
            SCHEME_NAME="café_bleu.cur"
            """, System.Text.Encoding.Latin1);
        var result = new CursorThemeImportService(Library).ImportAny(path);
        var states = ThemeDetailService.Read(result.Theme).States.ToDictionary(s => s.State);
        Assert.Equal(3, states["Normal"].Hotspot.X);
        Assert.Equal(8, states["Help"].Hotspot.X);
        Assert.Equal(7, states["Busy"].Hotspot.X);
    }

    [Fact]
    public void Untimed_images_inherit_editor_parameters_and_padded_cur_keeps_its_own_hotspot()
    {
        var theme = new CursorThemeImportService(Library).ImportAny(Write("Busy.ani", 7, 50, 200)).Theme;
        var previous = Assert.Single(ThemeDetailService.Read(theme).States);
        var png = Path.Combine(Input, "frame.png");
        using (var wide = new Bitmap(60, 32)) wide.Save(png, System.Drawing.Imaging.ImageFormat.Png);
        var images = FrameImportService.Load([png, png]).ForReplacement(previous);
        try
        {
            Assert.Equal([125, 125], images.DelaysMs);
            Assert.Equal((7, 5), (images.HotspotX, images.HotspotY));
        }
        finally { images.Frames.ForEach(f => f.Dispose()); }
        var mixed = FrameImportService.Load([png, Write("Busy_2.cur", 3)]).ForReplacement(previous);
        try
        {
            Assert.Equal((17, 19), (mixed.HotspotX, mixed.HotspotY));
            Assert.All(mixed.Frames, frame => Assert.Equal(new Size(60, 60), frame.Size));
        }
        finally { mixed.Frames.ForEach(f => f.Dispose()); }
    }

    [Fact]
    public void Duplicate_drop_combines_numbered_frames_without_losing_animation_timing()
    {
        var files = new[] { Write("Busy_10.ani", 8, 50, 200), Write("Busy_2.cur", 3) };
        var group = Assert.Single(files.GroupBy(WindowsCursorMapping.StateForDrop));
        Assert.Equal("Busy", group.Key);
        var loaded = FrameImportService.Load(group.OrderBy(f => Path.GetFileName(f), NaturalNameOrder.Instance).ToList());
        try
        {
            Assert.Equal(3, loaded.HotspotX);
            Assert.Equal(3, loaded.Frames.Count);
            Assert.Equal([125, 50, 200], loaded.DelaysMs);
        }
        finally { loaded.Frames.ForEach(f => f.Dispose()); }
    }
}
