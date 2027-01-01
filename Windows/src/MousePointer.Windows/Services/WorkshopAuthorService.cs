using System.Net.Http;
using System.Runtime.InteropServices.WindowsRuntime;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using MousePointer.Core.Services;
using Steamworks;

namespace MousePointer.Windows.Services;

internal sealed record WorkshopAuthor(string? Name, ImageSource? Avatar);

// Steamworks callbacks are pumped on the UI thread. Share in-flight requests across works by the same person.
internal sealed class WorkshopAuthorService
{
    private static readonly HttpClient Client = new() { Timeout = TimeSpan.FromSeconds(9), MaxResponseContentBufferSize = 1048576 };
    static WorkshopAuthorService()
    {
        Client.DefaultRequestHeaders.UserAgent.ParseAdd("MousePointer/1.0 (Windows; SteamProfile)");
        Client.DefaultRequestHeaders.Accept.ParseAdd("application/xml, text/xml;q=0.9, */*;q=0.1");
    }

    private readonly Dictionary<ulong, Task<WorkshopAuthor>> _authors = [];
    private readonly Dictionary<ulong, Task<WorkshopProfile?>> _profiles = [];

    public void Refresh()
    {
        _authors.Clear();
        _profiles.Clear();
    }

    public Task<WorkshopAuthor> AuthorAsync(ulong id) =>
        _authors.TryGetValue(id, out var task) ? task : _authors[id] = ResolveAsync(id);

    public Task<WorkshopProfile?> ProfileAsync(ulong id) =>
        _profiles.TryGetValue(id, out var task) ? task : _profiles[id] = FetchProfileAsync(id);

    private static async Task<WorkshopProfile?> FetchProfileAsync(ulong id)
    {
        if (id == 0) return null;
        try
        {
            var bytes = await Client.GetByteArrayAsync($"https://steamcommunity.com/profiles/{id}/?xml=1");
            return await Task.Run(() =>
            {
                using var source = new MemoryStream(bytes);
                return WorkshopPresentation.ParseProfile(source, id);
            });
        }
        catch (Exception ex) when (ex is HttpRequestException or OperationCanceledException or System.Xml.XmlException or IOException)
        {
            return null;
        }
    }

    private async Task<WorkshopAuthor> ResolveAsync(ulong id)
    {
        string? name = null;
        ImageSource? image = null;
        if (id == 0) return new(null, null);
        if (SteamService.Shared.IsAvailable)
        {
            var user = new CSteamID(id);
            SteamFriends.RequestUserInformation(user, false);
            for (var attempt = 0; attempt < 10 && SteamService.Shared.IsAvailable; attempt++)
            {
                name = WorkshopPresentation.Persona(id, id == SteamService.Shared.SteamId
                    ? SteamFriends.GetPersonaName() : SteamFriends.GetFriendPersonaName(user));
                image ??= Avatar(SteamFriends.GetMediumFriendAvatar(user));
                if (name != null && image != null) break;
                await Task.Delay(120);
            }
        }
        if (name == null)
        {
            var profile = await ProfileAsync(id);
            name ??= profile?.Name;
            if (image == null && profile?.Avatar is { } url) image = new BitmapImage(url);
        }
        return new(name, image);
    }

    private static WriteableBitmap? Avatar(int handle)
    {
        if (handle <= 0 || !SteamUtils.GetImageSize(handle, out var w, out var h) || w is 0 or > 512 || h is 0 or > 512) return null;
        var pixels = new byte[w * h * 4];
        if (!SteamUtils.GetImageRGBA(handle, pixels, pixels.Length)) return null;
        for (var i = 0; i < pixels.Length; i += 4)
            (pixels[i], pixels[i + 2]) = (pixels[i + 2], pixels[i]);
        var bitmap = new WriteableBitmap((int)w, (int)h);
        using var output = bitmap.PixelBuffer.AsStream();
        output.Write(pixels);
        bitmap.Invalidate();
        return bitmap;
    }
}
