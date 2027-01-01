using System.Buffers.Binary;
using System.Drawing;
using System.Drawing.Imaging;
using System.IO.Compression;
using System.Text;
using MousePointer.Core.Linux;
using MousePointer.Core.Models;
using MousePointer.Core.Services;

namespace MousePointer.Core.Tests;

public sealed class EditorCoreTests : IDisposable
{
    private readonly string _root = Path.Combine(Path.GetTempPath(), "MousePointerEditorTests-" + Guid.NewGuid().ToString("N"));
    private readonly string _library;

    public EditorCoreTests()
    {
        _library = Path.Combine(_root, "library");
        Directory.CreateDirectory(_library);
    }

    public void Dispose() { try { Directory.Delete(_root, recursive: true); } catch { } }

    private static Bitmap Frame(int w = 32, int h = 32)
    {
        var bmp = new Bitmap(w, h, PixelFormat.Format32bppArgb);
        using var g = Graphics.FromImage(bmp);
        g.Clear(Color.Transparent);
        g.FillRectangle(Brushes.OrangeRed, w / 4, h / 4, w / 2, h / 2);
        return bmp;
    }

    [Fact]
    public void Assigning_an_alternative_preserves_both_states_with_original_timing_and_hotspot()
    {
        var theme = CursorThemeBuilder.CreateBlankTheme(_library, "Alternatives");
        using var frame = Frame();
        using (var editor = ThemeEditorSession.Open(theme))
        {
            editor.EditAlternative(null, "blue");
            editor.SaveState("blue", [frame, frame], [75, 135], 5, 7);
            editor.SaveState("Normal", [frame], [100], 1, 2);
            editor.AssignAlternative("blue", "Normal");
            Assert.Throws<InvalidDataException>(() => editor.AssignAlternative("Normal", "blue"));
            editor.Save();
        }
        using var reopened = ThemeEditorSession.Open(theme);
        foreach (var state in new[] { "blue", "Normal" })
        {
            var meta = PoiV2Store.TryReadStateMetadata(reopened.WorkingDirectory, state)!;
            Assert.Equal((5, 7), (meta.Hotspot.X, meta.Hotspot.Y));
            Assert.Equal(new double[] { 75, 135 }, meta.FrameDelaysMs);
        }
    }

    [Fact]
    public void Changing_hotspot_preserves_original_pixels_timing_and_extensions_after_reopen()
    {
        var theme = CursorThemeBuilder.CreateBlankTheme(_library, "Editable");
        using var frame = Frame(32, 24);
        frame.SetResolution(192, 192);
        byte[] original;
        using (var editor = ThemeEditorSession.Open(theme))
        {
            editor.SaveState("Normal", [frame, frame], [80, 120], 2, 3);
            var path = PoiV2Store.StateMetadataPath(editor.WorkingDirectory, "Normal");
            var json = System.Text.Json.Nodes.JsonNode.Parse(File.ReadAllText(path))!;
            json["extension"] = "keep";
            File.WriteAllText(path, json.ToJsonString());
            original = File.ReadAllBytes(PoiV2Store.SpriteSheetPath(editor.WorkingDirectory, "Normal.png"));
            editor.Save();
            Assert.False(editor.UpdateParameters("Normal", 2, 3));
            Assert.False(editor.HasChanges);
            Assert.True(editor.UpdateParameters("Normal", 10, 14));
            editor.Save();
            Assert.True(editor.UpdateParameters("Normal", 100, -1));
            editor.Save();
        }
        using var reopened = ThemeEditorSession.Open(theme);
        var folder = reopened.WorkingDirectory;
        var metadata = PoiV2Store.ReadStateMetadataFile(PoiV2Store.StateMetadataPath(folder, "Normal"));
        Assert.Equal((31, 0), (metadata.Hotspot.X, metadata.Hotspot.Y));
        Assert.Equal(new double[] { 80, 120 }, metadata.FrameDelaysMs);
        Assert.Contains("keep", File.ReadAllText(PoiV2Store.StateMetadataPath(folder, "Normal")));
        var sprite = PoiV2Store.SpriteSheetPath(folder, "Normal.png");
        Assert.Equal(original, File.ReadAllBytes(sprite));
        using var sheet = new Bitmap(sprite);
        Assert.Equal(frame.GetPixel(22, 16), sheet.GetPixel(22, 24 + 16));
        Assert.True(reopened.UpdateParameters("Normal", 31, 0, [50, 50]));
        Assert.Equal(original, File.ReadAllBytes(sprite));
        Assert.Equal(new double[] { 50, 50 }, PoiV2Store.TryReadStateMetadata(folder, "Normal")!.FrameDelaysMs);
    }

