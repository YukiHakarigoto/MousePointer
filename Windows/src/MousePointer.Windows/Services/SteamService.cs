using Microsoft.UI.Dispatching;
using MousePointer.Core.Services;
using Steamworks;

namespace MousePointer.Windows.Services;

/// <summary>Owns the Steamworks.NET lifecycle on the UI thread and pumps callbacks.</summary>
public sealed class SteamService
{
    public static SteamService Shared { get; } = new();
    public const uint AppId = 4855690;
    public bool IsInitialized { get; private set; }
    public bool IsSteamRunning { get; private set; }
    public bool OwnsApp { get; private set; }
    public bool OverlayEnabled { get; private set; }
    public string? LastError { get; private set; }
    public string PersonaName { get; private set; } = "";
    public ulong SteamId { get; private set; }
    public bool IsAvailable => IsInitialized && OwnsApp;
    public event Action? StateChanged;

    private DispatcherQueueTimer? _timer;
    private bool _started;
    private readonly string _logPath = Path.Combine(AppPaths.RootDirectory, "logs", "steam.log");

    public void Start(DispatcherQueue dispatcher)
    {
        if (_started) return;
        _started = true;
        try
        {
            Directory.CreateDirectory(Path.GetDirectoryName(_logPath)!);
            Log($"Start appid={AppId}; base={AppContext.BaseDirectory}");
        }
        catch { }
        dispatcher.TryEnqueue(Initialize);
    }

    private void Initialize()
    {
        try
        {
            if (IsInitialized) return;
            if (!File.Exists(Path.Combine(AppContext.BaseDirectory, "steam_appid.txt")))
                Log("steam_appid.txt not present; trying Steam client launch context");
            if (!SteamAPI.Init())
            {
                LastError = "Steam 未运行，或 MousePointer 不是由 Steam 启动的。";
                IsSteamRunning = System.Diagnostics.Process.GetProcessesByName("steam").Length > 0;
                Log($"Init returned false; steamProcess={IsSteamRunning}");
                StateChanged?.Invoke();
                return;
            }
            IsInitialized = true;
            IsSteamRunning = true;
            try
            {
                SteamId = SteamUser.GetSteamID().m_SteamID;
                PersonaName = SteamFriends.GetPersonaName();
                OwnsApp = SteamApps.BIsSubscribedApp(new AppId_t(AppId));
                OverlayEnabled = SteamUtils.IsOverlayEnabled();
                LastError = null;
                Log($"Init ok steamId={SteamId} persona={PersonaName} owns={OwnsApp} overlay={OverlayEnabled}");
            }
            catch (Exception ex) { LastError = ex.Message; Log("post-init: " + ex); }

            _timer ??= DispatcherQueue.GetForCurrentThread().CreateTimer();
            _timer.Interval = TimeSpan.FromMilliseconds(100);
            _timer.Tick -= PumpCallbacks;
            _timer.Tick += PumpCallbacks;
            _timer.Start();
            StateChanged?.Invoke();
        }
        catch (Exception ex) when (ex is DllNotFoundException or EntryPointNotFoundException or TypeInitializationException or BadImageFormatException or InvalidOperationException)
        {
            LastError = ex.Message;
            Log("init exception: " + ex);
            StateChanged?.Invoke();
        }
    }

    private void PumpCallbacks(DispatcherQueueTimer sender, object args)
    {
        try { SteamAPI.RunCallbacks(); } catch { }
    }

    public void Retry(DispatcherQueue dispatcher)
    {
        if (IsInitialized) return;
        _timer?.Stop();
        dispatcher.TryEnqueue(Initialize);
    }

    public void Shutdown()
    {
        _timer?.Stop();
        if (!IsInitialized) return;
        try { SteamAPI.Shutdown(); } catch { }
        IsInitialized = false;
        Log("Shutdown");
    }

    private void Log(string message)
    {
        try { File.AppendAllText(_logPath, $"{DateTimeOffset.Now:yyyy-MM-dd HH:mm:ss} {message}\n"); } catch { }
    }
}
