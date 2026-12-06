//
//  Dialogs.cs
//  Soroe (Windows)
//
//  Created by synchrium on 2026/11/21
//
//  Copyright (C) 2026  synchrium
//
//  小さな窓（Mac 版のシート）：聞くことのカード・やることの確かめ・そろいました・ルール・設定。
//  コードで組み立てる（色・文字の大きさはリソースを使うので、設定を変えるとその場で変わる）
//

using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using Soroe.Core;

namespace Soroe;

/// <summary>小さな窓の土台</summary>
public class Sheet : Window
{
    protected readonly StackPanel Body = new();

    public Sheet(Window owner, string title, double width)
    {
        Owner = owner;
        Title = title;
        Icon = owner.Icon;
        Width = width * Look.Settings.TextScale;
        SizeToContent = SizeToContent.Height;
        ResizeMode = ResizeMode.NoResize;
        WindowStartupLocation = WindowStartupLocation.CenterOwner;
        ShowInTaskbar = false;
        SetResourceReference(BackgroundProperty, "Page");
        FontFamily = (FontFamily)Application.Current.Resources["Ui"];
        // ボタンの並び（下）はスクロールの外に置いて、中身が長くてもいつも見えるように（Mac 版と同じ）
        MaxHeight = SystemParameters.WorkArea.Height * 0.92;
        var dock = new DockPanel();
        DockPanel.SetDock(footerHost, Dock.Bottom);
        dock.Children.Add(footerHost);
        dock.Children.Add(new ScrollViewer
        {
            VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
            Content = new Border { Padding = new Thickness(28, 28, 28, 8), Child = Body },
        });
        Content = dock;
    }

    readonly Border footerHost = new() { Padding = new Thickness(28, 6, 28, 22) };

    /// <summary>下のボタンの並びを置く（スクロールしなくても見える場所）</summary>
    protected void SetFooter(FrameworkElement footer)
    {
        footer.Margin = new Thickness(0);
        footerHost.Child = footer;
    }

    protected static TextBlock T(string style, string text) => Ui.Text(style, text);

    protected static Button Btn(string text, string style, RoutedEventHandler click)
    {
        var b = new Button { Content = text, Margin = new Thickness(10, 0, 0, 0) };
        b.SetResourceReference(StyleProperty, style);
        b.Click += click;
        return b;
    }

    protected static Border Card(UIElement child, string bg = "CardBg", double pad = 18)
    {
        var b = new Border { Child = child, Padding = new Thickness(pad) };
        b.SetResourceReference(StyleProperty, "Card");
        b.SetResourceReference(Border.BackgroundProperty, bg);
        return b;
    }

    protected static DockPanel Footer(UIElement? left, params Button[] right)
    {
        var dp = new DockPanel { Margin = new Thickness(0, 22, 0, 0), LastChildFill = false };
        if (left != null) { DockPanel.SetDock(left, Dock.Left); dp.Children.Add(left); }
        var sp = new StackPanel { Orientation = Orientation.Horizontal };
        foreach (var b in right) sp.Children.Add(b);
        DockPanel.SetDock(sp, Dock.Right);
        dp.Children.Add(sp);
        return dp;
    }

    // 秒まで出す（同じ分に両方で変えると、どちらが新しいか見分けられないので）
    protected static string Time(double t) => FileStat.FromUnix(t).ToLocalTime().ToString("M/d HH:mm:ss");
}

// ==================================================================== 聞くことのカード

/// <summary>聞くことのカード（Mac 版の ConflictCard）：左右の版を並べて答えを選ぶ。「今後もこうする」でフォルダーの階段。
/// キーは Mac・CLI と同じ記号（l・r・n・b・c・d・o・k）、! で「今後もこうする」、s で飛ばす、Enter で決める、Esc でやめる</summary>
public sealed class CardWindow : Sheet
{
    public enum Outcome { Answer, Back, Cancel }
    public Outcome Result { get; private set; } = Outcome.Cancel;
    public string? AnswerKey { get; private set; }
    public string? RuleFolder { get; private set; }

    readonly Pair pair;
    readonly PlanItem item;
    readonly Dictionary<SideId, SideScan> sides;
    readonly Question q;
    readonly List<Answer> choices;
    readonly List<string> folders;
    string? choice;
    bool remember;
    int level;
    readonly StackPanel answersPanel = new() { Orientation = Orientation.Horizontal };
    readonly CheckBox rememberBox = new();
    readonly StackPanel ladder = new();
    readonly Border[] versionCards = new Border[2];
    readonly Button decide;

