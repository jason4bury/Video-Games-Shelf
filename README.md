<p align="center">
  <img src="assets/Video-Games-Shelf.png" alt="Video Games Shelf icon" width="128">
</p>

# Video Games Shelf

Keep track of the video games you own, the ones you want and who has borrowed them.

![Version](https://img.shields.io/badge/version-v1.03-blue) ![Platform](https://img.shields.io/badge/platform-Windows-0078D6) ![PowerShell](https://img.shields.io/badge/PowerShell-5.1-5391FE) ![Licence](https://img.shields.io/badge/licence-MIT-green) ![Last commit](https://img.shields.io/github/last-commit/jason4bury/Video-Games-Shelf)

## ✨ Features

Video Games Shelf is a PowerShell/WPF app for Windows. It shows the games you own as a shelf of covers, with a tab for each of your consoles, keeps a wish list of games you want, and can put a read-only page of your shelf on your home network for phones, tablets and smart TVs. Everything stays on your PC: no accounts, no keys, nothing sent anywhere.

- **A tab for each console**: tick the ones you have the first time (PS5, Switch, Mega Drive, PC and 23 more), or type one that isn't on the list. **Consoles** adds more later, renames them, moves them along the tab row and removes them (a console with games on it can't be removed, so nothing is lost by accident). **All** shows every game.
- **Every game's details**: title, console, format (Disc, Digital, Cartridge, Download code), how far you've got (Not started, Playing, Finished, 100% / Platinum, Gave up), date bought, price paid (£), where you bought it, condition, hours played, a rating of one to five stars, edition and notes. Every box has a Clear button, and **Save and add another** keeps the form open for the next game.
- **Covers**: browse for a picture, drag one in from File Explorer or a web browser, or copy one and click **Paste**. The picture is copied (made smaller if it's big) into the app's own folder. Games without a cover get a gold one with their title on it.
- **Find, sort and show**: a search box with a Clear button; sort by title (Orbit Golf 2 comes before Orbit Golf 10), console, date bought, rating or status; show only one status (or lent out) or one format.
- **Details on the right** for the game you pick, with **Edit**, **Lend...** and **Delete** (it asks first, in the app's own box).
- **Wish list**: the games you want, with a console, the most you'd pay and notes. **Got it** opens the Add game form already filled in and moves the game onto your shelf.
- **Lent to**: note who borrowed a game and when; the tile says **Lent to Sam** until you click **Got it back**.
- **The status bar** says how many games on how many consoles, how many on the wish list and how much you've spent.
- **Export and import CSV**: the whole shelf, the wish list or just the tab you're on. Import matches the columns by name (it understands lots of other names for them), shows what it will do first and skips games already on the shelf.
- **A web page of your shelf**: click **Web page** and other devices on your home network can open your shelf in their web browser at an address like `http://192.168.1.20:8190`. Console tabs, search, covers, tap a game for its details, and the wish list; it follows the device's light or dark look, keeps itself up to date while the app is open and works on phones, tablets and TVs. It is read-only and only answers devices on your home network. Prices stay off it unless you tick **Show prices on the web page**. It shows only this PC's real home-network address (not the ones VirtualBox, VMware, Hyper-V or WSL add), tells you when a phone, tablet or TV has opened the page, gives plain-words hints if one can't, and can let it through the Windows firewall with one click.
- **Save as web page...** saves the same page as one file, with the covers inside it, to keep or send to someone.
- **Safe with your data**: it saves as you go, keeps a backup of the five most recent starts, and moves a damaged file aside instead of losing it.
- **Light, dark or the same as Windows**, slim scroll bars, keyboard keys (Ctrl+N adds a game, Ctrl+F finds one, Delete, F1 for Help), Help and About. It remembers the window's size and place, the tab, the sort and the filters.

## 🖼️ Screenshots

![Video Games Shelf showing a shelf of game covers and the details of one game](docs/screenshots/main-window.png)

![The dark look](docs/screenshots/main-window-dark.png)

![Adding a game](docs/screenshots/add-game.png)

![The web page of the shelf in a web browser](docs/screenshots/web-page.png)

*The games, covers and names in the screenshots are made up.*

## 📋 Requirements

- Windows 10 or 11.
- Windows PowerShell 5.1 (built into Windows) with .NET Framework 4.7.2 or later.
- For the web page: the other devices need to be on the same home network as the PC, and the app needs to be open.

## 📦 Installation

1. Download `Video-Games-Shelf-v1.03.zip` from the [latest release](../../releases/latest) and unzip it wherever you like to keep it.
2. Double-click **Video Games Shelf.cmd** in the unzipped folder. It makes a **Video Games Shelf** shortcut there and in the Start menu, and starts the tool. From then on, use the shortcut, the Start menu or a pinned taskbar button.

Nothing is installed and no Windows settings are changed (the firewall is only changed if you click **Let devices through the Windows firewall**, and Windows asks you first). The shortcut runs the script with PowerShell's execution policy bypassed for that run only.

**From the repo:** clone it and double-click **Start Video Games Shelf.cmd**.

### Why no exe

Home tools used to ship as PS2EXE exes, and antivirus programs (ESET among them) kept flagging those exes as generic trojans by mistake. A plain script and a shortcut give the same one-click start without the false alarms, and you can read exactly what runs.

### Build a release

Double-click **Build.cmd** in the repo folder. It reads `build.json`, checks every script for syntax errors and that `$script:AppVersion` matches the newest `CHANGELOG.md` entry, runs PSScriptAnalyzer if it's installed, copies the release files into `..\Builds\Video Games Shelf v<version>\`, zips that folder for the GitHub release, refreshes `..\Builds\Video Games Shelf.lnk` (what the Home Launcher starts) and scans the result with ESET's command-line scanner if it's installed.

`tools\Make-Icon.ps1` draws the icon in the app's colour, and `tools\Test-Start.ps1` is the start test, using made-up games in a test folder (see the notes at its top); neither is part of the release.

## 🚀 Usage

1. Start Video Games Shelf (the shortcut, the Start menu, or **Video Games Shelf.cmd**).
2. Click **Pick your consoles** and tick the consoles you have.
3. Click **Add game** (or press Ctrl+N), type the title, pick the console, add a cover if you like and click **Save**. Or click **Import** to bring in a list you keep in a spreadsheet (saved as CSV).
4. Click a game to see its details on the right. **Edit**, **Lend...** and **Delete** are there.
5. Open **Wish list** for the games you want; click **Got it** when you buy one.
6. Click **Web page** to put your shelf on your home network, then type the address it shows into the web browser on your phone, tablet or TV.

## ⚙️ Configuration

Everything is set in **Settings**: the look (Light, Dark or the same as Windows), the web page's port (8190 unless you pick another; it checks the port is free), whether the web page turns on when the app starts (off unless you tick it) and whether prices show on the web page. Settings stays open after Save. It also opens the data folder, copies your shelf (with covers and backups) to a folder you pick, and brings a copy back in.

A new install starts with an empty shelf and no consoles.

**Where your data lives:** your shelf, covers, backups and settings are in `%APPDATA%\Video Games Shelf\` (`shelf.json`, `settings.json`, the `Covers` and `Backups` folders). They stay on your PC and are never inside the repo or the `Builds\` folder, so rebuilding or updating can't touch them. Video Games Shelf doesn't use the internet; the web page only answers devices on your home network.

## 📝 Changelog

See [CHANGELOG.md](CHANGELOG.md).

## 📄 Licence

[MIT](LICENSE). Copyright (c) 2026 Jason Rhodes.

Game names and cover pictures belong to their makers: add covers of games you own, for your own shelf.

Created by Jason Rhodes, built with Claude (Anthropic).
