//
//  MainModel.cs
//  Soroe (Windows)
//
//  Created by synchrium on 2026/11/21
//
//  Copyright (C) 2026  synchrium
//
//  画面の状態（Mac 版の AppModel と同じ）。組・前回の記録・ルールは Mac と同じ形で読み書きする。
//  見なおす・そろえるは裏のスレッドで、進み具合だけ画面のスレッドへ移す。
//  画面に出す言葉もここで作る（XAML は並べるだけ）
//

using System.Collections.ObjectModel;
using System.ComponentModel;
using System.Windows;
using System.Windows.Threading;
using Soroe.Core;

namespace Soroe;

/// <summary>左の一覧に出す、組ごとの状態</summary>
public abstract record PairStatus
{
    public sealed record Checking : PairStatus;
    public sealed record Synced : PairStatus;
    public sealed record Todo(int N) : PairStatus;
    public sealed record Ask(int N) : PairStatus;
    public sealed record First : PairStatus;
    public sealed record Stopped(string Message) : PairStatus;
    /// <summary>閉じておくアプリが起動していたので、見なおさなかった</summary>
    public sealed record Skipped(string Message) : PairStatus;

    public static PairStatus Of(Plan plan)
    {
        var asks = plan.Asks.Count();
        if (asks > 0) return new Ask(asks);
        if (plan.IsFirst) return new First();
        var todo = plan.Copies.Count() + plan.Deletes.Count() + plan.ByRule.Count();
        return todo > 0 ? new Todo(todo) : new Synced();
    }
}

public abstract class Observable : INotifyPropertyChanged
{
    public event PropertyChangedEventHandler? PropertyChanged;

    protected void Notify(string? name = null) => PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(name ?? string.Empty));
}

/// <summary>左の一覧の 1 行</summary>
public sealed class PairRow(Pair pair) : Observable
{
    public Pair Pair { get; set; } = pair;
    public string Name => Pair.Name;
    public string KindLabel => Pair.Kind.Label();
    PairStatus? status;
    public PairStatus? Status { get => status; set { status = value; Notify(); } }
    bool selected;
    public bool IsSelected { get => selected; set { selected = value; Notify(); } }

    public string BadgeText => Status switch
    {
        PairStatus.Todo t => $"⇄ {t.N}",
        PairStatus.Ask a => $"? {a.N}",
        PairStatus.First => Loc.T("初"),
        _ => "",
    };
    public string BadgeIcon => Status switch
    {
        PairStatus.Synced => "",     // 丸のチェック
        PairStatus.Stopped => "",    // 止まった
        PairStatus.Skipped => "\uE769",   // 一時停止
        _ => "",
    };
    public string BadgeKey => Status switch
    {
        PairStatus.Synced => "GreenMain",
        PairStatus.Todo => "AccentMain",
        PairStatus.Stopped => "RedMain",
        _ => "OrangeMain",
    };
    /// <summary>ホームに出す今の状態（まだ見なおしていなければそう言う。起動しただけでは調べないので）</summary>
    public string HomeStatus => Status == null ? Loc.T("まだ見なおしていません") : BadgeHelp;
    public string HomeKey => Status == null ? "Ink2" : BadgeKey;
    public bool IsChecking => Status is PairStatus.Checking;
    public string BadgeHelp => Status switch
    {
        PairStatus.Checking => Loc.T("見なおしています"),
        PairStatus.Synced => Loc.T("そろっています"),
        PairStatus.Todo t => Loc.F("自動でやることが {0} 件あります", t.N),
        PairStatus.Ask a => Loc.F("聞くことが {0} 件あります", a.N),
        PairStatus.First => Loc.T("まだ一度もそろえていません"),
        PairStatus.Stopped s => s.Message,
        PairStatus.Skipped s => s.Message,
        _ => "",
    };

