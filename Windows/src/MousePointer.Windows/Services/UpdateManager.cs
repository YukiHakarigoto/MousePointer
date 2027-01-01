#if !STEAM_BUILD
using System.Diagnostics;
using System.Security.Cryptography;
using System.Text.Json;
using MousePointer.Core.Localization;
using MousePointer.Core.Services;

namespace MousePointer.Windows.Services;

internal sealed class UpdateManager
{
    public static UpdateManager Shared { get; } = new();
    private static string SettingsFile => Path.Combine(AppPaths.RootDirectory, "updates.json");
    private sealed record Preferences(bool Enabled, DateTimeOffset? LastCheck, string? Tag);
    private Preferences _prefs = new(true, null, null);
    private WindowsUpdate? _release;
    private CancellationTokenSource? _check;
    public Version Installed { get; } = typeof(App).Assembly.GetName().Version ?? new Version(1, 0, 0);
    public bool Automatic => _prefs.Enabled;
    public bool Busy => _check != null || Installing;
    public bool Installing { get; private set; }
    public bool Available => _release?.IsNewer == true;
    public Uri Page => _release?.ReleasePage ?? new Uri(GitHubUpdateService.Releases);
    public bool CanInstall => _release?.Signature != null;
    public string Message { get; private set; } = Loc.T("从 GitHub Releases 检查更新。");
    public event Action? Changed;

    private void Save(Preferences prefs)
    {
        _prefs = prefs;
        try
        {
            Directory.CreateDirectory(AppPaths.RootDirectory);
            File.WriteAllText(SettingsFile, JsonSerializer.Serialize(prefs));
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException)
        { Message = Loc.T("无法保存更新设置。"); }
    }

    public void Enable(bool enabled)
    {
        if (enabled == Automatic) return;
        Save(_prefs with { Enabled = enabled });
        if (!enabled) _check?.Cancel();
        else _ = CheckAsync(false);
        Changed?.Invoke();
    }

    public async Task StartAsync()
    {
        try
        {
            if (File.Exists(SettingsFile))
                _prefs = JsonSerializer.Deserialize<Preferences>(File.ReadAllText(SettingsFile)) ?? _prefs;
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or JsonException) { }
        var id = Environment.GetEnvironmentVariable("MOUSEPOINTER_UPDATE_START");
        if (Guid.TryParseExact(id, "N", out _) && EventWaitHandle.TryOpenExisting("MousePointer-Started-" + id, out var ready))
        {
            // Acknowledge only once the first UI dispatch has run, not merely on process creation.
            using (ready)
            {
                await Task.Yield();
                ready.Set();
            }
            Environment.SetEnvironmentVariable("MOUSEPOINTER_UPDATE_START", null);
        }
        if (Environment.GetEnvironmentVariable("MOUSEPOINTER_UPDATE_FAILED") == "1")
        {
            Environment.SetEnvironmentVariable("MOUSEPOINTER_UPDATE_FAILED", null);
            Message = Loc.T("安装失败，已恢复原版本。");
            App.Navigate("settings");
            Changed?.Invoke();
            return;
        }
        if (_prefs.Enabled && Version.TryParse(_prefs.Tag, out var pending) && pending > Installed)
        {
            // Reconstruct only the notification. Never install using a cached URL.
            _release = new WindowsUpdate(pending, true, new Uri(GitHubUpdateService.Releases), null, null);
            Message = Loc.F("发现新版本 {0}，请检查更新以获取安装包。", pending);
            Changed?.Invoke();
        }
        await CheckAsync(false);
    }

    public async Task CheckAsync(bool manual)
    {
        if (Busy || (!manual && (!Automatic || !WindowsPackage.Due(DateTimeOffset.UtcNow, _prefs.LastCheck)))) return;
        using var check = _check = new CancellationTokenSource();
        Message = Loc.T("正在检查更新…");
        Changed?.Invoke();
        try
        {
            var release = await GitHubUpdateService.CheckAsync(Installed, check.Token);
            check.Token.ThrowIfCancellationRequested();
            _release = release;
            Message = release switch
            {
                null => Loc.T("暂时没有可访问的正式版本。"),
                { IsNewer: false } => Loc.T("已是最新版本。"),
                { Download: null } => Loc.F("发现新版本 {0}，暂未提供 Windows x64 包。", release.Version),
                { Signature: null } => Loc.T("未找到更新签名，无法自动安装。"),
                _ => Loc.F("发现新版本 {0}。安装完成后将自动重启。", release.Version)
            };
            Save(_prefs with { LastCheck = DateTimeOffset.UtcNow, Tag = Available ? release!.Version.ToString() : null });
        }
        catch (OperationCanceledException)
        { Message = check.IsCancellationRequested ? Loc.T("从 GitHub Releases 检查更新。") : Loc.T("检查超时，请稍后重试。"); }
        catch (Exception e) when (e is System.Net.Http.HttpRequestException or JsonException)
        { Message = Loc.T("无法检查更新，请稍后重试或查看 GitHub Releases。"); }
        finally { _check = null; Changed?.Invoke(); }
    }

    public async Task InstallAsync()
    {
        if (Busy || _release is not { Signature: not null } release) return;
        Installing = true;
        Message = Loc.T("正在下载更新…");
        Changed?.Invoke();
        var id = Guid.NewGuid().ToString("N");
        var current = Path.TrimEndingDirectorySeparator(AppContext.BaseDirectory);
        var stage = current + ".new-" + id;
        var work = Path.Combine(AppPaths.RootDirectory, "Updates", id);
        bool handedOff = false;
        try
        {
            if (!InstallSwap.IsDedicated(current)) throw new InvalidDataException();
            Directory.CreateDirectory(stage);
            var progress = new Progress<int>(percent =>
            {
                if (!Installing || percent >= 100) return;
                Message = Loc.T("正在下载更新…") + $" {percent}%";
                Changed?.Invoke();
            });
            await Task.Run(() => WindowsPackage.PrepareAsync(release, stage, progress, CancellationToken.None));
            if (!InstallSwap.IsDedicated(stage)) throw new InvalidDataException();
            if (!await App.CloseEditorsAsync())
            {
                Message = Loc.T("已取消安装。");
                return;
            }
            Message = Loc.T("正在安装更新…");
            Changed?.Invoke();
            Directory.CreateDirectory(work);
            var helper = Path.Combine(work, "MousePointer.Update.exe");
            File.Copy(Path.Combine(current, "MousePointer.Update.exe"), helper);
            using var prepared = new EventWaitHandle(false, EventResetMode.ManualReset, "MousePointer-Prepared-" + id);
            using var worker = Process.Start(new ProcessStartInfo(helper)
            {
                UseShellExecute = false, WorkingDirectory = work, ArgumentList = { Environment.ProcessId.ToString(), id }
            }) ?? throw new IOException();
            if (!await Task.Run(() => prepared.WaitOne(TimeSpan.FromSeconds(30)))) throw new IOException();
            handedOff = true;
            App.MainWindow!.RestartForUpdate();
        }
        catch (CryptographicException) { Message = Loc.T("更新签名验证失败，已停止安装。"); }
        catch (Exception) { Message = Loc.T("无法安装更新。请检查网络、文件夹权限和安装包完整性，或从发布页手动更新。"); }
        finally
        {
            if (!handedOff)
            {
                try { if (Directory.Exists(stage)) Directory.Delete(stage, true); } catch (IOException) { } catch (UnauthorizedAccessException) { }
                Installing = false;
                Changed?.Invoke();
            }
        }
    }
}
#endif
