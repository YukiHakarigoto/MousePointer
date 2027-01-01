using System.IO.Compression;
using System.Runtime.InteropServices;
using System.Text.Json;
using Microsoft.Win32;
using MousePointer.Core.Models;
using MousePointer.Core.Localization;
using MousePointer.Core.Services;

namespace MousePointer.Core.Windows;

public sealed record CursorApplyResult(
    bool Success,
    int AppliedRoles,
    int MissingRoles,
    bool NativeRefreshSucceeded,
    string? Error = null);

public sealed record AppliedThemeInfo(
    string Name,
    string StoragePath,
    DateTimeOffset AppliedAt,
    string[] AppliedRoles);

/// <summary>
/// Applies a theme's prebuilt Windows mouse pointer files through HKCU\Control Panel\Cursors.
/// The original per-user mouse pointer values are backed up once and can be restored later.
/// </summary>
public sealed class WindowsCursorInstaller
{
    private const uint SpiSetCursors = 0x0057;
    private const string CursorsKey = @"Control Panel\Cursors";
    private const string WindowsDefaultCursorsKey =
        @"SOFTWARE\Microsoft\Windows\CurrentVersion\Control Panel\Cursors\Default";

    private static readonly JsonSerializerOptions JsonOptions = new()
    {
        WriteIndented = true,
        PropertyNameCaseInsensitive = true,
    };

    private readonly string _rootDirectory;
    private readonly string _appliedDirectory;
    private readonly string _backupFile;
    private readonly string _appliedStateFile;

    public WindowsCursorInstaller(string? rootDirectory = null)
    {
        _rootDirectory = rootDirectory ?? AppPaths.RootDirectory;
        _appliedDirectory = Path.Combine(_rootDirectory, "AppliedCursors");
        _backupFile = Path.Combine(_rootDirectory, "CursorBackup.json");
        _appliedStateFile = Path.Combine(_rootDirectory, "AppliedTheme.json");
    }

