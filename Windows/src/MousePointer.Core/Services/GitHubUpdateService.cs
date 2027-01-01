using System.Net;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace MousePointer.Core.Services;

public sealed record WindowsUpdate(Version Version, bool IsNewer, Uri ReleasePage, Uri? Download, Uri? Signature);

public static class GitHubUpdateService
{
    private const string Repository = "YukiHakarigoto/MousePointer";
    public const string Releases = "https://github.com/" + Repository + "/releases";
    private static readonly HttpClient Client = new() { Timeout = TimeSpan.FromSeconds(20) };

    private sealed record Asset(string? Name);
    private sealed record Release([property: JsonPropertyName("tag_name")] string? Tag,
        bool Draft, bool Prerelease, Asset?[]? Assets);

    public static async Task<WindowsUpdate?> CheckAsync(Version installed, CancellationToken token,
        HttpClient? client = null)
    {
        using var request = new HttpRequestMessage(HttpMethod.Get,
            $"https://api.github.com/repos/{Repository}/releases/latest");
        request.Headers.UserAgent.ParseAdd("MousePointer/Windows");
        request.Headers.Accept.ParseAdd("application/vnd.github+json");
        using var response = await (client ?? Client).SendAsync(request, token).ConfigureAwait(false);
        if (response.StatusCode == HttpStatusCode.NotFound) return null;
        response.EnsureSuccessStatusCode();
        var data = await response.Content.ReadAsStringAsync(token).ConfigureAwait(false);
        var release = JsonSerializer.Deserialize<Release>(data, JsonSerializerOptions.Web)
            ?? throw new JsonException();
        if (release.Draft || release.Prerelease) return null;
        var tag = release.Tag ?? throw new JsonException();
        var number = tag.StartsWith('v') || tag.StartsWith('V') ? tag[1..] : tag;
        if (number.Any(c => c != '.' && !char.IsAsciiDigit(c)) ||
            !Version.TryParse(number, out var version) || version.Revision >= 0)
            throw new JsonException();
        var latest = new Version(version.Major, version.Minor, Math.Max(version.Build, 0));
        var current = new Version(installed.Major, installed.Minor, Math.Max(installed.Build, 0));
        var page = new Uri($"{Releases}/tag/{tag}");
        // Construct the URL from the official repository and a known filename only.
        var file = $"MousePointer-{number}-Windows-x64.zip";
        var available = release.Assets?.Any(a => a?.Name == file) == true;
        var download = latest > current && available
            ? new Uri($"{Releases}/download/{tag}/{file}") : null;
        var signature = download != null && release.Assets?.Any(a => a?.Name == file + ".sig") == true
            ? new Uri(download.AbsoluteUri + ".sig") : null;
        return new WindowsUpdate(latest, latest > current, page, download, signature);
    }
}
