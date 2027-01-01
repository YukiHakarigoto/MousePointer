using System.IO.Compression;
using System.Reflection;
using System.Security.Cryptography;

namespace MousePointer.Core.Services;

public static class WindowsPackage
{
    private const string Key = "MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEO74rlhZpM2HOON9vJv4PTBpc3WF+1irM3U6I8fcVpPHKv60MiBd9v8tw6awuu3cVdjr2tJLGMvpDIebPpsLlSg==";
    private static readonly HttpClient Client = new() { Timeout = TimeSpan.FromMinutes(15) };
    public const string Manifest = "MousePointer.files";

    public static bool Due(DateTimeOffset now, DateTimeOffset? previous) =>
        previous == null || previous > now || now - previous >= TimeSpan.FromHours(6);

    public static bool Verify(Stream package, byte[] signature)
    {
        using var key = ECDsa.Create();
        key.ImportSubjectPublicKeyInfo(Convert.FromBase64String(Key), out _);
        return key.VerifyData(package, signature, HashAlgorithmName.SHA256, DSASignatureFormat.Rfc3279DerSequence);
    }

    private static async Task Fetch(Uri url, Stream output, long limit, IProgress<int>? progress, CancellationToken token)
    {
        using var timeout = CancellationTokenSource.CreateLinkedTokenSource(token);
        timeout.CancelAfter(TimeSpan.FromMinutes(15));
        using var response = await Client.GetAsync(url, HttpCompletionOption.ResponseHeadersRead, timeout.Token).ConfigureAwait(false);
        response.EnsureSuccessStatusCode();
        long? expected = response.Content.Headers.ContentLength;
        if (expected > limit) throw new InvalidDataException();
        await using var stream = await response.Content.ReadAsStreamAsync(timeout.Token).ConfigureAwait(false);
        var buffer = new byte[131072];
        long count = 0;
        int last = -1;
        while (true)
        {
            var read = await stream.ReadAsync(buffer, timeout.Token).ConfigureAwait(false);
            if (read == 0) break;
            count += read;
            if (count > limit) throw new InvalidDataException();
            await output.WriteAsync(buffer.AsMemory(0, read), timeout.Token).ConfigureAwait(false);
            if (expected is > 0 && last != count * 100 / expected.Value)
                progress?.Report(last = (int)(count * 100 / expected.Value));
        }
        if (count == 0 || (expected.HasValue && count != expected)) throw new InvalidDataException();
    }

    public static async Task PrepareAsync(WindowsUpdate release, string stage, IProgress<int> progress, CancellationToken token)
    {
        if (!release.IsNewer || release.Download == null || release.Signature == null)
            throw new InvalidDataException();
        using var signature = new MemoryStream();
        await Fetch(release.Signature, signature, 256, null, token).ConfigureAwait(false);
        var temp = Path.Combine(Path.GetTempPath(), Path.GetRandomFileName());
        await using var file = new FileStream(temp, FileMode.CreateNew, FileAccess.ReadWrite, FileShare.None,
            131072, FileOptions.DeleteOnClose | FileOptions.Asynchronous);
        await Fetch(release.Download, file, 512L << 20, progress, token).ConfigureAwait(false);
        file.Position = 0;
        if (!Verify(file, signature.ToArray())) throw new CryptographicException();
        file.Position = 0;
        using var archive = new ZipArchive(file, ZipArchiveMode.Read);
        if (archive.Entries.Sum(entry => entry.Length) > (2L << 30)) throw new InvalidDataException();
        archive.ExtractToDirectory(stage);
        foreach (var name in new[] { "MousePointer.exe", "MousePointer.dll", "MousePointer.pri", "App.xbf",
                     "coreclr.dll", "MousePointer.Update.exe", Manifest })
            if (!File.Exists(Path.Combine(stage, name))) throw new InvalidDataException();
        var v = AssemblyName.GetAssemblyName(Path.Combine(stage, "MousePointer.dll")).Version;
        if (v?.ToString(3) != release.Version.ToString(3) || File.Exists(Path.Combine(stage, "steam_api64.dll")))
            throw new InvalidDataException();
    }
}
