using MousePointer.Core.Models;
using MousePointer.Core.Services;

namespace MousePointer.Core.Tests;

public sealed class ProjectPublishingTests
{
    [Theory]
    [InlineData("1.9", "1.9", "1.10")]
    [InlineData("1.8", "1.10", "1.11")]
    [InlineData("1.8.4", "1.8.3", "1.8.4")]
    [InlineData("2.0", null, "2.0")]
    [InlineData("", null, "1.0")]
    public void Suggests_the_next_minor_only_for_an_existing_item(string value, string? last, string expected) =>
        Assert.Equal(expected, ProjectPublishing.ResolveVersion(value, last));

    [Fact]
    public void Current_item_requires_an_identified_matching_owner_and_real_id()
    {
        var project = new ThemeMetadata { Workshop = new ThemeWorkshopInfo { PublishedFileId = "456", SteamId = "123" } };
        Assert.Equal(456UL, ProjectPublishing.LinkedId(project, 123));
        Assert.Null(ProjectPublishing.LinkedId(project, 999));
        project.Workshop.SteamId = "0";
        Assert.Null(ProjectPublishing.LinkedId(project, 0));
        project.Workshop.SteamId = "123";
        project.Workshop.PublishedFileId = "0";
        Assert.Null(ProjectPublishing.LinkedId(project, 123));
    }

    [Fact]
    public void User_tags_exclude_the_automatic_category_and_links_are_optional()
    {
        Assert.Equal(["Red", "Sky"], ProjectPublishing.UserTags(["Red", " red ", "鼠标指针", "Sky", ""]));
        Assert.True(ProjectPublishing.ValidLink(""));
        Assert.True(ProjectPublishing.ValidLink("https://example.com/author"));
        Assert.False(ProjectPublishing.ValidLink("file:///C:/local"));
        Assert.False(ProjectPublishing.ValidLink("no url"));
    }
}
