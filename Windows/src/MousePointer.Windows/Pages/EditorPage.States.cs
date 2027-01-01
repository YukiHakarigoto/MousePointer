using System.Drawing;
using MousePointer.Core.Services;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using MousePointer.Core.Localization;
using MousePointer.Core.Models;
using MousePointer.Core.Windows;
using MousePointer.Windows.ViewModels;
using Windows.ApplicationModel.DataTransfer;
using Windows.Storage;

namespace MousePointer.Windows.Pages;

public sealed partial class EditorPage
{
    private static readonly Dictionary<string, string> Hints = new()
    {
        ["Normal"] = "平时移动鼠标时", ["Text"] = "鼠标移到可输入文字的地方", ["Busy"] = "应用忙碌，暂时无法操作时",
        ["Precision"] = "需要精确点击时，如画图工具", ["Alternate"] = "使用备用选择工具时",
        ["Diagonal1"] = "拖拽窗口左上角或右下角", ["Diagonal2"] = "拖拽窗口右上角或左下角",
        ["Horizontal"] = "拖拽窗口左右边缘", ["Vertical"] = "拖拽窗口上下边缘", ["Move"] = "移动窗口或图标时",
        ["Unavailable"] = "拖到不能放下的地方", ["Link"] = "悬停在链接上", ["Working"] = "后台有任务在跑，但界面仍可操作",
        ["Help"] = "悬停在帮助提示上", ["Location"] = "部分 App 里选择位置时", ["Person"] = "选择联系人时",
        ["Handwriting"] = "用笔书写时", ["ZoomIn"] = "放大内容时", ["ZoomOut"] = "缩小内容时", ["Copy"] = "复制内容时",
        ["Grab"] = "可以拖动内容时", ["Grabbing"] = "正在拖动内容时", ["Cell"] = "选择表格单元格时", ["VerticalText"] = "选择竖排文本时"
    };

    private static readonly HashSet<string> CommonStates =
    [
        "Normal", "Text", "Busy", "Precision", "Alternate", "Diagonal1", "Diagonal2", "Horizontal",
        "Vertical", "Move", "Unavailable", "Link", "Working", "Help", "Location"
    ];

    private static Visibility Visible(bool show) => show ? Visibility.Visible : Visibility.Collapsed;
    private ListView[] Sections => [StateList, ExtraList, AltList];

    private void BindSections(string? selected)
    {
        StateList.ItemsSource = States.Where(s => CommonStates.Contains(s.State)).ToList();
        ExtraList.ItemsSource = States.Where(s => WindowsCursorMapping.IsKnownState(s.State) && !CommonStates.Contains(s.State)).ToList();
        AltList.ItemsSource = States.Where(s => !WindowsCursorMapping.IsKnownState(s.State)).ToList();
        var item = States.FirstOrDefault(s => s.State == selected) ?? States.FirstOrDefault(s => s.HasContent) ?? States.First();
        var list = Sections.First(v => v.Items.Contains(item));
        list.Visibility = Visibility.Visible;
        list.SelectedItem = item;
        UpdateHeaders();
    }

    private void UpdateHeaders()
    {
        CommonHeader.Text = $"{Loc.T("常用")}   {StateList.Items.Count}";
        AltHeader.Text = $"{Loc.T("备选&未识别")}   {AltList.Items.Count}";
        var arrow = ExtraList.Visibility == Visibility.Visible ? "⌄" : "›";
        ExtraHeader.Content = $"{arrow}  {Loc.T("更多")}   {ExtraList.Items.Count}";
    }

    private void Section_Click(object sender, RoutedEventArgs e)
    {
        ExtraList.Visibility = Visible(ExtraList.Visibility != Visibility.Visible);
        UpdateHeaders();
    }