    public AppliedThemeInfo? CurrentAppliedTheme
    {
        get
        {
            try
            {
                if (!File.Exists(_appliedStateFile)) return null;
                return JsonSerializer.Deserialize<AppliedThemeInfo>(File.ReadAllText(_appliedStateFile), JsonOptions);
            }
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or JsonException)
            {
                return null;
            }
        }
    }

    private static ThemeEditorSession? PrepareForApply(ThemeSummary theme)
    {
        try { return ThemeEditorSession.PrepareMissingExports(theme); }
        catch (Exception ex) when (ex is IOException or InvalidDataException)
        {
            throw new InvalidDataException(Loc.F("无法生成 Windows 鼠标指针文件：{0}", ex.Message), ex);
        }
    }

    public CursorApplyResult Apply(ThemeSummary theme)
    {
        try
        {
            Directory.CreateDirectory(_rootDirectory);
            using var prepared = PrepareForApply(theme);
            var sourceTheme = prepared?.WorkingCopy ?? theme;
            var cursorFiles = ReadWindowsCursorFiles(sourceTheme);
            if (cursorFiles.Count == 0)
                return new CursorApplyResult(false, 0, WindowsCursorMapping.Roles.Count, false, "这个鼠标指针项目里没有可用的 Windows 鼠标指针文件。");

            var roleMap = WindowsCursorMapping.BuildRoleFileMap(cursorFiles);
            if (roleMap.Count == 0)
                return new CursorApplyResult(false, 0, WindowsCursorMapping.Roles.Count, false, "这个鼠标指针项目里没有可识别的 Windows 鼠标指针状态。");

            var backup = EnsureBackup();

            var folderName = SafeFolderName(theme.Name);
            var destination = Path.Combine(_appliedDirectory, folderName);
            var tempDestination = Path.Combine(_appliedDirectory, folderName + ".tmp-" + Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(tempDestination);
            try
            {
                foreach (var (role, relative) in roleMap)
                {
                    var fileName = Path.GetFileName(relative);
                    using var source = OpenCursorFile(sourceTheme, relative);
                    using var target = File.Create(Path.Combine(tempDestination, fileName));
                    source.CopyTo(target);
                }

                if (Directory.Exists(destination)) Directory.Delete(destination, recursive: true);
                Directory.Move(tempDestination, destination);
            }
            catch
            {
                try { if (Directory.Exists(tempDestination)) Directory.Delete(tempDestination, recursive: true); } catch { }
                throw;
            }

            Directory.CreateDirectory(_appliedDirectory);
            using (var key = Registry.CurrentUser.CreateSubKey(CursorsKey, writable: true)
                              ?? throw new InvalidOperationException("无法打开 Windows 鼠标指针设置。"))
            {
                // Write defaults for roles the theme does not provide so an incomplete theme
                // does not silently keep files from a previously applied theme.
                foreach (var role in WindowsCursorMapping.Roles)
                {
                    if (roleMap.TryGetValue(role.RegistryName, out var relative))
                        key.SetValue(role.RegistryName, Path.Combine(destination, Path.GetFileName(relative)), RegistryValueKind.String);
                    else if (backup.Values.TryGetValue(role.RegistryName, out var original) && original.Value is not null)
                        key.SetValue(role.RegistryName, original.Value, ParseKind(original.Kind));
                }
                key.SetValue("", theme.Name, RegistryValueKind.String);
            }

            var refreshed = RefreshSystemCursors();
            SaveAppliedState(new AppliedThemeInfo(
                theme.Name,
                theme.StoragePath,
                DateTimeOffset.Now,
                roleMap.Keys.ToArray()));

            new ThemeRecencyStore(_rootDirectory).Mark(theme.StoragePath, DateTimeOffset.UtcNow);
            return new CursorApplyResult(true, roleMap.Count, WindowsCursorMapping.Roles.Count - roleMap.Count, refreshed);
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or InvalidDataException or InvalidOperationException or JsonException)
        {
            return new CursorApplyResult(false, 0, WindowsCursorMapping.Roles.Count, false, ex.Message);
        }
    }

    public CursorApplyResult RestoreSystemDefaults()
    {
        try
        {
            var backup = LoadBackup();
            // 旧版本在备份缺失时可能把已应用的自定义主题（AppliedCursors\...）当成原始值存了下来；
            // 这种备份不能写回，否则「恢复」只是切换回上一套自定义主题。改回真正的系统默认快照。
            if (!IsUsableBackup(backup))
                backup = LoadWindowsDefaultBackup();
            if (!IsUsableBackup(backup))
                return new CursorApplyResult(false, 0, 0, false, "无法读取 Windows 系统默认鼠标指针设置。");

            using (var key = Registry.CurrentUser.CreateSubKey(CursorsKey, writable: true)
                              ?? throw new InvalidOperationException("无法打开 Windows 鼠标指针设置。"))
            {
                foreach (var (name, value) in backup!.Values)
                {
                    if (value.Value is null) key.DeleteValue(name, throwOnMissingValue: false);
                    else key.SetValue(name, value.Value, ParseKind(value.Kind));
                }
            }

            var refreshed = RefreshSystemCursors();
            if (!refreshed)
            {
                // 注册表已经写回，但系统没有重新加载鼠标指针。保留备份，用户再点一次或重新登录即可恢复。
                return new CursorApplyResult(false, backup.Values.Count, 0, false,
                    "系统鼠标指针设置已写回，但通知系统刷新失败，请重新登录 Windows 后重试。");
            }
            TryDelete(_appliedStateFile);
            // The snapshot is consumed on restore. The next Apply takes a fresh snapshot
            // so manual mouse pointer changes made after this restore remain the new baseline.
            TryDelete(_backupFile);
            try { if (Directory.Exists(_appliedDirectory)) Directory.Delete(_appliedDirectory, recursive: true); } catch { }
            return new CursorApplyResult(true, backup.Values.Count, 0, refreshed);
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or InvalidOperationException or JsonException)
        {
            return new CursorApplyResult(false, 0, 0, false, ex.Message);
        }
    }

    /// <summary>Reads mouse pointer files from a .poi archive or a folder theme.</summary>
    private static List<string> ReadWindowsCursorFiles(ThemeSummary theme)
    {
        if (theme.StorageKind == ThemeStorageKind.Folder)
        {
            var windows = Path.Combine(theme.StoragePath, "Windows");
            if (!Directory.Exists(windows)) return [];
            return Directory.EnumerateFiles(windows, "*", SearchOption.TopDirectoryOnly)
                .Where(f => IsCursorFile(f))
                .Select(Path.GetFileName)
                .Where(n => n is not null)
                .Select(n => n!)
                .OrderBy(n => n, StringComparer.OrdinalIgnoreCase)
                .ToList();
        }

        using var archive = ZipFile.OpenRead(theme.StoragePath);
        return archive.Entries
            .Where(e => e.FullName.StartsWith("Windows/", StringComparison.Ordinal))
            .Where(e => IsCursorFile(e.FullName))
            .Select(e => Path.GetFileName(e.FullName))
            .Where(n => !string.IsNullOrEmpty(n))
            .Distinct(StringComparer.OrdinalIgnoreCase)
            .OrderBy(n => n, StringComparer.OrdinalIgnoreCase)
            .ToList();
    }

    private static Stream OpenCursorFile(ThemeSummary theme, string relative)
    {
        if (theme.StorageKind == ThemeStorageKind.Folder)
            return File.OpenRead(Path.Combine(theme.StoragePath, "Windows", relative));
        var archive = ZipFile.OpenRead(theme.StoragePath);
        var entry = archive.Entries.FirstOrDefault(e =>
            e.FullName.Equals("Windows/" + relative, StringComparison.OrdinalIgnoreCase) ||
            e.FullName.Equals("Windows\\" + relative, StringComparison.OrdinalIgnoreCase));
        if (entry is null)
        {
            archive.Dispose();
            throw new FileNotFoundException("找不到 Windows 鼠标指针文件。", relative);
        }
        return new ArchiveEntryStream(entry.Open(), archive);
    }

    private static bool IsCursorFile(string path)
    {
        var ext = Path.GetExtension(path);
        return ext.Equals(".cur", StringComparison.OrdinalIgnoreCase) || ext.Equals(".ani", StringComparison.OrdinalIgnoreCase);
    }

    private CursorBackup EnsureBackup()
    {
        var existing = LoadBackup();
        if (IsUsableBackup(existing)) return existing!;

        var current = ReadRegistryBackup();
        // 当前注册表里还是我们自己的 AppliedCursors 时不能当原始值备份；
        // 那是上一套主题，写回来会变成「恢复 = 换回旧主题」。
        var baseline = IsUsableBackup(current) ? current : LoadWindowsDefaultBackup();
        baseline ??= new CursorBackup();

        Directory.CreateDirectory(_rootDirectory);
        File.WriteAllText(_backupFile, JsonSerializer.Serialize(baseline, JsonOptions));
        return baseline;
    }

    private static CursorBackup? ReadRegistryBackup()
    {
        try
        {
            using var key = Registry.CurrentUser.OpenSubKey(CursorsKey, writable: false);
            return key is null ? null : ReadBackupValues(key);
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or System.Security.SecurityException)
        {
            return null;
        }
    }

    private static CursorBackup? LoadWindowsDefaultBackup()
    {
        try
        {
            using var key = Registry.LocalMachine.OpenSubKey(WindowsDefaultCursorsKey, writable: false);
            if (key is null) return null;
            var backup = ReadBackupValues(key);
            // `precisionhair` 是部分旧主题留下的额外鼠标指针值；系统默认方案没有这个键。
            // 写回默认方案时把它删掉，否则“恢复默认”后精度选择鼠标指针可能仍是旧主题。
            if (!backup.Values.ContainsKey("precisionhair"))
                backup.Values["precisionhair"] = new BackupValue(null, "String");
            return backup.Values.Count > 1 ? backup : null;
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or System.Security.SecurityException)
        {
            return null;
        }
    }

    private static CursorBackup ReadBackupValues(RegistryKey key)
    {
        var backup = new CursorBackup();
        foreach (var name in key.GetValueNames())
        {
            var value = key.GetValue(name, null, RegistryValueOptions.DoNotExpandEnvironmentNames);
            if (value is null) continue;
            backup.Values[name] = new BackupValue(value.ToString(), key.GetValueKind(name).ToString());
        }
        return backup;
    }

    /// <summary>
    /// 可用备份必须来自系统/用户原有设置，不能指向我们自己的 AppliedCursors 目录。
    /// 传入字符串字典方便单元测试覆盖这条判定。
    /// </summary>
    public static bool IsUsableBackupValues(IReadOnlyDictionary<string, string?> values, string appliedDirectory)
    {
        if (values.Count == 0) return false;
        if (!values.TryGetValue("Arrow", out var arrow) || string.IsNullOrWhiteSpace(arrow)) return false;
        foreach (var value in values.Values)
        {
            if (string.IsNullOrWhiteSpace(value)) continue;
            if (IsInsideDirectory(value, appliedDirectory)) return false;
        }
        return true;
    }

    private bool IsUsableBackup(CursorBackup? backup)
    {
        if (backup is null) return false;
        return IsUsableBackupValues(
            backup.Values.ToDictionary(pair => pair.Key, pair => pair.Value.Value),
            _appliedDirectory);
    }

    private static bool IsInsideDirectory(string path, string directory)
    {
        var expanded = Environment.ExpandEnvironmentVariables(path.Trim().Trim('"'));
        if (expanded.StartsWith("@", StringComparison.Ordinal)) return false;
        try
        {
            var fullPath = Path.GetFullPath(expanded);
            var fullDirectory = Path.GetFullPath(directory).TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar)
                + Path.DirectorySeparatorChar;
            return fullPath.StartsWith(fullDirectory, StringComparison.OrdinalIgnoreCase);
        }
        catch (Exception ex) when (ex is ArgumentException or NotSupportedException or PathTooLongException)
        {
            return false;
        }
    }

    private CursorBackup? LoadBackup()
    {
        if (!File.Exists(_backupFile)) return null;
        return JsonSerializer.Deserialize<CursorBackup>(File.ReadAllText(_backupFile), JsonOptions);
    }

    private void SaveAppliedState(AppliedThemeInfo state)
    {
        Directory.CreateDirectory(_rootDirectory);
        File.WriteAllText(_appliedStateFile, JsonSerializer.Serialize(state, JsonOptions));
    }

    private static RegistryValueKind ParseKind(string kind) =>
        Enum.TryParse<RegistryValueKind>(kind, out var value) ? value : RegistryValueKind.String;

    private static bool RefreshSystemCursors() =>
        // SPI_SETCURSORS reloads values already written to HKCU\Control Panel\Cursors.
        // Passing SPIF_UPDATEINIFILE/SPIF_SENDCHANGE returns ERROR_INVALID_HANDLE (6) for this action.
        SystemParametersInfo(SpiSetCursors, 0, IntPtr.Zero, 0);

    private static string SafeFolderName(string name)
    {
        var invalid = Path.GetInvalidFileNameChars();
        var result = new string(name.Trim().Select(c => invalid.Contains(c) ? '_' : c).ToArray()).TrimEnd(' ', '.');
        if (result.Length > 80) result = result[..80].TrimEnd(' ', '.');
        return string.IsNullOrEmpty(result) ? "theme" : result;
    }

    private static void TryDelete(string path)
    {
        try { if (File.Exists(path)) File.Delete(path); } catch { }
    }

    /// <summary>Disposes both the entry stream and the archive that owns it.</summary>
    private sealed class ArchiveEntryStream(Stream entryStream, IDisposable archiveStream) : Stream
    {
        public override bool CanRead => entryStream.CanRead;
        public override bool CanSeek => false;
        public override bool CanWrite => false;
        public override long Length => entryStream.Length;
        public override long Position { get => entryStream.Position; set => throw new NotSupportedException(); }
        public override void Flush() => entryStream.Flush();
        public override int Read(byte[] buffer, int offset, int count) => entryStream.Read(buffer, offset, count);
        public override long Seek(long offset, SeekOrigin origin) => throw new NotSupportedException();
        public override void SetLength(long value) => throw new NotSupportedException();
        public override void Write(byte[] buffer, int offset, int count) => throw new NotSupportedException();
        protected override void Dispose(bool disposing)
        {
            if (disposing) { entryStream.Dispose(); archiveStream.Dispose(); }
            base.Dispose(disposing);
        }
    }

    [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool SystemParametersInfo(uint uiAction, uint uiParam, IntPtr pvParam, uint fWinIni);
}

internal sealed class CursorBackup
{
    public Dictionary<string, BackupValue> Values { get; set; } = new(StringComparer.Ordinal);
}

internal sealed record BackupValue(string? Value, string Kind);
