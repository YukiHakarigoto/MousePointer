using System.IO.Compression;
using System.Text.Json;
using System.Text.Json.Nodes;
using MousePointer.Core.Models;
using MousePointer.Core.Windows;
using MousePointer.Core.Linux;

namespace MousePointer.Core.Services;

/// <summary>Edits a .poi project in an unpacked working folder and atomically repacks on Save.</summary>
public sealed class ThemeEditorSession : IDisposable
{
    public ThemeSummary Summary { get; private set; }
    public string WorkingDirectory { get; }
    public ThemeMetadata Metadata { get; private set; }
    private bool _disposed;
    private bool _contentChanged;
    private readonly HashSet<string> _parameterChanges = new(StringComparer.Ordinal);
    private bool _canRefreshIndividualStates;
    private string _savedMetadata;
    private string Snapshot() => JsonSerializer.Serialize(Metadata, PoiV2Store.JsonOptions);
    public bool HasChanges => _contentChanged || _parameterChanges.Count != 0 || Snapshot() != _savedMetadata;

    private ThemeEditorSession(ThemeSummary summary, string workingDirectory, ThemeMetadata metadata)
    {
        Summary = summary;
        WorkingDirectory = workingDirectory;
        Metadata = metadata;
        _savedMetadata = Snapshot();
    }

    public static ThemeEditorSession Open(ThemeSummary theme)
    {
        var working = Path.Combine(AppPaths.RootDirectory, "EditorWork", Guid.NewGuid().ToString("N"));
        try
        {
            if (theme.StorageKind == ThemeStorageKind.Poi)
                PoiArchive.ExtractToDirectory(theme.StoragePath, working);
            else
                CopyDirectory(theme.StoragePath, working);
            var metadata = PoiV2Store.ReadProject(working);
            return new ThemeEditorSession(theme, working, metadata);
        }
        catch
        {
            try { if (Directory.Exists(working)) Directory.Delete(working, recursive: true); } catch { }
            throw;
        }
    }

    internal static ThemeEditorSession? PrepareMissingExports(ThemeSummary theme)
    {
        if (theme.SchemaVersion != PoiV2.SchemaVersion || theme.StateCount == 0) return null;
        if (theme.StorageKind == ThemeStorageKind.Poi)
        {
            using var archive = ZipFile.OpenRead(theme.StoragePath);
            if (archive.GetEntry("Windows/install.inf") != null && archive.Entries.Any(e =>
                e.FullName.StartsWith("Windows/", StringComparison.OrdinalIgnoreCase) &&
                Path.GetExtension(e.Name).ToLowerInvariant() is ".cur" or ".ani")) return null;
        }
        else
        {
            var folder = Path.Combine(theme.StoragePath, "Windows");
            if (File.Exists(Path.Combine(folder, "install.inf")) && Directory.EnumerateFiles(folder)
                .Any(f => Path.GetExtension(f).ToLowerInvariant() is ".cur" or ".ani")) return null;
        }
        var session = Open(theme);
        try
        {
            session.BuildDerived();
            return session;
        }
        catch { session.Dispose(); throw; }
    }

    internal ThemeSummary WorkingCopy => CursorLibraryService.ReadFolder(WorkingDirectory)
        ?? throw new InvalidDataException("无法读取项目。");

    private static void CopyDirectory(string source, string destination)
    {
        Directory.CreateDirectory(destination);
        foreach (var dir in Directory.EnumerateDirectories(source, "*", SearchOption.AllDirectories))
            Directory.CreateDirectory(Path.Combine(destination, Path.GetRelativePath(source, dir)));
        foreach (var file in Directory.EnumerateFiles(source, "*", SearchOption.AllDirectories))
            File.Copy(file, Path.Combine(destination, Path.GetRelativePath(source, file)), overwrite: false);
    }

    public IReadOnlyList<PoiV2StateContent> LoadStates() => PoiV2Store.ReadAllStates(WorkingDirectory);

    public void SaveState(string state, IReadOnlyList<System.Drawing.Bitmap> frames, IReadOnlyList<double> delays, int hotspotX, int hotspotY, PoiV2Source? source = null, double fallbackDurationMs = 100)
    {
        PoiV2Store.WriteState(WorkingDirectory, state, frames, delays, hotspotX, hotspotY, source, fallbackDurationMs);
        _contentChanged = true;
    }