    /// <summary>前回そろえた日時（ホームに出す）</summary>
    public string? SyncedAt { get; set; }
    /// <summary>前回そろえた結果（履歴の最後の「同期が終わった」。ホームに出す）</summary>
    public string? LastResult { get; set; }
    public string SyncedLine => SyncedAt is { } s
        ? Loc.F("前回そろえた：{0}", s.Replace('T', ' ')) + (LastResult is { } r ? "　" + r : "")
        : Loc.T("まだ一度もそろえていません");

    public void Refresh() => Notify();
}

/// <summary>やることの一覧の 1 行</summary>
public sealed record ItemRow(string Direction, string DirectionKey, string Path, string Why, string Tag, PlanItem Item);

public sealed class MainModel : Observable
{
    public Store Store { get; } = new();
    public ObservableCollection<PairRow> Rows { get; } = [];
    public ObservableCollection<ItemRow> ItemRows { get; } = [];
    public ObservableCollection<LogLine> Log { get; } = [];
    readonly Dispatcher ui = Application.Current.Dispatcher;

    public string? Selected { get; private set; }
    public Pair? Pair => Rows.FirstOrDefault(r => r.Name == Selected)?.Pair;
    public Plan? Plan { get; private set; }
    public string? StopMessage { get; private set; }
    /// <summary>止まった理由が「待っている」（閉じておくアプリが起動中など）か。エラーは赤、待っているのはオレンジで出す</summary>
    bool stopIsWait;
    public string StopBgKey => stopIsWait ? "OrangeSoft" : "RedSoft";
    public string StopFgKey => stopIsWait ? "OrangeMain" : "RedMain";
    public string? RunErrorMessage { get; set; }
    public string? LoadError { get; private set; }
    public bool Checking { get; private set; }
    public bool Running { get; private set; }
    public bool Stopping { get; private set; }
    public PlanProgress? Progress { get; private set; }
    public RunProgress? RunProgress { get; private set; }
    public string? SyncedAt { get; private set; }
    public List<Rule> Rules { get; private set; } = [];
    DateTime checkStarted;
    StopFlag? stopFlag;
    readonly Dictionary<string, Dictionary<SideId, int>> lastCounts = [];
    DateTime othersCheckedAt = DateTime.MinValue;
    bool checkingOthers;
    readonly DispatcherTimer clock;

    /// <summary>聞くことへの答え（パス → 記号）</summary>
    public Dictionary<string, string> Answers { get; } = [];

    public MainModel()
    {
        // 見なおしている間、経った時間を 1 秒ごとに出し直す
        clock = new DispatcherTimer { Interval = TimeSpan.FromSeconds(1) };
        clock.Tick += (_, _) => { if (Checking) Notify(nameof(CheckElapsed)); };
        clock.Start();
    }

    // ---------------------------------------------------------------- 読み込み

    public void Reload()
    {
        try
        {
            var pairs = Store.Pairs();
            LoadError = null;
            var keep = Rows.ToDictionary(r => r.Name, r => r.Status);
            Rows.Clear();
            // ドラッグで並べ替えた順（無いものは後ろに名前の順。OrderBy は同じ値の順を崩さない）
            var order = Look.Settings.PairOrder ?? [];
            foreach (var p in pairs.OrderBy(p => order.IndexOf(p.Name) is var i && i >= 0 ? i : int.MaxValue))
                Rows.Add(new PairRow(p)
                {
                    Status = keep.GetValueOrDefault(p.Name),
                    SyncedAt = Store.State(p.Name).SyncedAt,
                    LastResult = Store.Log(p.Name, 400).FirstOrDefault(l => l.What.StartsWith("同期が終わった")) is { } last ? last.Detail : null,
                });
        }
        catch (Exception e)
        {
            LoadError = Loc.F("組の一覧を読めませんでした: {0}", e.Message);
        }
        // 起動したときは何も選ばない（ホーム）。選んでいた組が無くなったときも選ばない（12-02：前は最初の組を選んで、すぐ見なおしていた）
        if (Selected != null && Pair == null) Selected = null;
        foreach (var r in Rows) r.IsSelected = r.Name == Selected;
        Check();
        // ほかの組は勝手に見なおさない（12-02：ドライブ・サーバーにつながっていないこともあるので、押したときだけ。ホームの「すべて見なおす」）
    }

