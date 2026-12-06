//
//  Parts.cs
//  Soroe (Windows)
//
//  Created by synchrium on 2026/11/21
//
//  Copyright (C) 2026  synchrium
//
//  画面の小さな部品：側のカード（PC ⇄ NAS）・進み具合の 1 段・メッセージの 1 行・色の名前から色へ。
//  XAML を増やさないよう、コードで組み立てる
//

using System.Globalization;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Data;
using System.Windows.Media;
using Soroe.Core;

namespace Soroe;

/// <summary>色の名前（"AccentMain" など）→ 今の色</summary>
public sealed class KeyToBrush : IValueConverter
{
    public object? Convert(object? value, Type targetType, object? parameter, CultureInfo culture) =>
        value is string k && k.Length > 0 ? Application.Current.TryFindResource(k) as Brush : Brushes.Transparent;

    public object? ConvertBack(object? value, Type targetType, object? parameter, CultureInfo culture) => throw new NotSupportedException();
}

static class Ui
{
    public static TextBlock Text(string style, string text = "")
    {
        var t = new TextBlock { Text = text };
        t.SetResourceReference(FrameworkElement.StyleProperty, style);
        return t;
    }

    public static void Fg(FrameworkElement e, string key) => e.SetResourceReference(TextBlock.ForegroundProperty, key);
}

/// <summary>片側のカード（アイコン・表示名・場所・数・「ここでは消さない」）</summary>
public sealed class SideCard : UserControl
{
    public static readonly DependencyProperty LabelProperty = Reg(nameof(Label));
    public static readonly DependencyProperty PathTextProperty = Reg(nameof(PathText));
    public static readonly DependencyProperty CountProperty = Reg(nameof(Count));
    public static readonly DependencyProperty GlyphProperty = Reg(nameof(Glyph));
    public static readonly DependencyProperty NoteProperty = Reg(nameof(Note));
    public static readonly DependencyProperty TintKeyProperty = Reg(nameof(TintKey));
    /// <summary>本当の場所（エクスプローラーで開く）</summary>
    public static readonly DependencyProperty FolderProperty = Reg(nameof(Folder));

    static DependencyProperty Reg(string name) =>
        DependencyProperty.Register(name, typeof(string), typeof(SideCard), new PropertyMetadata("", (d, _) => ((SideCard)d).Update()));

    public string Label { get => (string)GetValue(LabelProperty); set => SetValue(LabelProperty, value); }
    public string PathText { get => (string)GetValue(PathTextProperty); set => SetValue(PathTextProperty, value); }
    public string Count { get => (string)GetValue(CountProperty); set => SetValue(CountProperty, value); }
    public string Glyph { get => (string)GetValue(GlyphProperty); set => SetValue(GlyphProperty, value); }
    public string Note { get => (string)GetValue(NoteProperty); set => SetValue(NoteProperty, value); }
    public string TintKey { get => (string)GetValue(TintKeyProperty); set => SetValue(TintKeyProperty, value); }
    public string Folder { get => (string)GetValue(FolderProperty); set => SetValue(FolderProperty, value); }

