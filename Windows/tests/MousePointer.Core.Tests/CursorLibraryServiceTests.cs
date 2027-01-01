using System.IO.Compression;
using System.Text;
using MousePointer.Core.Models;
using MousePointer.Core.Services;
using MousePointer.Core.Windows;

namespace MousePointer.Core.Tests;

public sealed class CursorLibraryServiceTests : IDisposable
{
    private readonly string _root = Path.Combine(Path.GetTempPath(), "MousePointerTests-" + Guid.NewGuid().ToString("N"));
    private readonly string _library;

    public CursorLibraryServiceTests()
    {
        _library = Path.Combine(_root, "library");
        Directory.CreateDirectory(_library);
    }

    public void Dispose()
    {
        try { Directory.Delete(_root, recursive: true); } catch { }
    }

    [Fact]
    public void Lists_poi_metadata_and_counts_states_and_frames()
    {
        var path = CreatePoi("Sample.poi", "sample", "Author", [("Normal", 3), ("Busy", 2)]);

        var themes = TestLibrary.Create(_library).ListThemes();

        var theme = Assert.Single(themes);
        Assert.Equal("sample", theme.Name);
        Assert.Equal("Author", theme.Author);
        Assert.Equal(ThemeStorageKind.Poi, theme.StorageKind);
        Assert.Equal(2, theme.StateCount);
        Assert.Equal(5, theme.FrameCount);
        Assert.Equal(path, theme.StoragePath);
    }

    [Fact]
    public void Import_copies_poi_and_never_overwrites_existing_theme()
    {
        var service = TestLibrary.Create(_library);
        var source = Path.Combine(_root, "import.poi");
        File.Move(CreatePoi("import.poi", "sample", "Author", [("Normal", 1)]), source);

        var first = service.ImportTheme(source);
        var second = service.ImportTheme(source);

        Assert.Equal(2, service.ListThemes().Count);
        Assert.NotEqual(first.StoragePath, second.StoragePath);
        Assert.EndsWith(".poi", first.StoragePath);
        Assert.EndsWith(" (2).poi", second.StoragePath);
    }

    [Fact]
    public void Invalid_zip_is_not_listed()
    {
        File.WriteAllText(Path.Combine(_library, "broken.poi"), "not a zip");
        Assert.Empty(TestLibrary.Create(_library).ListThemes());
    }

    [Fact]
    public void Folder_themes_are_read_too()
    {
        var folder = Path.Combine(_library, "FolderTheme");
        Directory.CreateDirectory(Path.Combine(folder, "MousePointer"));
        File.WriteAllText(Path.Combine(folder, "MousePointer.json"), """{"schemaVersion":2,"name":"FolderTheme","version":"1.0"}""");
        File.WriteAllText(Path.Combine(folder, "MousePointer", "Normal.json"), """{"frameCount":4}""");

        var theme = Assert.Single(TestLibrary.Create(_library).ListThemes());

        Assert.Equal(ThemeStorageKind.Folder, theme.StorageKind);
        Assert.Equal(4, theme.FrameCount);
    }

    [Fact]
    public void Windows_role_map_recognizes_emitted_file_names()
    {
        var map = WindowsCursorMapping.BuildRoleFileMap(["Normal.cur", "Text.cur", "Working.ani", "Diagonal 1.cur", "Unknown.cur"]);

        Assert.Equal("Normal.cur", map["Arrow"]);
        Assert.Equal("Text.cur", map["IBeam"]);
        Assert.Equal("Working.ani", map["AppStarting"]);
        Assert.Equal("Diagonal 1.cur", map["SizeNWSE"]);
        Assert.DoesNotContain("Unknown.cur", map.Values);
    }

    [Fact]
    public void Apply_without_window_files_fails_without_touching_registry()
    {
        var source = CreatePoi("empty.poi", "empty", "Author", [("Normal", 1)], includeWindows: false);
        var theme = Assert.Single(TestLibrary.Create(_library).ListThemes());
        var installer = new WindowsCursorInstaller(Path.Combine(_root, "installer"));
        Assert.Equal(theme.Name, Path.GetFileNameWithoutExtension(source));
        var result = installer.Apply(theme);
        Assert.False(result.Success);
        Assert.Contains("Windows", result.Error ?? "");
    }