    /// <summary>組を選ぶ。check が false なら、開くだけで見なおさない（閉じておくアプリが起動していて「やめる」を選んだとき）</summary>
    public void Select(string name, bool check = true, string? why = null)
    {
        if (Selected == name || Running) return;
        Selected = name;
        foreach (var r in Rows) r.IsSelected = r.Name == Selected;
        if (check) { Check(); return; }
        if (Pair is not { } pair) return;
        Plan = null;
        ItemRows.Clear();
        Checking = false;
        Progress = null;
        RunErrorMessage = null;
        StopMessage = why;
        stopIsWait = true;
        LoadLog(pair);
        SyncedAt = Store.State(pair.Name).SyncedAt;
        Rules = Store.RulesOf(pair.Name);
        NotifyAll();
    }

    /// <summary>選ぶのをやめてホームへ（Esc）。見なおしの途中なら止める</summary>
    public void Deselect()
    {
        if (Selected == null || Running) return;
        if (Checking)
        {
            stopFlag?.Stop();
            SetStatus(Selected, null);
        }
        Checking = false;
        Stopping = false;
        Progress = null;
        Selected = null;
        foreach (var r in Rows) r.IsSelected = false;
        Check();
    }

    /// <summary>左の一覧で組を並べ替える（ドラッグ）。並びはこの PC の設定に覚える</summary>
    public void MoveRow(string name, int to)
    {
        var from = Rows.ToList().FindIndex(r => r.Name == name);
        if (from < 0) return;
        to = Math.Clamp(to, 0, Rows.Count - 1);
        if (from != to) Rows.Move(from, to);
        Look.Settings.PairOrder = Rows.Select(r => r.Name).ToList();
        Look.Settings.Save();
        Notify(nameof(Rows));
    }

    void SetStatus(string name, PairStatus? s)
    {
        var row = Rows.FirstOrDefault(r => r.Name == name);
        if (row != null) row.Status = s;
    }

    // ---------------------------------------------------------------- 見なおす

    /// <summary>両側を調べて一覧を作る（何も変えない）。大きいフォルダーでも画面が止まらないよう裏で</summary>
    public void Check()
    {
        var pair = Pair;
        Plan = null;
        ItemRows.Clear();
        if (pair == null) { NotifyAll(); return; }
        Checking = true;
        Stopping = false;
        Progress = null;
        StopMessage = null;
        stopIsWait = false;
        RunErrorMessage = null;
        Answers.Clear();
        checkStarted = DateTime.Now;
        SetStatus(pair.Name, new PairStatus.Checking());
        if (!lastCounts.ContainsKey(pair.Name) && Store.State(pair.Name).Files.Count is > 0 and var n)
            lastCounts[pair.Name] = new() { [SideId.Left] = n, [SideId.Right] = n };   // 初めて見なおすときは、前回の記録の数を目安に
        LoadLog(pair);
        SyncedAt = Store.State(pair.Name).SyncedAt;
        Rules = Store.RulesOf(pair.Name);
        var flag = new StopFlag();
        stopFlag = flag;
        NotifyAll();
        var store = Store;
        Task.Run(() =>
        {
            try
            {
                var state = store.State(pair.Name);
                var rules = store.RulesOf(pair.Name);
                var gate = new Throttle(0.1);
                return (Plan: new Planner(pair).MakePlan(state, rules, p =>
                {
                    if (!gate.Pass()) return;
                    ui.BeginInvoke(() => { if (Checking && stopFlag == flag) { Progress = p; NotifyProgress(); } });
                }, flag), Stop: (string?)null);
            }
            catch (PlanStop s) { return (Plan: (Plan?)null, Stop: s.Message); }
            catch (Exception e) { return (Plan: (Plan?)null, Stop: Loc.F("⛔ 見なおせませんでした: {0}", e.Message)); }
        }).ContinueWith(t =>
        {
            // 別の組を選んで見なおしが始まっていたら、こちらの結果は捨てる
            if (stopFlag != flag || Selected != pair.Name) return;
            Checking = false;
            Stopping = false;
            Progress = null;
            var (plan, stop) = t.Result;
            Plan = plan;
            StopMessage = stop;
            if (plan != null)
            {
                lastCounts[pair.Name] = plan.Counts;
                SetStatus(pair.Name, PairStatus.Of(plan));
            }
            else SetStatus(pair.Name, stop?.StartsWith(Loc.T("見なおしを止めました")) == true ? null : new PairStatus.Stopped(stop ?? ""));
            FillItems();
            NotifyAll();
        }, TaskScheduler.FromCurrentSynchronizationContext());
    }

