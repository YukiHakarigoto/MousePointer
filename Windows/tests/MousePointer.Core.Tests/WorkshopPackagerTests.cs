using System.Drawing;
using System.Drawing.Imaging;
using System.IO.Compression;
using MousePointer.Core.Models;
using MousePointer.Core.Services;

namespace MousePointer.Core.Tests;

public sealed class WorkshopPackagerTests : IDisposable
{
    private readonly string _root = Path.Combine(Path.GetTempPath(), "MousePointerPublishTests-" + Guid.NewGuid().ToString("N"));
    public WorkshopPackagerTests() => Directory.CreateDirectory(_root);
    public void Dispose() { try { Directory.Delete(_root, recursive: true); } catch { } }

    [Fact]
    public void Stage_content_contains_only_manifest_and_source_directory()
    {
        var theme = CursorThemeBuilder.CreateBlankTheme(_root, "Publish Me");
        using (var session = ThemeEditorSession.Open(theme))
        using (var frame = new Bitmap(32, 32, PixelFormat.Format32bppArgb))
        {
            using (var g = Graphics.FromImage(frame)) { g.Clear(Color.Transparent); g.FillEllipse(Brushes.Teal, 4, 4, 24, 24); }
            session.SaveState("Normal", [frame], [100], 2, 3);
            session.Save();
        }
        var saved = Assert.Single(TestLibrary.Create(_root).ListThemes());
        var dest = Path.Combine(_root, "out", "pointer.poi");
        WorkshopPackager.StageContent(saved, dest);
        using var archive = ZipFile.OpenRead(dest);
        Assert.NotNull(archive.GetEntry("MousePointer.json"));
        Assert.NotNull(archive.GetEntry("MousePointer/Normal.json"));
        Assert.NotNull(archive.GetEntry("MousePointer/Normal.png"));
        Assert.DoesNotContain(archive.Entries, e => e.FullName.StartsWith("Windows/") || e.FullName.StartsWith("Linux/") || e.FullName.StartsWith("original/"));
        using var stream = archive.GetEntry("MousePointer.json")!.Open();
        var project = System.Text.Json.JsonSerializer.Deserialize<ThemeMetadata>(stream, PoiV2Store.JsonOptions)!;
        Assert.Null(project.Derived);
        Assert.Null(project.Workshop);
        Assert.Equal(2, project.SchemaVersion);
        Assert.Equal(["Normal"], project.States);
    }

    [Fact]
    public void Trimmed_workshop_content_rebuilds_derivatives_without_changing_the_source()
    {
        var theme = CursorThemeBuilder.CreateBlankTheme(_root, "Pointer");
        using (var session = ThemeEditorSession.Open(theme))
        using (var frame = new Bitmap(32, 32))
        {
            session.SaveState("Normal", [frame], [100], 4, 7);
            session.Save();
        }
        var source = Path.Combine(_root, "steam", "pointer.poi");
        WorkshopPackager.StageContent(theme, source);
        var original = File.ReadAllBytes(source);
        var destination = Path.Combine(_root, "library", "42.poi");
        WorkshopPackager.InstallContent(source, destination);
        using (var copy = ZipFile.OpenRead(destination))
        {
            Assert.NotNull(copy.GetEntry("Windows/Normal.cur"));
            Assert.NotNull(copy.GetEntry("Windows/install.inf"));
            Assert.Contains(copy.Entries, entry => entry.FullName.StartsWith("Linux/"));
        }
        var downloaded = CursorLibraryService.ReadPoi(source)!;
        var windows = ThemeExportService.ExportWindowsFolder(downloaded, Path.Combine(_root, "exports"));
        Assert.True(File.Exists(Path.Combine(windows, "Normal.cur")));
        Assert.Equal(original, File.ReadAllBytes(source));
        var installed = File.ReadAllBytes(destination);
        File.WriteAllText(source, "invalid");
        Assert.Throws<InvalidDataException>(() => WorkshopPackager.InstallContent(source, destination));
        Assert.Equal(installed, File.ReadAllBytes(destination));
    }

