using System.Text.Json;

namespace MousePointer.Core.Services;

/// <summary>Only applying a theme counts as use. Reading previews must not affect the order.</summary>
public sealed class ThemeRecencyStore(string root)
{
    private readonly string _path = Path.Combine(root, "ThemeRecency.json");
    private static readonly object Gate = new();

    public IReadOnlyDictionary<string, DateTimeOffset> Read()
    {
        lock (Gate) return Load();
    }

    private Dictionary<string, DateTimeOffset> Load()
    {
        var result = new Dictionary<string, DateTimeOffset>(StringComparer.OrdinalIgnoreCase);
        try
        {
            if (File.Exists(_path) && JsonSerializer.Deserialize<Dictionary<string, DateTimeOffset>>(File.ReadAllText(_path)) is { } entries)
                foreach (var entry in entries) result[entry.Key] = entry.Value;
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or JsonException) { }
        return result;
    }

    public void Mark(string path, DateTimeOffset time) => Update(entries => entries[path] = time);

    public void Move(string from, string? to = null) => Update(entries =>
    {
        if (entries.Remove(from, out var time) && to != null) entries[to] = time;
    });

    private void Update(Action<Dictionary<string, DateTimeOffset>> change)
    {
        lock (Gate)
        {
            try
            {
                var entries = Load();
                change(entries);
                Directory.CreateDirectory(root);
                File.WriteAllText(_path + ".tmp", JsonSerializer.Serialize(entries));
                File.Move(_path + ".tmp", _path, true);
            }
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
            {
                // Bookkeeping must not turn a successful system change into a failed application.
                System.Diagnostics.Debug.WriteLine(ex);
            }
        }
    }
}