    // A coordinate or timing edit must not decode/re-encode any of the original sprite sheets.
    public bool UpdateParameters(string state, int x, int y, IReadOnlyList<double>? delays = null)
    {
        if (!ValidStateName(state)) throw new ArgumentException(nameof(state));
        var path = PoiV2Store.StateMetadataPath(WorkingDirectory, state);
        var json = JsonNode.Parse(File.ReadAllText(path))!.AsObject();
        var meta = json.Deserialize<PoiV2StateMetadata>(PoiV2Store.JsonOptions)!;
        x = Math.Clamp(x, 0, meta.FrameWidth - 1);
        y = Math.Clamp(y, 0, meta.FrameHeight - 1);
        var timingChanged = delays != null && !meta.FrameDelaysMs.SequenceEqual(delays);
        if (!timingChanged && x == meta.Hotspot.X && y == meta.Hotspot.Y) return false;
        var hotspot = json["hotspot"] ??= new JsonObject();
        hotspot["x"] = x;
        hotspot["y"] = y;
        if (timingChanged)
            json["frameDelaysMs"] = JsonSerializer.SerializeToNode(PoiV2Store.NormalizeDelays(delays, meta.FrameCount));
        var temp = path + ".tmp";
        try
        {
            File.WriteAllText(temp, json.ToJsonString(PoiV2Store.JsonOptions));
            File.Move(temp, path, overwrite: true);
        }
        finally { File.Delete(temp); }
        _parameterChanges.Add(state);
        return true;
    }

    public static bool ValidStateName(string name) =>
        !string.IsNullOrWhiteSpace(name) && name.IndexOfAny(Path.GetInvalidFileNameChars()) < 0 &&
        name is not "." and not ".." && !name.EndsWith('.') && name == name.Trim();

    public void EditAlternative(string? old, string name)
    {
        var alternatives = Metadata.AlternativeStates?.ToList() ?? [];
        var used = WindowsCursorMapping.CanonicalStates.Concat(alternatives)
            .Concat(PoiV2Store.StateMetadataFiles(WorkingDirectory).Select(Path.GetFileNameWithoutExtension));
        if (!ValidStateName(name) || used.Contains(name, StringComparer.OrdinalIgnoreCase) ||
            File.Exists(PoiV2Store.SpriteSheetPath(WorkingDirectory, name + ".png")))
            throw new InvalidDataException(Localization.Loc.T("名称无效或已存在。"));
        if (old is not null)
        {
            RenameState(old, name);
            alternatives.Remove(old);
        }
        alternatives.Add(name);
        Metadata.AlternativeStates = alternatives;
    }

    public void AssignAlternative(string source, string target)
    {
        if (!ValidStateName(source) || WindowsCursorMapping.IsKnownState(source) ||
            !WindowsCursorMapping.IsKnownState(target) || PoiV2Store.TryReadStateMetadata(WorkingDirectory, source) is not { } meta)
            throw new InvalidDataException(Localization.Loc.T("无法读取状态"));
        var frames = PoiV2Store.ReadStateFrames(WorkingDirectory, meta);
        try { SaveState(target, frames, meta.FrameDelaysMs, meta.Hotspot.X, meta.Hotspot.Y, meta.Source); }
        finally { foreach (var frame in frames) frame.Dispose(); }
    }

    public void RenameState(string oldState, string newState)
    {
        if (!ValidStateName(oldState) || !ValidStateName(newState) || WindowsCursorMapping.IsKnownState(oldState) ||
            WindowsCursorMapping.IsKnownState(newState) || File.Exists(PoiV2Store.StateMetadataPath(WorkingDirectory, newState)))
            throw new InvalidDataException(Localization.Loc.T("名称无效或已存在。"));
        if (PoiV2Store.TryReadStateMetadata(WorkingDirectory, oldState) is not { } meta) return;
        var frames = PoiV2Store.ReadStateFrames(WorkingDirectory, meta);
        try
        {
            SaveState(newState, frames, meta.FrameDelaysMs, meta.Hotspot.X, meta.Hotspot.Y, meta.Source);
            RemoveState(oldState);
        }
        finally { foreach (var frame in frames) frame.Dispose(); }
    }

    public void RemoveState(string state)
    {
        if (!File.Exists(PoiV2Store.StateMetadataPath(WorkingDirectory, state))) return;
        PoiV2Store.RemoveState(WorkingDirectory, state);
        _contentChanged = true;
    }

    // Publication is committed directly to the archive, including the ID on a failed first upload.
    public void AcceptPublication(ThemeWorkshopInfo info)
    {
        Metadata.Workshop = info;
        _savedMetadata = Snapshot();
    }

    // A failed form save must not leak the discarded draft into the editor's next auto-save.
    public void SaveProjectInfo(Action<ThemeMetadata> edit, bool changePoster, byte[]? poster)
    {
        var original = Metadata;
        var dirty = _contentChanged;
        var covers = changePoster
            ? Directory.EnumerateFiles(WorkingDirectory, "workshop-poster.*").ToDictionary(path => path, File.ReadAllBytes)
            : null;
        Metadata = JsonSerializer.Deserialize<ThemeMetadata>(Snapshot(), PoiV2Store.JsonOptions)!;
        try
        {
            edit(Metadata);
            if (changePoster) SetPoster(poster);
            Save();
        }
        catch
        {
            Metadata = original;
            _contentChanged = dirty;
            if (covers != null)
            {
                var png = Path.Combine(WorkingDirectory, "workshop-poster.png");
                if (!covers.ContainsKey(png)) File.Delete(png);
                foreach (var file in covers) File.WriteAllBytes(file.Key, file.Value);
            }
            throw;
        }
    }