    [Fact]
    public void Hotspot_refresh_only_rewrites_affected_exports_and_preserves_state_order()
    {
        var theme = CursorThemeBuilder.CreateBlankTheme(_library, "Refresh");
        using var frame = Frame();
        using var editor = ThemeEditorSession.Open(theme);
        editor.SaveState("Normal", [frame], [100], 2, 3);
        editor.SaveState("Text", [frame], [100], 12, 13);
        editor.Metadata.States = ["Text", "Normal"];
        editor.Save();
        var win = Path.Combine(editor.WorkingDirectory, "Windows");
        var normalPath = Path.Combine(win, "Normal.cur");
        var textPath = Path.Combine(win, "Text.cur");
        var linux = Directory.GetFiles(Path.Combine(editor.WorkingDirectory, "Linux"), "left_ptr", SearchOption.AllDirectories).Single();
        var before = File.ReadAllBytes(normalPath);
        var linuxBefore = File.ReadAllBytes(linux);
        File.SetLastWriteTimeUtc(textPath, new DateTime(2015, 4, 3, 0, 0, 0, DateTimeKind.Utc));
        editor.UpdateParameters("Normal", 12, 15);
        editor.Save();
        Assert.NotEqual(before, File.ReadAllBytes(normalPath));
        Assert.NotEqual(linuxBefore, File.ReadAllBytes(linux));
        Assert.Equal(2015, File.GetLastWriteTimeUtc(textPath).Year);
        Assert.Equal(new[] { "Text", "Normal" }, editor.Metadata.States);
        Assert.Equal((ushort)12, BinaryPrimitives.ReadUInt16LittleEndian(File.ReadAllBytes(normalPath).AsSpan(10)));
        editor.RemoveState("Text");
        editor.Save();
        Assert.False(File.Exists(textPath));
    }

    [Fact]
    public void Duplicates_do_not_update_the_original_workshop_item_and_subscriptions_stay_read_only()
    {
        var steam = Path.Combine(_root, "workshop");
        var library = new CursorLibraryService(_library, steam);
        var theme = CursorThemeBuilder.CreateBlankTheme(_library, "Linked");
        PoiArchive.RewriteProjectMetadata(theme.StoragePath, m => m.Workshop = new ThemeWorkshopInfo
        {
            PublishedFileId = "123", SteamId = "456"
        });
        var source = Assert.Single(library.ListThemes());
        var local = library.DuplicateTheme(source);
        Assert.False(local.HasWorkshopInfo);
        Assert.Equal(123UL, CursorLibraryService.ReadPoi(source.StoragePath)!.WorkshopItemId);
        Directory.CreateDirectory(steam);
        File.Copy(source.StoragePath, Path.Combine(steam, "777.poi"));
        var subscription = library.ListThemes().Single(s => s.IsReadOnly);
        Assert.Equal(777UL, subscription.WorkshopItemId);
        Assert.Throws<InvalidDataException>(() => library.DuplicateTheme(subscription, 99));
        var copy = library.DuplicateTheme(subscription, 456);
        Assert.False(copy.HasWorkshopInfo);
        Assert.Equal(_library, Path.GetDirectoryName(copy.StoragePath));
        CursorLibraryService.DetachWorkshopItem(source, 789);
        Assert.True(CursorLibraryService.ReadPoi(source.StoragePath)!.HasWorkshopInfo);
        CursorLibraryService.DetachWorkshopItem(source, 123);
        Assert.False(CursorLibraryService.ReadPoi(source.StoragePath)!.HasWorkshopInfo);
    }

    [Fact]
    public void New_theme_is_created_as_empty_poi_and_rejects_duplicate_name()
    {
        var theme = CursorThemeBuilder.CreateBlankTheme(_library, "New Theme", "Author", "Desc");
        Assert.Equal("New Theme", theme.Name);
        Assert.Equal(0, theme.StateCount);
        Assert.Throws<InvalidDataException>(() => CursorThemeBuilder.CreateBlankTheme(_library, "New Theme"));
    }

