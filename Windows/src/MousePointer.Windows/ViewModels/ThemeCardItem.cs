using System.ComponentModel;
using System.Runtime.InteropServices.WindowsRuntime;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using MousePointer.Core.Localization;
using MousePointer.Core.Models;

namespace MousePointer.Windows.ViewModels;

public sealed record CardAnimationFrame(byte[] BgraPixels, int Width, int Height);
public sealed record CardAnimationState(string Name, List<CardAnimationFrame> Frames, List<double> DelaysMs);

/// <summary>One playback clock and reusable bitmap per library card or detail preview.</summary>
public class CardAnimationPlayer : INotifyPropertyChanged
{
    private ImageSource? _preview;
    private WriteableBitmap? _writeable;
    private List<CardAnimationState> _states = [];
    private int _defaultStateIndex;
    private int _stateIndex;
    private int _frameIndex;
    private double _elapsedMs;
    public event PropertyChangedEventHandler? PropertyChanged;
    protected void OnPropertyChanged(string name) => PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(name));

    public ImageSource? Preview
    {
        get => _preview;
        private set
        {
            if (ReferenceEquals(_preview, value)) return;
            _preview = value;
            OnPropertyChanged(nameof(Preview));
        }
    }

    public IReadOnlyList<CardAnimationState> AnimationStates => _states;

    public void SetStaticPreview(BitmapImage? image) => Preview = image;

    /// <summary>Called on the UI thread after frames were loaded in the background.</summary>
    public void SetAnimationData(IReadOnlyList<CardAnimationState> states)
    {
        _states = states.Where(s => s.Frames.Count > 0).ToList();
        if (_states.Count == 0) return;
        _defaultStateIndex = Math.Max(0, _states.FindIndex(s => string.Equals(s.Name, "Normal", StringComparison.OrdinalIgnoreCase)));
        ResetAnimation();
    }

    public void ResetAnimation()
    {
        if (_states.Count == 0) return;
        _stateIndex = _defaultStateIndex;
        _frameIndex = 0;
        _elapsedMs = 0;
        ShowCurrentFrame();
    }

    /// <summary>Copies the current frame into one reusable WriteableBitmap.
    /// Swapping Image.Source every frame caused blank composition frames (visible flicker) in WinUI.</summary>
    private void ShowCurrentFrame()
    {
        if (_states.Count == 0) return;
        var frame = _states[_stateIndex].Frames[_frameIndex];
        if (_writeable is null || _writeable.PixelWidth != frame.Width || _writeable.PixelHeight != frame.Height)
        {
            _writeable = new WriteableBitmap(frame.Width, frame.Height);
            Preview = _writeable;
        }
        using (var stream = _writeable.PixelBuffer.AsStream())
        {
            stream.Seek(0, SeekOrigin.Begin);
            stream.Write(frame.BgraPixels, 0, frame.BgraPixels.Length);
            stream.Flush();
        }
        _writeable.Invalidate();
    }

    /// <summary>Hover scrub: pick a state by horizontal position over the preview (0..1).</summary>
    public void ScrubTo(double ratio)
    {
        if (_states.Count == 0) return;
        var index = Math.Clamp((int)Math.Floor(Math.Clamp(ratio, 0, 0.999999) * _states.Count), 0, _states.Count - 1);
        _stateIndex = index;
        _frameIndex = 0;
        _elapsedMs = 0;
        ShowCurrentFrame();
    }

    /// <summary>Advances the animation by elapsed milliseconds; returns true when the image changed.</summary>
    public bool Advance(double elapsedMs)
    {
        if (_states.Count == 0) return false;
        var state = _states[_stateIndex];
        if (state.Frames.Count < 2) return false;
        _elapsedMs += elapsedMs;
        var changed = false;
        for (var guard = 0; guard < 8; guard++)
        {
            var delay = state.DelaysMs.Count > 0 ? state.DelaysMs[Math.Min(_frameIndex, state.DelaysMs.Count - 1)] : 100;
            if (double.IsNaN(delay) || delay < 20) delay = 100;
            if (_elapsedMs < delay) break;
            _elapsedMs -= delay;
            _frameIndex = (_frameIndex + 1) % state.Frames.Count;
            ShowCurrentFrame();
            changed = true;
        }
        return changed;
    }
}

/// <summary>WinUI card view model; Core models intentionally do not depend on XAML image types.</summary>
public sealed class ThemeCardItem : CardAnimationPlayer
{
    private bool _isApplied;

    public ThemeCardItem(ThemeSummary theme) => Theme = theme;
    public ThemeSummary Theme { get; }
    public string Name => Theme.Name;
    public string DisplayName => Theme.HasWorkshopInfo && !string.IsNullOrWhiteSpace(Theme.WorkshopTitle)
        ? Theme.WorkshopTitle.Trim() : Name;
    public void SetWorkshopTitle(string title)
    {
        if (string.IsNullOrWhiteSpace(title) || title == Theme.WorkshopTitle) return;
        Theme.WorkshopTitle = title;
        OnPropertyChanged(nameof(DisplayName));
    }
    public string Author => Theme.Author;
    public string Description => Theme.Description;
    public string Version => Theme.Version;
    public string StatsText => Loc.F("{0} 个状态 · {1} 帧", Theme.StateCount, Theme.FrameCount);
    public string? WorkshopAuthor { get; private set; }
    public void SetWorkshopAuthor(string? name)
    {
        WorkshopAuthor = name;
        OnPropertyChanged(nameof(AuthorDisplay));
    }

    public string AuthorDisplay => WorkshopAuthor ?? (string.IsNullOrWhiteSpace(Theme.Author)
        ? (Theme.IsReadOnly ? Loc.T("来自创意工坊") : Loc.T("来自导入"))
        : Theme.Author.Trim());
    public string MetaLine
    {
        get
        {
            var parts = new List<string>();
            if (!string.IsNullOrWhiteSpace(Theme.Author)) parts.Add(Theme.Author.Trim());
            parts.Add("v" + Theme.Version);
            parts.Add(StatsText);
            return string.Join(" · ", parts);
        }
    }
    public bool IsApplied
    {
        get => _isApplied;
        set
        {
            if (_isApplied == value) return;
            _isApplied = value;
            OnPropertyChanged(nameof(IsApplied));
            OnPropertyChanged(nameof(ApplyText));
        }
    }
    public string MoreActionsText => Loc.T("更多操作");
    public string ApplyText => Loc.T(IsApplied ? "恢复" : "应用");
    public string SourceGlyph => Theme.IsReadOnly ? "\uE774" : "\uE8B7";
    public int StateCount => Theme.StateCount;
    public int FrameCount => Theme.FrameCount;
    public override string ToString() => Name;
}