    private async Task LoadThumbnailsAsync()
    {
        if (_session is null) return;
        var folder = _session.WorkingDirectory;
        foreach (var item in States.ToArray())
        {
            if (_cleanedUp || !States.Contains(item)) return;
            if (!_stateMetadata.TryGetValue(item.State, out var meta) || meta.SpriteSheets.FirstOrDefault() is not { } sheet) continue;
            try
            {
                var path = PoiV2Store.SpriteSheetPath(folder, sheet.File);
                using var thumb = await Task.Run(() =>
                {
                    using var source = new Bitmap(path);
                    using var first = source.Clone(new Rectangle(0, 0, meta.FrameWidth, meta.FrameHeight), source.PixelFormat);
                    return new Bitmap(first, 96, 96);
                });
                var preview = await BitmapFromBitmapAsync(thumb);
                if (item.Preview is null && _stateMetadata.GetValueOrDefault(item.State) == meta) item.Preview = preview;
                ProjectImage.Source = States.FirstOrDefault(s => s.HasContent)?.Preview;
            }
            catch (Exception ex) when (ex is IOException or InvalidDataException or ArgumentException or OutOfMemoryException) { }
        }
    }

    private void State_RightTapped(object sender, RightTappedRoutedEventArgs e)
    {
        if (sender is not FrameworkElement { DataContext: EditorStateItem row } anchor) return;
        e.Handled = true;
        var menu = new MenuFlyout();
        void Add(string title, RoutedEventHandler handler)
        {
            var button = new MenuFlyoutItem { Text = Loc.T(title) };
            button.Click += (s, args) =>
            {
                if (!States.Contains(row)) return;
                if (_currentState != row.State) BindSections(row.State);
                handler(s, args);
            };
            menu.Items.Add(button);
        }
        if (!WindowsCursorMapping.IsKnownState(row.State))
        {
            Add("重命名", RenameState_Click);
            if (row.HasContent)
            {
                var assign = new MenuFlyoutSubItem { Text = Loc.T("指定替换状态") };
                foreach (var target in WindowsCursorMapping.CanonicalStates)
                {
                    var option = new MenuFlyoutItem { Text = EditorStateItem.TitleFor(target) };
                    option.Click += async (_, _) => await AssignAlternativeAsync(row.State, target);
                    assign.Items.Add(option);
                }
                menu.Items.Add(assign);
            }
            Add("删除此鼠标指针状态", DeleteState_Click);
        }
        else if (row.HasContent) Add("移除内容…", RemoveContent_Click);
        else menu.Items.Add(new MenuFlyoutItem { Text = Loc.T("还没有内容"), IsEnabled = false });
        menu.ShowAt(anchor, e.GetPosition(anchor));
    }

    private async Task AssignAlternativeAsync(string source, string target)
    {
        try
        {
            await WaitForWriterAsync();
            if (_session is null || _cleanedUp) return;
            FlushParameters();
            _session.AssignAlternative(source, target);
            LoadStateIndex(_currentState);
            ScheduleAutoSave();
            ShowStatus(Loc.F("已用「{0}」的内容替换「{1}」", source, EditorStateItem.TitleFor(target)), "", InfoBarSeverity.Success);
        }
        catch (Exception ex) { ShowStatus(Loc.T("无法保存"), ex.Message, InfoBarSeverity.Error); }
    }

    private async void AddState_Click(object sender, RoutedEventArgs e) => await EditAlternativeAsync(null);
    private async void RenameState_Click(object sender, RoutedEventArgs e) => await EditAlternativeAsync(_currentState);

    private async Task EditAlternativeAsync(string? old)
    {
        if (_session is null) return;
        var name = new TextBox { Text = old ?? "", Header = Loc.T("名称"), MaxLength = 80 };
        var dialog = new ContentDialog
        {
            XamlRoot = XamlRoot, Title = Loc.T(old is null ? "添加备选状态" : "重命名"),
            Content = name, PrimaryButtonText = Loc.T("完成"), CloseButtonText = Loc.T("取消")
        };
        if (await dialog.ShowAsync() != ContentDialogResult.Primary) return;
        var value = name.Text.Trim();
        if (value == old) return;
        try
        {
            await WaitForWriterAsync();
            FlushParameters();
            _session.EditAlternative(old, value);
            LoadStateIndex(value);
            ScheduleAutoSave();
        }
        catch (Exception ex) { ShowStatus(Loc.T("无法保存"), ex.Message, InfoBarSeverity.Error); }
    }