    /// <summary>選んでいない組も裏で 1 つずつ見なおして、左の一覧のアイコンを出す（何も変えない）。ホームの「すべて見なおす」で。
    /// 一度もそろえていない組は、中身を全部読むことになるので見なおさずに「初」と出すだけ。
    /// 閉じておくアプリが起動している組は飛ばす（開いたままだと数が変わり続けるので）</summary>
    public bool CheckingOthers => checkingOthers;

    public async void CheckOthers()
    {
        if (checkingOthers) return;
        checkingOthers = true;
        Notify(nameof(CheckingOthers));
        othersCheckedAt = DateTime.Now;
        foreach (var row in Rows.ToList())
        {
            if (row.Name == Selected) continue;
            var state = Store.State(row.Name);
            if (state.IsFirst) { row.Status = new PairStatus.First(); continue; }
            if (RunningApps.Running(row.Pair.CloseApps) is { Count: > 0 } apps)
            {
                row.Status = new PairStatus.Skipped(Loc.F("{0} が起動しているので、見なおしていません", string.Join("・", apps.Select(RunningApps.DisplayName))));
                continue;
            }
            row.Status = new PairStatus.Checking();
            var pair = row.Pair;
            var rules = Store.RulesOf(row.Name);
            var result = await Task.Run<PairStatus>(() =>
            {
                try { return PairStatus.Of(new Planner(pair).MakePlan(state, rules)); }
                catch (Exception e) { return new PairStatus.Stopped(e.Message); }
            });
            // その間に選ばれて、そちらで見なおしたなら上書きしない
            if (row.Name != Selected || row.Status is PairStatus.Checking) row.Status = result;
        }
        checkingOthers = false;
        Notify(nameof(CheckingOthers));
    }

    /// <summary>アプリに戻ってきたとき。12-02 から何もしない（勝手に見なおさない）</summary>
    public void BecameActive() { }

    /// <summary>「止める」：見なおしならすぐ、そろえるなら今のファイルを終えたところで止まる</summary>
    public void StopWork()
    {
        stopFlag?.Stop();
        Stopping = true;
        NotifyAll();
    }

    void LoadLog(Pair pair)
    {
        Log.Clear();
        foreach (var l in Store.Log(pair.Name, 30)) Log.Add(l);
    }

    public void ReloadLog()
    {
        if (Pair is { } p) LoadLog(p);
    }

    void FillItems()
    {
        ItemRows.Clear();
        if (Plan is not { } plan || Pair is not { } pair) return;
        foreach (var it in plan.Copies.Concat(plan.Deletes).Concat(plan.ByRule).Concat(plan.Asks))
        {
            var (dir, key) = it.Action.Kind switch
            {
                ActionKind.Copy => ($"→ {pair.Label(it.Action.From!.Value.Other())}", it.Action.From == SideId.Left ? "AccentMain" : "GreenMain"),
                ActionKind.Delete => (Loc.F("✕ {0} から消す", pair.Label(it.Action.On!.Value)), "OrangeMain"),
                _ when it.Rule != null => (Loc.T("ルール"), "AccentDeep"),
                _ => (Loc.T("聞く"), "OrangeMain"),
            };
            var tag = it.Rule != null ? Loc.F("ルール「{0}」", (it.Rule.Folder.Length == 0 ? Loc.T("全体") : it.Rule.Folder)) : it.Action.Kind is ActionKind.Copy or ActionKind.Delete ? Loc.T("自動") : it.Question!.Value.Label();
            ItemRows.Add(new ItemRow(dir, key, it.Path, it.Why, tag, it));
        }
    }