    [Fact]
    public void Editor_session_saves_state_rebuilds_windows_and_repacks()
    {
        var theme = CursorThemeBuilder.CreateBlankTheme(_library, "Editable");
        using var session = ThemeEditorSession.Open(theme);
        using var frame = Frame();
        session.SaveState("Normal", [frame], [100], 2, 3);
        session.Save();

        var reloaded = Assert.Single(TestLibrary.Create(_library).ListThemes());
        Assert.Equal(1, reloaded.StateCount);
        Assert.Equal(1, reloaded.FrameCount);
        using var archive = ZipFile.OpenRead(reloaded.StoragePath);
        Assert.NotNull(archive.GetEntry("MousePointer/Normal.json"));
        Assert.NotNull(archive.GetEntry("MousePointer/Normal.png"));
        Assert.NotNull(archive.GetEntry("Windows/Normal.cur"));
        Assert.NotNull(archive.GetEntry("Windows/install.inf"));
        var states = session.LoadStates();
        try
        {
            var state = Assert.Single(states);
            Assert.Equal(2, state.Metadata.Hotspot.X);
            Assert.Equal(3, state.Metadata.Hotspot.Y);
        }
        finally { states.ToList().ForEach(s => s.Frames.ForEach(f => f.Dispose())); }
    }

    [Fact]
    public void Frame_import_normalizes_rectangular_images_to_square_and_adjusts_hotspot()
    {
        var a = Path.Combine(_root, "a.png");
        var b = Path.Combine(_root, "b.png");
        using (var first = Frame(60, 20))
            first.Save(a, ImageFormat.Png);
        using (var second = Frame(20, 50))
            second.Save(b, ImageFormat.Png);
        var loaded = FrameImportService.Load([a, b]);
        try
        {
            Assert.Equal(60, loaded.Frames[0].Width);
            Assert.Equal(60, loaded.Frames[0].Height);
            Assert.Equal(0, loaded.HotspotX);
            Assert.Equal(20, loaded.HotspotY);
        }
        finally { loaded.Frames.ForEach(f => f.Dispose()); }
    }

    [Fact]
    public void Editor_session_preserves_multi_frame_state_and_ani_derived()
    {
        var theme = CursorThemeBuilder.CreateBlankTheme(_library, "Animated");
        using (var session = ThemeEditorSession.Open(theme))
        using (var a = Frame())
        using (var b = Frame())
        {
            session.SaveState("Busy", [a, b], [80, 120], 1, 2);
            session.Save();
        }
        var reloaded = Assert.Single(TestLibrary.Create(_library).ListThemes());
        using var reopened = ThemeEditorSession.Open(reloaded);
        var states = reopened.LoadStates();
        try
        {
            var busy = Assert.Single(states);
            Assert.Equal(2, busy.Metadata.FrameCount);
            Assert.Equal([80.0, 120.0], busy.Metadata.FrameDelaysMs);
            Assert.Equal(2, busy.Frames.Count);
        }
        finally { states.ToList().ForEach(s => s.Frames.ForEach(f => f.Dispose())); }
        using var archive = ZipFile.OpenRead(reloaded.StoragePath);
        Assert.NotNull(archive.GetEntry("Windows/Busy.ani"));
    }

    [Fact]
    public void Export_creates_poi_without_original_and_windows_folder()
    {
        var theme = CursorThemeBuilder.CreateBlankTheme(_library, "Exportable");
        using (var session = ThemeEditorSession.Open(theme))
        using (var frame = Frame())
        {
            session.SaveState("Normal", [frame], [100], 0, 0);
            session.Save();
        }
        var saved = Assert.Single(TestLibrary.Create(_library).ListThemes());
        var outDir = Path.Combine(_root, "out");
        var poi = ThemeExportService.ExportPoi(saved, outDir);
        using (var archive = ZipFile.OpenRead(poi))
        {
            Assert.NotNull(archive.GetEntry("MousePointer.json"));
            Assert.NotNull(archive.GetEntry("Windows/Normal.cur"));
            Assert.Null(archive.GetEntry("original/Normal.cur"));
        }
        var folder = ThemeExportService.ExportWindowsFolder(saved, outDir);
        Assert.True(File.Exists(Path.Combine(folder, "Normal.cur")));
        Assert.True(File.Exists(Path.Combine(folder, "install.inf")));
    }

