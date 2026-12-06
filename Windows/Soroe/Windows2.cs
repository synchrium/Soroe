//
//  Windows2.cs
//  Soroe (Windows)
//
//  Created by synchrium on 2026/11/21
//
//  Copyright (C) 2026  synchrium
//
//  組を作る・変える、古い版、履歴の窓（Mac 版の PairEditor・BackupsSheet・HistorySheet と同じ）
//

using System.Diagnostics;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using Microsoft.Win32;
using Soroe.Core;

namespace Soroe;

// ==================================================================== 組を作る・変える

/// <summary>新しい組・組の設定。左右のフォルダー・表示名・種類・正の側・外すもの・消してよい側・古い版の置き場所。
/// ネットワーク上の側は初めから「消さない」。設定を変えるときは左右の場所は変えられない</summary>
public sealed class PairWindow : Sheet
{
    public Pair? Made { get; private set; }

    readonly Pair? editing;
    readonly List<string> existing;
    readonly TextBox name = new(), leftName = new() { Width = 110 }, rightName = new() { Width = 110 };
    readonly TextBox excludes = new() { AcceptsReturn = true, MinHeight = 80, TextWrapping = TextWrapping.Wrap, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
    readonly TextBlock leftPath = Ui.Text("Callout"), rightPath = Ui.Text("Callout"), kindHelp = Ui.Text("Sub"), problemsText = Ui.Text("Callout");
    readonly ComboBox kind = new(), main = new(), backup = new();
    readonly CheckBox deleteLeft = new(), deleteRight = new();
    readonly TextBlock mainLabel = Ui.Text("Callout"), mirrorNote = Ui.Text("Callout"), safetyCaption = Ui.Text("Caption");
    readonly ComboBoxItem backupNone = new() { Tag = "none" };
    readonly StackPanel mainRow = new() { Orientation = Orientation.Horizontal, Margin = new Thickness(0, 10, 0, 0) };
    // そろえる前に閉じておくアプリ（1 行に 1 つ）・起動中のアプリから足す・フォルダーからのおすすめ
    readonly TextBox closeApps = new() { AcceptsReturn = true, MinHeight = 56, TextWrapping = TextWrapping.Wrap, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
    readonly ComboBox pickApp = new() { MinWidth = 220 };
    readonly Button suggestButton;
    List<string> suggestions = [];
    readonly Button make;
    string left = "", right = "";

    /// <summary>設定を変えるとき、左右の場所も選び直せるか（まだ一度もそろえていない組だけ）</summary>
    readonly bool canMove;

    public PairWindow(Window owner, List<string> existing, Pair? editing, bool canMove = false) : base(owner, editing == null ? Loc.T("新しい組") : Loc.T("組の設定"), 720)
    {
        this.editing = editing;
        this.canMove = editing == null || canMove;
        this.existing = existing;
        Body.Children.Add(T("Title", editing == null ? Loc.T("新しい組") : Loc.T("組の設定")));
        Body.Children.Add(T("Sub", editing == null ? Loc.T("そろえたい 2 か所を選びます。フォルダーの中身は、作っただけでは何も変わりません。")
            : canMove ? Loc.T("変えても、フォルダーの中身は何も変わりません。まだ一度もそろえていないので、左右の場所も選び直せます。")
            : Loc.T("変えても、フォルダーの中身は何も変わりません。左右の場所を変えたいときは、新しい組を作ってください。")));

        Section(Loc.T("名前"));
        Body.Children.Add(name);

        Section(Loc.T("2 か所"));
        Body.Children.Add(FolderRow(SideId.Left, leftName, leftPath));
        Body.Children.Add(FolderRow(SideId.Right, rightName, rightPath));

        Section(Loc.T("種類"));
        foreach (var k in new[] { PairKind.Both, PairKind.Fav, PairKind.Add, PairKind.Mirror }) kind.Items.Add(new ComboBoxItem { Content = k.Label(), Tag = k });
        kind.SelectedIndex = 0;
        kind.SelectionChanged += (_, _) => Refresh();
        Body.Children.Add(kind);
        kindHelp.Margin = new Thickness(0, 6, 0, 0);
        Body.Children.Add(kindHelp);
        mainRow.Children.Add(mainLabel);
        mainRow.Children.Add(main);
        Body.Children.Add(mainRow);

        Section(Loc.T("外すもの（そろえないもの）"));
        Body.Children.Add(excludes);
        Body.Children.Add(T("Caption", Loc.T("1 行に 1 つ。名前（cache）でも、フォルダーからの場所（資料/下書き）でもよく、* も使えます（~$* で Office の一時ファイル）。外したフォルダーは中も全部外します。Thumbs.db・desktop.ini・$RECYCLE.BIN・_Soroe_古い版 などは初めから外しています。")));

        Section(Loc.T("そろえる前に閉じておくアプリ"));
        Body.Children.Add(closeApps);
        var appRow = new WrapPanel { Margin = new Thickness(0, 6, 0, 0) };
        pickApp.Items.Add(new ComboBoxItem { Content = Loc.T("起動中のアプリから足す…"), Tag = "" });
        pickApp.SelectedIndex = 0;
        pickApp.DropDownOpened += (_, _) => FillApps();
        pickApp.SelectionChanged += (_, _) =>
        {
            if (pickApp.SelectedItem is ComboBoxItem { Tag: string app } && app.Length > 0) AddApps([app]);
            pickApp.SelectedIndex = 0;
        };
        appRow.Children.Add(pickApp);
        suggestButton = Btn("", "Pill", (_, _) => AddApps(suggestions));
        suggestButton.Margin = new Thickness(8, 0, 0, 0);
        appRow.Children.Add(suggestButton);
        Body.Children.Add(appRow);
        Body.Children.Add(T("Caption", Loc.T("見なおす・そろえるときに、ここに書いたアプリが起動していたら止めて知らせます（タスクトレイに隠れていても）。開いたまま写すと、書きかけのファイルを写してしまうことがあるので。1 行に 1 つ、プログラムの名前（betterbird など）。")));
        closeApps.TextChanged += (_, _) => RefreshSuggest();

        Section(Loc.T("安全のため"));
        Body.Children.Add(deleteLeft);
        Body.Children.Add(deleteRight);
        mirrorNote.TextWrapping = TextWrapping.Wrap;
        Body.Children.Add(mirrorNote);
        var br = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(0, 8, 0, 0) };
        br.Children.Add(T("Callout", Loc.T("古い版の置き場所：")));
        backup.Items.Add(new ComboBoxItem { Content = Loc.T("それぞれの側の _Soroe_古い版"), Tag = "side" });
        backup.Items.Add(new ComboBoxItem { Content = Loc.T("この PC"), Tag = "local" });
        backupNone.Content = Loc.T("残さない");
        backup.SelectedIndex = 0;
        br.Children.Add(backup);
        Body.Children.Add(br);
        safetyCaption.TextWrapping = TextWrapping.Wrap;
        Body.Children.Add(safetyCaption);

        problemsText.Margin = new Thickness(0, 14, 0, 0);
        Ui.Fg(problemsText, "OrangeMain");
        Body.Children.Add(problemsText);
        make = Btn(editing == null ? Loc.T("作る") : Loc.T("変える"), "Primary", (_, _) => Finish());
        make.IsDefault = true;
        var cancel = Btn(Loc.T("やめる"), "Pill", (_, _) => DialogResult = false);
        cancel.IsCancel = true;
        SetFooter(Footer(null, cancel, make));

        foreach (var tb in new[] { name, leftName, rightName }) tb.TextChanged += (_, _) => Refresh();
        Fill();
        Refresh();
    }

    void Section(string title)
    {
        var t = T("Head", title);
        t.Margin = new Thickness(0, 18, 0, 6);
        Body.Children.Add(t);
    }

    DockPanel FolderRow(SideId side, TextBox label, TextBlock path)
    {
        var dp = new DockPanel { Margin = new Thickness(0, 0, 0, 8) };
        if (canMove)
        {
            var choose = Btn(Loc.T("選ぶ…"), "Pill", (_, _) => Choose(side));
            DockPanel.SetDock(choose, Dock.Right);
            dp.Children.Add(choose);
        }
        DockPanel.SetDock(label, Dock.Left);
        label.Margin = new Thickness(0, 0, 12, 0);
        label.VerticalAlignment = VerticalAlignment.Center;
        label.ToolTip = Loc.T("表示名（自由に変えられます）");
        dp.Children.Add(label);
        path.VerticalAlignment = VerticalAlignment.Center;
        path.TextTrimming = TextTrimming.CharacterEllipsis;
        path.TextWrapping = TextWrapping.NoWrap;
        dp.Children.Add(path);
        return dp;
    }

    void Fill()
    {
        if (editing is not { } p)
        {
            leftName.Text = Loc.T("左");
            rightName.Text = Loc.T("右");
            deleteLeft.IsChecked = deleteRight.IsChecked = true;
            return;
        }
        name.Text = p.Name;
        left = p.Left;
        right = p.Right;
        leftName.Text = p.Label(SideId.Left);
        rightName.Text = p.Label(SideId.Right);
        kind.SelectedIndex = p.Kind switch { PairKind.Fav => 1, PairKind.Add => 2, PairKind.Mirror => 3, _ => 0 };
        deleteLeft.IsChecked = p.CanDelete(SideId.Left);
        deleteRight.IsChecked = p.CanDelete(SideId.Right);
        mainSel = p.MainSide;
        Refresh();   // ミラーなら「残さない」を選べるように
        backup.SelectedIndex = p.Backup == "local" ? 1 : p.Backup == "none" && p.Kind == PairKind.Mirror ? 2 : 0;
        excludes.Text = string.Join("\n", p.Exclude ?? []);
        closeApps.Text = string.Join("\n", p.CloseApps ?? []);
        mainSel = p.MainSide;
    }

    List<string> CloseAppList
    {
        get
        {
            var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            return closeApps.Text.Split(['\n', '\r', ',', '、'], StringSplitOptions.RemoveEmptyEntries)
                .Select(RunningApps.Normalize).Where(x => x.Length > 0 && seen.Add(x)).ToList();
        }
    }

    void AddApps(IEnumerable<string> apps)
    {
        var list = CloseAppList;
        foreach (var a in apps.Select(RunningApps.Normalize))
            if (!list.Contains(a, StringComparer.OrdinalIgnoreCase)) list.Add(a);
        closeApps.Text = string.Join("\n", list);
    }

    /// <summary>開いたときに、いま起動しているアプリを並べ直す（Windows の部品は出さない）</summary>
    void FillApps()
    {
        while (pickApp.Items.Count > 1) pickApp.Items.RemoveAt(1);
        foreach (var a in RunningApps.UserApps()) pickApp.Items.Add(new ComboBoxItem { Content = a, Tag = a });
    }

    /// <summary>フォルダーから分かるおすすめ（Thunderbird のフォルダーなら Betterbird・Thunderbird など）。もう書いてあれば出さない</summary>
    void RefreshSuggest()
    {
        var have = CloseAppList;
        suggestions = RunningApps.Suggest(left, right).Where(s => !have.Contains(s, StringComparer.OrdinalIgnoreCase)).ToList();
        suggestButton.Content = Loc.F("おすすめを足す：{0}", string.Join("・", suggestions));
        suggestButton.Visibility = suggestions.Count > 0 ? Visibility.Visible : Visibility.Collapsed;
    }

    SideId mainSel = SideId.Right;
    PairKind Kind => (PairKind)((ComboBoxItem)kind.SelectedItem).Tag;

    List<string> Problems => Paths.PairProblems(name.Text, left, right, existing.Where(e => e != editing?.Name));

    void Refresh()
    {
        leftPath.Text = left.Length == 0 ? Loc.T("（まだ選んでいません）") : MainModel.Short(left);
        rightPath.Text = right.Length == 0 ? Loc.T("（まだ選んでいません）") : MainModel.Short(right);
        leftPath.ToolTip = left;
        rightPath.ToolTip = right;
        kindHelp.Text = Kind switch
        {
            PairKind.Both => Loc.T("両側がほぼ同じ中身（例：作業フォルダー ⇄ NAS）。片方の変化は相手へ、両方で変わったら聞きます。"),
            PairKind.Fav => Loc.T("正に全部あって、もう片方はその一部（例：NAS の資料 ⇄ PC に持ち出す分）。正にだけ増えたものは流しません。"),
            PairKind.Mirror => Loc.T("正の写しを作る（例：メールのフォルダー → OneDrive）。正は絶対に変えず、相手を正に合わせます。相手にだけあるものは消します。聞きません。"),
            _ => Loc.T("片方から正へ足していく（例：PC → NAS）。消さず、上書きは聞きます。"),
        };
        var mirror = Kind == PairKind.Mirror;
        mainLabel.Text = mirror ? Loc.T("正（元の側）") + Loc.T("：") : Loc.T("正（全部ある側）：");
        deleteLeft.Visibility = deleteRight.Visibility = mirror ? Visibility.Collapsed : Visibility.Visible;
        mirrorNote.Visibility = mirror ? Visibility.Visible : Visibility.Collapsed;
        var mn = mainSel == SideId.Left ? Nm(leftName.Text, Loc.T("左")) : Nm(rightName.Text, Loc.T("右"));
        var sn = mainSel == SideId.Left ? Nm(rightName.Text, Loc.T("右")) : Nm(leftName.Text, Loc.T("左"));
        mirrorNote.Text = "🔒 " + Loc.F("{0} は絶対に変えません。{1} は {0} に合わせて、聞かずに上書き・削除します", mn, sn);
        if (mirror && !backup.Items.Contains(backupNone)) backup.Items.Add(backupNone);
        if (!mirror && backup.Items.Contains(backupNone)) { if (backup.SelectedItem == backupNone) backup.SelectedIndex = 0; backup.Items.Remove(backupNone); }
        safetyCaption.Text = mirror
            ? Loc.T("ミラーは聞かずに相手を正に合わせます。そのかわり、正が空っぽ・見つからないときは何もしません。消す・上書きが多いときは止めて確かめます。「残さない」は、OneDrive の版の履歴などで戻せる場所に向いています。")
            : Loc.T("消すときも、いつも聞いてから。消したものと上書きした前の版は、古い版の置き場所に残します。NAS など外の場所は、初めから「消さない」にしています。会社のサーバーなどは「この PC」に置くと、相手を汚しません。");
        mainRow.Visibility = Kind == PairKind.Both ? Visibility.Collapsed : Visibility.Visible;
        var keep = mainSel;
        main.SelectionChanged -= MainChanged;
        main.Items.Clear();
        main.Items.Add(new ComboBoxItem { Content = Nm(leftName.Text, Loc.T("左")), Tag = SideId.Left });
        main.Items.Add(new ComboBoxItem { Content = Nm(rightName.Text, Loc.T("右")), Tag = SideId.Right });
        main.SelectedIndex = keep == SideId.Left ? 0 : 1;
        main.SelectionChanged += MainChanged;
        deleteLeft.Content = Loc.F("{0} で消してよい", Nm(leftName.Text, Loc.T("左")));
        deleteRight.Content = Loc.F("{0} で消してよい", Nm(rightName.Text, Loc.T("右")));
        var ps = Problems;
        problemsText.Text = ps.Count > 0 && !(name.Text.Length == 0 && left.Length == 0 && right.Length == 0) ? "⚠ " + string.Join("\n⚠ ", ps) : "";
        make.IsEnabled = ps.Count == 0;
        RefreshSuggest();
    }

    void MainChanged(object s, SelectionChangedEventArgs e)
    {
        mainSel = main.SelectedItem is ComboBoxItem { Tag: SideId v } ? v : SideId.Right;
        Refresh();
    }

    static string Nm(string s, string fallback) => s.Trim().Length == 0 ? fallback : s.Trim();

    /// <summary>フォルダーを選ぶ。名前・表示名・消してよい側の初めの値も、Mac 版と同じ決まりで入れ直す</summary>
    void Choose(SideId side)
    {
        var dlg = new OpenFolderDialog
        {
            Title = side == SideId.Left ? Loc.T("1 か所目（ふつうはこの PC の側）を選んでください") : Loc.T("2 か所目（NAS など）を選んでください"),
        };
        if (dlg.ShowDialog(this) != true) return;
        var old = Paths.DefaultNames(left, right);
        if (side == SideId.Left) left = dlg.FolderName; else right = dlg.FolderName;
        if (name.Text.Trim().Length == 0) name.Text = System.IO.Path.GetFileName(dlg.FolderName.TrimEnd('\\', '/'));
        var now = Paths.DefaultNames(left, right);
        if (leftName.Text == old[0] || leftName.Text == Loc.T("左")) leftName.Text = now[0];
        if (rightName.Text == old[1] || rightName.Text == Loc.T("右")) rightName.Text = now[1];
        // ネットワーク上の側は「消さない」
        if (side == SideId.Left) deleteLeft.IsChecked = !Paths.IsNetworkPath(left); else deleteRight.IsChecked = !Paths.IsNetworkPath(right);
        Refresh();
    }

    List<string> Excludes
    {
        get
        {
            var seen = new HashSet<string>();
            return excludes.Text.Split(['\n', '\r', ',', '、'], StringSplitOptions.RemoveEmptyEntries)
                .Select(x => x.Trim().Trim('/', '\\').Replace('\\', '/')).Where(x => x.Length > 0 && seen.Add(x)).ToList();
        }
    }

    void Finish()
    {
        var names = new List<string> { Nm(leftName.Text, Loc.T("左")), Nm(rightName.Text, Loc.T("右")) };
        var allow = new List<SideId>();
        if (deleteLeft.IsChecked == true) allow.Add(SideId.Left);
        if (deleteRight.IsChecked == true) allow.Add(SideId.Right);
        var bk = (string)((ComboBoxItem)backup.SelectedItem).Tag;
        if (editing is { } p0)
        {
            var p = p0.Copy();
            p.Name = name.Text.Trim();
            p.Names = names;
            p.Kind = Kind;
            p.Main = mainSel;
            p.AllowDelete = Kind == PairKind.Mirror ? [mainSel.Other()] : allow;
            p.Backup = bk;
            p.Exclude = Excludes.Count > 0 ? Excludes : null;
            p.Left = left;
            p.Right = right;
            p.CloseApps = CloseAppList.Count > 0 ? CloseAppList : null;
            Made = p;
        }
        else
        {
            Made = PairStore.Make(name.Text, left, right, Kind, mainSel, names, allow, bk, Excludes);
            Made.CloseApps = CloseAppList.Count > 0 ? CloseAppList : null;
        }
        DialogResult = true;
    }
}

// ==================================================================== 古い版

/// <summary>古い版（上書き・削除の前に退避したもの）の一覧。エクスプローラーで見る・片付ける（いつも確かめてから）</summary>
public sealed class BackupsWindow : Sheet
{
    const int OldDays = 30;
    readonly Pair pair;
    readonly Store store;
    readonly Action changed;
    readonly StackPanel list = new() { Margin = new Thickness(0, 12, 0, 0) };
    readonly TextBlock summary = Ui.Text("Head");
    readonly Button oldButton;
    List<BackupBatch> batches = [];