    // ---------------------------------------------------------------- そろえる

    /// <summary>まだ答えていない聞くこと（ルールで決まったものは入れない）</summary>
    public List<PlanItem> AsksToAnswer => Plan?.Asks.ToList() ?? [];

    public Runner? MakeRunner()
    {
        if (Pair is not { } pair || Plan is not { } plan) return null;
        return new Runner(pair, plan, Store.State(pair.Name), Answers, Store);
    }

    /// <summary>「今後もこうする」でルールにして、残りの同じ場面にも当てる（選べない答えになるものには当てない）</summary>
    public void MakeRule(PlanItem item, string key, string folder)
    {
        if (Pair is not { } pair || Plan is not { } plan || item.Question is not { } q) return;
        try
        {
            var r = Store.AddRule(pair, item, key, folder);
            foreach (var it in plan.Items)
            {
                if (it.Path == item.Path || it.Rule != null || Answers.ContainsKey(it.Path)) continue;
                if (Soroe.Core.Rules.Match([r], it.Path, q) == null || it.Question != q) continue;
                if (!pair.Answers(q, it.On).Any(a => a.Key == r.A)) continue;
                it.Rule = r;
            }
            Rules = Store.RulesOf(pair.Name);
            LoadLog(pair);
        }
        catch (Exception e)
        {
            RunErrorMessage = Loc.F("ルールを保存できませんでした: {0}", e.Message);
        }
    }

    /// <summary>そろえる（裏で）。終わったら一覧を作り直す</summary>
    public async Task<(RunSummary? Sum, double Seconds)> Run()
    {
        if (Pair is not { } pair || Plan is not { } plan) return (null, 0);
        var store = Store;
        var answers = new Dictionary<string, string>(Answers);
        Running = true;
        RunProgress = null;
        Stopping = false;
        var flag = new StopFlag();
        stopFlag = flag;
        NotifyAll();
        var started = DateTime.Now;
        var gate = new Throttle(0.1);
        RunSummary? sum = null;
        try
        {
            sum = await Task.Run(() =>
            {
                var r = new Runner(pair, plan, store.State(pair.Name), answers, store)
                {
                    StopFlag = flag,
                    Progress = p =>
                    {
                        if (!gate.Pass(p.Done == p.Total || (p.Step.Length == 0 && p.FileSize == 0))) return;
                        ui.BeginInvoke(() => { if (Running) { RunProgress = p; NotifyProgress(); } });
                    },
                };
                return r.Run();
            });
        }
        catch (PlanStop s) { RunErrorMessage = s.Message; }
        catch (Exception e) { RunErrorMessage = Loc.F("そろえられませんでした: {0}", e.Message); }
        Running = false;
        RunProgress = null;
        Stopping = false;
        var seconds = (DateTime.Now - started).TotalSeconds;
        var err = RunErrorMessage;
        // ホームの「前回そろえた」と結果も新しく
        if (Rows.FirstOrDefault(r => r.Name == pair.Name) is { } done)
        {
            done.SyncedAt = Store.State(pair.Name).SyncedAt;
            done.LastResult = Store.Log(pair.Name, 400).FirstOrDefault(l => l.What.StartsWith("同期が終わった")) is { } last ? last.Detail : null;
            done.Refresh();
        }
        Check();
        RunErrorMessage = err;
        NotifyAll();
        return (sum, seconds);
    }

    public void CancelRun(RunReview rv, string reason)
    {
        if (Pair is not { } pair) return;
        Store.AppendLog(pair.Name, "中止", "", rv.IsMass ? Loc.F("消す・上書きが {0} 件で多いので止めた", rv.Risky) : reason);
        LoadLog(pair);
    }