    private async void DeleteState_Click(object sender, RoutedEventArgs e)
    {
        if (_session is null || _currentState is not { } state || WindowsCursorMapping.IsKnownState(state)) return;
        var dialog = new ContentDialog
        {
            XamlRoot = XamlRoot, Title = Loc.T("删除备选状态"), Content = state,
            PrimaryButtonText = Loc.T("删除"), CloseButtonText = Loc.T("取消"), DefaultButton = ContentDialogButton.Close
        };
        if (await dialog.ShowAsync() != ContentDialogResult.Primary) return;
        try
        {
            await WaitForWriterAsync();
            FlushParameters();
            _session.RemoveState(state);
            _session.Metadata.AlternativeStates?.Remove(state);
            LoadStateIndex();
            ScheduleAutoSave();
        }
        catch (Exception ex) { ShowStatus(Loc.T("移除失败"), ex.Message, InfoBarSeverity.Error); }
    }

    private void CanvasHost_SizeChanged(object sender, SizeChangedEventArgs e) => FitPreview();
    private void Zoom_Changed(object sender, SelectionChangedEventArgs e) => FitPreview();
    private void FitPreview()
    {
        if (_frames.Count == 0 || CanvasHost is null) return;
        var frame = _frames[0];
        var fit = Math.Min(CanvasHost.ActualWidth / frame.Width, CanvasHost.ActualHeight / frame.Height);
        var zoom = ZoomBox.SelectedIndex == 0 ? Math.Min(6, fit) : Math.Min(fit, Math.Pow(2, ZoomBox.SelectedIndex - 2));
        PreviewBackdrop.Width = frame.Width * zoom;
        PreviewBackdrop.Height = frame.Height * zoom;
        DispatcherQueue.TryEnqueue(UpdateHotspotOverlay);
    }

    private uint? _dragPointer;

    private void Preview_PointerPressed(object sender, PointerRoutedEventArgs e)
    {
        if (!HotspotSwitch.IsOn || _frames.Count == 0 || _dragPointer != null) return;
        if (!e.GetCurrentPoint(PreviewImage).Properties.IsLeftButtonPressed || !PreviewImage.CapturePointer(e.Pointer)) return;
        _dragPointer = e.Pointer.PointerId;
        _autoSaveTimer?.Stop();
        Preview_PointerMoved(sender, e);
    }

    private void Preview_PointerMoved(object sender, PointerRoutedEventArgs e)
    {
        if (_dragPointer != e.Pointer.PointerId || _frames.Count == 0) return;
        var point = e.GetCurrentPoint(PreviewImage).Position;
        if (PreviewImage.ActualWidth <= 0 || PreviewImage.ActualHeight <= 0) return;
        var x = Math.Clamp(Math.Floor(point.X * _frames[0].Width / PreviewImage.ActualWidth), 0, HotXBox.Maximum);
        var y = Math.Clamp(Math.Floor(point.Y * _frames[0].Height / PreviewImage.ActualHeight), 0, HotYBox.Maximum);
        e.Handled = true;
        if (x == HotXBox.Value && y == HotYBox.Value) return;
        _loading = true;
        HotXBox.Value = x;
        HotYBox.Value = y;
        _loading = false;
        SaveHotspotIfChanged();
    }

    private void Preview_PointerReleased(object sender, PointerRoutedEventArgs e)
    {
        if (_dragPointer != e.Pointer.PointerId) return;
        Preview_PointerMoved(sender, e);
        Preview_PointerEnded(sender, e);
        PreviewImage.ReleasePointerCapture(e.Pointer);
    }

    private void Preview_PointerEnded(object sender, PointerRoutedEventArgs e)
    {
        if (_dragPointer != e.Pointer.PointerId) return;
        _dragPointer = null;
        ScheduleAutoSave();
    }

    private void SaveHotspotIfChanged()
    {
        if (_currentMetadata is null || double.IsNaN(HotXBox.Value) || double.IsNaN(HotYBox.Value)) return;
        var point = _currentMetadata.Hotspot;
        if (point.X == (int)HotXBox.Value && point.Y == (int)HotYBox.Value) return;
        point.X = (int)HotXBox.Value;
        point.Y = (int)HotYBox.Value;
        UpdateHotspotOverlay();
        _pendingParameters.Add(_currentMetadata.State);
        if (_dragPointer == null) ScheduleAutoSave();
    }

    private void Tech_Click(object sender, RoutedEventArgs e)
    {
        TechText.Visibility = Visible(TechText.Visibility != Visibility.Visible);
        TechChevron.Glyph = TechText.Visibility == Visibility.Visible ? "\uE70D" : "\uE76C";
    }