    public CardWindow(Window owner, Pair pair, PlanItem item, int position, int total, Dictionary<SideId, SideScan> sides, bool canBack)
        : base(owner, Loc.T("聞くこと"), 820)
    {
        this.pair = pair;
        this.item = item;
        this.sides = sides;
        q = item.Question ?? Question.Conflict;
        choices = pair.Answers(q, item.On).Where(a => a.Key != "s").ToList();
        folders = Rules.FoldersFor(item.Path);
        choice = DefaultChoice;

        var head = T("Caption", Loc.F("聞くこと {0} / {1} · {2}", position, total, q.Label()));
        head.FontWeight = FontWeights.Bold;
        Ui.Fg(head, "OrangeMain");
        Body.Children.Add(head);
        var path = T("Title", item.Path);
        path.Margin = new Thickness(0, 6, 0, 6);
        Body.Children.Add(path);
        Body.Children.Add(T("Sub", Explanation));

        var versions = new Grid { Margin = new Thickness(0, 18, 0, 0) };
        versions.ColumnDefinitions.Add(new ColumnDefinition());
        versions.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(16) });
        versions.ColumnDefinitions.Add(new ColumnDefinition());
        for (var i = 0; i < 2; i++)
        {
            var side = i == 0 ? SideId.Left : SideId.Right;
            versionCards[i] = Version(side);
            Grid.SetColumn(versionCards[i], i * 2);
            versions.Children.Add(versionCards[i]);
        }
        Body.Children.Add(versions);
        // 両方に版があり、WinMerge が入っていれば、写しを並べて比べられる
        if (OpenCopy.Has(sides, SideId.Left, item.Path) && OpenCopy.Has(sides, SideId.Right, item.Path) && OpenCopy.WinMerge() != null)
        {
            var cmp = Btn(Loc.T("左右を比べる（WinMerge）"), "Link", (_, _) => OpenCopy.Compare(this, pair, sides, item.Path));
            cmp.HorizontalAlignment = HorizontalAlignment.Left;
            cmp.Margin = new Thickness(-6, 6, 0, 0);
            Body.Children.Add(cmp);
        }

        if (HiddenDelete)
        {
            var lockNote = T("Sub", Loc.F("🔒 {0} では消さない設定なので、消す答えは出していません", ProtectedLabel));
            lockNote.Margin = new Thickness(0, 12, 0, 0);
            Body.Children.Add(lockNote);
        }

        answersPanel.Margin = new Thickness(0, 18, 0, 0);
        Body.Children.Add(answersPanel);

        rememberBox.Content = T("Head", Loc.T("今後もこうする（キー: !）"));
        rememberBox.VerticalContentAlignment = VerticalAlignment.Center;
        rememberBox.Checked += (_, _) => { remember = true; Refresh(); };
        rememberBox.Unchecked += (_, _) => { remember = false; Refresh(); };
        var rb = Card(rememberBox, "AccentSoft", 12);
        rb.Margin = new Thickness(0, 16, 0, 0);
        Body.Children.Add(rb);
        ladder.Margin = new Thickness(0, 12, 0, 0);
        Body.Children.Add(ladder);

        var skip = Btn(Loc.T("今回は飛ばす（次も聞きます）"), "Link", (_, _) => Done("s", null));
        skip.Margin = new Thickness(0);
        decide = Btn(Loc.T("決める"), "Primary", (_, _) => { if (choice != null) Done(choice, remember ? folders[Math.Min(level, folders.Count - 1)] : null); });
        var buttons = new List<Button>();
        if (canBack) buttons.Add(Btn(Loc.T("ひとつ戻る"), "Pill", (_, _) => { Result = Outcome.Back; DialogResult = true; }));
        buttons.Add(Btn(Loc.T("やめる"), "Pill", (_, _) => Close()));
        buttons.Add(decide);
        SetFooter(Footer(skip, [.. buttons]));

        PreviewKeyDown += OnKey;
        PreviewTextInput += (_, e) => { if (e.Text == "!") { rememberBox.IsChecked = !remember; e.Handled = true; } };
        Refresh();
    }

    void Done(string key, string? folder)
    {
        Result = Outcome.Answer;
        AnswerKey = key;
        RuleFolder = key == "s" ? null : folder;
        DialogResult = true;
    }

    void OnKey(object sender, KeyEventArgs e)
    {
        if (e.Key == Key.Escape) { Close(); e.Handled = true; return; }
        if (e.Key == Key.Enter && choice != null) { decide.RaiseEvent(new RoutedEventArgs(Button.ClickEvent)); e.Handled = true; return; }
        if (Keyboard.Modifiers != ModifierKeys.None) return;
        var k = e.Key.ToString().ToLowerInvariant();
        if (k == "s") { Done("s", null); e.Handled = true; return; }
        if (choices.Any(c => c.Key == k)) { choice = k; Refresh(); e.Handled = true; }
    }

    SideId? Newer
    {
        get
        {
            if (!sides[SideId.Left].Files.TryGetValue(item.Path, out var l) || !sides[SideId.Right].Files.TryGetValue(item.Path, out var r)) return null;
            if (Math.Abs(l.MTime - r.MTime) <= 2) return null;
            return l.MTime > r.MTime ? SideId.Left : SideId.Right;
        }
    }

    string? DefaultChoice => q switch
    {
        Question.Conflict => Newer == null ? "b" : "n",
        Question.Only => "c",
        Question.Gone => "r",
        _ => "b",
    };

    bool HiddenDelete => q is Question.Only or Question.Gone && !choices.Any(c => c.Key == "d");

    string ProtectedLabel => item.On is { } on ? pair.Label(q == Question.Gone ? on.Other() : on) : "";

    string Explanation
    {
        get
        {
            string L = pair.Label(SideId.Left), R = pair.Label(SideId.Right);
            string X = item.On is { } o ? pair.Label(o) : "", Y = item.On is { } o2 ? pair.Label(o2.Other()) : "";
            string M = pair.Label(pair.MainSide), S = pair.Label(pair.MainSide.Other());
            return q switch
            {
                Question.Conflict when item.Why == Planner.BothDiffer => Loc.F("{0} と {1} の両方にあって、中身が違います。どちらを残しますか？", L, R),
                Question.Conflict => Loc.F("前回そろえたあと、{0} と {1} の両方で中身が変わりました。どちらを残しますか？", L, R),
                Question.Only => Loc.F("初めての同期で、{0} にだけあります。{1} にもコピーしますか？", X, Y),
                Question.Gone when HiddenDelete => Loc.F("前回はあったのに、{0} で消えました。{1} では消さない設定なので、{2} から {3} に戻しますか？", X, Y, Y, X),
                Question.Gone => Loc.F("前回はあったのに、{0} で消えました。{1} からも消しますか、それとも {2} に戻しますか？", X, Y, X),
                _ => Loc.F("{0} と {1} で中身が違います。{2} を上書きしますか？（{3}）", S, M, M, item.Why),
            };
        }
    }

    HashSet<SideId> Picked => (q, choice) switch
    {
        (Question.Conflict, "l") => [SideId.Left],
        (Question.Conflict, "r") => [SideId.Right],
        (Question.Conflict, "n") => [Newer ?? SideId.Left],
        (Question.Conflict or Question.Overwrite, "b") => [SideId.Left, SideId.Right],
        (Question.Overwrite, "o") => [pair.MainSide.Other()],
        (Question.Overwrite, "k") => [pair.MainSide],
        (Question.Only, "c") or (Question.Gone, "r") => [SideId.Left, SideId.Right],
        _ => [],
    };

    Border Version(SideId side)
    {
        var sp = new StackPanel();
        var head = new DockPanel();
        var icon = T("Icon", MainModel.SideIcon(pair, side));
        Ui.Fg(icon, side == SideId.Left ? "AccentMain" : "GreenMain");
        icon.Margin = new Thickness(0, 0, 10, 0);
        DockPanel.SetDock(icon, Dock.Left);
        head.Children.Add(icon);
        if (Newer == side)
        {
            var nb = new Border { CornerRadius = new CornerRadius(999), Padding = new Thickness(8, 1, 8, 1), Child = T("Caption", Loc.T("新しい")) };
            nb.SetResourceReference(Border.BackgroundProperty, "GreenSoft");
            Ui.Fg((TextBlock)nb.Child, "GreenMain");
            DockPanel.SetDock(nb, Dock.Right);
            head.Children.Add(nb);
        }
        head.Children.Add(T("Head", Loc.F("{0} の版", pair.Label(side))));
        sp.Children.Add(head);
        var info = sides[side].Files.GetValueOrDefault(item.Path);
        var detail = T("Callout", info != null ? $"{Time(info.MTime)} · {ByteSize.Text(info.Size)}" : Loc.T("（無い）"));
        detail.Margin = new Thickness(0, 8, 0, 0);
        sp.Children.Add(detail);
        if (info != null)
        {
            // 写しを開いて中身を確かめる（本物には触らない）
            var open = Btn(Loc.T("開く"), "Link", (_, _) => OpenCopy.Open(this, pair, sides, side, item.Path));
            open.HorizontalAlignment = HorizontalAlignment.Left;
            open.Margin = new Thickness(-6, 4, 0, 0);
            open.ToolTip = Loc.T("この版の写しを、いつものアプリで開きます（読み取り専用。本物には触りません）");
            sp.Children.Add(open);
        }
        var card = Card(sp);
        card.BorderThickness = new Thickness(2);
        card.Opacity = info == null ? 0.7 : 1;
        return card;
    }

    string SubText(string key)
    {
        var L = sides[SideId.Left].Files.GetValueOrDefault(item.Path);
        var R = sides[SideId.Right].Files.GetValueOrDefault(item.Path);
        return (q, key) switch
        {
            (Question.Conflict, "l") => L != null ? Time(L.MTime) + Loc.T(" の版") : "",
            (Question.Conflict, "r") => R != null ? Time(R.MTime) + Loc.T(" の版") : "",
            (Question.Conflict, "n") => Newer is { } n ? Loc.F("いまは {0}", pair.Label(n)) : Loc.T("日時はほぼ同じ"),
            (Question.Conflict or Question.Overwrite, "b") => Loc.T("片方は別名で"),
            (_, "d") => Loc.T("古い版へ退避"),
            (Question.Only, "c") => item.On is { } o ? Loc.F("{0} に同じものを置く", pair.Label(o.Other())) : "",
            (Question.Gone, "r") => item.On is { } o2 ? Loc.F("{0} からコピーし直す", pair.Label(o2.Other())) : "",
            (Question.Overwrite, "o") => Loc.T("前の版は退避"),
            (Question.Overwrite, "k") => Loc.T("次から聞かない"),
            _ => "",
        };
    }

    void Refresh()
    {
        // 左右の版：選んだ答えで残る側に枠
        var picked = Picked;
        for (var i = 0; i < 2; i++)
        {
            var side = i == 0 ? SideId.Left : SideId.Right;
            if (picked.Contains(side)) versionCards[i].SetResourceReference(Border.BorderBrushProperty, "AccentMain");
            else versionCards[i].BorderBrush = Brushes.Transparent;
        }
        // 答えのボタン
        answersPanel.Children.Clear();
        foreach (var a in choices)
        {
            var on = choice == a.Key;
            var sp = new StackPanel();
            var t1 = T("Callout", a.Text);
            t1.FontWeight = FontWeights.Bold;
            t1.TextAlignment = TextAlignment.Center;
            var t2 = T("Caption", SubText(a.Key));
            t2.TextAlignment = TextAlignment.Center;
            if (on) { Ui.Fg(t1, "OnAccent"); Ui.Fg(t2, "OnAccent"); }
            sp.Children.Add(t1);
            sp.Children.Add(t2);
            var b = new Border
            {
                Child = sp, CornerRadius = new CornerRadius(12), Padding = new Thickness(14, 8, 14, 8), Margin = new Thickness(0, 0, 10, 0),
                MinWidth = 140, BorderThickness = new Thickness(on ? 2 : 1), Cursor = Cursors.Hand,
                ToolTip = Loc.F("キー: {0}", a.Key),
            };
            b.SetResourceReference(Border.BackgroundProperty, on ? "AccentMain" : "ChipBg");
            b.SetResourceReference(Border.BorderBrushProperty, on ? "AccentMain" : "Line");
            var key = a.Key;
            b.MouseLeftButtonUp += (_, _) => { choice = key; Refresh(); };
            answersPanel.Children.Add(b);
        }
        // どこのルールにするか（フォルダーの階段）
        ladder.Children.Clear();
        ladder.Visibility = remember ? Visibility.Visible : Visibility.Collapsed;
        if (remember)
        {
            ladder.Children.Add(T("Head", Loc.T("どこのルールにしますか？")));
            for (var i = 0; i < folders.Count; i++)
            {
                var f = folders[i];
                var on = level == i;
                var dp = new DockPanel();
                var hint = T("Caption", f.Length == 0 ? Loc.F("{0} のどこでも", pair.Name) : i == 0 ? Loc.T("このフォルダーだけ") : Loc.F("{0} の中全部", Paths.Name(f)));
                DockPanel.SetDock(hint, Dock.Right);
                dp.Children.Add(hint);
                dp.Children.Add(T("Callout", (f.Length == 0 ? Loc.T("▦  全体") : "📁  " + f)));
                var b = new Border
                {
                    Child = dp, CornerRadius = new CornerRadius(10), Padding = new Thickness(14, 9, 14, 9),
                    Margin = new Thickness(i * 20, 6, 0, 0), BorderThickness = new Thickness(on ? 2 : 1), Cursor = Cursors.Hand,
                };
                b.SetResourceReference(Border.BackgroundProperty, on ? "AccentSoft" : "ChipBg");
                b.SetResourceReference(Border.BorderBrushProperty, on ? "AccentMain" : "Line");
                var lv = i;
                b.MouseLeftButtonUp += (_, _) => { level = lv; Refresh(); };
                ladder.Children.Add(b);
            }
            if (choice != null)
            {
                var f = folders[Math.Min(level, folders.Count - 1)];
                var pre = T("Callout", Loc.F("ルールの予告：「{0}」で{1}とき → {2}。次からはここで聞きません", (f.Length == 0 ? Loc.T("全体") : f), q.Label(), pair.AnswerText(q, item.On, choice)));
                var pc = Card(pre, "ChipBg", 12);
                pc.Margin = new Thickness(0, 10, 0, 0);
                ladder.Children.Add(pc);
            }
        }
        decide.IsEnabled = choice != null;
    }
}

