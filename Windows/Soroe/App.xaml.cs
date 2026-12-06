//
//  App.xaml.cs
//  Soroe (Windows)
//
//  Created by synchrium on 2026/11/21
//
//  Copyright (C) 2026  synchrium
//

using System.Windows;
using Soroe.Core;
using Microsoft.Win32;

namespace Soroe;

public partial class App : Application
{
    /// <summary>落ちたときの記録（%LOCALAPPDATA%\Soroe\crash.log）</summary>
    static readonly string CrashLog = System.IO.Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Soroe", "crash.log");

    /// <summary>落ちたら、理由を画面に出してファイルにも残す（黙って消えないように）</summary>
    static void Report(Exception ex)
    {
        var text = $"{DateTime.Now:yyyy-MM-dd HH:mm:ss}\n{ex}\n\n";
        try
        {
            System.IO.Directory.CreateDirectory(System.IO.Path.GetDirectoryName(CrashLog)!);
            System.IO.File.AppendAllText(CrashLog, text);
        }
        catch { }
        MessageBox.Show(Loc.F("困ったことが起きたので止まりました。\n\n{0}: {1}\n\nくわしくは {2} にあります。", ex.GetType().Name, ex.Message, CrashLog),
            "Soroe", MessageBoxButton.OK, MessageBoxImage.Error);
    }

    protected override void OnExit(ExitEventArgs e)
    {
        OpenCopy.Cleanup();   // 開いた写し（閉じているものだけ消える。残りは次の起動で）
        base.OnExit(e);
    }

    protected override void OnStartup(StartupEventArgs e)
    {
        DispatcherUnhandledException += (_, a) => { Report(a.Exception); a.Handled = true; Shutdown(1); };
        AppDomain.CurrentDomain.UnhandledException += (_, a) => { if (a.ExceptionObject is Exception ex) Report(ex); };
        TaskScheduler.UnobservedTaskException += (_, a) => { Report(a.Exception); a.SetObserved(); };
        // 画面を作る前に言語を決める。12-02 から Windows の表示言語に合わせるだけ（設定から外した。前に選んだものも使わない。
        // 試すときは環境変数 SOROE_LANG=en / ja）
        Loc.Use("auto");
        base.OnStartup(e);
        OpenCopy.Cleanup();   // 前に開いた写しを片付ける
        Look.Apply();
        // Windows の外観（ライト / ダーク）が変わったら、色を入れ直す
        SystemEvents.UserPreferenceChanged += (_, a) =>
        {
            if (a.Category == UserPreferenceCategory.General) Dispatcher.Invoke(Look.Apply);
        };
        new MainWindow().Show();
    }
}
