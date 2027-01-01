using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using MousePointer.Windows.Localization;

namespace MousePointer.Windows.Pages;

public sealed partial class TutorialPage : Page
{
    public TutorialPage()
    {
        InitializeComponent();
        Loaded += (_, _) => UiLocalizer.Localize(this);
    }

    private void OpenLibrary_Click(object sender, RoutedEventArgs e) => App.Navigate("library");
    private void OpenSettings_Click(object sender, RoutedEventArgs e) => App.Navigate("settings");
    private void OpenAbout_Click(object sender, RoutedEventArgs e) => App.Navigate("about");
}