// ==================================================================== やることの確かめ

/// <summary>やることの確かめ。消す・上書きが多いときは「はい」と入力しないと進めない（Mac 版と同じ）</summary>
public sealed class ReviewWindow : Sheet
{
    public ReviewWindow(Window owner, RunReview rv, bool noBackup = false) : base(owner, Loc.T("これからやること"), 640)
    {
        Body.Children.Add(T("Title", Loc.T("これからやること")));
        var chips = new WrapPanel { Margin = new Thickness(0, 12, 0, 12) };
        chips.Children.Add(Chip(Loc.F("{0} 件", rv.Count), "ChipBg", "Ink"));
        chips.Children.Add(Chip(Loc.F("うち消す・上書き {0} 件", rv.Risky), rv.Risky > 0 ? "OrangeSoft" : "ChipBg", rv.Risky > 0 ? "OrangeMain" : "Ink2"));
        Body.Children.Add(chips);
        Body.Children.Add(T("Text", rv.Risky > 0 && noBackup ? Loc.T("古い版は残さない設定です（上書き・削除したものは戻せません）。") : rv.Risky > 0 ? Loc.T("上書き・削除の前の版は退避します（それぞれの側の _Soroe_古い版、またはこの PC）。") : Loc.T("消す・上書きはありません。")));
        var typed = new TextBox { Margin = new Thickness(0, 10, 0, 0), FontSize = 16 };
        var run = Btn(Loc.T("そろえる"), "Primary", (_, _) => DialogResult = true);
        if (rv.IsMass)
        {
            var warn = T("Text", Loc.F("⚠ 消す・上書きが {0} 件（記録している数の {1}%）あります。思っていたより多くないですか？続けるなら「はい」と入力してください。", rv.Risky, rv.Percent));
            Ui.Fg(warn, "OrangeMain");
            warn.FontWeight = FontWeights.Bold;
            warn.Margin = new Thickness(0, 14, 0, 0);
            Body.Children.Add(warn);
            Body.Children.Add(typed);
            run.IsEnabled = false;
            typed.TextChanged += (_, _) => run.IsEnabled = typed.Text.Trim() == Loc.T("はい");
            Loaded += (_, _) => typed.Focus();
        }
        SetFooter(Footer(null, Btn(Loc.T("やめる"), "Pill", (_, _) => DialogResult = false), run));
        PreviewKeyDown += (_, e) =>
        {
            if (e.Key == Key.Escape) { DialogResult = false; e.Handled = true; }
            if (e.Key == Key.Enter && run.IsEnabled) { DialogResult = true; e.Handled = true; }
        };
    }

