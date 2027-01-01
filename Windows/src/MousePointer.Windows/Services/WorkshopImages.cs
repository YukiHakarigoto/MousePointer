using System.Net.Http;
using System.Runtime.InteropServices.WindowsRuntime;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using MousePointer.Core.Services;

namespace MousePointer.Windows.Services;

// Accessed on the UI thread. Reuse in-flight downloads when changing scope or opening a library item.
internal static class WorkshopImages
{
    private static readonly HttpClient Http = new() { Timeout = TimeSpan.FromSeconds(15) };
    private static readonly Dictionary<string, Task<BitmapImage?>> Cache = new(StringComparer.Ordinal);
    private static readonly SemaphoreSlim Slots = new(6);

    public static void Refresh() => Cache.Clear();

    public static bool ImageError(Exception ex) => ex is HttpRequestException or TaskCanceledException or IOException
        or ArgumentException or System.Runtime.InteropServices.COMException or UriFormatException or NotSupportedException;

    public static async Task<BitmapImage?> LoadBitmapAsync(string url)
    {
        if (string.IsNullOrWhiteSpace(url) || !ProjectPublishing.ValidLink(url)) return null;
        if (Cache.TryGetValue(url, out var task)) return await task;
        if (Cache.Count >= 48) Cache.Remove(Cache.Keys.First());
        Cache[url] = task = FetchAsync(url);
        try { return await task; }
        catch
        {
            if (Cache.GetValueOrDefault(url) == task) Cache.Remove(url);
            throw;
        }
    }

    public static async Task<byte[]> DownloadAsync(string url)
    {
        await Slots.WaitAsync();
        try { return await Http.GetByteArrayAsync(url); }
        finally { Slots.Release(); }
    }

    private static async Task<BitmapImage?> FetchAsync(string url) => await MakeBitmapAsync(await DownloadAsync(url));

    public static async Task<BitmapImage> MakeBitmapAsync(byte[] png)
    {
        using var stream = new MemoryStream(png);
        using var random = stream.AsRandomAccessStream();
        var image = new BitmapImage();
        await image.SetSourceAsync(random);
        return image;
    }

    public static void CropCover(CompositeTransform transform, bool custom)
    {
        // Both detail headers are 96px. The generated 4x4 poster's leading tile spans 3x3 cells.
        var scale = custom ? 1 : 1 / .718;
        transform.ScaleX = transform.ScaleY = scale;
        transform.TranslateX = transform.TranslateY = custom ? 0 : -.02 * 96 * scale;
    }
}