    [Fact]
    public void Editor_save_builds_valid_xcursor_files_and_linux_export_zip()
    {
        var theme = CursorThemeBuilder.CreateBlankTheme(_library, "LinuxTheme");
        using (var session = ThemeEditorSession.Open(theme))
        using (var a = Frame())
        using (var b = Frame())
        {
            session.SaveState("Normal", [a, b], [100, 100], 5, 10);
            session.Save();
        }
        var saved = Assert.Single(TestLibrary.Create(_library).ListThemes());
        using (var archive = ZipFile.OpenRead(saved.StoragePath))
        {
            Assert.NotNull(archive.GetEntry("Linux/install.sh"));
            Assert.NotNull(archive.GetEntry("Linux/安装说明.txt"));
            var left = archive.GetEntry("Linux/LinuxTheme/cursors/left_ptr");
            Assert.NotNull(left);
            Assert.NotNull(archive.GetEntry("Linux/LinuxTheme/cursors/default"));
            Assert.NotNull(archive.GetEntry("Linux/LinuxTheme/index.theme"));
            using var stream = left!.Open(); using var ms = new MemoryStream(); stream.CopyTo(ms);
            var data = ms.ToArray();
            Assert.Equal("Xcur", Encoding.ASCII.GetString(data, 0, 4));
            Assert.Equal(16u, BinaryPrimitives.ReadUInt32LittleEndian(data.AsSpan(4)));
            Assert.Equal(2u, BinaryPrimitives.ReadUInt32LittleEndian(data.AsSpan(12)));
            var pos = (int)BinaryPrimitives.ReadUInt32LittleEndian(data.AsSpan(16 + 8));
            Assert.Equal(24u, BinaryPrimitives.ReadUInt32LittleEndian(data.AsSpan(16 + 4)));
            Assert.Equal(24u, BinaryPrimitives.ReadUInt32LittleEndian(data.AsSpan(pos + 16)));
            Assert.Equal(100u, BinaryPrimitives.ReadUInt32LittleEndian(data.AsSpan(pos + 32)));
            Assert.Equal(2 * (36 + 24 * 24 * 4), data.Length - pos);
            
        }

        var outDir = Path.Combine(_root, "linux-out");
        var zip = ThemeExportService.ExportLinuxZip(saved, outDir);
        using var exported = ZipFile.OpenRead(zip);
        Assert.NotNull(exported.GetEntry("Linux/LinuxTheme/cursors/left_ptr"));
    }

    [Fact]
    public void Editor_session_can_open_and_save_a_folder_theme()
    {
        var folder = Path.Combine(_library, "Folder Editable");
        Directory.CreateDirectory(Path.Combine(folder, "MousePointer"));
        var meta = new MousePointer.Core.Models.ThemeMetadata { SchemaVersion = 2, Name = "Folder Editable", Version = "1.0", States = ["Normal"] };
        MousePointer.Core.Models.PoiV2Store.WriteProject(folder, meta);
        var service = TestLibrary.Create(_library);
        var theme = Assert.Single(service.ListThemes());
        using (var session = ThemeEditorSession.Open(theme))
        using (var frame = Frame())
        {
            Assert.Equal("Folder Editable", session.Summary.Name);
            session.SaveState("Normal", [frame], [100], 1, 1);
            session.Save();
        }
        Assert.True(Directory.Exists(folder));
        var saved = Assert.Single(service.ListThemes());
        Assert.Equal(ThemeStorageKind.Folder, saved.StorageKind);
        Assert.True(File.Exists(Path.Combine(folder, "MousePointer", "Normal.json")));
        Assert.True(File.Exists(Path.Combine(folder, "Windows", "Normal.cur")));
        Assert.True(File.Exists(Path.Combine(folder, "Linux", "Folder Editable", "cursors", "left_ptr")));
    }