    static Border Chip(string text, string bg, string fg)
    {
        var t = Ui.Text("Callout", text);
        t.FontWeight = FontWeights.Bold;
        Ui.Fg(t, fg);
        var b = new Border { Child = t };
        b.SetResourceReference(StyleProperty, "Chip");
        b.SetResourceReference(Border.BackgroundProperty, bg);
        return b;
    }
}

// ==================================================================== そろいました

/// <summary>そろいました（Mac 版のモックの ④）：2 枚が合わさって ✓、数、古い版を残した場所</summary>
public sealed class DoneWindow : Sheet
{
    public DoneWindow(Window owner, Pair pair, RunSummary sum, Dictionary<SideId, int> counts, double seconds, int rulesMade)
        : base(owner, Loc.T("そろいました"), 760)
    {
        var ok = sum.Errors.Count == 0 && sum.Stopped == null;
        // 2 枚が合わさる
        var panels = new Grid { Height = 150 };
        panels.ColumnDefinitions.Add(new ColumnDefinition());
        panels.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(90) });
        panels.ColumnDefinitions.Add(new ColumnDefinition());
        for (var i = 0; i < 2; i++)
        {
            var side = i == 0 ? SideId.Left : SideId.Right;
            var sp = new StackPanel { VerticalAlignment = VerticalAlignment.Center };
            var ic = T("Icon", MainModel.SideIcon(pair, side));
            ic.SetResourceReference(TextBlock.FontSizeProperty, "FontLarge");
            ic.HorizontalAlignment = HorizontalAlignment.Center;
            Ui.Fg(ic, side == SideId.Left ? "AccentMain" : "GreenMain");
            sp.Children.Add(ic);
            var lb = T("Title", pair.Label(side));
            lb.HorizontalAlignment = HorizontalAlignment.Center;
            sp.Children.Add(lb);
            var ct = T("Sub", Loc.F("{0:N0} 個", counts.GetValueOrDefault(side)));
            ct.HorizontalAlignment = HorizontalAlignment.Center;
            sp.Children.Add(ct);
            var b = new Border
            {
                Child = sp,
                CornerRadius = side == SideId.Left ? new CornerRadius(16, 0, 0, 16) : new CornerRadius(0, 16, 16, 0),
            };
            b.SetResourceReference(Border.BackgroundProperty, "ChipBg");
            Grid.SetColumn(b, i * 2);
            panels.Children.Add(b);
        }
        var mid = new Border { Child = T("Icon", ok ? "" : "") };
        mid.SetResourceReference(Border.BackgroundProperty, ok ? "GreenSoft" : "OrangeSoft");
        var mi = (TextBlock)mid.Child;
        mi.FontSize = 40;
        mi.HorizontalAlignment = HorizontalAlignment.Center;
        Ui.Fg(mi, ok ? "GreenMain" : "OrangeMain");
        Grid.SetColumn(mid, 1);
        panels.Children.Add(mid);
        Body.Children.Add(panels);

        var title = T("Large", sum.Stopped != null ? Loc.T("途中で止めました") : ok ? Loc.T("そろいました") : Loc.T("終わりました（エラーあり）"));
        title.HorizontalAlignment = HorizontalAlignment.Center;
        title.Margin = new Thickness(0, 20, 0, 4);
        Ui.Fg(title, ok ? "GreenMain" : "OrangeMain");
        Body.Children.Add(title);
        var sub = T("Sub", Loc.F("{0} · {1:HH:mm} · {2}", pair.Name, DateTime.Now, (seconds < 60 ? Loc.F("{0:0} 秒", seconds) : Loc.F("{0} 分 {1} 秒", (int)seconds / 60, (int)seconds % 60))));
        sub.HorizontalAlignment = HorizontalAlignment.Center;
        Body.Children.Add(sub);

        var stats = new UniformGrid4();
        foreach (var (n, label) in new[] { (sum.Copy, Loc.T("コピー")), (sum.Keep, Loc.T("両方残す")), (sum.Delete, Loc.T("削除")), (rulesMade, Loc.T("新しいルール")) })
        {
            var sp = new StackPanel();
            var big = T("Large", n.ToString());
            big.HorizontalAlignment = HorizontalAlignment.Center;
            var lb = T("Sub", label);
            lb.HorizontalAlignment = HorizontalAlignment.Center;
            sp.Children.Add(big);
            sp.Children.Add(lb);
            var c = Card(sp, "ChipBg");
            c.Margin = new Thickness(5);
            stats.Children.Add(c);
        }
        stats.Margin = new Thickness(0, 18, 0, 0);
        Body.Children.Add(stats);

        var note = T("Callout", sum.BackedUp > 0
            ? Loc.F("🛡 上書き・削除した {0} 個の前の版は、{1} に残してあります。", sum.BackedUp, string.Join("、", sum.BackupPlaces))
            : Loc.T("🛡 上書き・削除はありませんでした。前の版はそのままです。"));
        var nc = Card(note, "AccentSoft", 14);
        nc.Margin = new Thickness(0, 14, 0, 0);
        Body.Children.Add(nc);

        if (sum.Stopped is { } why)
        {
            var st = T("Callout", "⏸ " + why);
            Ui.Fg(st, "OrangeMain");
            var sc = Card(st, "OrangeSoft", 12);
            sc.Margin = new Thickness(0, 10, 0, 0);
            Body.Children.Add(sc);
        }
        if (sum.Errors.Count > 0)
        {
            var es = new StackPanel();
            var eh = T("Head", Loc.F("エラー {0} 件", sum.Errors.Count));
            Ui.Fg(eh, "RedMain");
            es.Children.Add(eh);
            foreach (var (p, m) in sum.Errors.Take(5)) es.Children.Add(T("Caption", $"{p}  {m}"));
            if (sum.Errors.Count > 5) es.Children.Add(T("Caption", Loc.F("…ほか {0} 件（メッセージ欄に全部あります）", sum.Errors.Count - 5)));
            var ec = Card(es, "RedSoft", 12);
            ec.Margin = new Thickness(0, 10, 0, 0);
            Body.Children.Add(ec);
        }
        var close = Btn(Loc.T("閉じる"), "Primary", (_, _) => Close());
        close.HorizontalAlignment = HorizontalAlignment.Center;
        close.Margin = new Thickness(0, 22, 0, 0);
        close.IsDefault = true;
        close.IsCancel = true;
        Body.Children.Add(close);
    }
}

