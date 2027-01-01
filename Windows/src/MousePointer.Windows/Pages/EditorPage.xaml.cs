using System.Collections.ObjectModel;
using System.Collections.Specialized;
using System.Drawing;
using System.Drawing.Imaging;
using System.Runtime.InteropServices.WindowsRuntime;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml.Navigation;
using MousePointer.Core.Localization;
using MousePointer.Core.Models;
using MousePointer.Core.Services;
using MousePointer.Core.Windows;
using MousePointer.Windows.ViewModels;
using MousePointer.Windows.Localization;
using Windows.Storage.Pickers;
using WinRT.Interop;

namespace MousePointer.Windows.Pages;

public sealed partial class EditorPage : Page
{
    private ThemeEditorSession? _session;
    private string? _currentState;
    private List<Bitmap> _frames = [];
    private List<double> _delays = [];
    private PoiV2StateMetadata? _currentMetadata;
    private readonly Dictionary<string, PoiV2StateMetadata> _stateMetadata = new(StringComparer.Ordinal);
    private bool _loading;
    private int _currentFrameIndex;
    private bool _isPlaying;
    private DispatcherQueueTimer? _playTimer;
    private DispatcherQueueTimer? _autoSaveTimer;
    private Task _writer = Task.CompletedTask;
    private readonly HashSet<string> _pendingParameters = new(StringComparer.Ordinal);
    public EditorWindow? Owner { get; set; }
    public TitleBar TitleBar => EditorTitle;
    private bool FormOpen { get; set; }
    private int _frameGeneration;

    public ObservableCollection<EditorStateItem> States { get; } = [];
    public ObservableCollection<FrameItem> FrameItems { get; } = [];

    public EditorPage()
    {
        InitializeComponent();
        _autoSaveTimer = DispatcherQueue.CreateTimer();
        _autoSaveTimer.Interval = TimeSpan.FromMilliseconds(700);
        _autoSaveTimer.IsRepeating = false;
        _autoSaveTimer.Tick += AutoSaveTimer_Tick;
        FrameItems.CollectionChanged += FrameItems_CollectionChanged;
        Loaded += (_, _) => UiLocalizer.Localize(this);
        Loaded += (_, _) => _ = InitPreviewBackdropAsync();
    }

    private bool _checkerboardLoaded;

    private async Task InitPreviewBackdropAsync()
    {
        if (_checkerboardLoaded) return;
        _checkerboardLoaded = true;
        try
        {
            using var bmp = new System.Drawing.Bitmap(512, 512, System.Drawing.Imaging.PixelFormat.Format32bppArgb);
            using (var g = System.Drawing.Graphics.FromImage(bmp))
            using (var light = new System.Drawing.SolidBrush(System.Drawing.Color.FromArgb(18, 255, 255, 255)))
            using (var dark = new System.Drawing.SolidBrush(System.Drawing.Color.FromArgb(22, 0, 0, 0)))
            {
                g.Clear(System.Drawing.Color.Transparent);
                for (var y = 0; y < 512; y += 24)
                for (var x = 0; x < 512; x += 24)
                    g.FillRectangle(((x / 24 + y / 24) % 2 == 0) ? light : dark, x, y, 24, 24);
            }
            using var ms = new MemoryStream();
            bmp.Save(ms, System.Drawing.Imaging.ImageFormat.Png);
            ms.Position = 0;
            using var ras = ms.AsRandomAccessStream();
            var image = new BitmapImage();
            await image.SetSourceAsync(ras);
            PreviewBackdrop.Background = new ImageBrush { ImageSource = image, Stretch = Stretch.UniformToFill };
        }
        catch (Exception ex) when (ex is IOException or ArgumentException or InvalidOperationException or OutOfMemoryException) { }
    }

    private void ToggleHotspot_Click(object sender, RoutedEventArgs e) => HotspotSwitch.IsOn = HotspotButton.IsChecked == true;

    private void ShowHotspot_Changed(object sender, RoutedEventArgs e)
    {
        if (HotspotButton is null) return;
        HotspotButton.IsChecked = ((ToggleSwitch)sender).IsOn;
        UpdateHotspotOverlay();
    }
    private void PreviewImage_SizeChanged(object sender, SizeChangedEventArgs e) => UpdateHotspotOverlay();