    [Fact]
    public void Sprite_sheet_guessing_and_slicing_handles_vertical_and_horizontal_sheets()
    {
        using (var vertical = new Bitmap(32, 256, System.Drawing.Imaging.PixelFormat.Format32bppArgb))
        using (var horizontal = new Bitmap(256, 32, System.Drawing.Imaging.PixelFormat.Format32bppArgb))
        {
            Assert.Equal((8, 1), SpriteSheetImportService.Guess(vertical));
            Assert.Equal((1, 8), SpriteSheetImportService.Guess(horizontal));
            var frames = SpriteSheetImportService.Slice(vertical, 8, 1);
            try { Assert.Equal(8, frames.Count); Assert.All(frames, f => { Assert.Equal(32, f.Width); Assert.Equal(32, f.Height); }); }
            finally { frames.ForEach(f => f.Dispose()); }
            Assert.Throws<InvalidDataException>(() => SpriteSheetImportService.Slice(vertical, 3, 1));
        }
    }

    [Fact]
    public void Sprite_detector_finds_a_repeating_horizontal_strip_but_not_a_single_symbol()
    {
        using (var strip = new Bitmap(256, 32, System.Drawing.Imaging.PixelFormat.Format32bppArgb))
        {
            using (var g = Graphics.FromImage(strip))
            {
                g.Clear(Color.Transparent);
                for (var i = 0; i < 8; i++)
                    g.FillRectangle(i % 2 == 0 ? Brushes.Red : Brushes.Blue, i * 32 + 6 + (i % 3), 6, 16, 18);
            }
            var candidate = SpriteSheetDetector.Detect(strip);
            Assert.NotNull(candidate);
            Assert.Equal(8, candidate!.Columns);
            Assert.Equal(1, candidate.Rows);
        }
        using (var single = new Bitmap(64, 64, System.Drawing.Imaging.PixelFormat.Format32bppArgb))
        {
            using (var g = Graphics.FromImage(single)) { g.Clear(Color.Transparent); g.FillEllipse(Brushes.Green, 12, 12, 40, 40); }
            Assert.Null(SpriteSheetDetector.Detect(single));
        }
    }

    [Fact]
    public void Animation_service_returns_all_states_with_frame_pngs_and_delays()
    {
        var theme = CursorThemeBuilder.CreateBlankTheme(_root, "Animated Theme");
        using (var session = ThemeEditorSession.Open(theme))
        {
            foreach (var state in new[] { "Normal", "Text" })
            {
                var frames = new List<Bitmap>();
                try
                {
                    for (var i = 0; i < 2; i++)
                    {
                        var frame = new Bitmap(16, 16, System.Drawing.Imaging.PixelFormat.Format32bppArgb);
                        using (var g = Graphics.FromImage(frame)) { g.Clear(Color.Transparent); g.FillRectangle(i == 0 ? Brushes.Red : Brushes.Blue, 2, 2, 12, 12); }
                        frames.Add(frame);
                    }
                    session.SaveState(state, frames, [80, 120], 0, 0);
                }
                finally { frames.ForEach(f => f.Dispose()); }
            }
            session.Save();
        }
        var saved = Assert.Single(TestLibrary.Create(_root).ListThemes());
        var data = ThemeAnimationService.Load(saved);
        Assert.Equal(2, data.Count);
        var normal = Assert.Single(data, s => s.Name == "Normal");
        Assert.Equal(2, normal.Frames.Count);
        Assert.Equal(80, normal.Frames[0].DelayMs);
        Assert.Equal(120, normal.Frames[1].DelayMs);
        Assert.True(normal.Frames[0].Png.Length > 0);
    }

    [Fact]
    public void Viewing_states_and_reverting_metadata_does_not_repack()
    {
        var theme = CursorThemeBuilder.CreateBlankTheme(_library, "ReadOnlyVisit");
        using var session = ThemeEditorSession.Open(theme);
        using var frame = Frame();
        session.SaveState("Normal", [frame], [100], 1, 2);
        Assert.True(session.HasChanges);
        session.Save();
        var before = File.ReadAllBytes(theme.StoragePath);
        File.SetLastWriteTimeUtc(theme.StoragePath, DateTime.UtcNow.AddDays(-1));
        var stamp = File.GetLastWriteTimeUtc(theme.StoragePath);
        using var visit = ThemeEditorSession.Open(theme);
        var saved = visit.Metadata.Name;
        visit.Metadata.Name = "Other";
        Assert.True(visit.HasChanges);
        visit.Metadata.Name = saved;
        Assert.False(visit.HasChanges);
        visit.Save();
        Assert.Equal(stamp, File.GetLastWriteTimeUtc(theme.StoragePath));
        Assert.Equal(before, File.ReadAllBytes(theme.StoragePath));
    }