    public BackupsWindow(Window owner, Pair pair, Store store, Action changed) : base(owner, Loc.T("古い版"), 820)
    {
        this.pair = pair;
        this.store = store;
        this.changed = changed;
        Body.Children.Add(T("Title", Loc.T("古い版")));
        Body.Children.Add(T("Sub", Loc.T("そろえるときに上書き・削除した前の版です。戻したいときはエクスプローラーで開いて、元の場所へコピーしてください。")));
        var head = new DockPanel { Margin = new Thickness(0, 14, 0, 0) };
        oldButton = Btn(Loc.F("{0} 日より古いものを片付ける…", OldDays), "Pill", (_, _) => Remove(Old));
        DockPanel.SetDock(oldButton, Dock.Right);
        head.Children.Add(oldButton);
        head.Children.Add(summary);
        Body.Children.Add(head);
        Body.Children.Add(list);
        var close = Btn(Loc.T("閉じる"), "Primary", (_, _) => Close());
        close.IsCancel = true;
        SetFooter(Footer(null, close));
        Loaded += async (_, _) => await Load();
    }

    List<BackupBatch> Old => batches.Where(b => b.Date is { } d && d < DateTime.Now.AddDays(-OldDays)).ToList();

    async Task Load()
    {
        summary.Text = Loc.T("古い版を探しています…");
        list.Children.Clear();
        batches = await Task.Run(() => store.List(pair));
        summary.Text = batches.Count == 0 ? Loc.T("古い版はありません")
            : Loc.F("全部で {0} 回分・{1} 個・{2}", batches.Count, batches.Sum(b => b.Files), ByteSize.Text(batches.Sum(b => b.Bytes)));
        oldButton.IsEnabled = Old.Count > 0;
        foreach (var b in batches) list.Children.Add(Row(b));
    }

