using System.Drawing;
using System.Runtime.InteropServices;
using System.Drawing.Imaging;
using MousePointer.Core.Models;

namespace MousePointer.Core.Services;

public sealed record ThemeAnimationFrame(byte[] Png, double DelayMs, int Width, int Height, byte[] BgraPixels);
public sealed record ThemeAnimationState(string Name, IReadOnlyList<ThemeAnimationFrame> Frames);

/// <summary>Loads all state frames of a theme as PNG byte arrays for animated library cards / hover scrubbing.</summary>
public static class ThemeAnimationService
{
    private const int MaxFramesPerState = 120;

    public static IReadOnlyList<ThemeAnimationState> Load(ThemeSummary theme)
    {
        var result = new List<ThemeAnimationState>();
        string? temp = null;
        try
        {
            string root;
            if (theme.StorageKind == ThemeStorageKind.Poi)
            {
                temp = Path.Combine(Path.GetTempPath(), "MousePointerAnimate-" + Guid.NewGuid().ToString("N"));
                PoiArchive.ExtractToDirectory(theme.StoragePath, temp);
                root = temp;
            }
            else root = theme.StoragePath;
            var states = PoiV2Store.ReadAllStates(root);
            try
            {
                if (states.Count > 0)
                {
                    try
                    {
                        var project = PoiV2Store.ReadProject(root);
                        if (project.States is { Count: > 0 } declared)
                        {
                            var order = declared.Select((name, index) => (name, index)).GroupBy(p => p.name).ToDictionary(g => g.Key, g => g.First().index);
                            states = states.OrderBy(s => order.TryGetValue(s.Metadata.State, out var i) ? i : int.MaxValue)
                                .ThenBy(s => s.Metadata.State, StringComparer.Ordinal).ToList();
                        }
                    }
                    catch (Exception ex) when (ex is IOException or InvalidDataException or System.Text.Json.JsonException) { }
                }
                foreach (var state in states)
                {
                    if (state.Frames.Count == 0) continue;
                    var frames = new List<ThemeAnimationFrame>();
                    for (var i = 0; i < state.Frames.Count && i < MaxFramesPerState; i++)
                    {
                        using var ms = new MemoryStream();
                        state.Frames[i].Save(ms, ImageFormat.Png);
                        var delay = state.Metadata.FrameDelaysMs is { Count: > 0 } delays && delays.Count > 0
                            ? delays[Math.Min(i, delays.Count - 1)]
                            : 100.0;
                        if (double.IsNaN(delay) || delay <= 0) delay = 100.0;
                        var bitmap = state.Frames[i] as Bitmap ?? new Bitmap(state.Frames[i]);
                        var width = bitmap.Width;
                        var height = bitmap.Height;
                        var pixels = new byte[width * height * 4];
                        var locked = bitmap.LockBits(new Rectangle(0, 0, width, height), ImageLockMode.ReadOnly, PixelFormat.Format32bppPArgb);
                        try
                        {
                            for (var row = 0; row < height; row++)
                                Marshal.Copy(IntPtr.Add(locked.Scan0, row * locked.Stride), pixels, row * width * 4, width * 4);
                        }
                        finally
                        {
                            bitmap.UnlockBits(locked);
                            if (!ReferenceEquals(bitmap, state.Frames[i])) bitmap.Dispose();
                        }
                        frames.Add(new ThemeAnimationFrame(ms.ToArray(), Math.Clamp(delay, 20, 2000), width, height, pixels));
                    }
                    if (frames.Count > 0) result.Add(new ThemeAnimationState(state.Metadata.State, frames));
                }
            }
            finally { foreach (var state in states) foreach (var frame in state.Frames) frame.Dispose(); }
        }
        catch (Exception ex) when (ex is IOException or InvalidDataException or UnauthorizedAccessException or ArgumentException or OutOfMemoryException)
        {
            return [];
        }
        finally { try { if (temp is not null && Directory.Exists(temp)) Directory.Delete(temp, recursive: true); } catch { } }
        return result;
    }
}
