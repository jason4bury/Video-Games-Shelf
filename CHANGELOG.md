# Changelog

All notable changes to this project are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), with versions numbered
`<major>.<minor>` and a two-digit minor (v1.00, v1.01 ... v1.10) to match the release folder names.

## [Unreleased]

## [1.03] - 2026-12-27

### Changed
- **Help** has a new look, like Download Queue Board's: buttons along the top for each topic (Getting started, The shelf, Web page and More), a big title for the page, headings in the app's colour, and lists with bullets and numbers so the steps are easier to follow. The wording is the same, just grouped into pages.

## [1.02] - 2026-12-26

### Changed
- Tidied the code: the few places where the app deliberately lets a small problem pass (for example when Windows has no light/dark setting to read) now say why. Nothing you see changes.
- The same notes now also cover the little web server that serves the shelf to your phone or TV. Nothing you see changes.
- Easier-to-see scrollbars in the light look: the scrollbar handle is darker, so it stands out clearly against the page. The dark look is unchanged.

## [1.01] - 2026-12-25

### Changed
- **Help** now names every button: Add ticked consoles, Add from list, Add your own, Got it: move to the shelf, Import from CSV and Copy my shelf to a folder.

## [1.00] - 2026-12-18
First release.

### Added
- A shelf of game covers with a tab for each console and an All tab. Pick your consoles from a list of 27 the first time (or type your own); Consoles adds, renames, reorders and removes them.
- Add game and Edit: title, console, format, status, date bought, price paid, where bought, condition, hours played, a one-to-five star rating, edition and notes, with a Clear button by every box and Save and add another.
- Covers from a picture file, drag and drop (File Explorer or a web browser) or Paste, copied into the app's own folder; a gold cover with the title for games without one.
- Search with Clear, sort by title, console, date bought, rating or status, and show one status, lent-out games or one format.
- A details pane with Edit, Lend... and Delete (asked first in the app's own box).
- Wish list with console, most you'd pay and notes; Got it moves a game onto the shelf.
- Lent to: who has a game and since when, shown on its tile, and Got it back.
- Status bar with games, consoles, the wish list and total spent.
- CSV export (whole shelf, one console's tab or the wish list) and import with column matching, a preview and duplicates skipped.
- Web page: a read-only page of the shelf for phones, tablets and TVs on the home network (console tabs, search, covers, details, wish list; light or dark to match the device; prices only if ticked). Web page button turns it on and off and shows the address with Copy and Open; port and "on at start" in Settings; shows only real home-network addresses (not VirtualBox, VMware, Hyper-V or WSL ones), says whether the last visit was this PC or another device, gives plain-words hints if a device can't open the page, and has a button to let it through the Windows firewall.
- Save as web page...: the same page as one file with the covers inside.
- Saves as you go, backups of the last five starts, and a damaged shelf file moved aside instead of lost.
- Coin gold look, light, dark or the same as Windows, slim scroll bars, keyboard keys, Help and About; the window's size and place, tab, sort and filters are remembered.
