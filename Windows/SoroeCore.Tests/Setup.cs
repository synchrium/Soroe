//
//  Setup.cs
//  SoroeCore.Tests
//
//  Created by synchrium on 2026/11/21
//
//  Copyright (C) 2026  synchrium
//
//  テストは日本語の文で確かめる（この Mac の言語に左右されないように）。英語は EnglishTests で
//

using System.Runtime.CompilerServices;
using Soroe.Core;

// 言語は 1 つの決まり（Loc）なので、テストは順に流す
[assembly: Xunit.CollectionBehavior(DisableTestParallelization = true)]

namespace Soroe.Tests;

static class Setup
{
    [ModuleInitializer]
    internal static void Japanese() => Loc.Use("ja");
}