/// <summary>4 つを横に同じ幅で並べる</summary>
public sealed class UniformGrid4 : System.Windows.Controls.Primitives.UniformGrid
{
    public UniformGrid4() { Columns = 4; }
}

// ==================================================================== ルール

/// <summary>ルールの一覧（Mac 版のルールの木の簡単な形）：フォルダーごとに、どの場面でどうするか。✕ で消せる</summary>
public sealed class RulesWindow : Sheet
{
    public RulesWindow(Window owner, Pair pair, List<Rule> rules, Action<Rule> remove) : base(owner, Loc.T("ルール"), 720)
    {
        Body.Children.Add(T("Title", Loc.T("ルール")));
        Body.Children.Add(T("Sub", Loc.T("「今後もこうする」で育ったルールです。いちばん近い（深い）フォルダーのルールが勝ちます。消すと、次からはまた聞きます。")));
        var list = new StackPanel { Margin = new Thickness(0, 14, 0, 0) };
        if (rules.Count == 0) list.Children.Add(T("Sub", Loc.T("まだありません。聞くことのカードで「今後もこうする」を選ぶと、ここに増えます。")));
        foreach (var r in rules.OrderBy(r => r.Folder, StringComparer.Ordinal).ThenBy(r => r.Q))
        {
            var dp = new DockPanel();
            var rule = r;
            var x = Btn(Loc.T("消す"), "Pill", (_, _) =>
            {
                if (!Notice.Ask(this, Loc.T("このルールを消しますか？"), Loc.T("次からはまた聞きます。"), Loc.T("消す"), danger: true)) return;
                remove(rule);
                Close();
            });
            DockPanel.SetDock(x, Dock.Right);
            dp.Children.Add(x);
            var sp = new StackPanel();
            var depth = r.Folder.Length == 0 ? 0 : r.Folder.Count(c => c == '/') + 1;
            sp.Margin = new Thickness(depth * 16, 0, 0, 0);
            sp.Children.Add(T("Head", r.Folder.Length == 0 ? Loc.T("▦  全体") : "📁  " + r.Folder));
            sp.Children.Add(T("Callout", Loc.F("{0}とき → {1}", r.Q.Label(), pair.RuleText(r.Q, r.A))));
            dp.Children.Add(sp);
            var c = Card(dp, "CardBg", 14);
            c.Margin = new Thickness(0, 0, 0, 8);
            list.Children.Add(c);
        }
        Body.Children.Add(list);
        var close = Btn(Loc.T("閉じる"), "Primary", (_, _) => Close());
        close.IsCancel = true;
        SetFooter(Footer(null, close));
    }
}

