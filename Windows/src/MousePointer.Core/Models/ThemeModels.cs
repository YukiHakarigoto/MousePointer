using System.Text.Json;
using System.Text.Json.Serialization;

namespace MousePointer.Core.Models;

/// <summary>Root metadata stored in <c>MousePointer.json</c> inside a .poi archive or folder.</summary>
public sealed class ThemeMetadata
{
    [JsonPropertyName("schemaVersion")] public int? SchemaVersion { get; set; }
    [JsonPropertyName("name")] public string? Name { get; set; }
    [JsonPropertyName("author")] public string? Author { get; set; }
    [JsonPropertyName("authorMode")] public string? AuthorMode { get; set; }
    [JsonPropertyName("authorCustom")] public string? AuthorCustom { get; set; }
    [JsonPropertyName("alternativeStates")] public List<string>? AlternativeStates { get; set; }
    [JsonPropertyName("description")] public string? Description { get; set; }
    [JsonPropertyName("version")] public string? Version { get; set; }
    [JsonPropertyName("tags")] public List<string>? Tags { get; set; }
    [JsonPropertyName("category")] public string? Category { get; set; }
    [JsonPropertyName("license")] public string? License { get; set; }
    [JsonPropertyName("authorURL")] public string? AuthorUrl { get; set; }
    [JsonPropertyName("projectURL")] public string? ProjectUrl { get; set; }
    [JsonPropertyName("states")] public List<string>? States { get; set; }
    [JsonPropertyName("derived")] public PoiV2Derived? Derived { get; set; }
    [JsonPropertyName("posterBackground")] public ThemePosterBackground? PosterBackground { get; set; }
    [JsonPropertyName("workshop")] public ThemeWorkshopInfo? Workshop { get; set; }

    /// <summary>Keep fields written by other MousePointer versions so reading never drops data.</summary>
    [JsonExtensionData] public Dictionary<string, JsonElement>? Extra { get; set; }
}

public sealed class ThemePosterBackground
{
    [JsonPropertyName("automatic")] public bool Automatic { get; set; } = true;
    [JsonPropertyName("hue")] public double Hue { get; set; } = 0.5;
    [JsonPropertyName("saturation")] public double Saturation { get; set; } = 0.30;
    [JsonPropertyName("lightness")] public double Lightness { get; set; } = 0.88;
}

public sealed class ThemeWorkshopInfo
{
    [JsonPropertyName("schemaVersion")] public int SchemaVersion { get; set; } = 1;
    [JsonPropertyName("publishedFileId")] public string? PublishedFileId { get; set; }
    [JsonPropertyName("steamId")] public string? SteamId { get; set; }
    [JsonPropertyName("authorName")] public string? AuthorName { get; set; }
    [JsonPropertyName("title")] public string? Title { get; set; }
    [JsonPropertyName("remoteDescription")] public string? RemoteDescription { get; set; }
    [JsonPropertyName("remoteTags")] public List<string>? RemoteTags { get; set; }
    [JsonPropertyName("visibility")] public string? Visibility { get; set; }
    [JsonPropertyName("lastPublishedVersion")] public string? LastPublishedVersion { get; set; }
    [JsonPropertyName("createdAt")] public string? CreatedAt { get; set; }
    [JsonPropertyName("updatedAt")] public string? UpdatedAt { get; set; }
    [JsonPropertyName("workshopURL")] public string? WorkshopUrl { get; set; }
    [JsonPropertyName("customPosterFile")] public string? CustomPosterFile { get; set; }
}

/// <summary>State metadata file inside <c>MousePointer/</c>; only fields needed by the library summary are typed.</summary>
internal sealed class StateMetadata
{
    [JsonPropertyName("frameCount")] public int? FrameCount { get; set; }
}

public enum ThemeStorageKind
{
    Poi,
    Folder,
}

/// <summary>Summary of a mouse pointer project for the library and installer.
/// Properties are settable because the WinUI XAML type provider requires it.</summary>
public sealed class ThemeSummary
{
    public string StoragePath { get; set; } = "";
    public ThemeStorageKind StorageKind { get; set; }
    public string Name { get; set; } = "";
    public string Author { get; set; } = "";
    public string Description { get; set; } = "";
    public string Version { get; set; } = "1.0";
    public bool IsReadOnly { get; set; }
    public string? WorkshopTitle { get; set; }
    public ulong? WorkshopItemId { get; set; }
    public bool HasWorkshopInfo => WorkshopItemId != null;
    public ulong? WorkshopOwnerSteamId { get; set; }
    public int SchemaVersion { get; set; }
    public int StateCount { get; set; }
    public int FrameCount { get; set; }

    /// <summary>Name without the file extension; used for a stable comparison key.</summary>
    public string Key => Path.GetFileNameWithoutExtension(StoragePath);

    public string StatsText => $"{StateCount} 个状态 · {FrameCount} 帧";

    public string MetaLine
    {
        get
        {
            var parts = new List<string>();
            if (!string.IsNullOrWhiteSpace(Author)) parts.Add(Author.Trim());
            parts.Add("v" + Version);
            parts.Add(StatsText);
            return string.Join(" · ", parts);
        }
    }
}