    [Fact]
    public void Alternative_states_survive_reopen_and_cannot_overwrite_a_standard_state()
    {
        var theme = CursorThemeBuilder.CreateBlankTheme(_library, "Alternatives");
        using var session = ThemeEditorSession.Open(theme);
        using var frame = Frame();
        session.EditAlternative(null, "Test");
        session.SaveState("Test", [frame], [100], 1, 2);
        Assert.Throws<InvalidDataException>(() => session.EditAlternative("Test", "Normal"));
        Assert.Throws<InvalidDataException>(() => session.EditAlternative(null, "../outside"));
        session.EditAlternative("Test", "Other");
        session.Save();
        using var reopened = ThemeEditorSession.Open(theme);
        Assert.Equal(["Other"], reopened.Metadata.AlternativeStates);
        Assert.Equal(2, PoiV2Store.TryReadStateMetadata(reopened.WorkingDirectory, "Other")?.Hotspot.Y);
        Assert.Null(PoiV2Store.TryReadStateMetadata(reopened.WorkingDirectory, "Test"));
    }

    [Fact]
    public void Custom_cover_is_used_for_main_preview_and_remains_a_local_project()
    {
        var theme = CursorThemeBuilder.CreateBlankTheme(_library, "Poster");
        using var session = ThemeEditorSession.Open(theme);
        using var frame = Frame();
        session.SaveState("Normal", [frame], [100], 1, 2);
        using var image = Frame(160, 160);
        using var data = new MemoryStream();
        image.Save(data, ImageFormat.Png);
        session.SetPoster(data.ToArray());
        session.Save();
        Assert.False(session.Summary.HasWorkshopInfo);
        var set = WorkshopPackager.StagePreviews(session.Summary, Path.Combine(_root, "previews"));
        using var main = new Bitmap(set.Main);
        Assert.Equal(160, main.Width);
        Assert.Equal(3, set.Additional.Count);
        session.SetPoster(null);
        session.Save();
        Assert.Null(session.Metadata.Workshop?.CustomPosterFile);
    }

    [Fact]
    public void Empty_project_can_save_metadata_and_discard_a_failed_form_save()
    {
        var theme = CursorThemeBuilder.CreateBlankTheme(_library, "Start");
        using var editor = ThemeEditorSession.Open(theme);
        editor.SaveProjectInfo(draft => draft.Description = "Saved", false, null);
        using (var reopened = ThemeEditorSession.Open(theme))
            Assert.Equal("Saved", reopened.Metadata.Description);
        var bytes = File.ReadAllBytes(theme.StoragePath);
        using (File.Open(theme.StoragePath, FileMode.Open, FileAccess.Read, FileShare.None))
        {
            var error = Record.Exception(() => editor.SaveProjectInfo(draft => draft.Description = "Discard", true, [1, 2]));
            Assert.True(error is IOException or UnauthorizedAccessException, error?.Message);
        }
        Assert.Equal("Saved", editor.Metadata.Description);
        Assert.False(editor.HasChanges);
        Assert.False(File.Exists(Path.Combine(editor.WorkingDirectory, "workshop-poster.png")));
        editor.Save();
        Assert.Equal(bytes, File.ReadAllBytes(theme.StoragePath));
    }

    [Fact]
    public void Display_order_survives_form_save_and_is_used_for_previews()
    {
        var theme = CursorThemeBuilder.CreateBlankTheme(_library, "Order");
        using var editor = ThemeEditorSession.Open(theme);
        using var frame = Frame();
        editor.SaveState("Normal", [frame], [100], 1, 1);
        editor.SaveState("Busy", [frame], [100], 1, 1);
        editor.Metadata.States = ["Busy", "Normal"];
        editor.SaveProjectInfo(draft => draft.Author = "Artist", false, null);
        using var reopened = ThemeEditorSession.Open(theme);
        var states = WorkshopPackager.ReadPreviewStates(reopened.WorkingDirectory, reopened.Metadata);
        try { Assert.Equal(["Busy", "Normal"], states.Select(s => s.Metadata.State)); }
        finally { foreach (var state in states) foreach (var bitmap in state.Frames) bitmap.Dispose(); }
    }
}
