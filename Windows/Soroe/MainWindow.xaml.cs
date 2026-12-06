//
//  MainWindow.xaml.cs
//  Soroe (Windows)
//
//  Created by synchrium on 2026/11/21
//
//  Copyright (C) 2026  synchrium
//
//  メイン画面の動き。そろえる流れ：「そろえる」→ 聞くことをカードで 1 枚ずつ → やることの確かめ → そろえる → そろいました
//

using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using Soroe.Core;

namespace Soroe;

public partial class MainWindow : Window
{
    readonly MainModel model = new();

    public MainWindow()
    {
        InitializeComponent();
        DataContext = model;
        var v = typeof(MainWindow).Assembly.GetCustomAttributes(typeof(System.Reflection.AssemblyInformationalVersionAttribute), false)
            .OfType<System.Reflection.AssemblyInformationalVersionAttribute>().FirstOrDefault()?.InformationalVersion;
        Title = v == null ? "Soroe" : $"Soroe {v}";
        Loaded += (_, _) => { model.Reload(); CheckForUpdate(); };
    }

    // ---------------------------------------------------------------- 新しい版のお知らせ（Mac 版と同じ）

    async void CheckForUpdate()
    {
        var s = Look.Settings;
        if (Environment.GetEnvironmentVariable("SOROE_UPDATE_TEST") is { Length: > 0 } test)   // 見た目を確かめるとき
        {
            ShowUpdate(new UpdateInfo(test, "https://github.com/synchrium/Soroe/releases"));
            return;
        }
        if (!s.CheckUpdates || !UpdateCheck.IsDue(s.UpdateCheckedAt, DateTime.Now)) return;
        var v = typeof(MainWindow).Assembly.GetName().Version;
        var current = v == null ? "0" : $"{v.Major}.{v.Minor}.{Math.Max(v.Build, 0)}";
        var found = await UpdateCheck.FetchAsync("synchrium", "Soroe", "Soroe", current);
        s.UpdateCheckedAt = DateTime.Now;
        s.Save();
        if (found != null && found.Version != s.SkippedVersion) ShowUpdate(found);
    }