    // ---------------------------------------------------------------- 組を作る・変える・外す

    public string? CreatePair(Soroe.Core.Pair p)
    {
        try { Store.AddPair(p); }
        catch (Exception e) { return Loc.F("組を作れませんでした: {0}", e.Message); }
        Selected = p.Name;
        Reload();
        return null;
    }

    public string? UpdatePair(string oldName, Soroe.Core.Pair p)
    {
        try { Store.UpdatePair(oldName, p); }
        catch (Exception e) { return Loc.F("組の設定を変えられませんでした: {0}", e.Message); }
        if (Selected == oldName) Selected = p.Name;
        // 名前を変えたら、並び順の名前も付け替える
        if (oldName != p.Name && Look.Settings.PairOrder is { } order && order.IndexOf(oldName) is var i && i >= 0)
        {
            order[i] = p.Name;
            Look.Settings.Save();
        }
        lastCounts.Remove(oldName);
        Reload();
        return null;
    }

    public void RemovePair(string name)
    {
        Store.RemovePair(name);
        if (Selected == name) Selected = null;
        Reload();
    }

    public void RemoveRule(Rule r)
    {
        if (Pair is not { } pair) return;
        Store.RemoveRule(pair, r);
        Check();
    }

    // ---------------------------------------------------------------- 画面に出す言葉

    public bool HasPair => Pair != null;
    /// <summary>組が 1 つも無い（初めての画面）</summary>
    public bool NoPair => Rows.Count == 0;
    /// <summary>組はあるが、選んでいない（ホーム：全部の組の様子）</summary>
    public bool ShowHome => Pair == null && Rows.Count > 0;
    public string Title => Pair?.Name ?? "";
    public string KindLabel => Pair?.Kind.Label() ?? "";
    public string SyncedText => SyncedAt is { } s ? Loc.F("前回そろえた：{0}", s.Replace('T', ' ')) : "";
    public string RulesText => Loc.F("ルール {0}", Rules.Count);

    public string LeftLabel => Pair?.Label(SideId.Left) ?? "";
    public string RightLabel => Pair?.Label(SideId.Right) ?? "";
    public string LeftPath => Pair is { } p ? Short(p.Left) : "";
    public string RightPath => Pair is { } p ? Short(p.Right) : "";
    public string LeftFull => Pair?.Left ?? "";
    public string RightFull => Pair?.Right ?? "";
    public string LeftIcon => Pair is { } p ? SideIcon(p, SideId.Left) : "";
    public string RightIcon => Pair is { } p ? SideIcon(p, SideId.Right) : "";
    public string LeftCount => Plan?.Counts.GetValueOrDefault(SideId.Left) is { } n && Plan != null ? Loc.F("{0:N0} 個", n) : "—";
    public string RightCount => Plan?.Counts.GetValueOrDefault(SideId.Right) is { } n && Plan != null ? Loc.F("{0:N0} 個", n) : "—";
    public string LeftNote => Pair is { } p && !p.CanDelete(SideId.Left) ? Loc.T("ここでは消さない") : "";
    public string RightNote => Pair is { } p && !p.CanDelete(SideId.Right) ? Loc.T("ここでは消さない") : "";
    public string FlowRight => $"{Copies(SideId.Right)} →";
    public string FlowLeft => $"← {Copies(SideId.Left)}";

    int Copies(SideId to) => (Plan?.Copies.Count(i => i.Action.From == to.Other()) ?? 0) + (Plan?.Deletes.Count(i => i.Action.On == to) ?? 0);

    public static string Short(string path)
    {
        var home = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
        return path.StartsWith(home, StringComparison.OrdinalIgnoreCase) ? "~" + path[home.Length..] : path;
    }

    /// <summary>側のアイコン：外付け・ネットワーク・名前が NAS やサーバーならドライブ、ほかはパソコン</summary>
    public static string SideIcon(Soroe.Core.Pair p, SideId side)
    {
        var name = p.Label(side).ToLowerInvariant();
        var remote = Paths.IsNetworkPath(p.PathOf(side)) || name.Contains("nas") || name.Contains(Loc.T("サーバー"));
        return remote ? "" : "";
    }

