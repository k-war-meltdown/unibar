# UniBar setup guide

UniBar needs an Apple Silicon Mac with macOS 27.

## Install

```bash
scripts/install.sh
```

This builds UniBar, puts it in /Applications and opens it. The first start shows three short pages.

## Permissions

| Permission | What it is for | When it is asked |
|---|---|---|
| System & App Protection Override | App menus, menu bar icons, windows and the pointer guard | First start |
| Screen Recording | Window previews, Now Playing and other Live Activities, and some app panels | First use |
| Location | Wi-Fi network names | When you open Wi-Fi |
| Bluetooth | Your devices | When you press "Show My Devices…" |
| Calendars | Your next events | When you press "Show My Events…" |
| Automation | Emptying the Trash (Finder), Dark Mode and Open at Login (System Events) | First use of each |
| Files & Folders | Folders in the bar, new downloads and screenshots | First use |
| Focus | Whether a Focus is on | When you ask for it |

For the first one: open System Settings, Privacy & Security, System & App Protection Override. Click +, choose UniBar, and allow it to control all apps.

## Hide the old bars

1. In System Settings, Menu Bar, set "Automatically hide and show the menu bar" to Always.
2. In UniBar Settings, General, set "Dock and macOS menu bar" to "Keep hidden".

Hold Option and touch the top edge to use the real top bar.

## Bring the Dock back

- Choose "Leave as they are", or quit UniBar.
- Press Control-Option-Command-B. This works even when UniBar is frozen.
- If nothing else works, run this in Terminal:

```bash
/Applications/UniBar.app/Contents/Helpers/UniBarRescue.app/Contents/MacOS/UniBarRescue --restore
```

To show the macOS menu bar all the time again, open System Settings, Menu Bar, and set "Automatically hide and show the menu bar" to Never.

## Shortcuts

| Keys | What they do |
|---|---|
| Control-Option-Command-Space | Launcher |
| Control-Option-Command-N | Go to what needs you |
| Control-Option-Command-U | Move the keyboard to the bar |
| Option-Tab | Window switcher |
| Control-Option and an arrow | Snap the window |
| Control-Option-Command-B | Emergency: quit UniBar and bring the Dock back |

## Remove

Open UniBar Settings, General, Remove UniBar. It restores the Dock, deletes UniBar's settings and quits. Then drag UniBar from Applications to the Trash.