    /// <summary>エクスプローラーで開く（見るだけ。Soroe は何も変えない）</summary>
    void OpenFolder()
    {
        if (Folder.Length == 0) return;
        try { System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo("explorer.exe", $"\"{Folder}\"") { UseShellExecute = true }); }
        catch { }
    }

    readonly TextBlock icon = Ui.Text("Icon"), label = Ui.Text("Title"), path = Ui.Text("Sub"), count = Ui.Text("Text"), note = Ui.Text("Caption");

    public SideCard()
    {
        icon.SetResourceReference(TextBlock.FontSizeProperty, "FontLarge");
        icon.Margin = new Thickness(0, 0, 12, 0);
        count.SetResourceReference(FrameworkElement.StyleProperty, "Text");
        count.SetResourceReference(TextBlock.FontSizeProperty, "FontTitle3");
        count.Margin = new Thickness(0, 6, 0, 0);
        path.TextTrimming = TextTrimming.CharacterEllipsis;
        path.TextWrapping = TextWrapping.Wrap;
        path.MaxHeight = 60;
        note.VerticalAlignment = VerticalAlignment.Center;
        var head = new DockPanel();
        DockPanel.SetDock(note, Dock.Right);
        head.Children.Add(note);
        var hp = new StackPanel { Orientation = Orientation.Horizontal };
        hp.Children.Add(icon);
        hp.Children.Add(label);
        head.Children.Add(hp);
        var body = new StackPanel();
        body.Children.Add(head);
        body.Children.Add(path);
        // 場所の文字をクリックしても、下のリンクでも、エクスプローラーで開ける（「どこだっけ？」をなくす）
        path.Cursor = System.Windows.Input.Cursors.Hand;
        path.MouseLeftButtonUp += (_, _) => OpenFolder();
        var open = new Button { Content = Loc.T("エクスプローラーで開く"), HorizontalAlignment = HorizontalAlignment.Left, Margin = new Thickness(-6, 2, 0, 0) };
        open.SetResourceReference(StyleProperty, "Link");
        open.Click += (_, _) => OpenFolder();
        body.Children.Add(open);
        body.Children.Add(count);
        path.Margin = new Thickness(0, 8, 0, 0);
        var card = new Border { Child = body };
        card.SetResourceReference(StyleProperty, "Card");
        Content = card;
    }

    void Update()
    {
        icon.Text = Glyph;
        if (TintKey.Length > 0) Ui.Fg(icon, TintKey);
        label.Text = Label;
        path.Text = PathText;
        path.ToolTip = Folder.Length > 0 ? Loc.F("{0}\n（クリックでエクスプローラーで開く）", Folder) : PathText;
        count.Text = Count;
        note.Text = Note;
    }
}

/// <summary>進み具合の 1 段：見出し・数・バー（目安が無いときは流れるバー）</summary>
public sealed class StepRow : UserControl
{
    public static readonly DependencyProperty LabelProperty = DependencyProperty.Register(nameof(Label), typeof(string), typeof(StepRow),
        new PropertyMetadata("", (d, _) => ((StepRow)d).Update()));
    public static readonly DependencyProperty DetailProperty = DependencyProperty.Register(nameof(Detail), typeof(string), typeof(StepRow),
        new PropertyMetadata("", (d, _) => ((StepRow)d).Update()));
    public static readonly DependencyProperty ValueProperty = DependencyProperty.Register(nameof(Value), typeof(double), typeof(StepRow),
        new PropertyMetadata(0.0, (d, _) => ((StepRow)d).Update()));
    public static readonly DependencyProperty UnknownProperty = DependencyProperty.Register(nameof(Unknown), typeof(bool), typeof(StepRow),
        new PropertyMetadata(false, (d, _) => ((StepRow)d).Update()));
    public static readonly DependencyProperty TintKeyProperty = DependencyProperty.Register(nameof(TintKey), typeof(string), typeof(StepRow),
        new PropertyMetadata("AccentMain", (d, _) => ((StepRow)d).Update()));

    public string Label { get => (string)GetValue(LabelProperty); set => SetValue(LabelProperty, value); }
    public string Detail { get => (string)GetValue(DetailProperty); set => SetValue(DetailProperty, value); }
    public double Value { get => (double)GetValue(ValueProperty); set => SetValue(ValueProperty, value); }
    public bool Unknown { get => (bool)GetValue(UnknownProperty); set => SetValue(UnknownProperty, value); }
    public string TintKey { get => (string)GetValue(TintKeyProperty); set => SetValue(TintKeyProperty, value); }

    readonly TextBlock label = Ui.Text("Callout"), detail = Ui.Text("Callout");
    readonly ProgressBar bar = new() { Height = 6, Minimum = 0, Maximum = 100, Margin = new Thickness(0, 6, 0, 0) };

    public StepRow()
    {
        detail.FontWeight = FontWeights.Bold;
        var head = new DockPanel();
        DockPanel.SetDock(detail, Dock.Right);
        head.Children.Add(detail);
        head.Children.Add(label);
        var sp = new StackPanel();
        sp.Children.Add(head);
        sp.Children.Add(bar);
        Content = sp;
    }