    [Fact]
    public void Stage_preview_writes_a_square_image_under_one_megabyte()
    {
        var theme = CursorThemeBuilder.CreateBlankTheme(_root, "Preview Theme");
        using (var session = ThemeEditorSession.Open(theme))
        using (var frame = new Bitmap(32, 32, PixelFormat.Format32bppArgb))
        {
            using (var g = Graphics.FromImage(frame)) { g.Clear(Color.Transparent); g.FillRectangle(Brushes.CornflowerBlue, 6, 6, 20, 20); }
            session.SaveState("Normal", [frame], [100], 0, 0);
            session.Save();
        }
        var saved = Assert.Single(TestLibrary.Create(_root).ListThemes());
        var preview = WorkshopPackager.StagePreview(saved, Path.Combine(_root, "work"));
        Assert.True(File.Exists(preview));
        Assert.True(new FileInfo(preview).Length < 1_000_000);
        using var bmp = new Bitmap(preview);
        Assert.Equal(1024, bmp.Width);
        Assert.Equal(1024, bmp.Height);
    }

    [Fact]
    public void Stage_additional_previews_writes_three_named_png_files()
    {
        var theme = CursorThemeBuilder.CreateBlankTheme(_root, "Gallery Theme");
        using (var session = ThemeEditorSession.Open(theme))
        using (var frame = new Bitmap(32, 32, PixelFormat.Format32bppArgb))
        {
            using (var g = Graphics.FromImage(frame)) { g.Clear(Color.Transparent); g.FillRectangle(Brushes.Gold, 4, 4, 24, 24); }
            session.SaveState("Normal", [frame], [100], 0, 0);
            session.Save();
        }
        var saved = Assert.Single(TestLibrary.Create(_root).ListThemes());
        var work = Path.Combine(_root, "gallery");
        var main = WorkshopPackager.StagePreview(saved, work);
        var extra = WorkshopPackager.StageAdditionalPreviews(saved, work, main);
        Assert.Equal(3, extra.Count);
        Assert.Equal(["MousePointer-gallery-overview.png", "MousePointer-app-cover.png", "MousePointer-app-states.png"], extra.Select(Path.GetFileName));
        foreach (var path in extra)
        {
            Assert.True(File.Exists(path));
            using var bmp = new Bitmap(path);
            Assert.True(bmp.Width > 0 && bmp.Height > 0);
        }
    }

    [Fact]
    public void Previews_follow_macos_layout_and_transparency_contract()
    {
        var theme = CursorThemeBuilder.CreateBlankTheme(_root, "Gallery Layout");
        using (var session = ThemeEditorSession.Open(theme))
        {
            foreach (var state in new[] { "Normal", "Text", "Busy" })
            using (var frame = new Bitmap(32, 32, PixelFormat.Format32bppArgb))
            {
                using (var g = Graphics.FromImage(frame)) { g.Clear(Color.Transparent); g.FillRectangle(Brushes.OrangeRed, 4, 4, 24, 24); }
                session.SaveState(state, [frame], [100], 0, 0);
            }
            session.Save();
        }
        var saved = Assert.Single(TestLibrary.Create(_root).ListThemes());
        var work = Path.Combine(_root, "layout");
        var set = WorkshopPackager.StagePreviews(saved, work);
        using (var main = new Bitmap(set.Main))
        {
            Assert.Equal(1024, main.Width); Assert.Equal(1024, main.Height);
            Assert.Equal(255, main.GetPixel(0, 0).A); // opaque gallery main image
            Assert.True(new FileInfo(set.Main).Length < 1_000_000);
        }
        Assert.Equal(3, set.Additional.Count);
        using (var overview = new Bitmap(set.Additional[0]))
        {
            Assert.Equal(1920, overview.Width); Assert.Equal(960, overview.Height);
            Assert.Equal(255, overview.GetPixel(0, 0).A);
        }
        using (var cover = new Bitmap(set.Additional[1]))
        {
            Assert.Equal(1024, cover.Width); Assert.Equal(1024, cover.Height);
            Assert.Equal(0, cover.GetPixel(0, 0).A); // transparent app image
        }
        using (var appStates = new Bitmap(set.Additional[2]))
        {
            Assert.Equal(1920, appStates.Width); Assert.Equal(960, appStates.Height);
            Assert.Equal(0, appStates.GetPixel(0, 0).A);
        }
    }
}
