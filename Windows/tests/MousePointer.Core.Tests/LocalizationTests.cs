using System.Text.Json;
using MousePointer.Core.Localization;

namespace MousePointer.Core.Tests;

public sealed class LocalizationTests
{
    [Fact]
    public void English_resources_translate_mac_and_windows_strings()
    {
        Loc.Initialize("en");
        Assert.Equal("Settings", Loc.T("设置"));
        Assert.Equal("Close", Loc.T("关闭"));
        Assert.Equal("Steam Version", Loc.T("Steam 版"));
        Assert.Equal("Restart Now", Loc.T("立即重启"));
        Assert.Equal("My Items", Loc.T("我的作品"));
        Assert.Equal("Apply", Loc.T("应用"));
        Assert.Equal("2 states · 3 frames", Loc.F("{0} 个状态 · {1} 帧", 2, 3));
        Assert.Equal("Export as Windows mouse pointers", Loc.T("导出为 Windows 鼠标指针"));
        Assert.Equal("Windows mouse pointer folder exported to D:\\art", Loc.F("Windows 鼠标指针文件夹已导出到 {0}", "D:\\art"));
        Assert.Equal("Exported “Sample”", Loc.F("已导出「{0}」", "Sample"));
        Assert.Equal("No mouse pointer backup to restore", Loc.T("没有找到需要恢复的鼠标指针备份"));
        Assert.Equal("MousePointer", Loc.BrandName);
        Assert.Equal("About MousePointer", Loc.T("关于 MousePointer"));
        Loc.Initialize("zh-Hans");
        Assert.Equal("设置", Loc.T("设置"));
        Assert.Equal("2 个状态 · 3 帧", Loc.F("{0} 个状态 · {1} 帧", 2, 3));
        Assert.Equal("导出为 Windows 鼠标指针", Loc.T("导出为 Windows 鼠标指针"));
        Assert.Equal("没有找到需要恢复的鼠标指针备份", Loc.T("没有找到需要恢复的鼠标指针备份"));
        Assert.Equal("Windows 鼠标指针文件夹已导出到 D:\\art", Loc.F("Windows 鼠标指针文件夹已导出到 {0}", "D:\\art"));
        Assert.Equal("鼠标指针", Loc.BrandName);
        Assert.Equal("欢迎使用 鼠标指针", Loc.T("欢迎使用 MousePointer"));
        Assert.Equal("关于 鼠标指针", Loc.T("关于 MousePointer"));
    }

    [Fact]
    public void Each_english_translation_has_one_source()
    {
        var keys = new HashSet<string>(StringComparer.Ordinal);
        foreach (var file in new[] { "en.json", "en-extra.json" })
        {
            using var json = JsonDocument.Parse(File.ReadAllBytes(Path.Combine(AppContext.BaseDirectory, "Resources", file)));
            foreach (var entry in json.RootElement.EnumerateObject())
                Assert.True(keys.Add(entry.Name), $"Duplicate translation in {file}: {entry.Name}");
        }
    }

    [Fact]
    public void Unknown_or_empty_language_falls_back_to_zh_hans_or_system_english()
    {
        Loc.Initialize("zh-Hans");
        Assert.Equal("zh-Hans", Loc.Language);
        Loc.Initialize(null);
        Assert.Contains(Loc.Language, new[] { "zh-Hans", "en" });
        Loc.Initialize("zh-Hans");
    }
}
