using System.Text.Json.Serialization;

namespace MousePointer.Core.Models;

public enum PoiV2Layout
{
    Vertical,
    Horizontal,
}

public sealed class PoiV2Size
{
    [JsonPropertyName("width")] public int Width { get; set; }
    [JsonPropertyName("height")] public int Height { get; set; }
}

public sealed class PoiV2Point
{
    [JsonPropertyName("x")] public int X { get; set; }
    [JsonPropertyName("y")] public int Y { get; set; }
}

public sealed class PoiV2SpriteSheet
{
    [JsonPropertyName("file")] public string File { get; set; } = "";
    [JsonPropertyName("layout")] public PoiV2Layout Layout { get; set; } = PoiV2Layout.Vertical;
    [JsonPropertyName("rows")] public int Rows { get; set; } = 1;
    [JsonPropertyName("columns")] public int Columns { get; set; } = 1;
}

public sealed class PoiV2Source
{
    [JsonPropertyName("file")] public string? File { get; set; }
    [JsonPropertyName("format")] public string? Format { get; set; }
}

/// <summary>Metadata stored in MousePointer/&lt;State&gt;.json.</summary>
public sealed class PoiV2StateMetadata
{
    [JsonPropertyName("schemaVersion")] public int SchemaVersion { get; set; } = 2;
    [JsonPropertyName("state")] public string State { get; set; } = "";
    [JsonPropertyName("spriteSheets")] public List<PoiV2SpriteSheet> SpriteSheets { get; set; } = [];
    [JsonPropertyName("canvas")] public PoiV2Size Canvas { get; set; } = new();
    [JsonPropertyName("frameWidth")] public int FrameWidth { get; set; }
    [JsonPropertyName("frameHeight")] public int FrameHeight { get; set; }
    [JsonPropertyName("frameCount")] public int FrameCount { get; set; }
    [JsonPropertyName("frameDelaysMs")] public List<double> FrameDelaysMs { get; set; } = [];
    [JsonPropertyName("hotspot")] public PoiV2Point Hotspot { get; set; } = new();
    [JsonPropertyName("source")] public PoiV2Source? Source { get; set; }
}

public sealed class PoiV2DerivedTarget
{
    [JsonPropertyName("sizes")] public List<int> Sizes { get; set; } = [];
    [JsonPropertyName("generatedAt")] public string? GeneratedAt { get; set; }
}

public sealed class PoiV2Derived
{
    [JsonPropertyName("sourceHash")] public string SourceHash { get; set; } = "";
    [JsonPropertyName("converterVersion")] public int ConverterVersion { get; set; }
    [JsonPropertyName("generatedAt")] public string? GeneratedAt { get; set; }
    [JsonPropertyName("windows")] public PoiV2DerivedTarget? Windows { get; set; }
    [JsonPropertyName("linux")] public PoiV2DerivedTarget? Linux { get; set; }
    [JsonPropertyName("previewsGeneratedAt")] public string? PreviewsGeneratedAt { get; set; }
    [JsonPropertyName("fingerprintVersion")] public int? FingerprintVersion { get; set; }
}

public static class PoiV2
{
    public const int SchemaVersion = 2;
    public const int ConverterVersion = 1;
    public const int DerivationSpecVersion = 1;
    public const int DerivationFingerprintVersion = 1;
    public const string DataDirectoryName = "MousePointer";
    public const string WindowsDirectoryName = "Windows";
    public const string LinuxDirectoryName = "Linux";
    public const string ProjectFileName = "MousePointer.json";
    public const int MaxSheetSide = 16384;
    public const long MaxSheetPixels = 64_000_000;
}