    void Update()
    {
        label.Text = Label;
        detail.Text = Detail;
        if (Detail.EndsWith('✓')) Ui.Fg(detail, "GreenMain"); else Ui.Fg(detail, "Ink");
        bar.IsIndeterminate = Unknown;
        bar.Value = Value;
        bar.SetResourceReference(Control.ForegroundProperty, TintKey);
    }
}

/// <summary>メッセージの 1 行（時刻・何をした（色分け）・どれ・くわしく）</summary>
public sealed class LogRow : UserControl
{
    public static readonly DependencyProperty LineProperty = DependencyProperty.Register(nameof(Line), typeof(LogLine), typeof(LogRow),
        new PropertyMetadata(null, (d, _) => ((LogRow)d).Update()));

    public LogLine? Line { get => (LogLine?)GetValue(LineProperty); set => SetValue(LineProperty, value); }

    readonly TextBlock time = Ui.Text("Caption"), what = Ui.Text("Caption"), rest = Ui.Text("Caption");

    public LogRow()
    {
        what.FontWeight = FontWeights.Bold;
        what.Margin = new Thickness(10, 0, 10, 0);
        rest.TextTrimming = TextTrimming.CharacterEllipsis;
        rest.TextWrapping = TextWrapping.NoWrap;
        Ui.Fg(rest, "Ink");
        var dp = new DockPanel { Margin = new Thickness(0, 1, 0, 1) };
        DockPanel.SetDock(time, Dock.Left);
        DockPanel.SetDock(what, Dock.Left);
        dp.Children.Add(time);
        dp.Children.Add(what);
        dp.Children.Add(rest);
        Content = dp;
    }

    void Update()
    {
        if (Line is not { } l) return;
        time.Text = l.Time.Length >= 16 ? l.Time[5..16] : l.Time;
        what.Text = Loc.T(l.What);
        Ui.Fg(what, ColorKey(l.What));
        rest.Text = string.Join("  ", new[] { l.Path, l.Detail }.Where(x => x.Length > 0));
        rest.ToolTip = rest.Text;
    }

    /// <summary>履歴の「何をした」の色（Mac 版と同じ）</summary>
    public static string ColorKey(string what)
    {
        if (what.StartsWith("同期が終わった") && !what.Contains("エラー")) return "GreenMain";
        if (what.StartsWith("ルール")) return "AccentDeep";
        if (what.StartsWith("エラー") || what.StartsWith("中止") || what.Contains("エラーあり")) return "RedMain";
        if (what.StartsWith("止めた") || what.Contains("途中で止めた")) return "OrangeMain";
        return "Ink";
    }
}

/// <summary>くるくる（見えている間だけ回る）。回す RotateTransform は自分のものを持つ
/// （スタイルの中に置いた RotateTransform は凍っていて回せず、窓を開いたところで落ちたため）</summary>
public sealed class Spinner : TextBlock
{
    readonly RotateTransform rotate = new();
    readonly System.Windows.Media.Animation.DoubleAnimation spin =
        new(0, 360, new Duration(TimeSpan.FromSeconds(1.2))) { RepeatBehavior = System.Windows.Media.Animation.RepeatBehavior.Forever };

    public Spinner()
    {
        Text = "";
        SetResourceReference(FontFamilyProperty, "Icons");
        RenderTransformOrigin = new Point(0.5, 0.5);
        RenderTransform = rotate;
        IsVisibleChanged += (_, _) => Run();
        Loaded += (_, _) => Run();
    }

    void Run() => rotate.BeginAnimation(RotateTransform.AngleProperty, IsVisible ? spin : null);
}

/// <summary>XAML で {local:T 日本語の文} と書くと、いまの言語の文になる（Hayami と同じ）</summary>
[System.Windows.Markup.MarkupExtensionReturnType(typeof(string))]
public sealed class TExtension(string text) : System.Windows.Markup.MarkupExtension
{
    public override object ProvideValue(IServiceProvider serviceProvider) => Loc.T(text);
}