// ==================================================================== 設定

/// <summary>設定：差し色・文字の大きさ・外観（Mac 版の ⌘, と同じもの＋外観）</summary>
public sealed class SettingsWindow : Sheet
{
    public SettingsWindow(Window owner, Action changed, Store? store = null, Action? reload = null) : base(owner, Loc.T("設定"), 560)
    {
        // Windows 11 の設定アプリと同じ形：左に項目名（下に小さな説明）、右にドロップダウン。選んだらすぐ効く
        Body.Children.Add(T("Title", Loc.T("設定")));
        Group(Loc.T("見た目"));
        Body.Children.Add(Row(Loc.T("外観"), null, [(Loc.T("Windows に合わせる"), "System"), (Loc.T("ライト"), "Light"), (Loc.T("ダーク"), "Dark")],
            Look.Settings.Theme, v => Look.Settings.Theme = v, changed));
        Body.Children.Add(Row(Loc.T("差し色"), null, [(Loc.T("Windows に合わせる"), Accent.System), (Loc.T("青"), Accent.Blue), (Loc.T("ピンク"), Accent.Pink), (Loc.T("紫"), Accent.Purple)],
            Look.Settings.Accent, v => Look.Settings.Accent = v, changed));
        Body.Children.Add(Row(Loc.T("文字の大きさ"), Loc.T("Ctrl + プラス・マイナス・0 でも変えられます。窓の大きさは開き直すと合います。"),
            Look.TextSizes.Select(x => (x.Label, x.Scale)).ToArray(),
            Look.TextSizes.MinBy(x => Math.Abs(x.Scale - Look.Settings.TextScale)).Scale, v => Look.Settings.TextScale = v, changed));
        Group(Loc.T("全般"));
        var upd = new CheckBox { IsChecked = Look.Settings.CheckUpdates, VerticalAlignment = VerticalAlignment.Center };
        upd.Click += (_, _) => { Look.Settings.CheckUpdates = upd.IsChecked == true; Look.Settings.Save(); };
        Body.Children.Add(Line(Loc.T("新しい版を確かめる"),
            Loc.T("1 日に 1 回、起動したときに GitHub の Release を見ます。送るのはアプリの名前だけです。新しい版があれば窓の上でお知らせします（入れ替えは自分で）。"), upd));
        if (store != null && reload != null) AddTransfer(store, reload);
        var close = Btn(Loc.T("閉じる"), "Primary", (_, _) => Close());
        close.IsCancel = true;
        SetFooter(Footer(null, close));
    }