    Border Row(BackupBatch b)
    {
        var dp = new DockPanel();
        var bs = new StackPanel { Orientation = Orientation.Horizontal };
        bs.Children.Add(Btn(Loc.T("エクスプローラーで見る"), "Pill", (_, _) => Reveal(b.Path)));
        bs.Children.Add(Btn(Loc.T("片付ける…"), "Pill", (_, _) => Remove([b])));
        DockPanel.SetDock(bs, Dock.Right);
        dp.Children.Add(bs);
        var icon = T("Icon", MainModel.SideIcon(pair, b.Side));
        Ui.Fg(icon, b.Side == SideId.Left ? "AccentMain" : "GreenMain");
        icon.Margin = new Thickness(0, 0, 12, 0);
        DockPanel.SetDock(icon, Dock.Left);
        dp.Children.Add(icon);
        var sp = new StackPanel();
        sp.Children.Add(T("Head", Loc.F("{0}   {1} で上書き・削除した前の版", b.Date?.ToString("yyyy/MM/dd HH:mm") ?? b.Stamp, pair.Label(b.Side)) + (b.Local ? Loc.T("（この PC に保存）") : "")));
        var sample = string.Join("、", b.Sample.Take(3).Select(Paths.Name)) + (b.Files > 3 ? Loc.T(" ほか") : "");
        var d = T("Caption", Loc.F("{0} 個・{1}　{2}", b.Files, ByteSize.Text(b.Bytes), sample));
        d.TextTrimming = TextTrimming.CharacterEllipsis;
        d.TextWrapping = TextWrapping.NoWrap;
        sp.Children.Add(d);
        dp.Children.Add(sp);
        var c = Card(dp, "CardBg", 14);
        c.Margin = new Thickness(0, 0, 0, 8);
        return c;
    }

