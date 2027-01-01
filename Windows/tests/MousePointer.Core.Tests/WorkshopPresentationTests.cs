using System.Text;
using System.Xml;
using MousePointer.Core.Services;

namespace MousePointer.Core.Tests;

public sealed class WorkshopPresentationTests
{
    private static WorkshopProfile? Profile(string xml)
    {
        using var stream = new MemoryStream(Encoding.UTF8.GetBytes(xml));
        return WorkshopPresentation.ParseProfile(stream, 42);
    }

    [Theory]
    [InlineData("42", null)]
    [InlineData("Steam 用户 42", null)]
    [InlineData("Steam user 42", null)]
    [InlineData(" [unknown] ", null)]
    [InlineData("  双子  ", "双子")]
    [InlineData("123", "123")]
    public void Steam_placeholders_do_not_replace_the_author_name(string raw, string? expected) =>
        Assert.Equal(expected, WorkshopPresentation.Persona(42, raw));

    [Fact]
    public void Author_links_are_deduplicated_after_steam_redirects_are_decoded()
    {
        var result = Profile("""
            <profile><steamID64>42</steamID64><steamID><![CDATA[作者]]></steamID>
            <privacyState>public</privacyState>
            <summary><![CDATA[Hello<br><br><a href="https://steamcommunity.com/linkfilter/?u=https%3A%2F%2Fexample.org%2Fwork">https://example.org/work</a>
            <a href="https://steamcommunity.com/linkfilter/?url=file%3A%2F%2Finvalid">More</a>]]></summary>
            <groups><group><summary>Unrelated</summary></group></groups></profile>
            """);
        Assert.NotNull(result);
        Assert.Equal("作者", result.Name);
        Assert.Equal("Hello\n\nhttps://example.org/work\nMore", result.Summary);
        Assert.Equal("https://example.org/work", Assert.Single(result.Links).AbsoluteUri);
    }

    [Fact]
    public void Private_or_mismatched_profiles_never_supply_biographies()
    {
        Assert.Null(Profile("<profile><steamID64>41</steamID64></profile>"));
        var profile = Profile("""
            <profile><steamID64>42</steamID64><privacyState>private</privacyState>
            <headline>Hidden</headline><summary>https://example.org/</summary></profile>
            """);
        Assert.NotNull(profile);
        Assert.Empty(profile.Summary);
        Assert.Empty(profile.Headline);
        Assert.Empty(profile.Links);
        Assert.Throws<XmlException>(() => Profile("<!DOCTYPE profile><profile/>"));
    }

    [Theory]
    [InlineData(0, 0, 0)]
    [InlineData(1, 1, 2.5)]
    [InlineData(9, 11, 2.5)]
    [InlineData(8, 12, 2)]
    [InlineData(8, 0, 5)]
    public void Ratings_include_half_stars(int up, int down, double expected) =>
        Assert.Equal(expected, WorkshopPresentation.Stars((uint)up, (uint)down));

    [Theory]
    [InlineData("像素", true)]
    [InlineData(" 像素 ", true)]
    [InlineData("像", false)]
    [InlineData("miku", true)]
    [InlineData("HatsuneMiku", false)]
    public void Metadata_matching_uses_whole_tag_names(string tag, bool expected) =>
        Assert.Equal(expected, WorkshopPresentation.HasTag(["像素", "Miku"], tag));

    [Fact]
    public void Workshop_text_preserves_user_content_and_removes_formatting() =>
        Assert.Equal("[custom] Item\nDescription", WorkshopPresentation.Description("[custom] [h1]Item[/h1]\n[b]Description[/b]"));
}