    /// <summary>組とルールの書き出し・読み込み（Mac 版と同じ形。前回の記録と履歴は入れない）</summary>
    void AddTransfer(Store store, Action reload)
    {
        Group(Loc.T("組の書き出し・読み込み"));
        var wp = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
        var ex = Plain(Loc.T("書き出す…"), (_, _) =>
        {
            var dlg = new Microsoft.Win32.SaveFileDialog
            {
                Title = Loc.T("組とルールを書き出す"), FileName = Loc.F("Soroe-設定-{0:yyyyMMdd}.json", DateTime.Now), Filter = Loc.T("Soroe の設定 (*.json)|*.json"),
                InitialDirectory = Environment.GetFolderPath(Environment.SpecialFolder.Desktop),
            };
            if (dlg.ShowDialog(this) != true) return;
            System.IO.File.WriteAllText(dlg.FileName, store.Export(), new System.Text.UTF8Encoding(false));
            Notice.Show(this, Loc.F("書き出しました（組 {0} 個）。\n組の場所（フォルダー・サーバーの名前）が入っているので、渡す相手に気をつけてください。", store.Pairs().Count));
        });
        ex.Margin = new Thickness(0, 0, 8, 0);
        var im = Plain(Loc.T("読み込む…"), (_, _) =>
        {
            var dlg = new Microsoft.Win32.OpenFileDialog { Title = Loc.T("組とルールを読み込む"), Filter = Loc.T("Soroe の設定 (*.json)|*.json") };
            if (dlg.ShowDialog(this) != true) return;
            try
            {
                var got = store.Import(Transfer.Parse(System.IO.File.ReadAllText(dlg.FileName)));
                reload();
                var lines = got.Select(x => Loc.F("・{0}", x.Name) + (x.Renamed ? Loc.F("（「{0}」と同じ名前があったので）", x.Original) : "")
                    + (x.Found ? "" : Loc.T("　⚠ この PC では場所が見つかりません。組の「設定」で場所を選び直してください")));
                Notice.Show(this, got.Count == 0 ? Loc.T("読み込める組はありませんでした") : Loc.F("{0} 個の組を読み込みました。\n\n", got.Count) + string.Join("\n", lines));
            }
            catch (Exception e2) { Notice.Show(this, e2.Message); }
        });
        im.Margin = new Thickness(0);
        wp.Children.Add(ex);
        wp.Children.Add(im);
        Body.Children.Add(Line(Loc.T("組とルール"),
            Loc.T("組とルールを 1 つのファイルにします。別の PC（Mac 版でも）に読み込めます。前回の記録と履歴は入れません。読み込むときは今の組を上書きしません。"), wp));
    }

    /// <summary>まとまりの見出し（見た目・全般など）</summary>
    void Group(string title)
    {
        var t = T("Head", title);
        t.Margin = new Thickness(0, 20, 0, 6);
        Body.Children.Add(t);
    }

    /// <summary>Windows の標準のボタン（設定画面は、ほかのアプリと同じふつうの部品で）</summary>
    static Button Plain(string text, RoutedEventHandler click)
    {
        var b = new Button { Content = text, Padding = new Thickness(12, 5, 12, 6) };
        b.Click += click;
        return b;
    }

