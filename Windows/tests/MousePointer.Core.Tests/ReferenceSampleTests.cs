using System.IO.Compression;
using MousePointer.Core.Services;

namespace MousePointer.Core.Tests;

/// <summary>Runs only when reference mouse pointer samples are copied to the Windows build machine.</summary>
public sealed class ReferenceSampleTests : IDisposable
{
    private readonly string _root = Path.Combine(Path.GetTempPath(), "MousePointerSamples-" + Guid.NewGuid().ToString("N"));
    public ReferenceSampleTests() => Directory.CreateDirectory(_root);
    public void Dispose() { try { Directory.Delete(_root, recursive: true); } catch { } }

    private static string? ReferenceRoot => Environment.GetEnvironmentVariable("MOUSEPOINTER_REFERENCE_DIR") is { Length: > 0 } dir && Directory.Exists(dir) ? dir : null;

    [Fact]
    public void Imports_all_three_reference_samples_when_present()
    {
        var root = ReferenceRoot;
        if (root is null) return;
        var library = Path.Combine(_root, "library");
        var importer = new CursorThemeImportService(library);
        var lib = TestLibrary.Create(library);

        var one = importer.ImportAny(Path.Combine(root, "鼠标指针文件示例1"));
        Assert.Equal(17, one.StateCount);
        Assert.Equal(17, one.Theme.StateCount);
        Assert.True(one.Theme.FrameCount > 100);

        var two = importer.ImportAny(Path.Combine(root, "鼠标指针文件示例2"));
        Assert.Equal(17, two.StateCount);
        Assert.Equal(17, two.Theme.StateCount);
        Assert.True(two.Theme.FrameCount > 100);

        var three = importer.ImportAny(Path.Combine(root, "鼠标指针文件示例3.zip"));
        Assert.Equal(17, three.StateCount);
        Assert.Equal(17, three.Theme.StateCount);

        var themes = lib.ListThemes();
        Assert.Contains(themes, t => t.Name == "鼠标指针文件示例1");
        Assert.Contains(themes, t => t.Name == "鼠标指针文件示例2");
        Assert.Contains(themes, t => t.Name == "鼠标指针文件示例3");
    }
}
