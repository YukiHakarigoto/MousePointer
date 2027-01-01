using MousePointer.Core.Windows;

namespace MousePointer.Core.Tests;

public sealed class WindowsCursorBackupTests
{
    private const string Applied = @"C:\Users\tester\AppData\Local\MousePointer\AppliedCursors";

    private static Dictionary<string, string?> SystemBackup() => new()
    {
        [""] = "Windows Aero",
        ["Arrow"] = @"%SystemRoot%\cursors\aero_arrow.cur",
        ["IBeam"] = "",
        ["Wait"] = @"%SystemRoot%\cursors\aero_busy.ani",
    };

    [Fact]
    public void System_cursor_backup_is_usable()
    {
        Assert.True(WindowsCursorInstaller.IsUsableBackupValues(SystemBackup(), Applied));
    }

    [Fact]
    public void Backup_containing_our_own_applied_theme_is_rejected()
    {
        var backup = SystemBackup();
        backup["Arrow"] = Applied + @"\开发测试1\Normal.ani";
        Assert.False(WindowsCursorInstaller.IsUsableBackupValues(backup, Applied));
    }

    [Fact]
    public void Backup_without_arrow_is_rejected()
    {
        var backup = SystemBackup();
        backup.Remove("Arrow");
        Assert.False(WindowsCursorInstaller.IsUsableBackupValues(backup, Applied));
    }

    [Fact]
    public void Backup_must_not_share_a_prefix_with_applied_directory()
    {
        var backup = SystemBackup();
        backup["Arrow"] = Applied + "2\\Normal.ani";
        Assert.True(WindowsCursorInstaller.IsUsableBackupValues(backup, Applied));
    }
}