    public void SetPoster(byte[]? png)
    {
        if (png is not null)
        {
            File.WriteAllBytes(Path.Combine(WorkingDirectory, "workshop-poster.png"), png);
            (Metadata.Workshop ??= new()).CustomPosterFile = "workshop-poster.png";
        }
        else if (Metadata.Workshop is { } workshop)
            workshop.CustomPosterFile = null;
        foreach (var file in Directory.EnumerateFiles(WorkingDirectory, "workshop-poster.*"))
            if (png is null || !Path.GetFileName(file).Equals("workshop-poster.png", StringComparison.OrdinalIgnoreCase))
                File.Delete(file);
        _contentChanged = true;
    }

    /// <summary>Rebuilds Windows/ and repacks the .poi atomically. On failure the existing archive is untouched.</summary>
    public void Save()
    {
        if (_disposed) throw new ObjectDisposedException(nameof(ThemeEditorSession));
        if (!HasChanges) return;
        BuildDerived();
        if (Summary.StorageKind == ThemeStorageKind.Poi)
        {
            PoiArchive.CreateFromDirectory(WorkingDirectory, Summary.StoragePath);
            Summary = CursorLibraryService.ReadPoi(Summary.StoragePath) ?? Summary;
        }
        else
        {
            ReplaceFolder(WorkingDirectory, Summary.StoragePath);
            Summary = CursorLibraryService.ReadFolder(Summary.StoragePath) ?? Summary;
        }
        _contentChanged = false;
        _parameterChanges.Clear();
        _canRefreshIndividualStates = Metadata.States?.All(WindowsCursorMapping.CanonicalStates.Contains) == true;
        _savedMetadata = Snapshot();
    }

    /// <summary>Rebuild in the working copy only. Saving the source or installing a copy is a separate operation.</summary>
    internal void BuildDerived()
    {
        // Only reuse exports made by this session. Imported projects can have missing,
        // stale or differently named derived files, and aliases may compete for one role.
        var refresh = _canRefreshIndividualStates && !_contentChanged && _parameterChanges.Count > 0
            && Snapshot() == _savedMetadata && _parameterChanges.All(s => Metadata.States!.Contains(s));
        _canRefreshIndividualStates = false;
        var states = refresh ? PoiV2Store.ReadAllStates(WorkingDirectory, _parameterChanges) : LoadStates();
        try
        {
            var themeName = Metadata.Name ?? Summary.Name;
            if (states.Count != (refresh ? _parameterChanges.Count : PoiV2Store.StateMetadataFiles(WorkingDirectory).Count))
                throw new InvalidDataException("无法读取状态");
            WindowsCursorThemeExporter.Export(WorkingDirectory, states, themeName, refreshOnly: refresh);
            LinuxCursorExporter.Export(WorkingDirectory, states, themeName, refreshOnly: refresh);
            Metadata.SchemaVersion = PoiV2.SchemaVersion;
            if (!refresh)
            {
                // Preserve project order for the form and Workshop previews.
                var present = states.Select(s => s.Metadata.State).ToList();
                Metadata.States = (Metadata.States ?? []).Where(present.Contains).Concat(present).Distinct().ToList();
            }
            var now = DateTimeOffset.UtcNow.ToString("o");
            var derived = Metadata.Derived ?? new PoiV2Derived();
            derived.SourceHash = PoiV2Store.DerivationFingerprint(WorkingDirectory);
            derived.ConverterVersion = PoiV2.ConverterVersion;
            derived.GeneratedAt = now;
            derived.FingerprintVersion = PoiV2.DerivationSpecVersion;
            derived.Windows = new PoiV2DerivedTarget { Sizes = [32, 48, 64], GeneratedAt = now };
            derived.Linux = new PoiV2DerivedTarget { Sizes = [24], GeneratedAt = now };
            Metadata.Derived = derived;
            PoiV2Store.WriteProject(WorkingDirectory, Metadata);
        }
        finally
        {
            foreach (var s in states) foreach (var f in s.Frames) f.Dispose();
        }
    }

    private static void ReplaceFolder(string workingDirectory, string originalDirectory)
    {
        var backup = originalDirectory + ".bak-" + Guid.NewGuid().ToString("N");
        Directory.Move(originalDirectory, backup);
        try
        {
            CopyDirectory(workingDirectory, originalDirectory);
            Directory.Delete(backup, recursive: true);
        }
        catch
        {
            try { if (Directory.Exists(originalDirectory)) Directory.Delete(originalDirectory, recursive: true); } catch { }
            try { Directory.Move(backup, originalDirectory); } catch { }
            throw;
        }
    }

    public void Dispose()
    {
        if (_disposed) return;
        _disposed = true;
        try { if (Directory.Exists(WorkingDirectory)) Directory.Delete(WorkingDirectory, recursive: true); } catch { }
    }
}
