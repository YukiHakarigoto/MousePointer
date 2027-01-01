using System.Net;
using System.Text.Json;
using MousePointer.Core.Services;

namespace MousePointer.Core.Tests;

public sealed class GitHubUpdateTests
{
    private sealed class MockApi(string body, HttpStatusCode status) : HttpMessageHandler
    {
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token)
        {
            Assert.Equal("https://api.github.com/repos/YukiHakarigoto/MousePointer/releases/latest", request.RequestUri?.AbsoluteUri);
            Assert.NotEmpty(request.Headers.UserAgent);
            return Task.FromResult(new HttpResponseMessage(status) { Content = new StringContent(body) });
        }
    }

    private static async Task<WindowsUpdate?> Check(string body, HttpStatusCode status = HttpStatusCode.OK)
    {
        using var client = new HttpClient(new MockApi(body, status));
        return await GitHubUpdateService.CheckAsync(new Version(1, 9, 0, 0), CancellationToken.None, client);
    }

    [Fact]
    public async Task SelectsOfficialWindowsArchive()
    {
        var update = await Check("""
            {"tag_name":"v1.10.0","assets":[{"name":"MousePointer-1.10.0-macOS.zip"},
            {"name":"MousePointer-1.10.0-Windows-x64.zip","browser_download_url":"https://example.org/fake.zip"}]}
            """);
        Assert.NotNull(update);
        Assert.True(update.IsNewer);
        Assert.Null(update.Signature);
        Assert.Equal("https://github.com/YukiHakarigoto/MousePointer/releases/download/v1.10.0/MousePointer-1.10.0-Windows-x64.zip", update.Download?.AbsoluteUri);
    }

    [Fact]
    public async Task RequiresMatchingSignatureAsset()
    {
        var update = await Check("""
            {"tag_name":"v1.10.1","assets":[{"name":"MousePointer-1.10.1-Windows-x64.zip"},
            {"name":"MousePointer-1.10.1-Windows-x64.zip.sig"}]}
            """);
        Assert.NotNull(update?.Download);
        Assert.Equal(update.Download.AbsoluteUri + ".sig", update.Signature?.AbsoluteUri);
    }

    [Theory]
    [InlineData("1.9")]
    [InlineData("v1.9.0")]
    [InlineData("v1.8.9")]
    public async Task NeverOffersOlderOrSameVersion(string tag)
    {
        var update = await Check(JsonSerializer.Serialize(new { tag_name = tag }));
        Assert.NotNull(update);
        Assert.False(update.IsNewer);
        Assert.Null(update.Download);
    }

    [Fact]
    public async Task MacOnlyReleaseHasNoDownload()
    {
        var update = await Check("""{"tag_name":"v2.0.0","assets":[{"name":"MousePointer-2.0.0-macOS.zip"}]}""");
        Assert.NotNull(update);
        Assert.True(update.IsNewer);
        Assert.Null(update.Download);
    }

    [Fact]
    public async Task HandlesUnpublishedAndDrafts()
    {
        Assert.Null(await Check("{}", HttpStatusCode.NotFound));
        Assert.Null(await Check("""{"draft":true}"""));
        Assert.Null(await Check("""{"prerelease":true}"""));
    }

    [Fact]
    public async Task InvalidResponsesAreNotReportedAsUpToDate()
    {
        await Assert.ThrowsAsync<JsonException>(() => Check("""{"tag_name":"v1/../../"}"""));
        await Assert.ThrowsAsync<HttpRequestException>(() => Check("{}", HttpStatusCode.Forbidden));
    }
}
