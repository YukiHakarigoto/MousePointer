using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using MousePointer.Core.Localization;

namespace MousePointer.Windows.Localization;

/// <summary>Walks the realized XAML tree and translates fixed Chinese text through Loc.T.</summary>
public static class UiLocalizer
{
    public static void Localize(DependencyObject root)
    {
        // Also walk in Chinese: Loc.T replaces the UI product name (MousePointer → 鼠标指针).
        Walk(root, 0);
    }

    private static void TranslateMenu(IEnumerable<MenuFlyoutItemBase> items)
    {
        foreach (var item in items)
        {
            if (item is MenuFlyoutItem action) action.Text = Loc.T(action.Text);
            if (item is MenuFlyoutSubItem sub)
            {
                sub.Text = Loc.T(sub.Text);
                TranslateMenu(sub.Items);
            }
        }
    }

    private static void Walk(DependencyObject element, int depth)
    {
        if (depth > 80) return;
        if (element is FrameworkElement control)
        {
            if (ToolTipService.GetToolTip(control) is string tip) ToolTipService.SetToolTip(control, Loc.T(tip));
            var name = Microsoft.UI.Xaml.Automation.AutomationProperties.GetName(control);
            if (!string.IsNullOrEmpty(name)) Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(control, Loc.T(name));
        }
        if (element is TextBox { Header: string field }) ((TextBox)element).Header = Loc.T(field);
        if (element is ComboBox { Header: string label }) ((ComboBox)element).Header = Loc.T(label);
        switch (element)
        {
            // Writing through a template's presenter replaces its binding and freezes dynamic captions.
            case TextBlock text when !string.IsNullOrEmpty(text.Text) &&
                text.GetBindingExpression(TextBlock.TextProperty) == null &&
                VisualTreeHelper.GetParent(text) is not ContentPresenter:
                var translated = Loc.T(text.Text);
                if (translated != text.Text) text.Text = translated;
                break;
            case Button button when button.Content is string s:
                // Keep WinUI's ContentDialog template binding intact for dynamic publish/update captions.
                var caption = Loc.T(s);
                if (caption != s) button.Content = caption;
                break;
            case Microsoft.UI.Xaml.Controls.Primitives.ToggleButton toggle when toggle.Content is string t:
                toggle.Content = Loc.T(t);
                break;
            case ComboBox itemBox:
                foreach (var item in itemBox.Items)
                    if (item is ComboBoxItem { Content: string itemText } cbi) cbi.Content = Loc.T(itemText);
                if (!string.IsNullOrEmpty(itemBox.PlaceholderText)) itemBox.PlaceholderText = Loc.T(itemBox.PlaceholderText);
                break;
            case TextBox textBox when !string.IsNullOrEmpty(textBox.PlaceholderText):
                textBox.PlaceholderText = Loc.T(textBox.PlaceholderText);
                break;
            case NumberBox numberBox when numberBox.Header is string header:
                numberBox.Header = Loc.T(header);
                break;
            case InfoBar infoBar:
                if (!string.IsNullOrEmpty(infoBar.Title)) infoBar.Title = Loc.T(infoBar.Title);
                if (!string.IsNullOrEmpty(infoBar.Message)) infoBar.Message = Loc.T(infoBar.Message);
                break;
            case TitleBar:
                // Populated by the window, including verbatim project and state names.
                return;
            case MenuFlyoutItem menuItem:
                if (!string.IsNullOrEmpty(menuItem.Text)) menuItem.Text = Loc.T(menuItem.Text);
                break;
            case NavigationViewItem navItem when navItem.Content is string s:
                navItem.Content = Loc.T(s);
                break;
        }

        // Flyouts are not visual-tree children until opened.
        if (element is Button { Flyout: MenuFlyout flyout })
            TranslateMenu(flyout.Items);

        var count = VisualTreeHelper.GetChildrenCount(element);
        for (var i = 0; i < count; i++)
            Walk(VisualTreeHelper.GetChild(element, i), depth + 1);
    }
}
