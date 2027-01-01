namespace MousePointer.Core.Services;

public static class InstallSwap
{
    // The application must be unpacked in its own directory. Never move a user's Downloads folder.
    public static bool IsDedicated(string directory)
    {
        var manifest = Path.Combine(directory, "MousePointer.files");
        if (!File.Exists(manifest) || !File.Exists(Path.Combine(directory, "MousePointer.exe")) ||
            File.GetAttributes(directory).HasFlag(FileAttributes.ReparsePoint)) return false;
        if (File.GetAttributes(manifest).HasFlag(FileAttributes.ReparsePoint)) return false;
        var files = new HashSet<string>(StringComparer.OrdinalIgnoreCase) { "MousePointer.files" };
        foreach (var line in File.ReadLines(manifest))
        {
            var parts = line.Split('/', '\\');
            if (parts.Any(part => string.IsNullOrWhiteSpace(part) || part is "." or ".." ||
                    part.Contains(':') || part.EndsWith('.') || part.EndsWith(' ')) ||
                !files.Add(Path.Combine(parts))) return false;
        }
        if (!files.Contains("MousePointer.exe")) return false;
        var dirs = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        foreach (var file in files)
            for (var parent = Path.GetDirectoryName(file); !string.IsNullOrEmpty(parent); parent = Path.GetDirectoryName(parent))
                dirs.Add(parent);
        var pending = new Stack<string>();
        pending.Push(directory);
        while (pending.Count > 0)
        {
            foreach (var path in Directory.EnumerateFileSystemEntries(pending.Pop()))
            {
                var flags = File.GetAttributes(path);
                if (flags.HasFlag(FileAttributes.ReparsePoint)) return false;
                var relative = Path.GetRelativePath(directory, path);
                if (flags.HasFlag(FileAttributes.Directory))
                {
                    if (!dirs.Contains(relative)) return false;
                    pending.Push(path);
                }
                else if (!files.Remove(relative)) return false;
            }
        }
        return files.Count == 0;
    }

    public static void Replace(string current, string stage, string backup, Func<bool> start)
    {
        if (!IsDedicated(current) || !IsDedicated(stage)) throw new InvalidDataException();
        Move(current, backup);
        bool placed = false;
        try
        {
            Move(stage, current);
            placed = true;
            if (!start()) throw new IOException("Startup failed");
        }
        catch
        {
            if (placed) Move(current, stage);
            Move(backup, current);
            throw;
        }
    }

    private static void Move(string from, string to)
    {
        for (int attempt = 0; ; attempt++)
        {
            try { Directory.Move(from, to); return; }
            catch (Exception e) when (attempt < 15 && (e is IOException or UnauthorizedAccessException))
            { Thread.Sleep(200); }
        }
    }
}
