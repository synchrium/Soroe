//
//  EnglishTests.cs
//  SoroeCore.Tests
//
//  Created by synchrium on 2026/11/21
//
//  Copyright (C) 2026  synchrium
//
//  英語：訳が引けること、{0} の数がそろっていること、履歴の「何をした」は日本語の決まった言葉のまま残ること
//

using System.Reflection;
using System.Text.RegularExpressions;
using Soroe.Core;
using Xunit;

namespace Soroe.Tests;

[Collection("言語を切り替える")]
public class EnglishTests
{
    static Dictionary<string, string> Table() =>
        (Dictionary<string, string>)typeof(Loc).GetField("English", BindingFlags.NonPublic | BindingFlags.Static)!.GetValue(null)!;

    [Fact]
    public void 訳の穴の数がそろっている()
    {
        static IEnumerable<string> Holes(string s) => Regex.Matches(s, @"\{(\d+)[^}]*\}").Select(m => m.Groups[1].Value).Distinct().Order();
        static IEnumerable<string> Marks(string s) => Regex.Matches(s, @"\{[LRXYM]\}").Select(m => m.Value).Distinct().Order();
        foreach (var (ja, en) in Table())
        {
            Assert.True(Holes(ja).SequenceEqual(Holes(en)), $"{{0}} がずれている: {ja} → {en}");
            Assert.True(Marks(ja).SequenceEqual(Marks(en)), $"{{L}} などがずれている: {ja} → {en}");
            Assert.DoesNotMatch(@"[぀-ヿ一-鿿]", en.Replace(Runner.BackupDirName, ""));
        }
    }

    [Fact]
    public void 英語でそろえると画面の文は英語で履歴の何をしたは決まった言葉()
    {
        try
        {
            Loc.Use("en");
            using var s = new Sandbox();
            s.Put(s.Mac, "a.txt", "A", age: 100);
            s.Put(s.Nas, "a.txt", "A", age: 100);
            s.Sync(s.Pair());
            s.Put(s.Mac, "a.txt", "A2");
            var plan = s.Plan(s.Pair());
            Assert.Equal("changed on Mac", plan.Items[0].Why);
            var (_, sum) = s.Sync(s.Pair());
            Assert.Equal("copied 1 · deleted 0 · kept both 0 · recorded 0 · errors 0", sum.Text);
            var copy = s.Store.Log("t").First(l => l.What == "コピー");     // 何をしたは決まった言葉のまま
            Assert.StartsWith("Mac → NAS, previous version in _Soroe_古い版/", copy.Detail);
            Assert.EndsWith("a.txt on NAS (changed on Mac)", copy.Detail);
            Assert.Equal("Copy", Loc.T(copy.What));                          // 出すときに訳す
            Assert.Equal("Use Mac's", s.Pair().AnswerText(Question.Conflict, null, "l"));
        }
        finally { Loc.Use("ja"); }
    }
}

[CollectionDefinition("言語を切り替える", DisableParallelization = true)]
public class LanguageCollection;