    static void Reveal(string path)
    {
        try { Process.Start(new ProcessStartInfo("explorer.exe", $"\"{path}\"") { UseShellExecute = true }); } catch { }
    }

    async void Remove(List<BackupBatch> items)
    {
        if (items.Count == 0) return;
        var n = items.Sum(b => b.Files);
        var onNas = items.Any(b => !b.Local && Paths.IsNetworkPath(b.Path));
        var msg = Loc.F("{0} 回分・{1} 個・{2}。", items.Count, n, ByteSize.Text(items.Sum(b => b.Bytes)))
            + (onNas ? Loc.T("NAS などごみ箱の無い場所のものは、すぐに消えて戻せません。") : Loc.T("ごみ箱に入れます。"))
            + Loc.T("そろえたファイル（今の版）には触りません。");
        if (!Notice.Ask(this, Loc.T("古い版を片付けますか？"), msg, Loc.T("片付ける"), danger: true)) return;
        var errors = await Task.Run(() => items.Select(b =>
        {
            try { store.Remove(pair, b); return null; }
            catch (Exception e) { return $"{b.Stamp}: {e.Message}"; }
        }).OfType<string>().ToList());
        if (errors.Count > 0) Notice.Show(this, string.Join("\n", errors), Loc.T("片付けられなかったもの"));
        changed();
        await Load();
    }
}

// ==================================================================== 履歴

/// <summary>履歴を全部見る（メッセージ欄は新しい 30 行だけ）。種類でしぼる・言葉で探す・日ごとにまとめる・コピー</summary>
public sealed class HistoryWindow : Sheet
{
    static string[] filters => [Loc.T("全部"), Loc.T("やったこと"), Loc.T("エラー・中止"), Loc.T("組・ルール")];
    readonly List<LogLine> all;
    readonly StackPanel list = new();
    readonly TextBox query = new() { MinWidth = 300 };
    readonly TextBlock count = Ui.Text("Sub");
    int filter;
    readonly WrapPanel tabs = new();
    readonly string logPath;
    Button copy = null!;

