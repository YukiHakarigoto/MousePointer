using MousePointer.Core.Services;

namespace MousePointer.Windows.Services;

/// <summary>Single-instance guard plus a tiny file mailbox: a second launch hands files to the running app.</summary>
public static class SingleInstanceService
{
    private const string MutexName = @"Local\MousePointer.SingleInstance";
    private static Mutex? _mutex;
    private static string PendingDirectory => Path.Combine(AppPaths.RootDirectory, "PendingOpen");

    /// <summary>Returns true for the first/owning instance.</summary>
    public static bool TryAcquire()
    {
        try
        {
            var created = false;
            var mutex = new Mutex(initiallyOwned: true, MutexName, out created);
            if (created) { _mutex = mutex; return true; }
            mutex.Dispose();
            return false;
        }
        catch (Exception ex) when (ex is UnauthorizedAccessException or IOException or AbandonedMutexException)
        {
            // If mutex inspection is not possible, let the app run rather than fail to start.
            return true;
        }
    }

    public static void SendFiles(IReadOnlyList<string> files)
    {
        if (files.Count == 0) return;
        try
        {
            var dir = PendingDirectory;
            Directory.CreateDirectory(dir);
            var temp = Path.Combine(dir, "tmp-" + Guid.NewGuid().ToString("N"));
            var target = Path.Combine(dir, $"{DateTime.UtcNow.Ticks:D19}-{Guid.NewGuid():N}.txt");
            File.WriteAllLines(temp, files);
            File.Move(temp, target);
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException) { }
    }

    public static List<string> DrainFiles()
    {
        var result = new List<string>();
        try
        {
            var dir = PendingDirectory;
            if (!Directory.Exists(dir)) return result;
            foreach (var file in Directory.EnumerateFiles(dir, "*.txt").OrderBy(Path.GetFileName, StringComparer.Ordinal).ToList())
            {
                try { result.AddRange(File.ReadAllLines(file).Where(l => !string.IsNullOrWhiteSpace(l))); }
                catch (IOException) { }
                try { File.Delete(file); } catch (IOException) { } catch (UnauthorizedAccessException) { }
            }
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException) { }
        return result;
    }
}
