using MousePointer.Core.Services;

namespace MousePointer.Core.Tests;

public sealed class AppSettingsTests
{
    [Fact]
    public void Default_window_effect_is_acrylic()
    {
        Assert.Equal(1, new AppSettings().WindowEffect);
    }

    [Fact]
    public void Default_start_page_is_library()
    {
        Assert.Equal("library", new AppSettings().StartPage);
    }

    [Fact]
    public void Tray_and_workshop_display_defaults_are_sensible()
    {
        var settings = new AppSettings();
        Assert.True(settings.ShowTrayIcon);
        Assert.Equal(0, settings.WorkshopDisplayMode);
        Assert.Equal(220, settings.WorkshopCardWidth);
        Assert.Equal(220, settings.LibraryCardWidth);
    }
}