    public HistoryWindow(Window owner, Pair pair, Store store) : base(owner, Loc.T("履歴"), 980)
    {
        all = store.Log(pair.Name, int.MaxValue);
        logPath = store.Url($"logs/{pair.Name}.log");
        var head = new DockPanel();
        DockPanel.SetDock(count, Dock.Right);
        head.Children.Add(count);
        var ht = new StackPanel { Orientation = Orientation.Horizontal };
        ht.Children.Add(T("Title", Loc.T("履歴")));
        var pn = T("Sub", "  " + pair.Name);
        pn.VerticalAlignment = VerticalAlignment.Bottom;
        ht.Children.Add(pn);
        head.Children.Add(ht);
        Body.Children.Add(head);
        var bar = new DockPanel { Margin = new Thickness(0, 12, 0, 12) };
        DockPanel.SetDock(tabs, Dock.Left);
        bar.Children.Add(tabs);
        query.Margin = new Thickness(12, 0, 0, 0);
        query.ToolTip = Loc.T("探す（ファイルの名前など）");
        query.TextChanged += (_, _) => Fill();
        bar.Children.Add(query);
        Body.Children.Add(bar);
        var sv = new ScrollViewer { Content = list, Height = 460 * Look.Settings.TextScale, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
        Body.Children.Add(Card(sv, "CardBg", 14));
        // コピー：絞り込んでいなければ全部、絞り込んでいればその行だけ（ボタンの名前で分かるように）。古い順
        copy = Btn("", "Pill", (_, _) => Clipboard.SetText(Lines(Shown())));
        copy.Margin = new Thickness(0, 0, 10, 0);
        var reveal = Btn(Loc.T("エクスプローラーで見る"), "Pill", (_, _) =>
        {
            try { Process.Start(new ProcessStartInfo("explorer.exe", $"/select,\"{logPath}\"") { UseShellExecute = true }); } catch { }
        });
        reveal.Margin = new Thickness(0);
        var left = new StackPanel { Orientation = Orientation.Horizontal };
        left.Children.Add(copy);
        left.Children.Add(reveal);
        // 書き出す：名前をそのままで全部（自分で見る・残しておく用）
        var plain = Btn(Loc.T("書き出す…"), "Pill", (_, _) => ExportPlain(pair));
        plain.Margin = new Thickness(10, 0, 0, 0);
        plain.ToolTip = Loc.T("この組の履歴を全部、テキストに書き出します（名前はそのまま）");
        left.Children.Add(plain);
        var export = Btn(Loc.T("名前を伏せて書き出す…"), "Pill", (_, _) => ExportMasked(pair, store));
        export.ToolTip = Loc.T("ファイル・フォルダー・サーバーの名前を仮の名前にして、テキストに書き出します（会社などから持ち帰るとき）");
        left.Children.Add(export);
        var close = Btn(Loc.T("閉じる"), "Primary", (_, _) => Close());
        close.IsCancel = true;
        SetFooter(Footer(left, close));
        Tabs();
        Fill();
    }

    /// <summary>行をテキストに（古い順、1 行に 1 件）</summary>
    static string Lines(IEnumerable<LogLine> lines) => string.Join("\r\n", lines.Reverse()
        .Select(l => string.Join("  ", new[] { l.Time, l.Host, Loc.T(l.What), l.Path, l.Detail }.Where(x => x.Length > 0))));

    /// <summary>名前をそのままで、この組の履歴を全部書き出す</summary>
    void ExportPlain(Pair pair)
    {
        var dlg = new SaveFileDialog
        {
            Title = Loc.T("履歴を書き出す"),
            FileName = Loc.F("Soroe-履歴-{0}-{1:yyyyMMdd-HHmm}.txt", pair.Name, DateTime.Now),
            Filter = Loc.T("テキスト (*.txt)|*.txt"),
            InitialDirectory = Environment.GetFolderPath(Environment.SpecialFolder.Desktop),
        };
        if (dlg.ShowDialog(this) != true) return;
        var version = typeof(HistoryWindow).Assembly.GetName().Version?.ToString(3) ?? "";
        var head = Loc.F("Soroe の履歴　組：{0}（{1}）　書き出した日時：{2:yyyy-MM-dd HH:mm}　Soroe {3}", pair.Name, pair.Kind.Label(), DateTime.Now, version)
                   + "\r\n" + Loc.F("{0} {1} ⇄ {2} {3}", pair.Label(SideId.Left), pair.Left, pair.Label(SideId.Right), pair.Right) + "\r\n\r\n";
        try
        {
            System.IO.File.WriteAllText(dlg.FileName, head + Lines(all) + "\r\n", new System.Text.UTF8Encoding(true));
            Notice.Show(this, Loc.F("書き出しました（{0} 行）。", all.Count));
        }
        catch (Exception e) { Notice.Show(this, e.Message); }
    }

    /// <summary>名前を伏せて書き出す。書き出したあと、中身を見てから持ち帰るかを決められるように開いて見せる</summary>
    void ExportMasked(Pair pair, Store store)
    {
        string? crash = null;
        var crashPath = System.IO.Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Soroe", "crash.log");
        try { if (System.IO.File.Exists(crashPath)) crash = System.IO.File.ReadAllText(crashPath); } catch { }
        var version = typeof(HistoryWindow).Assembly.GetName().Version?.ToString(3) ?? "";
        var text = LogExport.Masked(pair, all, crash, version);
        var dlg = new SaveFileDialog
        {
            Title = Loc.T("名前を伏せた履歴を書き出す"),
            FileName = Loc.F("Soroe-履歴-{0:yyyyMMdd-HHmm}.txt", DateTime.Now),
            Filter = Loc.T("テキスト (*.txt)|*.txt"),
            InitialDirectory = Environment.GetFolderPath(Environment.SpecialFolder.Desktop),
        };
        if (dlg.ShowDialog(this) != true) return;
        System.IO.File.WriteAllText(dlg.FileName, text, new System.Text.UTF8Encoding(true));
        Notice.Show(this, Loc.T("書き出しました。メモ帳で開くので、会社の名前などが残っていないか、中身を見てから持ち帰ってください。"));
        try { Process.Start(new ProcessStartInfo("notepad.exe", $"\"{dlg.FileName}\"") { UseShellExecute = true }); } catch { }
    }

    void Tabs()
    {
        tabs.Children.Clear();
        for (var i = 0; i < filters.Length; i++)
        {
            var b = new Button { Content = filters[i], Margin = new Thickness(0, 0, 6, 0) };
            b.SetResourceReference(StyleProperty, i == filter ? "Primary" : "Pill");
            var n = i;
            b.Click += (_, _) => { filter = n; Tabs(); Fill(); };
            tabs.Children.Add(b);
        }
    }

    static bool Matches(int f, string what) => f switch
    {
        1 => new[] { "コピー", "削除", "別名で残す", "今のままにした", "飛ばした", "古い版を片付けた" }.Contains(what) || what.StartsWith("同期"),
        2 => what.StartsWith("エラー") || what.StartsWith("中止") || what.StartsWith("止めた") || what.Contains("途中で止めた") || what.Contains("エラーあり"),
        3 => what.StartsWith("組") || what.StartsWith("ルール"),
        _ => true,
    };

    List<LogLine> Shown()
    {
        var q = query.Text.Trim();
        return all.Where(l => Matches(filter, l.What) && (q.Length == 0 || new[] { l.What, l.Path, l.Detail }.Any(x => x.Contains(q, StringComparison.OrdinalIgnoreCase)))).ToList();
    }

    void Fill()
    {
        var shown = Shown();
        count.Text = Loc.F("{0} / {1} 行", shown.Count, all.Count);
        copy.Content = shown.Count == all.Count ? Loc.T("全部コピー") : Loc.F("絞り込んだ {0} 行をコピー", shown.Count);
        list.Children.Clear();
        if (shown.Count == 0) { list.Children.Add(T("Sub", Loc.T("ありません"))); return; }
        string? day = null;
        foreach (var l in shown.Take(2000))
        {
            var d = l.Time.Length >= 10 ? l.Time[..10] : l.Time;
            if (d != day)
            {
                day = d;
                var h = T("Head", d);
                h.Margin = new Thickness(0, list.Children.Count == 0 ? 0 : 12, 0, 4);
                list.Children.Add(h);
            }
            var row = new DockPanel { Margin = new Thickness(0, 2, 0, 2) };
            var host = T("Caption", l.Host);
            DockPanel.SetDock(host, Dock.Right);
            row.Children.Add(host);
            var time = T("Caption", l.Time.Length > 11 ? l.Time[11..] : l.Time);
            time.Width = 70;
            DockPanel.SetDock(time, Dock.Left);
            row.Children.Add(time);
            var what = T("Callout", Loc.T(l.What));
            what.FontWeight = FontWeights.Bold;
            what.Width = 150;
            Ui.Fg(what, LogRow.ColorKey(l.What));
            DockPanel.SetDock(what, Dock.Left);
            row.Children.Add(what);
            var sp = new StackPanel();
            if (l.Path.Length > 0) sp.Children.Add(T("Callout", l.Path));
            if (l.Detail.Length > 0) sp.Children.Add(T("Caption", l.Detail));
            row.Children.Add(sp);
            list.Children.Add(row);
        }
        if (shown.Count > 2000) list.Children.Add(T("Sub", Loc.F("…ほか {0} 行（探す欄でしぼってください）", shown.Count - 2000)));
    }
}