    private void UpdateHotspotOverlay()
    {
        if (HotspotOverlay is null) return;
        if (_frames.Count == 0 || !HotspotSwitch.IsOn)
        {
            HotspotOverlay.Visibility = Visibility.Collapsed;
            return;
        }
        var w = PreviewImage.ActualWidth;
        var h = PreviewImage.ActualHeight;
        if (w <= 0 || h <= 0) return;
        try
        {
            var origin = PreviewImage.TransformToVisual(HotspotOverlay).TransformPoint(new global::Windows.Foundation.Point(0, 0));
            var fw = _frames[0].Width;
            var fh = _frames[0].Height;
            var scale = Math.Min(w / fw, h / fh);
            var dw = fw * scale;
            var dh = fh * scale;
            var left = origin.X + (w - dw) / 2;
            var top = origin.Y + (h - dh) / 2;
            var hx = (int)Math.Clamp(double.IsNaN(HotXBox.Value) ? 0 : HotXBox.Value, 0, Math.Max(0, fw));
            var hy = (int)Math.Clamp(double.IsNaN(HotYBox.Value) ? 0 : HotYBox.Value, 0, Math.Max(0, fh));
            var x = left + (hx + 0.5) * scale;
            var y = top + (hy + 0.5) * scale;
            HotspotH.X1 = left; HotspotH.X2 = left + dw; HotspotH.Y1 = HotspotH.Y2 = y;
            HotspotV.Y1 = top; HotspotV.Y2 = top + dh; HotspotV.X1 = HotspotV.X2 = x;
            Canvas.SetLeft(HotspotPoint, x - HotspotPoint.Width / 2);
            Canvas.SetTop(HotspotPoint, y - HotspotPoint.Height / 2);
            HotspotOverlay.Visibility = Visibility.Visible;
        }
        catch (Exception ex) when (ex is ArgumentException or InvalidOperationException) { }
    }

    private void ScheduleAutoSave()
    {
        if (_autoSaveTimer is null || _session is null) return;
        _autoSaveTimer.Stop();
        _autoSaveTimer.Start();
    }

    private void AutoSaveTimer_Tick(DispatcherQueueTimer sender, object args)
    {
        if (_session is null) return;
        _ = SaveProjectAsync(automatic: true);
    }

    protected override void OnNavigatedTo(NavigationEventArgs e)
    {
        base.OnNavigatedTo(e);
        if (e.Parameter is not ThemeSummary theme) return;
        EditorTitle.Title = App.WindowTitle;
        ThemeTitle.Text = EditorTitle.Subtitle = theme.Name;
        try
        {
            _session = ThemeEditorSession.Open(theme);
            RefreshTitle();
            LoadStateIndex();
        }
        catch (Exception ex)
        {
            ShowStatus("无法打开编辑器", ex.Message, InfoBarSeverity.Error);
            return;
        }

    }

    private void LoadStateIndex(string? selected = null)
    {
        if (_session is null) return;
        _stateMetadata.Clear();
        foreach (var file in PoiV2Store.StateMetadataFiles(_session.WorkingDirectory))
        {
            try
            {
                var meta = PoiV2Store.ReadStateMetadataFile(file);
                if (ThemeEditorSession.ValidStateName(meta.State)) _stateMetadata[meta.State] = meta;
            }
            catch (Exception ex) when (ex is IOException or System.Text.Json.JsonException or InvalidDataException) { }
        }
        States.Clear();
        var ordered = WindowsCursorMapping.CanonicalStates
            .Concat((_session.Metadata.AlternativeStates ?? []).Where(ThemeEditorSession.ValidStateName))
            .Concat(_stateMetadata.Keys.OrderBy(k => k, StringComparer.Ordinal))
            .Distinct(StringComparer.Ordinal);
        foreach (var state in ordered)
        {
            States.Add(new EditorStateItem
            {
                State = state,
                Hint = Hints.TryGetValue(state, out var hint) ? Loc.T(hint) : "",
                HasContent = _stateMetadata.ContainsKey(state),
            });
        }
        BindSections(selected);
        _ = LoadThumbnailsAsync();
    }

