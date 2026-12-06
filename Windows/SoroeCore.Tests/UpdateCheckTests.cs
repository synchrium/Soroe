using Soroe.Core;
using Xunit;

namespace Soroe.Core.Tests;

public class UpdateCheckTests
{
    [Fact]
    public void 版の読み方と比べ方()
    {
        Assert.Equal([1, 0, 1], UpdateCheck.Parse("v1.0.1"));
        Assert.Equal([0, 3], UpdateCheck.Parse("0.3"));
        Assert.Equal([0, 1], UpdateCheck.Parse("v0.1-beta"));
        Assert.Null(UpdateCheck.Parse("nightly"));
        Assert.True(UpdateCheck.IsNewer([0, 10], [0, 9]));
        Assert.False(UpdateCheck.IsNewer([0, 3, 0], [0, 3]));
        Assert.True(UpdateCheck.IsNewer([1, 0, 1], [1, 0]));
    }

    [Fact]
    public void いちばん新しい版を選びベータも数え下書きは数えない()
    {
        var json = """
        [{"tag_name":"v0.2","html_url":"https://github.com/synchrium/Soroe/releases/tag/v0.2","draft":false,"prerelease":true},
         {"tag_name":"v0.10","html_url":"https://example.com/draft","draft":true},
         {"tag_name":"v0.1","html_url":"https://github.com/synchrium/Soroe/releases/tag/v0.1","draft":false}]
        """;
        Assert.Equal(new UpdateInfo("0.2", "https://github.com/synchrium/Soroe/releases/tag/v0.2"), UpdateCheck.Pick(json, "0.1"));
        Assert.Null(UpdateCheck.Pick(json, "0.2"));
        Assert.Null(UpdateCheck.Pick("""{"message":"Not Found"}""", "0.1"));
        Assert.Null(UpdateCheck.Pick("壊れた", "0.1"));
    }

    [Fact]
    public void 確かめるのは1日に1回()
    {
        var now = DateTime.Now;
        Assert.True(UpdateCheck.IsDue(null, now));
        Assert.False(UpdateCheck.IsDue(now.AddHours(-1), now));
        Assert.True(UpdateCheck.IsDue(now.AddHours(-25), now));
        Assert.True(UpdateCheck.IsDue(now.AddHours(1), now));
    }
}
