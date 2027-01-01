using MousePointer.Core.Services;

namespace MousePointer.Core.Tests;

public sealed class InstallSwapTests : IDisposable
{
    private readonly string _root = Directory.CreateTempSubdirectory("Pointer Test ").FullName;
    private string Current => Path.Combine(_root, "app");
    private string Next => Path.Combine(_root, "staged");
    private string Backup => Path.Combine(_root, "backup");

    public InstallSwapTests()
    {
        foreach (var path in new[] { Current, Next })
        {
            Directory.CreateDirectory(Path.Combine(path, "Assets"));
            File.WriteAllText(Path.Combine(path, "MousePointer.exe"), path == Current ? "old" : "new");
            File.WriteAllText(Path.Combine(path, "Assets", "图.png"), "data");
            File.WriteAllLines(Path.Combine(path, WindowsPackage.Manifest), ["MousePointer.exe", "Assets/图.png"]);
        }
    }

    private static string Read(string path) => File.ReadAllText(Path.Combine(path, "MousePointer.exe"));

    [Fact]
    public void OnlyAConfirmedStartKeepsTheNewApp()
    {
        InstallSwap.Replace(Current, Next, Backup, () => Read(Current) == "new");
        Assert.Equal("old", Read(Backup));
        Assert.Equal("new", Read(Current));
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public void StartupFailureRestoresOriginal(bool throws)
    {
        Assert.Throws<IOException>(() => InstallSwap.Replace(Current, Next, Backup,
            () => throws ? throw new IOException() : false));
        Assert.Equal("old", Read(Current));
        Assert.Equal("new", Read(Next));
        Assert.False(Directory.Exists(Backup));
    }

    [Theory]
    [InlineData(true)]
    [InlineData(false)]
    public void MissingNestedFilePreventsEitherDirectoryFromMoving(bool installed)
    {
        File.Delete(Path.Combine(installed ? Current : Next, "Assets", "图.png"));
        Assert.Throws<InvalidDataException>(() => InstallSwap.Replace(Current, Next, Backup, () => true));
        Assert.Equal("old", Read(Current));
        Assert.False(Directory.Exists(Backup));
    }

    [Theory]
    [InlineData("MousePointer.exe")]
    [InlineData("Assets/../unexpected")]
    [InlineData("Assets/extra.dll")]
    [InlineData("assets/图.png")]
    public void ManifestMustMatchExactly(string entry)
    {
        File.AppendAllLines(Path.Combine(Current, WindowsPackage.Manifest), [entry]);
        Assert.False(InstallSwap.IsDedicated(Current));
    }

    [Fact]
    public void RejectsExtraUserFiles()
    {
        File.WriteAllText(Path.Combine(Current, "personal.poi"), "keep");
        Assert.False(InstallSwap.IsDedicated(Current));
    }

    [Fact]
    public void CannotUseUnrelatedSignature()
    {
        using var data = new MemoryStream([1, 2, 3]);
        Assert.False(WindowsPackage.Verify(data, new byte[71]));
    }

    [Fact]
    public void ChecksAgainAtSixHours()
    {
        var now = DateTimeOffset.UtcNow;
        Assert.True(WindowsPackage.Due(now, null));
        Assert.False(WindowsPackage.Due(now, now.AddHours(-6).AddSeconds(1)));
        Assert.True(WindowsPackage.Due(now, now.AddHours(-6)));
    }

    public void Dispose() => Directory.Delete(_root, true);
}
