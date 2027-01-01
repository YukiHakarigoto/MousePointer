using System.Text.Json;
using System.Text.Json.Nodes;
using MousePointer.Core.Models;

namespace MousePointer.Core.Tests;

public sealed class FingerprintTests : IDisposable
{
    private readonly string _root = Path.Combine(Path.GetTempPath(), "MousePointerFingerprint-" + Guid.NewGuid().ToString("N"));
    public FingerprintTests() => Directory.CreateDirectory(Path.Combine(_root, "MousePointer"));
    public void Dispose() { try { Directory.Delete(_root, recursive: true); } catch { } }

    private JsonElement WriteFixture()
    {
        var path = Path.Combine(AppContext.BaseDirectory, "Fixtures", "Fingerprint-v1.json");
        var fixture = JsonSerializer.Deserialize<JsonElement>(File.ReadAllBytes(path));
        var data = Path.Combine(_root, "MousePointer");
        File.WriteAllText(Path.Combine(_root, "MousePointer.json"), fixture.GetProperty("project").GetRawText());
        File.WriteAllBytes(Path.Combine(_root, "custom-cover.bin"), fixture.GetProperty("customCoverBase64").GetBytesFromBase64());
        foreach (var (key, name) in new[] { ("normal", "Normal"), ("text", "Text") })
        {
            File.WriteAllText(Path.Combine(data, name + ".json"), fixture.GetProperty(key).GetRawText());
            File.WriteAllBytes(Path.Combine(data, name + ".png"), fixture.GetProperty(key + "Base64").GetBytesFromBase64());
        }
        return fixture;
    }

    [Fact]
    public void Golden_vector_matches_macOS_and_spec()
    {
        var expected = WriteFixture();
        Assert.Equal(expected.GetProperty("contentFingerprint").GetString(), PoiV2Store.ContentFingerprint(_root));
        Assert.Equal(expected.GetProperty("derivationFingerprint").GetString(), PoiV2Store.DerivationFingerprint(_root));
    }

    [Fact]
    public void Json_formatting_and_state_file_order_do_not_change_the_fingerprint()
    {
        WriteFixture();
        var before = PoiV2Store.DerivationFingerprint(_root);
        var normalPath = Path.Combine(_root, "MousePointer", "Normal.json");
        var node = JsonNode.Parse(File.ReadAllText(normalPath))!.AsObject();
        File.WriteAllText(normalPath, node.ToJsonString(new JsonSerializerOptions { WriteIndented = true, Encoder = System.Text.Encodings.Web.JavaScriptEncoder.UnsafeRelaxedJsonEscaping }));
        Assert.Equal(before, PoiV2Store.DerivationFingerprint(_root));
    }
}