    private string CreatePoi(string fileName, string name, string author, (string State, int Frames)[] states, bool includeWindows = true)
    {
        var path = Path.Combine(_library, fileName);
        using var archive = ZipFile.Open(path, ZipArchiveMode.Create);
        WriteEntry(archive, "MousePointer.json", System.Text.Json.JsonSerializer.Serialize(new
        {
            schemaVersion = 2,
            name,
            author,
            version = "1.0",
            license = "allRightsReserved",
            states = states.Select(s => s.State).ToArray(),
        }));
        foreach (var (state, frames) in states)
        {
            WriteEntry(archive, $"MousePointer/{state}.json", System.Text.Json.JsonSerializer.Serialize(new { frameCount = frames, state }));
            if (includeWindows)
            {
                var ext = frames > 1 ? "ani" : "cur";
                WriteEntry(archive, $"Windows/{state}.{ext}", [0, 0, 0, 0]);
            }
        }
        return path;
    }

    private static void WriteEntry(ZipArchive archive, string name, string text) => WriteEntry(archive, name, Encoding.UTF8.GetBytes(text));
    private static void WriteEntry(ZipArchive archive, string name, byte[] bytes)
    {
        var entry = archive.CreateEntry(name);
        using var stream = entry.Open();
        stream.Write(bytes);
    }

    [Fact]
    public void Rename_theme_updates_archive_metadata_and_filename()
    {
        CreatePoi("Sample.poi", "sample", "Author", [("Normal", 1)]);
        var service = TestLibrary.Create(_library);
        var original = Assert.Single(service.ListThemes());
        var renamed = service.RenameTheme(original, "Renamed");

        Assert.Equal("Renamed", renamed.Name);
        Assert.EndsWith("Renamed.poi", renamed.StoragePath);
        Assert.False(File.Exists(original.StoragePath));
        var listed = Assert.Single(service.ListThemes());
        Assert.Equal("Renamed", listed.Name);
    }

    [Fact]
    public void Duplicate_theme_creates_independent_copy_and_delete_keeps_original()
    {
        CreatePoi("Sample.poi", "sample", "Author", [("Normal", 1)]);
        var service = TestLibrary.Create(_library);
        var original = Assert.Single(service.ListThemes());
        var copy = service.DuplicateTheme(original);

        Assert.Equal("sample 副本", copy.Name);
        Assert.NotEqual(original.StoragePath, copy.StoragePath);
        Assert.Equal(2, service.ListThemes().Count);
        service.DeleteTheme(copy);
        Assert.Single(service.ListThemes());
        Assert.True(File.Exists(original.StoragePath));
    }

    [Fact]
    public void Rename_rejects_duplicate_theme_name()
    {
        CreatePoi("a.poi", "first", "Author", [("Normal", 1)]);
        CreatePoi("b.poi", "second", "Author", [("Normal", 1)]);
        var service = TestLibrary.Create(_library);
        var list = service.ListThemes();
        var second = list.Single(t => t.Name == "second");
        Assert.Throws<InvalidDataException>(() => service.RenameTheme(second, "first"));
    }

    [Fact]
    public void Workshop_themes_are_listed_read_only_and_cannot_be_renamed_or_deleted()
    {
        var workshop = Path.Combine(_root, "workshop");
        Directory.CreateDirectory(workshop);
        var source = CreatePoi("source.poi", "Workshop Theme", "Author", [("Normal", 1)]);
        File.Copy(source, Path.Combine(workshop, "123.poi"));
        File.Delete(source);
        var service = new CursorLibraryService(_library, workshop);
        var theme = Assert.Single(service.ListThemes());
        Assert.True(theme.IsReadOnly);
        Assert.Throws<InvalidDataException>(() => service.RenameTheme(theme, "x"));
        Assert.Throws<InvalidDataException>(() => service.DuplicateTheme(theme));
        Assert.Throws<InvalidDataException>(() => service.DeleteTheme(theme));
    }
}