    private void StateList_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (sender is not ListView { SelectedItem: EditorStateItem item }) return;
        foreach (var list in Sections) if (!ReferenceEquals(list, sender)) list.SelectedItem = null;
        LoadState(item.State);
    }

    private void LoadState(string state)
    {
        if (_session is null) return;
        if (_dragPointer != null)
        {
            _dragPointer = null;
            PreviewImage.ReleasePointerCaptures();
            ScheduleAutoSave();
        }
        DisposeFrames();
        StopPlayback();
        _currentFrameIndex = 0;
        _currentState = state;
        RefreshSubtitle();
        _currentMetadata = _stateMetadata.TryGetValue(state, out var meta) ? meta : null;
        try
        {
            _frames = _currentMetadata is null ? [] : PoiV2Store.ReadStateFrames(_session.WorkingDirectory, _currentMetadata);
        }
        catch (Exception ex) when (ex is IOException or InvalidDataException or ArgumentException)
        {
            _frames = [];
            _currentMetadata = null;
            ShowStatus("无法读取状态", ex.Message, InfoBarSeverity.Error);
        }
        _delays = _currentMetadata?.FrameDelaysMs.ToList() ?? (EquatingDelays(6));
        _loading = true;
        HotXBox.Maximum = _frames.Count > 0 ? Math.Max(0, _frames[0].Width - 1) : 2047;
        HotYBox.Maximum = _frames.Count > 0 ? Math.Max(0, _frames[0].Height - 1) : 2047;
        HotXBox.Value = _currentMetadata?.Hotspot.X ?? 0;
        HotYBox.Value = _currentMetadata?.Hotspot.Y ?? 0;
        FpsBox.Value = _frames.Count > 0 ? Math.Round(AverageFps(_delays), 2) : 6;
        _loading = false;
        var item = States.First(s => s.State == state);
        WhenText.Text = Loc.T("出现时机") + "  " + item.Hint;
        WhenText.Visibility = Visible(Hints.ContainsKey(state));
        AlternativeTools.Visibility = Visible(!WindowsCursorMapping.IsKnownState(state));
        RefreshStateInfo();
        _ = RefreshFrameListAsync();
        if (_frames.Count > 1) PlayPause_Click(this, new RoutedEventArgs());
    }

    private static List<double> EquatingDelays(int fps) => Enumerable.Repeat(1000.0 / Math.Clamp(fps, 1, 60), 1).ToList();

    private static double AverageFps(IReadOnlyList<double> delays)
    {
        var avg = delays.Count > 0 ? delays.Average() : 100.0;
        return avg > 0 ? Math.Clamp(1000.0 / avg, 1, 60) : 6;
    }

    private void RefreshStateInfo()
    {
        if (_currentState is null) return;
        var has = _frames.Count > 0;
        SelectedStateLabel.Text = EditorStateItem.TitleFor(_currentState);
        var animated = _frames.Count > 1;
        PreviewPlaceholder.Visibility = EmptyDetails.Visibility = Visible(!has);
        CanvasTools.Visibility = PreviewBackdrop.Visibility = StateFacts.Visibility =
            FrameDetails.Visibility = Timeline.Visibility = Visible(has);
        Playback.Visibility = AnimationDetails.Visibility = Visible(animated);
        if (!has)
        {
            PreviewImage.Source = null;
            HotspotOverlay.Visibility = Visibility.Collapsed;
            return;
        }
        _currentFrameIndex = Math.Clamp(_currentFrameIndex, 0, _frames.Count - 1);
        TypeText.Text = Loc.T(animated ? "动态鼠标指针 (ANI)" : "静态鼠标指针 (CUR)");
        SizeText.Text = $"{_frames[0].Width} × {_frames[0].Height} px";
        var role = WindowsCursorMapping.Roles.FirstOrDefault(r => r.StateId == _currentState);
        TechText.Text = string.Join("\n", Loc.T("内部名") + "  " + _currentState,
            Loc.T("源文件") + "  " + (_currentMetadata?.Source?.File ?? _currentMetadata?.SpriteSheets.FirstOrDefault()?.File ?? "—"),
            Loc.T("接管鼠标指针") + "  " + (role?.RegistryName ?? Loc.T("无（此状态不会被应用）")));
        FrameCountText.Text = _frames.Count.ToString();
        TimelineTitle.Text = Loc.F("{0} 帧", _frames.Count);
        RefreshFrameDelay();
        FitPreview();
    }

    private void RefreshFrameDelay()
    {
        DelayInfoText.Text = $"{CurrentDelay:0.#} ms";
    }

    private double CurrentDelay => _currentFrameIndex < _delays.Count && _delays[_currentFrameIndex] > 0
        ? _delays[_currentFrameIndex] : 100;

    private static async Task<BitmapImage?> BitmapFromBitmapAsync(Bitmap frame, int pixelLimit = 0)
    {
        using var memory = new MemoryStream();
        // Cache enlarged pixels for the preview. WinUI's linear stretch otherwise blurs tiny pixel art.
        var scale = pixelLimit / Math.Max(frame.Width, frame.Height);
        if (scale > 1)
        {
            using var enlarged = new Bitmap(frame.Width * scale, frame.Height * scale);
            using (var graphics = Graphics.FromImage(enlarged))
            {
                graphics.InterpolationMode = System.Drawing.Drawing2D.InterpolationMode.NearestNeighbor;
                graphics.PixelOffsetMode = System.Drawing.Drawing2D.PixelOffsetMode.Half;
                graphics.DrawImage(frame, new System.Drawing.Rectangle(0, 0, enlarged.Width, enlarged.Height),
                    0, 0, frame.Width, frame.Height, GraphicsUnit.Pixel);
            }
            enlarged.Save(memory, ImageFormat.Png);
        }
        else frame.Save(memory, ImageFormat.Png);
        memory.Position = 0;
        try
        {
            using var randomAccess = memory.AsRandomAccessStream();
            var image = new BitmapImage();
            await image.SetSourceAsync(randomAccess);
            return image;
        }
        catch (Exception ex) when (ex is IOException or ArgumentException or InvalidOperationException) { return null; }
    }

    private async Task RefreshFrameListAsync()
    {
        var generation = ++_frameGeneration;
        var items = new List<FrameItem>();
        // Keep extra decoded pixels under 32 MiB even for long animations.
        var pixelLimit = Math.Min(384, (int)Math.Sqrt(8_388_608d / Math.Max(1, _frames.Count)));
        for (var i = 0; i < _frames.Count; i++)
        {
            var image = await BitmapFromBitmapAsync(_frames[i], pixelLimit);
            if (generation != _frameGeneration || _cleanedUp) return;
            items.Add(new FrameItem { Image = image, Index = i });
            if (i == 0) PreviewImage.Source = image;
        }
        _loading = true;
        FrameItems.Clear();
        foreach (var item in items) FrameItems.Add(item);
        FrameList.SelectedIndex = _currentFrameIndex < FrameItems.Count ? _currentFrameIndex : -1;
        _loading = false;
        if (States.FirstOrDefault(s => s.State == _currentState) is { } state) state.Preview = items.FirstOrDefault()?.Image;
        ProjectImage.Source = States.FirstOrDefault(s => s.HasContent)?.Preview;
        await UpdatePreviewAsync();
    }

    private Task UpdatePreviewAsync()
    {
        if (_currentFrameIndex < FrameItems.Count) PreviewImage.Source = FrameItems[_currentFrameIndex].Image;
        return Task.CompletedTask;
    }

    private void NumberBox_ValueChanged(NumberBox sender, NumberBoxValueChangedEventArgs args)
    {
        if (_loading || _currentState is null || _frames.Count == 0) return;
        SaveHotspotIfChanged();
    }

    private void FpsBox_ValueChanged(NumberBox sender, NumberBoxValueChangedEventArgs args)
    {
        if (_loading || _currentState is null || _frames.Count == 0) return;
        if (double.IsNaN(FpsBox.Value) || _frames.Count < 2 || FpsBox.Value == Math.Round(AverageFps(_delays), 2)) return;
        var fps = Math.Clamp(FpsBox.Value, 1, 60);
        _delays = Enumerable.Repeat(1000.0 / fps, _frames.Count).ToList();
        if (_currentMetadata is null) return;
        _currentMetadata.FrameDelaysMs = _delays.ToList();
        _pendingParameters.Add(_currentMetadata.State);
        RefreshFrameDelay();
        ScheduleAutoSave();
    }

    private bool PersistCurrentState()
    {
        if (_session is null || _currentState is null || _frames.Count == 0) return false;
        try
        {
            var x = (int)Math.Clamp(double.IsNaN(HotXBox.Value) ? 0 : HotXBox.Value, 0, Math.Max(0, _frames[0].Width - 1));
            var y = (int)Math.Clamp(double.IsNaN(HotYBox.Value) ? 0 : HotYBox.Value, 0, Math.Max(0, _frames[0].Height - 1));
            _session.SaveState(_currentState, _frames, _delays, x, y, _currentMetadata?.Source);
            _pendingParameters.Remove(_currentState);
            _currentMetadata = PoiV2Store.TryReadStateMetadata(_session.WorkingDirectory, _currentState);
            if (_currentMetadata is not null) _stateMetadata[_currentState] = _currentMetadata;
            var item = States.FirstOrDefault(s => s.State == _currentState);
            if (item is not null)
            {
                item.HasContent = true;
            }
            RefreshStateInfo();
            ScheduleAutoSave();
            return true;
        }
        catch (Exception ex) when (ex is IOException or InvalidDataException or UnauthorizedAccessException)
        {
            ShowStatus("保存状态失败", ex.Message, InfoBarSeverity.Error);
            return false;
        }
    }

    private async Task<List<string>?> PickContentFilesAsync()
    {
        var picker = new FileOpenPicker { SuggestedStartLocation = PickerLocationId.PicturesLibrary };
        foreach (var ext in new[] { ".png", ".jpg", ".jpeg", ".bmp", ".tif", ".tiff", ".gif", ".cur", ".ani" }) picker.FileTypeFilter.Add(ext);
        picker.CommitButtonText = Loc.T("选择");
        var window = Owner;
        if (window is not null) InitializeWithWindow.Initialize(picker, WindowNative.GetWindowHandle(window));
        var files = await picker.PickMultipleFilesAsync();
        return files is null || files.Count == 0 ? null : files.Select(f => f.Path).ToList();
    }

    private async Task<LoadedFrameSet?> LoadContentFilesWithDetectionAsync(List<string> paths)
    {
        if (paths.Count == 1 && Path.GetExtension(paths[0]).ToLowerInvariant() is ".png" or ".jpg" or ".jpeg" or ".bmp" or ".gif" or ".tif" or ".tiff")
        {
            try
            {
                using var source = new Bitmap(paths[0]);
                var candidate = await Task.Run(() => SpriteSheetDetector.Detect(source));
                if (candidate is not null && source.Width % candidate.Columns == 0 && source.Height % candidate.Rows == 0 && candidate.Columns * candidate.Rows > 1)
                {
                    var dialog = new ContentDialog
                    {
                        Title = Loc.T("检测到疑似精灵图"),
                        Content = Loc.F("检测到 {0} 列 × {1} 行，共 {2} 帧。按精灵图导入，还是作为单张图片导入？", candidate.Columns, candidate.Rows, candidate.Columns * candidate.Rows),
                        PrimaryButtonText = Loc.T("按精灵图导入"),
                        SecondaryButtonText = Loc.T("作为单张图片导入"),
                        CloseButtonText = Loc.T("取消"),
                        DefaultButton = ContentDialogButton.Primary,
                        XamlRoot = XamlRoot,
                    };
                    var choice = await dialog.ShowAsync();
                    if (choice == ContentDialogResult.None) return null;
                    if (choice == ContentDialogResult.Primary)
                    {
                        var frames = await Task.Run(() => SpriteSheetImportService.Slice(source, candidate.Rows, candidate.Columns));
                        return new LoadedFrameSet(frames, 0, 0, Enumerable.Repeat(100.0, frames.Count).ToList(), "IMAGE");
                    }
                }
            }
            catch (Exception ex) when (ex is IOException or InvalidDataException or ArgumentException or OutOfMemoryException) { }
        }
        return await Task.Run(() => FrameImportService.Load(paths));
    }

    private async void ReplaceContent_Click(object sender, RoutedEventArgs e)
    {
        if (_session is null || _currentState is null) return;
        var selected = _currentState;
        var paths = await PickContentFilesAsync();
        if (paths is null || selected != _currentState || _cleanedUp) return;
        await ReplaceAsync(paths);
    }

    private async Task ReplaceAsync(List<string> paths)
    {
        try
        {
            var target = _currentState;
            var loaded = await LoadContentFilesWithDetectionAsync(paths);
            if (loaded is null) return;
            await WaitForWriterAsync();
            if (target != _currentState || _cleanedUp) { foreach (var f in loaded.Frames) f.Dispose(); return; }
            StopPlayback();
            loaded = loaded.ForReplacement(_currentMetadata);
            DisposeFrames();
            _frames = loaded.Frames;
            _delays = loaded.DelaysMs;
            _loading = true;
            HotXBox.Maximum = Math.Max(0, _frames[0].Width - 1);
            HotYBox.Maximum = Math.Max(0, _frames[0].Height - 1);
            HotXBox.Value = Math.Clamp(loaded.HotspotX, 0, Math.Max(0, _frames[0].Width - 1));
            HotYBox.Value = Math.Clamp(loaded.HotspotY, 0, Math.Max(0, _frames[0].Height - 1));
            FpsBox.Value = Math.Round(AverageFps(_delays), 2);
            _loading = false;
            _currentFrameIndex = 0;
            if (!PersistCurrentState()) return;
            await RefreshFrameListAsync();
            await UpdatePreviewAsync();
            RefreshStateInfo();
            ShowStatus(Loc.T("已替换内容"), Loc.F("「{0}」现在有 {1} 帧。", _currentState, _frames.Count), InfoBarSeverity.Success);
        }
        catch (Exception ex) when (ex is IOException or InvalidDataException or ArgumentException or CursorParseException or OutOfMemoryException)
        {
            ShowStatus("导入图片失败", ex.Message, InfoBarSeverity.Error);
        }
    }

    private async void AppendContent_Click(object sender, RoutedEventArgs e)
    {
        if (_session is null || _currentState is null) return;
        if (_frames.Count == 0) { ReplaceContent_Click(sender, e); return; }
        var selected = _currentState;
        var paths = await PickContentFilesAsync();
        if (paths is null || selected != _currentState || _cleanedUp) return;
        await AppendAsync(paths);
    }

    private async Task AppendAsync(List<string> paths)
    {
        try
        {
            var target = _currentState;
            var loaded = await LoadContentFilesWithDetectionAsync(paths);
            if (loaded is null) return;
            await WaitForWriterAsync();
            if (_cleanedUp || target != _currentState || _frames.Count == 0 || loaded.Frames.Any(f => f.Width != _frames[0].Width || f.Height != _frames[0].Height))
            {
                foreach (var f in loaded.Frames) f.Dispose();
                ShowStatus("无法追加帧", "追加的帧尺寸必须与当前状态一致。", InfoBarSeverity.Warning);
                return;
            }
            StopPlayback();
            loaded = loaded.WithFallbackTiming(_delays);
            _frames.AddRange(loaded.Frames);
            _delays.AddRange(loaded.DelaysMs);
            _loading = true;
            FpsBox.Value = Math.Round(AverageFps(_delays), 2);
            _loading = false;
            _currentFrameIndex = Math.Min(_currentFrameIndex, _frames.Count - 1);
            if (!PersistCurrentState()) return;
            await RefreshFrameListAsync();
            await UpdatePreviewAsync();
            RefreshStateInfo();
            ShowStatus(Loc.T("已追加帧"), Loc.F("「{0}」现在有 {1} 帧。", _currentState, _frames.Count), InfoBarSeverity.Success);
        }
        catch (Exception ex) when (ex is IOException or InvalidDataException or ArgumentException or CursorParseException or OutOfMemoryException)
        {
            ShowStatus("导入图片失败", ex.Message, InfoBarSeverity.Error);
        }
    }

    private async void ImportSpriteSheet_Click(object sender, RoutedEventArgs e)
    {
        if (_session is null || _currentState is null) return;
        try
        {
            var picker = new FileOpenPicker { SuggestedStartLocation = PickerLocationId.PicturesLibrary };
            foreach (var ext in new[] { ".png", ".jpg", ".jpeg", ".bmp", ".gif", ".tif", ".tiff" }) picker.FileTypeFilter.Add(ext);
            var window = Owner;
            if (window is not null) InitializeWithWindow.Initialize(picker, WindowNative.GetWindowHandle(window));
            var file = await picker.PickSingleFileAsync();
            if (file is null) return;
            int guessRows, guessCols;
            using (var source = new System.Drawing.Bitmap(file.Path))
                (guessRows, guessCols) = SpriteSheetImportService.Guess(source);
            var rowsBox = new NumberBox { Header = Loc.T("行数"), Minimum = 1, Maximum = 256, SmallChange = 1, SpinButtonPlacementMode = NumberBoxSpinButtonPlacementMode.Compact, Value = guessRows };
            var colsBox = new NumberBox { Header = Loc.T("列数"), Minimum = 1, Maximum = 256, SmallChange = 1, SpinButtonPlacementMode = NumberBoxSpinButtonPlacementMode.Compact, Value = guessCols };
            var panel = new StackPanel { Spacing = 8 };
            panel.Children.Add(new TextBlock { Text = Loc.T("把一张精灵图按网格切成多帧，并替换当前状态的内容。请填写行数与列数。"), TextWrapping = TextWrapping.Wrap });
            panel.Children.Add(rowsBox);
            panel.Children.Add(colsBox);
            var dialog = new ContentDialog
            {
                Title = Loc.T("作为精灵图导入"), Content = panel,
                PrimaryButtonText = Loc.T("导入并替换"), CloseButtonText = Loc.T("取消"),
                DefaultButton = ContentDialogButton.Primary, XamlRoot = XamlRoot,
            };
            if (await dialog.ShowAsync() != ContentDialogResult.Primary) return;
            var rows = (int)Math.Round(double.IsNaN(rowsBox.Value) ? 1 : rowsBox.Value);
            var cols = (int)Math.Round(double.IsNaN(colsBox.Value) ? 1 : colsBox.Value);
            var target = _currentState;
            var frames = await Task.Run(() =>
            {
                using var source = new System.Drawing.Bitmap(file.Path);
                return SpriteSheetImportService.Slice(source, rows, cols);
            });
            await WaitForWriterAsync();
            if (_cleanedUp || target != _currentState) { foreach (var f in frames) f.Dispose(); return; }
            DisposeFrames();
            _frames = frames;
            _delays = Enumerable.Repeat(100.0, frames.Count).ToList();
            _currentFrameIndex = 0;
            _loading = true;
            HotXBox.Maximum = Math.Max(0, frames[0].Width - 1);
            HotYBox.Maximum = Math.Max(0, frames[0].Height - 1);
            HotXBox.Value = 0; HotYBox.Value = 0; FpsBox.Value = 10;
            _loading = false;
            if (!PersistCurrentState()) return;
            await RefreshFrameListAsync();
            await UpdatePreviewAsync();
            RefreshStateInfo();
            ShowStatus(Loc.T("已导入精灵图"), Loc.F("已切出 {0} 帧。", frames.Count), InfoBarSeverity.Success);
        }
        catch (Exception ex) when (ex is IOException or InvalidDataException or ArgumentException or OutOfMemoryException)
        {
            ShowStatus(Loc.T("导入精灵图失败"), ex.Message, InfoBarSeverity.Error);
        }
    }

    private async void RemoveContent_Click(object sender, RoutedEventArgs e) => await RemoveContentWithConfirmationAsync();

    private async Task RemoveContentWithConfirmationAsync()
    {
        if (_session is null || _currentState is null || _frames.Count == 0) return;
        var dialog = new ContentDialog
        {
            Title = Loc.T("移除内容？"),
            Content = Loc.F("将移除「{0}」的全部内容。这个操作会保存到项目中。", _currentState),
            PrimaryButtonText = Loc.T("移除"),
            CloseButtonText = Loc.T("取消"),
            DefaultButton = ContentDialogButton.Close,
            XamlRoot = XamlRoot,
        };
        if (await dialog.ShowAsync() != ContentDialogResult.Primary) return;
        try
        {
            StopPlayback();
            await WaitForWriterAsync();
            _session.RemoveState(_currentState);
            _pendingParameters.Remove(_currentState);
            _stateMetadata.Remove(_currentState);
            DisposeFrames();
            _currentMetadata = null;
            _delays = [];
            _currentFrameIndex = 0;
            _loading = true; HotXBox.Value = 0; HotYBox.Value = 0; FpsBox.Value = 6; _loading = false;
            var item = States.FirstOrDefault(s => s.State == _currentState);
            if (item is not null) { item.HasContent = false; item.Preview = null; }
            ProjectImage.Source = States.FirstOrDefault(s => s.HasContent)?.Preview;
            FrameItems.Clear();
            RefreshStateInfo();
            PreviewImage.Source = null;
            ScheduleAutoSave();
            ShowStatus(Loc.T("已移除内容"), Loc.F("「{0}」现在是空状态。", _currentState), InfoBarSeverity.Success);
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            ShowStatus("移除失败", ex.Message, InfoBarSeverity.Error);
        }
    }

    private async void FrameItems_CollectionChanged(object? sender, NotifyCollectionChangedEventArgs e)
    {
        if (_loading || e.Action != NotifyCollectionChangedAction.Move || e.OldItems is not { Count: 1 } || e.NewItems is not { Count: 1 }) return;
        var generation = _frameGeneration;
        await WaitForWriterAsync();
        if (_cleanedUp || generation != _frameGeneration) return;
        var oldIndex = e.OldStartingIndex;
        var newIndex = e.NewStartingIndex;
        if (oldIndex < 0 || newIndex < 0 || oldIndex >= _frames.Count || newIndex >= _frames.Count || oldIndex == newIndex) return;
        var selected = FrameList.SelectedItem as FrameItem;
        var frame = _frames[oldIndex];
        _frames.RemoveAt(oldIndex);
        _frames.Insert(newIndex, frame);
        if (_delays.Count == _frames.Count)
        {
            var delay = _delays[oldIndex];
            _delays.RemoveAt(oldIndex);
            _delays.Insert(newIndex, delay);
        }
        _currentFrameIndex = selected is null ? Math.Clamp(newIndex, 0, _frames.Count - 1) : Math.Max(0, FrameItems.IndexOf(selected));
        if (!PersistCurrentState()) return;
        await RefreshFrameListAsync();
        await UpdatePreviewAsync();
        RefreshStateInfo();
        ShowStatus(Loc.T("已调整帧顺序"), Loc.T("新的帧顺序会在自动保存时写入项目。"), InfoBarSeverity.Informational);
    }

    private void FrameList_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_loading) return;
        if (FrameList.SelectedIndex < 0 || FrameList.SelectedIndex >= _frames.Count) return;
        StopPlayback();
        _currentFrameIndex = FrameList.SelectedIndex;
        RefreshStateInfo();
        _ = UpdatePreviewAsync();
    }

    private void PreviousFrame_Click(object sender, RoutedEventArgs e) => SelectFrame(_currentFrameIndex - 1);
    private void NextFrame_Click(object sender, RoutedEventArgs e) => SelectFrame(_currentFrameIndex + 1);

    private void SelectFrame(int index)
    {
        if (_frames.Count == 0) return;
        StopPlayback();
        _currentFrameIndex = ((index % _frames.Count) + _frames.Count) % _frames.Count;
        _loading = true;
        FrameList.SelectedIndex = _currentFrameIndex;
        _loading = false;
        RefreshStateInfo();
        _ = UpdatePreviewAsync();
    }

    private void PlayPause_Click(object sender, RoutedEventArgs e)
    {
        if (_isPlaying) { StopPlayback(); return; }
        if (_frames.Count < 2) return;
        _playTimer ??= DispatcherQueue.CreateTimer();
        _playTimer.Interval = TimeSpan.FromMilliseconds(Math.Max(16, CurrentDelay));
        _playTimer.Tick -= PlayTimer_Tick;
        _playTimer.Tick += PlayTimer_Tick;
        _playTimer.Start();
        _isPlaying = true;
        PlayPauseIcon.Glyph = "\uE769";
        AutomationProperties.SetName(PlayButton, Loc.T("暂停"));
    }

    private void PlayTimer_Tick(DispatcherQueueTimer sender, object args)
    {
        if (_frames.Count < 2) { StopPlayback(); return; }
        _currentFrameIndex = (_currentFrameIndex + 1) % _frames.Count;
        _loading = true; FrameList.SelectedIndex = _currentFrameIndex; _loading = false;
        sender.Interval = TimeSpan.FromMilliseconds(Math.Max(16, CurrentDelay));
        RefreshFrameDelay();
        _ = UpdatePreviewAsync();
    }

    private void StopPlayback()
    {
        _playTimer?.Stop();
        _isPlaying = false;
        if (PlayPauseIcon is not null) PlayPauseIcon.Glyph = "\uE768";
        if (PlayButton is not null) AutomationProperties.SetName(PlayButton, Loc.T("播放"));
    }

    private async void DuplicateFrame_Click(object sender, RoutedEventArgs e)
    {
        await WaitForWriterAsync();
        if (_session is null || _currentState is null || _frames.Count == 0) return;
        try
        {
            StopPlayback();
            var source = _frames[_currentFrameIndex];
            var copy = new Bitmap(source);
            _frames.Insert(_currentFrameIndex + 1, copy);
            var delay = _delays.Count > _currentFrameIndex ? _delays[_currentFrameIndex] : 100.0;
            _delays.Insert(Math.Min(_currentFrameIndex + 1, _delays.Count), delay);
            _currentFrameIndex++;
            if (!PersistCurrentState()) return;
            await RefreshFrameListAsync();
            await UpdatePreviewAsync();
            RefreshStateInfo();
        }
        catch (Exception ex) when (ex is IOException or InvalidDataException or ArgumentException)
        { ShowStatus("复制帧失败", ex.Message, InfoBarSeverity.Error); }
    }

    private async void DeleteFrame_Click(object sender, RoutedEventArgs e)
    {
        await WaitForWriterAsync();
        if (_session is null || _currentState is null || _frames.Count == 0) return;
        if (_frames.Count == 1)
        {
            await RemoveContentWithConfirmationAsync();
            return;
        }
        try
        {
            StopPlayback();
            var old = _frames[_currentFrameIndex];
            _frames.RemoveAt(_currentFrameIndex);
            old.Dispose();
            if (_currentFrameIndex < _delays.Count) _delays.RemoveAt(_currentFrameIndex);
            _currentFrameIndex = Math.Clamp(_currentFrameIndex, 0, _frames.Count - 1);
            if (!PersistCurrentState()) return;
            await RefreshFrameListAsync();
            await UpdatePreviewAsync();
            RefreshStateInfo();
        }
        catch (Exception ex) when (ex is IOException or InvalidDataException or ArgumentException)
        { ShowStatus("删除帧失败", ex.Message, InfoBarSeverity.Error); }
    }

    private async void MoveFrameLeft_Click(object sender, RoutedEventArgs e) => await MoveCurrentFrameAsync(-1);
    private async void MoveFrameRight_Click(object sender, RoutedEventArgs e) => await MoveCurrentFrameAsync(1);

    private async Task MoveCurrentFrameAsync(int delta)
    {
        await WaitForWriterAsync();
        if (_frames.Count < 2) return;
        var target = _currentFrameIndex + delta;
        if (target < 0 || target >= _frames.Count) return;
        (_frames[_currentFrameIndex], _frames[target]) = (_frames[target], _frames[_currentFrameIndex]);
        if (_delays.Count == _frames.Count)
            (_delays[_currentFrameIndex], _delays[target]) = (_delays[target], _delays[_currentFrameIndex]);
        _currentFrameIndex = target;
        if (!PersistCurrentState()) return;
        await RefreshFrameListAsync();
        await UpdatePreviewAsync();
        RefreshStateInfo();
    }

    private void DisposeFrames()
    {
        _frameGeneration++;
        foreach (var f in _frames) f.Dispose();
        _frames = [];
    }

    private void ShowStatus(string title, string message, InfoBarSeverity severity)
    {
        StatusBar.Show(title, message, severity);
    }

    // Only structural changes need exclusive access to working files. During an export,
    // coordinate/timing edits stay in the state index until the next debounced write.
    private async Task WaitForWriterAsync()
    {
        // SaveProjectAsync reports failures and keeps the session dirty for retry.
        while (!_writer.IsCompleted)
            await _writer.ConfigureAwait(ConfigureAwaitOptions.SuppressThrowing | ConfigureAwaitOptions.ContinueOnCapturedContext);
    }

    private void FlushParameters()
    {
        foreach (var state in _pendingParameters)
        {
            var meta = _stateMetadata[state];
            _session!.UpdateParameters(state, meta.Hotspot.X, meta.Hotspot.Y, meta.FrameDelaysMs);
        }
        _pendingParameters.Clear();
    }

    private async Task<bool> SaveProjectAsync(bool automatic = false)
    {
        await WaitForWriterAsync();
        if (_session is null || (automatic && _dragPointer != null)) return true;
        _autoSaveTimer?.Stop();
        if (!automatic) Workspace.IsEnabled = false;
        try
        {
            FlushParameters();
            if (_session.HasChanges) await (_writer = Task.Run(_session.Save));
            SaveStateText.Text = "";
            return true;
        }
        catch (Exception ex)
        {
            SaveStateText.Text = Loc.T("保存失败");
            ShowStatus(Loc.T("保存失败"), ex.Message, InfoBarSeverity.Error);
            return false;
        }
        finally
        {
            if (!automatic) Workspace.IsEnabled = true;
        }
    }

    private void RefreshSubtitle()
    {
        var name = ThemeTitle.Text;
        EditorTitle.Subtitle = string.IsNullOrEmpty(_currentState) ? name : $"{name} · {_currentState}";
        if (Owner is not null) Owner.Title = $"{App.WindowTitle} — {EditorTitle.Subtitle}";
    }

    private void RefreshTitle()
    {
        if (_session is null) return;
        ThemeTitle.Text = string.IsNullOrWhiteSpace(_session.Metadata.Name) ? _session.Summary.Name : _session.Metadata.Name;
        RefreshSubtitle();
        PublishText.Text = Loc.T(ProjectForm.IsMine(_session.Metadata) ? "更新创意工坊作品" : "发布至创意工坊");
        AutomationProperties.SetName(PublishButton, PublishText.Text);
    }

    private async void ProjectInfo_Click(object sender, RoutedEventArgs e) => await ShowFormAsync(false);
    private async void Publish_Click(object sender, RoutedEventArgs e) => await ShowFormAsync(true);

    private async Task ShowFormAsync(bool publish)
    {
        if (FormOpen || _session is null || Owner is null) return;
        FormOpen = true;
        StopPlayback();
        try
        {
            if (!await SaveProjectAsync()) return;
            var form = new ProjectForm(_session, Owner, publish) { XamlRoot = XamlRoot };
            await form.ShowAsync();
            RefreshTitle();
            if (form.RequestedWorkshopItemId is { } id) App.MainWindow?.ShowWorkshop(publishedId: id);
        }
        catch (Exception ex) { ShowStatus(Loc.T("无法打开项目信息"), ex.Message, InfoBarSeverity.Error); }
        finally { FormOpen = false; }
    }

    /// <summary>Used by EditorWindow's closing handler; waits for an in-flight auto-save first.</summary>
    public async Task<bool> SaveBeforeCloseAsync()
    {
        if (FormOpen) return false;
        _autoSaveTimer?.Stop();
        return await SaveProjectAsync();
    }

    private bool _cleanedUp;

    public void CleanupForWindowClose()
    {
        if (_cleanedUp) return;
        _cleanedUp = true;
        _autoSaveTimer?.Stop();
        _autoSaveTimer = null;
        StopPlayback();
        _playTimer = null;
        DisposeFrames();
        try { _session?.Dispose(); } catch { }
        _session = null;
    }

    protected override void OnNavigatedFrom(NavigationEventArgs e)
    {
        base.OnNavigatedFrom(e);
        if (_cleanedUp) return;
        CleanupForWindowClose();
    }
}