    public bool ShowStop => StopMessage != null && !Checking;
    public bool ShowPlan => Plan != null && !Checking;
    public bool ShowRunError => RunErrorMessage != null && !Checking;
    public bool IsFirst => Plan?.IsFirst == true;
    public string CopiesText => Loc.F("自動でやること {0}", (Plan?.Copies.Count() ?? 0) + (Plan?.Deletes.Count() ?? 0));
    public string ByRuleText => Loc.F("ルールで自動 {0}", Plan?.ByRule.Count() ?? 0);
    public string AsksText => Loc.F("聞くこと {0}", Plan?.Asks.Count() ?? 0);
    public string QuietText => Loc.F("記録だけ {0}", Plan?.Quiet.Count() ?? 0);
    public bool ShowSynced => ShowPlan && ItemRows.Count == 0;
    public bool ShowItems => ShowPlan && ItemRows.Count > 0;

    public bool ShowUnreadable => ShowPlan && Plan!.Unreadable.Count > 0;
    public string UnreadableTitle
    {
        get
        {
            if (Plan is not { } plan || Pair is not { } pair) return "";
            var places = plan.Unreadable.OrderBy(x => x.Key).SelectMany(kv => kv.Value.Select(d => Loc.F("{0} の {1}", pair.Label(kv.Key), (d.Length == 0 ? Loc.T("いちばん上") : d)))).ToList();
            return Loc.T("読めなかったフォルダーがあります：") + string.Join("、", places.Take(3)) + (places.Count > 3 ? Loc.F(" ほか {0} か所", places.Count - 3) : "");
        }
    }
    public string UnreadableBody => Loc.F("その中のファイル（{0} 個）は、あるのか無いのか分からないので、今回は何もしていません。権限や NAS のつながりを確かめて、見なおしてください。", Plan?.Skipped ?? 0);

    public bool ShowCaseClash => ShowPlan && Plan!.CaseClash.Count > 0;
    public string CaseClashTitle => Loc.F("大文字・小文字だけが違う名前があります（{0} 組）", Plan?.CaseClash.Count ?? 0);
    public string CaseClashBody => string.Join("\n", (Plan?.CaseClash ?? []).Take(3).Select(x => string.Join(Loc.T(" と "), x)))
        + Loc.T("\nWindows・Mac・NAS では同じ名前として扱われるので、どちらがどちらか決められません。今回は何もしていません。どちらかの名前をそろえてから、見なおしてください。");

    public bool CanSync => Plan is { } p && !Running && !Checking && StopMessage == null && p.Items.Count > 0;
    public bool CanCheck => !Running && !Checking && Pair != null;
    public bool ShowStopButton => Running || Checking;
    public bool CanPressStop => !Stopping;
    public bool CanEdit => !Running && Pair != null;
    public string AskNote => !Running && Plan is { } p && p.Asks.Any() ? Loc.F("聞くことが {0} 件あります。「そろえる」で 1 件ずつ聞きます", p.Asks.Count()) : "";