    /// <summary>窓の上に帯：見る・この版は知らせない・閉じる</summary>
    void ShowUpdate(UpdateInfo info)
    {
        if (Content is not UIElement body || Content is DockPanel { Tag: "update" }) return;
        var bar = new Border { Padding = new Thickness(20, 8, 12, 8) };
        bar.SetResourceReference(Border.BackgroundProperty, "AccentSoft");
        var dp = new DockPanel { LastChildFill = true };
        var host = new DockPanel { Tag = "update" };
        void Remove() { host.Children.Clear(); Content = body; }
        Button B(string text, string style, Action click)
        {
            var b = new Button { Content = text, Margin = new Thickness(8, 0, 0, 0) };
            b.SetResourceReference(StyleProperty, style);
            b.Click += (_, _) => click();
            DockPanel.SetDock(b, Dock.Right);
            return b;
        }
        var close = B("✕", "Pill", Remove);
        close.ToolTip = Loc.T("閉じる（次に起動したときにまた知らせます）");
        dp.Children.Add(close);
        dp.Children.Add(B(Loc.T("この版は知らせない"), "Pill", () => { Look.Settings.SkippedVersion = info.Version; Look.Settings.Save(); Remove(); }));
        dp.Children.Add(B(Loc.T("見る"), "Primary", () =>
            System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo(info.Url) { UseShellExecute = true })));
        var text = Ui.Text("Head", "✨ " + Loc.F("新しい版 Soroe {0} が出ています", info.Version));
        text.VerticalAlignment = VerticalAlignment.Center;
        dp.Children.Add(text);
        bar.Child = dp;
        Content = null;
        DockPanel.SetDock(bar, Dock.Top);
        host.Children.Add(bar);
        host.Children.Add(body);
        Content = host;
    }

    void Window_Activated(object? sender, EventArgs e) => model.BecameActive();

    void Window_PreviewKeyDown(object sender, KeyEventArgs e)
    {
        var ctrl = Keyboard.Modifiers == ModifierKeys.Control;
        if (e.Key == Key.F5 && model.CanCheck) { model.Check(); e.Handled = true; }
        else if (ctrl && e.Key == Key.R && model.CanCheck) { model.Check(); e.Handled = true; }
        else if (ctrl && e.Key == Key.N) { NewPair_Click(this, new RoutedEventArgs()); e.Handled = true; }
        else if (ctrl && e.Key == Key.Y && model.HasPair) { History_Click(this, new RoutedEventArgs()); e.Handled = true; }
        else if (ctrl && e.Key == Key.OemComma) { OpenSettings(); e.Handled = true; }
        else if (ctrl && (e.Key is Key.OemPlus or Key.Add)) { Zoom(+1); e.Handled = true; }
        else if (ctrl && (e.Key is Key.OemMinus or Key.Subtract)) { Zoom(-1); e.Handled = true; }
        else if (ctrl && (e.Key is Key.D0 or Key.NumPad0)) { Zoom(0); e.Handled = true; }
        // Esc：組を選ぶのをやめてホームへ（そろえている途中は何もしない）
        else if (e.Key == Key.Escape && Keyboard.Modifiers == ModifierKeys.None && model.HasPair && !model.Running) { model.Deselect(); e.Handled = true; }
    }

    /// <summary>文字の大きさ（Ctrl + プラス・マイナス・0。Mac 版の ⌘+ ⌘− ⌘0 と同じ）</summary>
    void Zoom(int dir)
    {
        var sizes = Look.TextSizes.Select(x => x.Scale).ToList();
        var i = sizes.IndexOf(sizes.MinBy(x => Math.Abs(x - Look.Settings.TextScale)));
        Look.Settings.TextScale = dir == 0 ? Look.DefaultTextScale : sizes[Math.Clamp(i + dir, 0, sizes.Count - 1)];
        Look.Settings.Save();
        Look.Apply();
        model.NotifyAll();
    }

    void OpenSettings() => new SettingsWindow(this, model.NotifyAll, model.Store, model.Reload).ShowDialog();

    void Settings_Click(object sender, RoutedEventArgs e) => OpenSettings();

    // ---------------------------------------------------------------- 組

    void Row_Click(object sender, MouseButtonEventArgs e)
    {
        dragStart = null;
        if (dragged) { dragged = false; return; }   // 並べ替えのドラッグのあとは選ばない
        if (sender is not FrameworkElement { Tag: string name } || name == model.Selected || model.Running) return;
        // 閉じておくアプリが起動していたら、見なおす前に知らせる。「やめる」なら、組は開くが見なおさない
        var row = model.Rows.FirstOrDefault(r => r.Name == name);
        var running = RunningApps.Running(row?.Pair.CloseApps);
        if (running.Count > 0 && !AppsRunningWindow.Allow(this, row!.Pair))
        {
            model.Select(name, check: false,
                why: Loc.F("{0} が起動しているので、まだ見なおしていません。終了してから「見なおす」を押してください。", string.Join("・", running.Select(RunningApps.DisplayName))));
            return;
        }
        model.Select(name);
    }

    void CheckAll_Click(object sender, RoutedEventArgs e) => model.CheckOthers();

    /// <summary>やることの一覧の右クリック：左右の版の写しを開く・WinMerge で比べる</summary>
    void Item_ContextMenuOpening(object sender, ContextMenuEventArgs e)
    {
        if (sender is not FrameworkElement { DataContext: ItemRow row, ContextMenu: { } menu } || model.Pair is not { } pair || model.Plan is not { } plan)
        {
            e.Handled = true;
            return;
        }
        menu.Items.Clear();
        var rel = row.Item.Path;
        foreach (var side in new[] { SideId.Left, SideId.Right })
        {
            var mi = new MenuItem { Header = Loc.F("{0} の版を開く", pair.Label(side)), IsEnabled = OpenCopy.Has(plan.Sides, side, rel) };
            var s = side;
            mi.Click += (_, _) => OpenCopy.Open(this, pair, plan.Sides, s, rel);
            menu.Items.Add(mi);
        }
        var both = OpenCopy.Has(plan.Sides, SideId.Left, rel) && OpenCopy.Has(plan.Sides, SideId.Right, rel);
        var hasWm = OpenCopy.WinMerge() != null;
        var cmp = new MenuItem
        {
            Header = Loc.T("左右を比べる（WinMerge）"),
            IsEnabled = both && hasWm,
            ToolTip = hasWm ? null : Loc.T("WinMerge が見つかりませんでした"),
        };
        ToolTipService.SetShowOnDisabled(cmp, true);
        cmp.Click += (_, _) => OpenCopy.Compare(this, pair, plan.Sides, rel);
        menu.Items.Add(new Separator());
        menu.Items.Add(cmp);
        menu.Items.Add(new Separator());
        foreach (var side in new[] { SideId.Left, SideId.Right })
        {
            var has = OpenCopy.Has(plan.Sides, side, rel);
            var mi = new MenuItem { Header = Loc.F("{0} の場所をエクスプローラーで表示", pair.Label(side)) };
            var s = side;
            mi.Click += (_, _) =>
            {
                try
                {
                    // ファイルがあれば選んだ状態で、無ければ入っているはずのフォルダーを開く
                    var full = has ? plan.Sides[s].FullPath(rel)! : System.IO.Path.GetDirectoryName(Paths.Full(pair.PathOf(s), rel))!;
                    var args = has ? $"/select,\"{full}\"" : $"\"{(System.IO.Directory.Exists(full) ? full : pair.PathOf(s))}\"";
                    System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo("explorer.exe", args) { UseShellExecute = true });
                }
                catch { }
            };
            menu.Items.Add(mi);
        }
    }

    // ---------------------------------------------------------------- 左の一覧の並べ替え（ドラッグ）

    Point? dragStart;
    string? dragName;
    bool dragged;
    const string DragFormat = "SoroePair";

    void Row_MouseDown(object sender, MouseButtonEventArgs e)
    {
        if (sender is not FrameworkElement { Tag: string name }) return;
        dragStart = e.GetPosition(this);
        dragName = name;
        dragged = false;
    }

    void Row_MouseMove(object sender, MouseEventArgs e)
    {
        if (dragStart is not { } start || dragName is not { } name || e.LeftButton != MouseButtonState.Pressed || model.Running) return;
        var now = e.GetPosition(this);
        if (Math.Abs(now.X - start.X) < SystemParameters.MinimumHorizontalDragDistance
            && Math.Abs(now.Y - start.Y) < SystemParameters.MinimumVerticalDragDistance) return;
        dragStart = null;
        dragged = true;
        DragDrop.DoDragDrop((DependencyObject)sender, new DataObject(DragFormat, name), DragDropEffects.Move);
    }

    /// <summary>落とす場所：その行の上半分なら前、下半分なら後ろ</summary>
    static bool Below(DragEventArgs e, FrameworkElement row) => e.GetPosition(row).Y > row.ActualHeight / 2;

    void Row_DragOver(object sender, DragEventArgs e)
    {
        if (!e.Data.GetDataPresent(DragFormat) || sender is not Border row) { e.Effects = DragDropEffects.None; e.Handled = true; return; }
        e.Effects = DragDropEffects.Move;
        row.SetResourceReference(Border.BorderBrushProperty, "AccentMain");
        // 線を出す側だけ太さ 2、反対側は 0 にして、その分を余白で埋める（行の高さを変えない）
        var below = Below(e, row);
        row.BorderThickness = below ? new Thickness(0, 0, 0, 2) : new Thickness(0, 2, 0, 0);
        row.Padding = below ? new Thickness(8, 12, 14, 10) : new Thickness(8, 10, 14, 12);
        e.Handled = true;
    }

    void Row_DragLeave(object sender, DragEventArgs e)
    {
        if (sender is Border row) ResetRow(row);
    }

    static void ResetRow(Border row)
    {
        row.BorderBrush = Brushes.Transparent;
        row.BorderThickness = new Thickness(0, 2, 0, 2);
        row.Padding = new Thickness(8, 10, 14, 10);
    }

    void Row_Drop(object sender, DragEventArgs e)
    {
        if (sender is not Border { Tag: string target } row || e.Data.GetData(DragFormat) is not string name) return;
        ResetRow(row);
        e.Handled = true;
        if (name == target) return;
        var names = model.Rows.Select(r => r.Name).ToList();
        var from = names.IndexOf(name);
        var to = names.IndexOf(target) + (Below(e, row) ? 1 : 0);
        if (from < to) to--;   // 自分が抜けた分
        model.MoveRow(name, to);
    }

    void NewPair_Click(object sender, RoutedEventArgs e)
    {
        var w = new PairWindow(this, model.Rows.Select(r => r.Name).ToList(), null);
        if (w.ShowDialog() == true && w.Made is { } p && model.CreatePair(p) is { } err) Notice.Show(this, err);
    }

    void EditPair(string name)
    {
        if (model.Running) return;
        var p = model.Rows.FirstOrDefault(r => r.Name == name)?.Pair;
        if (p == null) return;
        var w = new PairWindow(this, model.Rows.Select(r => r.Name).ToList(), p.Copy(), canMove: model.Store.State(name).IsFirst);
        if (w.ShowDialog() == true && w.Made is { } made && model.UpdatePair(name, made) is { } err) Notice.Show(this, err);
    }

    void EditPair_Click(object sender, RoutedEventArgs e)
    {
        if (model.Pair is { } p) EditPair(p.Name);
    }

    void EditPairMenu_Click(object sender, RoutedEventArgs e)
    {
        if (sender is FrameworkElement { Tag: string name }) EditPair(name);
    }

    void RemovePairMenu_Click(object sender, RoutedEventArgs e)
    {
        if (sender is not FrameworkElement { Tag: string name } || model.Running) return;
        if (Notice.Ask(this, Loc.F("組「{0}」を外しますか？", name),
                Loc.T("フォルダーの中身には触りません。前回の記録とルールは消えるので、次に作り直したときは初めての同期になります。履歴は残します。"),
                Loc.T("外す"), danger: true))
            model.RemovePair(name);
    }

    void Backups_Click(object sender, RoutedEventArgs e)
    {
        if (model.Pair is { } p) new BackupsWindow(this, p, model.Store, model.ReloadLog).ShowDialog();
    }

    void Rules_Click(object sender, RoutedEventArgs e)
    {
        if (model.Pair is { } p) new RulesWindow(this, p, model.Rules, model.RemoveRule).ShowDialog();
    }

    void History_Click(object sender, RoutedEventArgs e)
    {
        if (model.Pair is { } p) new HistoryWindow(this, p, model.Store).ShowDialog();
    }

    void CopyLog_Click(object sender, RoutedEventArgs e)
    {
        var text = string.Join("\n", model.Log.Reverse().Select(l => string.Join("  ", new[] { l.Time, Loc.T(l.What), l.Path, l.Detail }.Where(x => x.Length > 0))));
        if (text.Length > 0) Clipboard.SetText(text);
    }

    // ---------------------------------------------------------------- 見なおす・そろえる

    void Check_Click(object sender, RoutedEventArgs e)
    {
        // 閉じておくアプリが起動していたら、見なおす前に知らせる（開いたままだと数が変わり続ける）
        if (model.Pair is { } pair && !AppsRunningWindow.Allow(this, pair)) return;
        model.Check();
    }

    void Stop_Click(object sender, RoutedEventArgs e) => model.StopWork();

    async void Sync_Click(object sender, RoutedEventArgs e)
    {
        if (model.Pair is not { } pair || model.Plan is not { } plan || !model.CanSync) return;
        // 閉じておくアプリが起動していたら、そろえる前に知らせる（書きかけのファイルを写さないように）
        if (!AppsRunningWindow.Allow(this, pair)) return;
        model.Answers.Clear();
        var rulesMade = 0;
        // 聞くことを 1 枚ずつ（ルールで決まったものは出さない。途中で作ったルールは残りに当たる）
        var asks = model.AsksToAnswer;
        var i = 0;
        while (i < asks.Count)
        {
            var it = asks[i];
            if (it.Rule != null && !model.Answers.ContainsKey(it.Path)) { i++; continue; }
            var card = new CardWindow(this, pair, it, i + 1, asks.Count, plan.Sides, canBack: i > 0);
            card.ShowDialog();
            switch (card.Result)
            {
                case CardWindow.Outcome.Cancel:
                    return;
                case CardWindow.Outcome.Back:
                    // ひとつ前（ルールで決まったものは飛ばして）へ
                    do { i--; } while (i > 0 && asks[i].Rule != null && !model.Answers.ContainsKey(asks[i].Path));
                    model.Answers.Remove(asks[i].Path);
                    continue;
            }
            model.Answers[it.Path] = card.AnswerKey!;
            if (card.RuleFolder is { } folder)
            {
                model.MakeRule(it, card.AnswerKey!, folder);
                rulesMade++;
            }
            i++;
        }
        // やることの確かめ（記録だけ・今のままだけなら聞かずに進める）
        var runner = model.MakeRunner();
        if (runner == null) return;
        var rv = runner.Review();
        if (!(rv.QuietOnly && !rv.IsMass))
        {
            if (new ReviewWindow(this, rv, model.Pair?.KeepsNoBackup == true).ShowDialog() != true)
            {
                model.CancelRun(rv, Loc.T("実行の確認で止めた"));
                return;
            }
        }
        var counts = plan.Counts;
        var (sum, seconds) = await model.Run();
        if (sum != null)
        {
            Notify(pair, sum);
            new DoneWindow(this, pair, sum, sum.Counts.Count > 0 ? sum.Counts : counts, seconds, rulesMade).ShowDialog();
        }
        else if (model.RunErrorMessage is { } err) Notice.Show(this, err);
    }

    /// <summary>そろえ終わったとき、ほかのアプリを使っていたらタスクバーを光らせて知らせる</summary>
    void Notify(Pair pair, RunSummary sum)
    {
        if (IsActive) return;
        Flash.Start(this);
        Title = Loc.F("Soroe — {0}：", pair.Name) + (sum.Stopped != null ? Loc.T("途中で止めました") : sum.Errors.Count == 0 ? Loc.T("そろいました") : Loc.T("終わりました（エラーあり）"));
        Activated += Restore;
        void Restore(object? s, EventArgs e)
        {
            Activated -= Restore;
            Title = "Soroe";
        }
    }
}

/// <summary>タスクバーのボタンを光らせる（窓を前に出すまで）</summary>
static class Flash
{
    [System.Runtime.InteropServices.StructLayout(System.Runtime.InteropServices.LayoutKind.Sequential)]
    struct FLASHWINFO { public uint cbSize; public IntPtr hwnd; public uint dwFlags; public uint uCount; public uint dwTimeout; }

    [System.Runtime.InteropServices.DllImport("user32.dll")]
    static extern bool FlashWindowEx(ref FLASHWINFO info);

    public static void Start(Window w)
    {
        var h = new System.Windows.Interop.WindowInteropHelper(w).Handle;
        var info = new FLASHWINFO { hwnd = h, dwFlags = 3 | 12, uCount = uint.MaxValue };   // 窓とタスクバー・前に出すまで
        info.cbSize = (uint)System.Runtime.InteropServices.Marshal.SizeOf(info);
        FlashWindowEx(ref info);
    }
}
