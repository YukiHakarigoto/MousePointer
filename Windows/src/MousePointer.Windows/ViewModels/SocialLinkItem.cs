using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;

namespace MousePointer.Windows.ViewModels;

public sealed class SocialLinkItem
{
    public string Name { get; set; } = "";
    public string Subtitle { get; set; } = "";
    public string Url { get; set; } = "";
    public string Badge { get; set; } = "";
    public SolidColorBrush TintBrush { get; set; } = new(global::Windows.UI.Color.FromArgb(255, 110, 110, 120));
    public BitmapImage? LogoSource { get; set; }
    public Visibility LogoVisibility => LogoSource is null ? Visibility.Collapsed : Visibility.Visible;
    public Visibility BadgeVisibility => LogoSource is null ? Visibility.Visible : Visibility.Collapsed;
    public string OpenText => MousePointer.Core.Localization.Loc.T("打开");
    public string ThanksCaption => MousePointer.Core.Localization.Loc.T("特别鸣谢");
    public string Initial => string.IsNullOrWhiteSpace(Badge) ? Name.TrimStart('@').FirstOrDefault().ToString() : Badge;
    public override string ToString() => Name;
}
