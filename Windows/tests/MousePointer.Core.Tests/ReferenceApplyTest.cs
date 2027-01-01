using Microsoft.Win32;
using MousePointer.Core.Services;

namespace MousePointer.Core.Tests;

/// <summary>Manual acceptance test: only runs when explicitly opted in on an interactive Windows dev machine.</summary>
public sealed class ReferenceApplyTest
{
    [Fact]
    public void Imported_reference_sample_theme_applies_and_restores_when_opted_in()
    {
        var root = Environment.GetEnvironmentVariable("MOUSEPOINTER_REFERENCE_DIR");
        if (Environment.GetEnvironmentVariable("MOUSEPOINTER_APPLY_TEST") != "1" ||
            string.IsNullOrEmpty(root) || !Directory.Exists(root)) return;
        var temp = Path.Combine(Path.GetTempPath(), "MousePointerApply-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(temp);
        using var key = Registry.CurrentUser.OpenSubKey(@"Control Panel\Cursors", writable: false);
        var before = key?.GetValue("Arrow") as string;
        try
        {
            var importer = new CursorThemeImportService(Path.Combine(temp, "library"));
            var imported = importer.ImportAny(Path.Combine(root, "鼠标指针文件示例1"));
            var installer = new MousePointer.Core.Windows.WindowsCursorInstaller(Path.Combine(temp, "installer"));
            var applied = installer.Apply(imported.Theme);
            Assert.True(applied.Success, applied.Error);
            Assert.Equal(17, applied.AppliedRoles);
            using (var afterKey = Registry.CurrentUser.OpenSubKey(@"Control Panel\Cursors", writable: false))
                Assert.Contains("AppliedCursors", afterKey?.GetValue("Arrow") as string ?? "");
            var restored = installer.RestoreSystemDefaults();
            Assert.True(restored.Success, restored.Error);
            using (var afterKey = Registry.CurrentUser.OpenSubKey(@"Control Panel\Cursors", writable: false))
                Assert.Equal(before, afterKey?.GetValue("Arrow") as string);
        }
        finally
        {
            try { Directory.Delete(temp, recursive: true); } catch { }
        }
    }
}
