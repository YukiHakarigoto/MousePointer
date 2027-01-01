using MousePointer.Core.Models;

namespace MousePointer.Windows.ViewModels;

/// <summary>Plays one state using the frames already loaded by the library card.</summary>
public sealed class DetailStateItem : CardAnimationPlayer
{
    public PoiV2StateMetadata? Metadata { get; set; }
    public string Name { get; set; } = "";
}
