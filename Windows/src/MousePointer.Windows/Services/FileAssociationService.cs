using System.Runtime.InteropServices;
using Microsoft.Win32;

namespace MousePointer.Windows.Services;

/// <summary>Per-user .poi file association (HKCU\Software\Classes) plus Open-with capabilities entry.</summary>
public static class FileAssociationService
{
    private const string ProgId = "MousePointer.Poi";
    private const string ExtensionKey = @"Software\Classes\.poi";
    private const string CapabilitiesKey = @"Software\MousePointer\Capabilities";
    private const string RegisteredAppsKey = @"Software\RegisteredApplications";

    [DllImport("shell32.dll")]
    private static extern void SHChangeNotify(uint eventId, uint flags, IntPtr item1, IntPtr item2);

    public static bool IsRegistered()
    {
        try
        {
            using var ext = Registry.CurrentUser.OpenSubKey(ExtensionKey);
            if (ext?.GetValue("") is not string handler || handler != ProgId) return false;
            using var commandKey = Registry.CurrentUser.OpenSubKey($@"Software\Classes\{ProgId}\shell\open\command");
            if (commandKey?.GetValue("") is not string command) return false;
            var exe = Environment.ProcessPath;
            return !string.IsNullOrEmpty(exe) && command.Contains(exe, StringComparison.OrdinalIgnoreCase);
        }
        catch (Exception ex) when (ex is System.Security.SecurityException or UnauthorizedAccessException or IOException) { return false; }
    }

    /// <summary>Registers MousePointer as a .poi editor. When setDefault is false, an existing other handler is preserved.</summary>
    public static bool Register(bool setDefault)
    {
        try
        {
            var exe = Environment.ProcessPath;
            if (string.IsNullOrEmpty(exe) || !File.Exists(exe)) return false;
            using (var prog = Registry.CurrentUser.CreateSubKey($@"Software\Classes\{ProgId}"))
                prog?.SetValue("", "MousePointer 鼠标指针项目");
            using (var icon = Registry.CurrentUser.CreateSubKey($@"Software\Classes\{ProgId}\DefaultIcon"))
                icon?.SetValue("", $"\"{exe}\",0");
            using (var cmd = Registry.CurrentUser.CreateSubKey($@"Software\Classes\{ProgId}\shell\open\command"))
                cmd?.SetValue("", $"\"{exe}\" \"%1\"");
            using (var ext = Registry.CurrentUser.CreateSubKey(ExtensionKey))
            {
                var current = ext?.GetValue("") as string ?? "";
                if (setDefault || string.IsNullOrWhiteSpace(current) || current == ProgId) ext?.SetValue("", ProgId);
            }
            using (var caps = Registry.CurrentUser.CreateSubKey(CapabilitiesKey))
            {
                caps?.SetValue("ApplicationName", "MousePointer");
                caps?.SetValue("ApplicationDescription", "鼠标指针主题编辑与应用");
                caps?.CreateSubKey("FileAssociations")?.SetValue(".poi", ProgId);
                caps?.SetValue("ApplicationIcon", $"\"{exe}\",0");
            }
            using (var registered = Registry.CurrentUser.CreateSubKey(RegisteredAppsKey))
                registered?.SetValue("MousePointer", CapabilitiesKey);
            SHChangeNotify(0x08000000, 0, IntPtr.Zero, IntPtr.Zero); // SHCNE_ASSOCCHANGED
            return true;
        }
        catch (Exception ex) when (ex is System.Security.SecurityException or UnauthorizedAccessException or IOException) { return false; }
    }

    /// <summary>Called at normal startup: always adds the Open-with handler, but only becomes default if .poi was unset.</summary>
    public static void EnsureRegistered()
    {
        try
        {
            using var ext = Registry.CurrentUser.OpenSubKey(ExtensionKey);
            var current = ext?.GetValue("") as string;
            Register(setDefault: string.IsNullOrWhiteSpace(current) || current == ProgId);
        }
        catch (Exception ex) when (ex is System.Security.SecurityException or UnauthorizedAccessException or IOException) { }
    }
}
