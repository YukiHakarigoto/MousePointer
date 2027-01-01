using System.Diagnostics;
using MousePointer.Core.Services;

// Runs outside both application folders. Only accept a live MousePointer parent.
if (args.Length != 2 || !int.TryParse(args[0], out var pid) || !Guid.TryParseExact(args[1], "N", out var id)) return 2;
using var parent = Process.GetProcessById(pid);
if (parent.MainModule?.FileName is not { } executable ||
    !Path.GetFileName(executable).Equals("MousePointer.exe", StringComparison.OrdinalIgnoreCase)) return 2;
var target = Path.GetDirectoryName(executable)!;
var stage = target + ".new-" + id.ToString("N");
var backup = target + ".previous-" + id.ToString("N");
using var prepared = EventWaitHandle.OpenExisting("MousePointer-Prepared-" + id.ToString("N"));
using var started = new EventWaitHandle(false, EventResetMode.ManualReset, "MousePointer-Started-" + id.ToString("N"));
prepared.Set();
if (!parent.WaitForExit(60000)) return 3;
ProcessStartInfo LaunchInfo() => new(executable) { UseShellExecute = false, WorkingDirectory = target };
try
{
    InstallSwap.Replace(target, stage, backup, () =>
    {
        var launch = LaunchInfo();
        launch.Environment["MOUSEPOINTER_UPDATE_START"] = id.ToString("N");
        using var child = Process.Start(launch);
        if (child == null) return false;
        for (var i = 0; i < 300; i++)
        {
            if (started.WaitOne(100)) return true;
            if (child.HasExited) return false;
        }
        // Do not kill a running app just because startup was slow.
        return !child.HasExited;
    });
    // Keep the previous directory intact, including any local edits.
    return 0;
}
catch (Exception ex)
{
    File.WriteAllText(Path.Combine(AppContext.BaseDirectory, "failure.txt"), ex.GetType().Name);
    if (File.Exists(executable) && !Directory.Exists(backup))
    {
        var restore = LaunchInfo();
        restore.Environment["MOUSEPOINTER_UPDATE_FAILED"] = "1";
        Process.Start(restore);
    }
    return 1;
}