    /// <summary>1 行：左に項目名と小さな説明、右に部品。カードの上に置く（Windows 11 の設定アプリと同じ形）</summary>
    static Border Line(string label, string? help, FrameworkElement control)
    {
        var g = new Grid();
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var left = new StackPanel { VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(0, 0, 16, 0) };
        left.Children.Add(Ui.Text("Text", label));
        if (help != null) left.Children.Add(Ui.Text("Caption", help));
        g.Children.Add(left);
        control.VerticalAlignment = VerticalAlignment.Center;
        Grid.SetColumn(control, 1);
        g.Children.Add(control);
        var card = Card(g, pad: 14);
        card.Margin = new Thickness(0, 0, 0, 4);
        return card;
    }

    static Border Row<TV>(string label, string? help, (string Text, TV Value)[] options, TV current, Action<TV> set, Action changed)
    {
        var box = new ComboBox { MinWidth = 200 };
        foreach (var (text, value) in options)
        {
            var item = new ComboBoxItem { Content = text, Tag = value };
            box.Items.Add(item);
            if (EqualityComparer<TV>.Default.Equals(value, current)) box.SelectedItem = item;
        }
        box.SelectionChanged += (_, _) =>
        {
            if (box.SelectedItem is not ComboBoxItem { Tag: TV v }) return;
            set(v);
            Look.Settings.Save();
            Look.Apply();
            changed();
        };
        return Line(label, help, box);
    }
}

// ==================================================================== 閉じておくアプリが起動している

/// <summary>「そろえる前に閉じておくアプリ」が起動しているときの知らせ。［やめる］が既定（Enter・Esc とも）、［このまま続ける］は押したときだけ</summary>
public sealed class AppsRunningWindow : Sheet
{
    public bool Continue { get; private set; }

    public AppsRunningWindow(Window owner, IReadOnlyList<string> apps) : base(owner, "Soroe", 460)
    {
        Body.Children.Add(T("Title", Loc.F("{0} が起動しています", string.Join("・", apps.Select(RunningApps.DisplayName)))));
        var msg = T("Text", Loc.T("開いたままだと、書きかけのファイルを写してしまったり、見なおすたびに数が変わったりします。終了してから、もう一度押してください（タスクトレイに隠れていないかも見てください）。"));
        msg.Margin = new Thickness(0, 10, 0, 0);
        Body.Children.Add(msg);
        var go = Btn(Loc.T("このまま続ける"), "Pill", (_, _) => { Continue = true; Close(); });
        var stop = Btn(Loc.T("やめる"), "Primary", (_, _) => Close());
        stop.IsDefault = true;
        stop.IsCancel = true;
        SetFooter(Footer(null, go, stop));
    }

    /// <summary>組の閉じておくアプリが起動していなければ true。起動していれば知らせて、「このまま続ける」なら true</summary>
    public static bool Allow(Window owner, Pair pair)
    {
        var running = RunningApps.Running(pair.CloseApps);
        if (running.Count == 0) return true;
        var w = new AppsRunningWindow(owner, running);
        w.ShowDialog();
        return w.Continue;
    }
}

// ==================================================================== 確認・お知らせ（Windows の古いメッセージボックスの代わり）

/// <summary>
/// 確認とお知らせの小さな窓。ほかの画面と同じ見た目（ダーク・差し色・文字の大きさ）にするため、MessageBox の代わりに使う。
/// 消す・片付けるなど戻しにくい確認は、安全な［やめる］を既定（Enter・Esc）にする
/// </summary>
public sealed class Notice : Sheet
{
    bool ok;

    Notice(Window owner, string title, string message, string? okText, string? cancelText, bool safeDefault) : base(owner, "Soroe", 480)
    {
        if (title.Length > 0) Body.Children.Add(T("Title", title));
        var msg = T("Text", message);
        msg.Margin = new Thickness(0, title.Length > 0 ? 10 : 0, 0, 0);
        Body.Children.Add(msg);
        var buttons = new List<Button>();
        if (cancelText != null)
        {
            var cancel = Btn(cancelText, safeDefault ? "Primary" : "Pill", (_, _) => Close());
            cancel.IsCancel = true;
            if (safeDefault) cancel.IsDefault = true;
            buttons.Add(cancel);
        }
        var go = Btn(okText ?? Loc.T("OK"), safeDefault ? "Pill" : "Primary", (_, _) => { ok = true; Close(); });
        if (!safeDefault) go.IsDefault = true;
        if (cancelText == null) go.IsCancel = true;
        // 押してほしい方を右に（Windows 11 と同じく、右端がいちばん押すボタン）
        if (safeDefault) buttons.Insert(0, go); else buttons.Add(go);
        SetFooter(Footer(null, [.. buttons]));
    }

    /// <summary>お知らせ（OK だけ）</summary>
    public static void Show(Window owner, string message, string title = "") =>
        new Notice(owner, title, message, Loc.T("OK"), null, false).ShowDialog();

    /// <summary>確認。okText を押したら true。danger なら［やめる］を既定にする</summary>
    public static bool Ask(Window owner, string title, string message, string okText, bool danger = false)
    {
        var w = new Notice(owner, title, message, okText, Loc.T("やめる"), danger);
        w.ShowDialog();
        return w.ok;
    }
}
