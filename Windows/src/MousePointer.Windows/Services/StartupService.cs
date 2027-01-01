using Microsoft.Win32;
using MousePointer.Core.Services;

namespace MousePointer.Windows.Services;

/// <summary>Reads/writes the per-user Run entry for starting MousePointer minimized to the tray.</summary>
public static class StartupService
{
    private const string RunKey = @"Software\Microsoft\Windows\CurrentVersion\Run";
    private const string ValueName = "MousePointer";
    private const string PendingSteamStartupFile = "steam-startup-pending";
    private const int PendingSteamStartupMaxAgeSeconds = 300;

    private static string PendingSteamStartupPath => Path.Combine(AppPaths.RootDirectory, PendingSteamStartupFile);

    /// <summary>
    /// Steam 版在登录启动时：Run 项只能带 --startup 直接启动 exe，但 RestartAppIfNecessary
    /// 会把这个参数转交给 Steam，触发「用自定义参数启动游戏」确认框。改为先记下一次性标记，
    /// 再让 Steam 以正常方式（不带参数）拉起安装版；新进程读到标记后只进托盘。
    /// </summary>
    public static bool RelaunchThroughSteamForStartup()
    {
        try
        {
            Directory.CreateDirectory(AppPaths.RootDirectory);
            File.WriteAllText(PendingSteamStartupPath,
                DateTimeOffset.UtcNow.ToUnixTimeSeconds().ToString(System.Globalization.CultureInfo.InvariantCulture));
            System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo("steam://rungameid/4855690")
            {
                UseShellExecute = true,
            });
            return true;
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or System.ComponentModel.Win32Exception or InvalidOperationException)
        {
            return false;
        }
    }

    /// <summary>消费「这次是登录启动经 Steam 拉起」的一次性标记；过期或不存在返回 false。</summary>
    public static bool ConsumePendingSteamStartup()
    {
        try
        {
            var path = PendingSteamStartupPath;
            if (!File.Exists(path)) return false;
            var text = File.ReadAllText(path).Trim();
            File.Delete(path);
            if (!long.TryParse(text, System.Globalization.NumberStyles.Integer,
                    System.Globalization.CultureInfo.InvariantCulture, out var stamp)) return false;
            var age = DateTimeOffset.UtcNow.ToUnixTimeSeconds() - stamp;
            return age >= 0 && age <= PendingSteamStartupMaxAgeSeconds;
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            return false;
        }
    }

    public static bool IsEnabled()
    {
        try
        {
            using var key = Registry.CurrentUser.OpenSubKey(RunKey);
            return key?.GetValue(ValueName) is string value && !string.IsNullOrWhiteSpace(value);
        }
        catch (Exception ex) when (ex is System.Security.SecurityException or UnauthorizedAccessException or IOException) { return false; }
    }

    /// <summary>Returns false if the registry could not be changed; the caller should revert its UI.</summary>
    public static bool SetEnabled(bool enabled)
    {
        try
        {
            using var key = Registry.CurrentUser.CreateSubKey(RunKey);
            if (key is null) return false;
            if (enabled)
            {
                var exe = Environment.ProcessPath ?? throw new InvalidOperationException("无法确定 MousePointer 可执行文件路径。");
                key.SetValue(ValueName, $"\"{exe}\" --startup", RegistryValueKind.String);
            }
            else
            {
                key.DeleteValue(ValueName, throwOnMissingValue: false);
            }
            return true;
        }
        catch (Exception ex) when (ex is System.Security.SecurityException or UnauthorizedAccessException or IOException or InvalidOperationException) { return false; }
    }
}
