using System.Collections.ObjectModel;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using MousePointer.Core.Localization;
using MousePointer.Windows.Helpers;
using MousePointer.Windows.Localization;
using MousePointer.Windows.ViewModels;

namespace MousePointer.Windows.Pages;

public sealed partial class AboutPage : Page
{
    private const string StoreUrl = "https://store.steampowered.com/app/4855690/";
    private const string BilibiliUrl = "https://space.bilibili.com/3099872";

    private static SolidColorBrush Brush(byte r, byte g, byte b) => new(global::Windows.UI.Color.FromArgb(255, r, g, b));
    private static SocialLinkItem Link(string name, string subtitle, string url, string badge, byte r, byte g, byte b, string? logo = null)
        => new()
        {
            Name = name, Subtitle = subtitle, Url = url, Badge = badge, TintBrush = Brush(r, g, b),
            LogoSource = logo is null ? null : new BitmapImage(new Uri($"ms-appx:///Assets/{logo}.png")),
        };

    // Mirrors SimpleAboutView (the current Release-Steam About page).
    public ObservableCollection<SocialLinkItem> ChineseLinks { get; } =
    [
        Link("哔哩哔哩", "@雪谋酱", BilibiliUrl, "B", 0xFB, 0x72, 0x99, "SocialBilibili"),
        Link("Twitter", "@YukiHakarigoto", "https://twitter.com/YukiHakarigoto", "X", 0x1D, 0x9B, 0xF0, "SocialTwitter"),
        Link("QQ 群", "1132122130", "https://qun.qq.com/universal-share/share?ac=1&authKey=mJJw7cageoY%2BSZLfQDRs82cMRyfG%2BgqrEehxc3TDzufFx07R5Opfkss4UqlGVgRJ&busi_data=eyJncm91cENvZGUiOiIxMTMyMTIyMTMwIiwidG9rZW4iOiJ2bjFZZ00yMDJNYUNtcFRGclUzRFArVmJNYjQ0dENoZ1hueGxreUVkM1pWQ2NhbkRvMWpZd1lPVGxsM0V4SnhzIiwidWluIjoiMjMzNjIwMjQ3MCJ9&data=67LwEj-xXqgGr0lp13ZwtwiV6I8Yqt1rAA4P8YZ1tW2bQj-PWtGJPIoGrDDgaKz-dWfIlKFhxXxrFu90RolvCw&svctype=4&tempid=h5_group_info", "Q", 0x12, 0xB7, 0xF5, "SocialQQ"),
        Link("QQ 频道", "雪谋酱", "https://pd.qq.com/s/9y56otx1w1", "频", 0x00, 0xA1, 0xD6, "SocialQQ"),
        Link("Discord", "讨论组", "https://discord.gg/5AZv99axs7", "D", 0x58, 0x65, 0xF2, "SocialDiscord"),
        Link("Telegram", "讨论组", "https://t.me/+94Pwm1rYU3o4ZmVl", "T", 0x26, 0xA5, 0xE4, "SocialTelegram"),
        Link("微博", "雪谋酱", "https://weibo.com/u/6193090141", "微", 0xE6, 0x16, 0x2D, "SocialWeibo"),
        Link("小红书", "雪谋酱", "https://www.xiaohongshu.com/user/profile/5cd4e22f0000000011000532", "红", 0xFF, 0x24, 0x42, "SocialXiaohongshu"),
        Link("YouTube", "YukiHakarigoto", "https://www.youtube.com/@YukiHakarigoto", "Y", 0xFF, 0x00, 0x33, "SocialYouTube"),
    ];
    public ObservableCollection<SocialLinkItem> EnglishLinks { get; } =
    [
        Link("Twitter", "@HakarigotoYuki", "https://twitter.com/HakarigotoYuki", "X", 0x1D, 0x9B, 0xF0, "SocialTwitter"),
        Link("Discord", "Group", "https://discord.gg/2yg43avJ3k", "D", 0x58, 0x65, 0xF2, "SocialDiscord"),
        Link("Telegram", "Group", "https://t.me/+TSpjNN1vkEc0OWI1", "T", 0x26, 0xA5, 0xE4, "SocialTelegram"),
    ];
    public ObservableCollection<SocialLinkItem> ThanksLinks { get; } =
    [
        Link("@Lakr233", "特别鸣谢", "https://twitter.com/Lakr233", "", 0x7C, 0x5C, 0xFF),
        Link("@Megabits", "特别鸣谢", "https://twitter.com/Megabits_mzq", "", 0x7C, 0x5C, 0xFF),
        Link("@QPomelo", "特别鸣谢", "https://twitter.com/realQPomelo", "", 0x7C, 0x5C, 0xFF),
        Link("@末影", "特别鸣谢", "https://space.bilibili.com/3387639", "", 0x7C, 0x5C, 0xFF),
    ];

    public AboutPage()
    {
        InitializeComponent();
        var shuffledThanks = ThanksLinks.OrderBy(_ => Random.Shared.Next()).ToList();
        ThanksLinks.Clear();
        foreach (var thanks in shuffledThanks) ThanksLinks.Add(thanks);
        var version = typeof(App).Assembly.GetName().Version;
        VersionText.Text = $"{Loc.T("版本")} {version?.ToString(3) ?? "1.0.0"}";
        BuildText.Text = $"Build {version?.Revision ?? 0}";
        // macOS places the current UI language first (English UI => Feedback English, then 中文).
        if (Loc.IsEnglish)
        {
            AboutRoot.Children.Remove(ChineseLinksSection);
            AboutRoot.Children.Insert(AboutRoot.Children.IndexOf(EnglishLinksSection) + 1, ChineseLinksSection);
        }
        Loaded += (_, _) => UiLocalizer.Localize(this);
    }

    private async void SocialLink_Click(object sender, RoutedEventArgs e)
    {
        // ItemsRepeater (unlike ListView) does not populate DataContext for x:Bind templates,
        // so the URL travels in Tag; relying on DataContext made every card silently do nothing.
        if (sender is FrameworkElement { Tag: string url } && !string.IsNullOrWhiteSpace(url))
            await ExternalLinkService.OpenAsync(url, XamlRoot, sender as FrameworkElement);
    }

    private async void Store_Click(object sender, RoutedEventArgs e) => await ExternalLinkService.OpenAsync(StoreUrl, XamlRoot, sender as FrameworkElement);
    private async void Bilibili_Click(object sender, RoutedEventArgs e) => await ExternalLinkService.OpenAsync(BilibiliUrl, XamlRoot, sender as FrameworkElement);
}
