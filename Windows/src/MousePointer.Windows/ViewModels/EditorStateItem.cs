using System.ComponentModel;
using MousePointer.Core.Localization;

namespace MousePointer.Windows.ViewModels;

public sealed class EditorStateItem : INotifyPropertyChanged
{
    public static string TitleFor(string state) => MousePointer.Core.Windows.WindowsCursorMapping.StateTitles.TryGetValue(state, out var title) ? Loc.T(title) : state;

    private Microsoft.UI.Xaml.Media.Imaging.BitmapImage? _preview;
    public Microsoft.UI.Xaml.Media.Imaging.BitmapImage? Preview
    {
        get => _preview;
        set { _preview = value; OnPropertyChanged(nameof(Preview)); }
    }
    private bool _hasContent;
    public string Hint { get; set; } = "";
    public string State { get; set; } = "";
    public string Subtitle => Hint.Length > 0 || HasContent ? Hint : Loc.T("可选 / 未识别");
    public Microsoft.UI.Xaml.Visibility PlaceholderVisibility =>
        HasContent ? Microsoft.UI.Xaml.Visibility.Collapsed : Microsoft.UI.Xaml.Visibility.Visible;
    public bool HasContent
    {
        get => _hasContent;
        set
        {
            if (_hasContent == value) return;
            _hasContent = value;
            OnPropertyChanged(nameof(HasContent));
            OnPropertyChanged(nameof(Subtitle));
            OnPropertyChanged(nameof(PlaceholderVisibility));
        }
    }
    public event PropertyChangedEventHandler? PropertyChanged;
    private void OnPropertyChanged(string name) => PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(name));
    public override string ToString() => $"{State} {Subtitle}";
}

public sealed class FrameItem
{
    public Microsoft.UI.Xaml.Media.Imaging.BitmapImage? Image { get; set; }
    public int Index { get; set; }
    public string Label => (Index + 1).ToString();
}
