using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Windows.Foundation;
using Windows.UI;
using Microsoft.UI.Xaml.Media;
using MousePointer.Core.Localization;

namespace MousePointer.Windows.Pages;

public sealed class TagPanel : Panel
{
    internal void SetTags(IEnumerable<string> tags, Action<string>? search)
    {
        Children.Clear();
        int[] palette = [0x9861CB, 0xDF5565, 0xC79E2B, 0x4FA855, 0x20AEAA, 0x498AE3];
        foreach (var tag in tags.Take(16))
        {
            var color = palette[tag.Sum(c => (int)c) % palette.Length];
            SolidColorBrush Tint(byte alpha) => new(Color.FromArgb(alpha, (byte)(color >> 16), (byte)(color >> 8), (byte)color));
            var chip = new Button
            {
                Content = tag, CornerRadius = new CornerRadius(14), FontSize = 12, Padding = new Thickness(10, 3, 10, 3),
                Background = Tint(42), BorderBrush = Tint(98)
            };
            if (search != null)
            {
                ToolTipService.SetToolTip(chip, Loc.F("搜索标签「{0}」", tag));
                chip.Click += (_, _) => search(tag);
            }
            else chip.IsHitTestVisible = chip.IsTabStop = false;
            Children.Add(chip);
        }
    }

    protected override Size MeasureOverride(Size availableSize) => Layout(availableSize.Width, false);
    protected override Size ArrangeOverride(Size finalSize) => Layout(finalSize.Width, true);

    private Size Layout(double width, bool arrange)
    {
        double x = 0, y = 0, row = 0, used = 0;
        foreach (var child in Children)
        {
            if (!arrange) child.Measure(new Size(width, double.PositiveInfinity));
            var size = child.DesiredSize;
            if (x > 0 && x + size.Width > width) { y += row + 6; x = row = 0; }
            if (arrange) child.Arrange(new Rect(x, y, size.Width, size.Height));
            used = Math.Max(used, x + size.Width);
            x += size.Width + 6;
            row = Math.Max(row, size.Height);
        }
        return new Size(arrange ? width : used, y + row);
    }
}