    private void Canvas_DragOver(object sender, DragEventArgs e)
    {
        if (e.DataView.Contains(StandardDataFormats.StorageItems)) e.AcceptedOperation = DataPackageOperation.Copy;
    }

    private async void Canvas_Drop(object sender, DragEventArgs e) => await DropFilesAsync(e, false);
    private async void Sidebar_Drop(object sender, DragEventArgs e) => await DropFilesAsync(e, true);

    // The drop event is routed to the sidebar grid, even over a list item.
    private EditorStateItem? RowAtDrop(DragEventArgs e)
    {
        foreach (var list in Sections)
        {
            if (list.Visibility != Visibility.Visible) continue;
            foreach (EditorStateItem item in list.Items)
            {
                if (list.ContainerFromItem(item) is not ListViewItem container) continue;
                var point = e.GetPosition(container);
                if (point.X >= 0 && point.X < container.ActualWidth && point.Y >= 0 && point.Y < container.ActualHeight)
                    return item;
            }
        }
        return null;
    }

    private async Task DropFilesAsync(DragEventArgs e, bool sidebar)
    {
        if (_currentState is null || !e.DataView.Contains(StandardDataFormats.StorageItems)) return;
        e.Handled = true;
        var deferral = e.GetDeferral();
        var state = _currentState;
        try
        {
            var row = sidebar ? RowAtDrop(e) : null;
            var files = (await e.DataView.GetStorageItemsAsync()).OfType<StorageFile>()
                .Where(f => f.FileType.ToLowerInvariant() is ".png" or ".jpg" or ".jpeg" or ".bmp" or ".tif" or ".tiff" or ".gif" or ".cur" or ".ani")
                .Select(f => f.Path).ToList();
            if (files.Count == 0 || state != _currentState || _cleanedUp) return;
            if (sidebar && files.Count > 1)
            {
                var groups = files.ToLookup(WindowsCursorMapping.StateForDrop);
                if (groups.Any(g => g.Key != null))
                {
                    await ImportGroupsAsync(groups, state);
                    return;
                }
            }
            if (sidebar && row is null && files.Count > 1) return;
            if (row is not null && row.State != state)
            {
                Sections.First(v => v.Items.Contains(row)).SelectedItem = row;
                if (_currentState != row.State) return;
            }
            if (sidebar || _frames.Count == 0) await ReplaceAsync(files);
            else await AppendAsync(files);
        }
        catch (Exception ex) { ShowStatus(Loc.T("导入图片失败"), ex.Message, InfoBarSeverity.Error); }
        finally { deferral.Complete(); }
    }

    private async Task ImportGroupsAsync(ILookup<string?, string> groups, string selected)
    {
        var loaded = new Dictionary<string, LoadedFrameSet>();
        var order = NaturalNameOrder.Instance;
        try
        {
            foreach (var group in groups)
            {
                if (group.Key is null) continue;
                var paths = group.OrderBy(f => Path.GetFileName(f), order).ToList();
                loaded[group.Key] = await Task.Run(() => FrameImportService.Load(paths));
            }
            await WaitForWriterAsync();
            if (_cleanedUp || _session is null || selected != _currentState) return;
            StopPlayback();
            FlushParameters();
            try
            {
                foreach (var (state, content) in loaded)
                {
                    var previous = _stateMetadata.GetValueOrDefault(state);
                    var frames = content.ForReplacement(previous);
                    _session.SaveState(state, frames.Frames, frames.DelaysMs,
                        Math.Clamp(frames.HotspotX, 0, frames.Frames[0].Width - 1),
                        Math.Clamp(frames.HotspotY, 0, frames.Frames[0].Height - 1), previous?.Source);
                }
            }
            finally
            {
                LoadStateIndex(selected);
                ScheduleAutoSave();
            }
        }
        finally
        {
            foreach (var content in loaded.Values)
                foreach (var frame in content.Frames) frame.Dispose();
        }

        var unmatched = groups[null].ToList();
        if (unmatched.Count == 0) return;
        if (_frames.Count == 0) await ReplaceAsync(unmatched);
        else await AppendAsync(unmatched);
    }
}