    // 見なおしの進み具合
    public bool ShowChecking => Checking;
    public string CheckTitle => Progress is PlanProgress.Comparing ? Loc.T("見なおしています（2 / 2）") : Loc.T("見なおしています（1 / 2）");
    public string CheckElapsed
    {
        get
        {
            var s = (int)(DateTime.Now - checkStarted).TotalSeconds;
            return (s < 60 ? Loc.F("{0} 秒", s) : Loc.F("{0} 分 {1} 秒", s / 60, s % 60)) + Loc.T("・ファイルには触りません") + (Stopping ? Loc.T("（止めています…）") : "");
        }
    }
    public bool IsComparing => Progress is PlanProgress.Comparing;
    public bool IsScanning => !IsComparing;
    Dictionary<SideId, int>? Estimate => Selected != null ? lastCounts.GetValueOrDefault(Selected) : null;
    (int N, bool Done) Scan(SideId side) => Progress is PlanProgress.Scanning s
        ? (side == SideId.Left ? (s.Left, s.LeftDone) : (s.Right, s.RightDone)) : (0, false);
    public string ScanLeftLabel => Loc.F("{0} のファイルを数えています", LeftLabel);
    public string ScanRightLabel => Loc.F("{0} のファイルを数えています", RightLabel);
    public string ScanLeftDetail => Scan(SideId.Left) is var (n, d) ? Loc.F("{0:N0} 個", n) + (d ? " ✓" : "") : "";
    public string ScanRightDetail => Scan(SideId.Right) is var (n, d) ? Loc.F("{0:N0} 個", n) + (d ? " ✓" : "") : "";
    double? ScanValue(SideId side)
    {
        var (n, d) = Scan(side);
        if (d) return 100;
        var est = Estimate?.GetValueOrDefault(side) ?? 0;
        return est > 0 ? Math.Min(n * 100.0 / est, 99) : null;
    }
    public double ScanLeftValue => ScanValue(SideId.Left) ?? 0;
    public double ScanRightValue => ScanValue(SideId.Right) ?? 0;
    public bool ScanLeftUnknown => ScanValue(SideId.Left) == null;
    public bool ScanRightUnknown => ScanValue(SideId.Right) == null;
    public string CompareDetail => Progress is PlanProgress.Comparing c ? Loc.F("{0:N0} / {1:N0} 個", c.Done, c.Total) : "";
    public double CompareValue => Progress is PlanProgress.Comparing c && c.Total > 0 ? c.Done * 100.0 / c.Total : 0;
    public string CompareFile => Progress is PlanProgress.Comparing c ? Paths.Name(c.Path) : "";

    // そろえる進み具合
    public bool ShowRunProgress => Running;
    public string RunTitle => Stopping ? Loc.T("止めています（今のファイルを終えたところで）…") : Loc.T("そろえています");
    public string RunCount => RunProgress is { Total: > 0 } p ? Loc.F("{0:N0} / {1:N0} 件", p.Done, p.Total) : "";
    public double RunValue => RunProgress is { Total: > 0 } p ? p.Done * 100.0 / p.Total : 0;
    public string RunFile => RunProgress is { } p ? Paths.Name(p.Path) : "";
    public bool ShowFileProgress => RunProgress is { FileSize: >= 50L << 20 };
    public double FileValue => RunProgress is { FileSize: > 0 } p ? p.FileDone * 100.0 / p.FileSize : 0;
    public string FileText => RunProgress is { } p ? $"{p.Step} {ByteSize.Text(p.FileDone)} / {ByteSize.Text(p.FileSize)}" : "";

    public string NoPairText => LoadError ?? Loc.T("そろえたい 2 か所（この PC と NAS など）を選んで、組を作ります");

    public void NotifyAll()
    {
        Notify(null);
        foreach (var r in Rows) r.Refresh();
    }

    void NotifyProgress()
    {
        foreach (var n in new[] { nameof(CheckTitle), nameof(IsComparing), nameof(IsScanning), nameof(ScanLeftDetail), nameof(ScanRightDetail),
                     nameof(ScanLeftValue), nameof(ScanRightValue), nameof(ScanLeftUnknown), nameof(ScanRightUnknown), nameof(CompareDetail),
                     nameof(CompareValue), nameof(CompareFile), nameof(RunCount), nameof(RunValue), nameof(RunFile), nameof(ShowFileProgress),
                     nameof(FileValue), nameof(FileText), nameof(RunTitle) })
            Notify(n);
    }
}

/// <summary>知らせを間引く（裏のスレッドから呼ぶ）</summary>
sealed class Throttle(double seconds)
{
    readonly object gate = new();
    DateTime last = DateTime.MinValue;

    public bool Pass(bool final = false)
    {
        lock (gate)
        {
            if (!final && (DateTime.UtcNow - last).TotalSeconds < seconds) return false;
            last = DateTime.UtcNow;
            return true;
        }
    }
}
