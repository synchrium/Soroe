# Soroe

**A two-folder sync app that never deletes behind your back, and tells you what it did. For Mac and Windows.**

[日本語](README.ja.md)

> **v0.1 beta.** I use it on my own Mac and at work, and keep improving it. It's a tool you trust with your data, so **please start with a small folder, with "OK to delete" turned off on both sides**. If something goes wrong or a message is confusing, please tell me in [Issues](https://github.com/synchrium/Soroe/issues).

A work folder on your Mac and a NAS. A local copy and a shared server at work. You want **the two to match**, but you lose track of which side you changed, so you end up checking each file by hand and copying it over.
Soroe is a sync app for exactly that. **It always asks before deleting, lets you look inside both versions when both sides changed, and tells you what it did, line by line, even when everything goes well.**

<p align="center"><img src="docs/images/main-en.png" width="820" alt="Soroe: a list of pairs on the left, the two places (Mac and NAS) with a list of what will happen in the middle, and a message area at the bottom showing what was done"></p>

The name **Soroe** comes from the Japanese *soroe* (揃え), "putting things in line". It's a tool that gets two places to line up exactly.

## Features

- **Never deletes on its own** — anything that disappeared on one side is asked about, even if it's just one file (only places where you've said "always do this" are not asked again)
- **When both sides changed, you choose** — "the Mac version", "the NAS version", "the newer one", or "keep both". You can **open each version and look inside** first
- **Rules that grow** — add **`!`** after your answer and Soroe asks "Which folder should this rule apply to?" and remembers it. You never have to open a settings screen: just answer in the moment, and each folder grows its own character (this one: newest wins; that one: copy to the other side too)
- **Says what it did, every time** — for example "Copied  Estimate.xlsx  PC → NAS, previous version kept in `_Soroe_古い版`", line by line, even on success. Look back at it any time in **History** (⌘Y)
- **Keeps the old version** — before overwriting or deleting, the previous version is moved to `_Soroe_古い版/<date>/` on that side, or to your own PC
- **Records stay on your PC** — Soroe never leaves hidden files on the other side (NAS or server)
- **What to leave out is visible from the start** — things like `~$*` and `*.tmp` can be listed when you create a pair
- **Apps to close first** — list apps that keep rewriting their files while they run (an email app, for example), and Soroe warns you if one is open
- Mac and Windows keep records in the same format, so the same pair works on both
- Japanese and English, light and dark, text size, accent color

<p align="center"><img src="docs/images/conflict-en.png" width="820" alt="The card shown when both sides changed: the date and size of each version, buttons for the answer, and the folder steps that appear when you choose "Always do this""></p>

## Four kinds of pairs

| Kind | Good for | What it does |
| --- | --- | --- |
| **Two-way** | Local ⇄ NAS | A change on one side goes to the other. If both changed, it asks. If something disappeared, it asks |
| **Favorites** | Keeping only part of a NAS on your Mac | Things only the source (NAS) has aren't pushed to you. Removing something on the Favorites side never removes it from the source |
| **Add only** | Local → NAS backups | New things are added. Nothing is deleted. Overwrites are asked about |
| **Mirror** | Source → copy (for example, an email folder → OneDrive) | **Never changes the source**; makes the other side match it. What only the other side has is deleted (without asking) |

## What it promises

- **The other side can't be found, a drive is unmounted, or a side was not empty last time but is now** → it does nothing and tells you (it won't read that as "everything was deleted")
- **A Mirror stops if its source is empty**, so a wrongly chosen folder can't wipe out the other side

<p align="center"><img src="docs/images/stop-en.png" width="820" alt="When a Mirror's source is empty: a message says Soroe stopped because going on would delete everything, nothing was done, and the Sync button can't be pressed"></p>

- **It stops when many files would be deleted or overwritten**, and waits for you to confirm
- **It doesn't touch a file that changed after it looked.** If the source is rewritten while copying, it stops (it won't copy a half-written file)
- **A Mirror's source is never written to or deleted from**, whatever answer or rule you give
- **Network places (a company server, a NAS) are "never delete" from the start.** At work, set the old versions' place to "this PC": it uses no server space and other people can't see it
- **After copying, it verifies the contents (SHA-256)**, and doesn't trust dates alone (SMB can shift them)
- **It doesn't look just because you opened it.** Some days a drive isn't connected, so it looks only when you press "Check all" or choose a pair
- **It always keeps a log** of when, what, and where to

<p align="center"><img src="docs/images/done-en.png" width="820" alt="The "In sync" screen: the Mac and NAS cards come together, with the number of copies, kept-both and deletions, and where the old versions were kept"></p>

## What it can't do

- **It doesn't watch folders in real time.** It syncs when you press the button (or "Check all")
- **It isn't a full backup program.** It doesn't do daily generations or encryption, for example. It keeps old versions, but it isn't meant to be your whole backup plan
- **Close open files first.** If an app keeps rewriting a folder while it runs, close the app before syncing (the "apps to close" list helps)
- Pairs of three or more places, and direct cloud integration, aren't there yet

## What is sent

Soroe never sends what's inside your folders anywhere. **The only network use is checking for a new version**: once a day it looks at GitHub Releases and tells you if a new version is out (it only tells you; it never replaces itself).

## Requirements

- **Mac**: macOS 14 Sonoma or later (Apple silicon or Intel)
- **Windows**: Windows 10 or 11 (x64 or arm64). A single exe that runs without installing .NET

## Install

Download the one you need from the top (latest) entry on the [Releases page](https://github.com/synchrium/Soroe/releases).

### Mac

1. Download `Soroe-x.y.zip`, double-click it to get `Soroe.app`, and **drag it to the Applications folder in Finder**.
2. Soroe is free and isn't notarized by Apple (which requires a paid program), so macOS asks you to confirm the first time you open it.
   1. Double-click Soroe in the Applications folder. If you see **"Soroe" Not Opened**, click **Done**. (Don't click Move to Trash.)
   2. Open **System Settings → Privacy & Security** and scroll down to **Security**.
   3. Next to **"Soroe" was blocked to protect your Mac.**, click **Open Anyway** and enter your Mac's password.

After that, it opens normally.

### Windows

1. Download `Soroe-x.y-windows-x64.zip` (`-arm64` for Arm PCs) and unzip it.
2. Double-click `Soroe.exe`. It isn't code-signed (a signing certificate costs money), so if **SmartScreen** appears, click **More info** → **Run anyway**.

To uninstall, delete the app and the settings folder (`~/Library/Application Support/Soroe` on Mac, `%LOCALAPPDATA%\Soroe` on Windows). Nothing inside the folders you synced is touched.

## Getting started

1. Click **+ New pair** at the lower left (⌘N) and choose **two** folders. You can name each side anything ("PC" and "NAS", for example).
2. Choose a **kind**. If unsure, pick Two-way. For a company server, leave the server side on "never delete".
3. Press **Check**. A list of **what will happen** and **what it needs to ask** appears (nothing is changed yet).
4. Answer what it asks, then press **Sync**.

## Build (for developers)

```sh
cd SoroeCore && swift test        # tests for the Mac core
cd Windows && dotnet test         # tests for the Windows core (also runs on a Mac)
```

The Mac app is `Soroe.xcodeproj` (SwiftUI); the Windows app is `Windows/Soroe` (WPF, .NET 10).

## License

[MIT License](LICENSE)

© 2026 synchrium
