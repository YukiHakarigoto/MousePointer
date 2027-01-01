using System.Drawing;
using System.Drawing.Imaging;
using System.Runtime.InteropServices.WindowsRuntime;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using MousePointer.Core.Localization;
using MousePointer.Core.Models;
using MousePointer.Core.Services;
using Windows.Storage.Pickers;
using WinRT.Interop;

namespace MousePointer.Windows.Pages;

public sealed partial class ProjectForm
{
    private int _previewGeneration;
    private bool _settingColor;
    private byte[]? _cover;
    private Bitmap? _overview;

    private void InitPoster()
    {
        _cover = WorkshopPosterRenderer.ReadCover(_session.WorkingDirectory, Project.Workshop?.CustomPosterFile);
        var background = Project.PosterBackground ?? new();
        AutoColor.IsChecked = background.Automatic;
        SetColor(WorkshopPosterRenderer.BackgroundColor(background));
        Swatch.IsEnabled = Hex.IsEnabled = Sample.IsEnabled = !background.Automatic;
        ResetCover.Visibility = Show(_cover != null);
    }

    private void SetColor(Color color)
    {
        _settingColor = true;
        var picked = global::Windows.UI.Color.FromArgb(255, color.R, color.G, color.B);
        if (Picker.Color != picked) Picker.Color = picked;
        Hex.Text = $"#{color.R:X2}{color.G:X2}{color.B:X2}";
        Swatch.Background = new SolidColorBrush(picked);
        _settingColor = false;
    }

    private Color? ParseColor()
    {
        var code = Hex.Text.Trim().TrimStart('#');
        if (code.Length == 3) code = string.Concat(code.Select(c => new string(c, 2)));
        return code.Length == 6 && int.TryParse(code, System.Globalization.NumberStyles.HexNumber, null, out var rgb)
            ? Color.FromArgb(255, Color.FromArgb(rgb)) : null;
    }

    private ThemePosterBackground BackgroundSettings()
    {
        var c = ParseColor() ?? Color.White;
        return new ThemePosterBackground
        {
            Automatic = AutoColor.IsChecked == true, Hue = c.GetHue() / 360.0, Saturation = c.GetSaturation(), Lightness = c.GetBrightness()
        };
    }

    private void AutoColor_Click(object sender, RoutedEventArgs e)
    {
        Swatch.IsEnabled = Hex.IsEnabled = Sample.IsEnabled = AutoColor.IsChecked != true;
        Sample.IsChecked = false;
        UpdateActions();
        _ = RefreshPreviewAsync();
    }

    private void Picker_Changed(ColorPicker sender, ColorChangedEventArgs args)
    {
        if (!_ready || _settingColor || !Hex.IsEnabled) return;
        SetColor(Color.FromArgb(args.NewColor.R, args.NewColor.G, args.NewColor.B));
        UpdateActions();
        _ = RefreshPreviewAsync();
    }

    private void Hex_Changed(object sender, TextChangedEventArgs e)
    {
        if (!_ready || _settingColor || !Hex.IsEnabled) return;
        UpdateActions();
        if (ParseColor() is not { } c)
        {
            _previewGeneration++;
            ColorHint.Text = Loc.T("颜色值格式： #RRGGBB（也支持 #RGB）");
            return;
        }
        _settingColor = true;
        Picker.Color = global::Windows.UI.Color.FromArgb(255, c.R, c.G, c.B);
        Swatch.Background = new SolidColorBrush(Picker.Color);
        _settingColor = false;
        _ = RefreshPreviewAsync();
    }

    private void Overview_Pressed(object sender, PointerRoutedEventArgs e)
    {
        if (Sample.IsChecked != true || _overview is null) return;
        var point = e.GetCurrentPoint(Overview).Position;
        var scale = Math.Min(Overview.ActualWidth / _overview.Width, Overview.ActualHeight / _overview.Height);
        var x = (int)((point.X - Overview.ActualWidth / 2) / scale + _overview.Width / 2);
        var y = (int)((point.Y - Overview.ActualHeight / 2) / scale + _overview.Height / 2);
        if (x < 0 || y < 0 || x >= _overview.Width || y >= _overview.Height) return;
        Sample.IsChecked = false;
        SetColor(_overview.GetPixel(x, y));
        UpdateActions();
        _ = RefreshPreviewAsync();
    }

    private static byte[] Png(Bitmap bitmap)
    {
        using var stream = new MemoryStream();
        bitmap.Save(stream, ImageFormat.Png);
        return stream.ToArray();
    }

    private async void ChooseCover_Click(object sender, RoutedEventArgs e)
    {
        try
        {
            var picker = new FileOpenPicker();
            InitializeWithWindow.Initialize(picker, WindowNative.GetWindowHandle(_owner));
            foreach (var ext in new[] { ".png", ".jpg", ".jpeg", ".gif", ".bmp", ".tiff" }) picker.FileTypeFilter.Add(ext);
            if (await picker.PickSingleFileAsync() is not { } file) return;
            using var bitmap = new Bitmap(file.Path);
            _cover = Png(bitmap);
            UpdateActions();
            await RefreshPreviewAsync();
        }
        catch (Exception ex) { Feedback.Text = ex.Message; }
    }

    private void ResetCover_Click(object sender, RoutedEventArgs e)
    {
        _cover = null;
        UpdateActions();
        _ = RefreshPreviewAsync();
    }

    private static BitmapImage Decode(byte[] bytes)
    {
        using var ms = new MemoryStream(bytes);
        using var stream = ms.AsRandomAccessStream();
        var image = new BitmapImage();
        image.SetSource(stream);
        return image;
    }

    private async Task RefreshPreviewAsync()
    {
        var generation = ++_previewGeneration;
        ResetCover.Visibility = Show(_cover != null);
        await Task.Delay(160);
        if (!_ready || generation != _previewGeneration) return;
        try
        {
            var background = BackgroundSettings();
            var result = await Task.Run(() =>
            {
                var states = WorkshopPackager.ReadPreviewStates(_session.WorkingDirectory, Project);
                try
                {
                    if (states.Count == 0) return null;
                    var images = WorkshopPosterRenderer.Preview(states, background);
                    using var cover = images.Cover;
                    using var overview = images.Overview;
                    return new { Cover = Png(cover), Overview = Png(overview), images.Background };
                }
                finally { foreach (var state in states) foreach (var frame in state.Frames) frame.Dispose(); }
            });
            if (!_ready || generation != _previewGeneration) return;
            var cover = _cover ?? result?.Cover;
            Cover.Source = cover == null ? null : Decode(cover);
            EmptyCover.Visibility = Show(cover == null);
            if (result != null)
            {
                Overview.Source = Decode(result.Overview);
                using var stream = new MemoryStream(result.Overview);
                using var bitmap = new Bitmap(stream);
                _overview?.Dispose();
                _overview = new Bitmap(bitmap);
                if (background.Automatic) SetColor(result.Background);
            }
            ColorHint.Text = Loc.T(result == null ? "添加鼠标指针状态后生成预览图。" : "背景色默认取自鼠标指针主色，也可以手动调整。");
        }
        catch (Exception ex) { if (_ready && generation == _previewGeneration) ColorHint.Text = ex.Message; }
    }
}
