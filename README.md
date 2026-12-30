<div align="center">

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/logo-dark.png">
  <img src="docs/images/logo.png" width="128" alt="UniBar logo">
</picture>

# UniBar

**The menu bar and the Dock in one bar.**

![macOS 27](https://img.shields.io/badge/macOS-27-black)
![Apple Silicon](https://img.shields.io/badge/Apple%20Silicon-arm64-black)
![Swift 6.4.4](https://img.shields.io/badge/Swift-6.4.4-orange)
![License: all rights reserved](https://img.shields.io/badge/license-all%20rights%20reserved-lightgrey)

</div>

UniBar is a native Mac app that puts one bar at the bottom of your screen. It holds the menus of the app in front, your windows, desktops, menu bar icons, controls and the clock. It also has a launcher, a window switcher and window snapping. You can hide the Dock and the macOS menu bar, and the Dock comes back when you quit.

## Features

| | |
|:---:|:---:|
| <img src="docs/images/01-one-bar.jpg" alt="One bar with menus, apps, controls and clock"> | <img src="docs/images/02-app-menus.jpg" alt="Menus of the app in front, in the bar"> |
| <img src="docs/images/03-windows.jpg" alt="Window buttons with titles, app names or icons only"> | <img src="docs/images/04-continue.jpg" alt="Launcher with open windows, closed windows and new files"> |
| <img src="docs/images/05-since-you-left.jpg" alt="Launcher showing what happened during a break"> | <img src="docs/images/06-search.jpg" alt="One search for apps, windows, files and commands"> |
| <img src="docs/images/07-type-it.jpg" alt="Typing a line to arrange windows"> | <img src="docs/images/08-switcher.jpg" alt="Option-Tab window switcher"> |
| <img src="docs/images/09-previews.jpg" alt="Window previews above an app"> | <img src="docs/images/10-desktops.jpg" alt="Desktops with the icons of their apps"> |
| <img src="docs/images/11-controls.jpg" alt="Wi-Fi, Bluetooth, Focus, sound and brightness"> | <img src="docs/images/12-sound-and-devices.jpg" alt="Sound outputs and Bluetooth devices"> |
| <img src="docs/images/13-calendar.jpg" alt="Calendar with the next events"> | <img src="docs/images/14-menu-bar-icons.jpg" alt="Menu bar icons, with the rest behind one button"> |
| <img src="docs/images/15-folders.jpg" alt="Folder opened from the bar"> | <img src="docs/images/16-snap.jpg" alt="Snapping a window to a layout"> |
| <img src="docs/images/17-looks.jpg" alt="Bar sizes, light and dark, edge to edge and floating"> | <img src="docs/images/18-needs-you.jpg" alt="Marks for unread, progress, finished and needs you"> |
| <img src="docs/images/19-shortcuts.jpg" alt="Keyboard shortcuts"> | <img src="docs/images/20-dock-comes-back.jpg" alt="Choices for hiding the Dock and menu bar"> |

## Build it

You need an Apple Silicon Mac with macOS 27, Xcode 27.3 with Swift 6.4.4, [XcodeGen](https://github.com/yonaskolb/XcodeGen) and an Apple Development certificate (Xcode > Settings > Accounts; a free Apple Account works).

```bash
brew install xcodegen
git clone https://github.com/k-war-meltdown/unibar.git
cd unibar
echo "DEVELOPMENT_TEAM = YOUR_TEAM_ID" > Config/Local.xcconfig
scripts/install.sh
```

Replace `YOUR_TEAM_ID` with your own team ID. The script builds UniBar, puts it in `/Applications` and opens it.

On first start, UniBar asks for **System & App Protection Override** (formerly Accessibility), which it needs to read menus and windows. Other permissions are optional. See the [setup guide](docs/setup-guide.md) for permissions, shortcuts and how to remove it, and [compatibility](docs/compatibility.md) for known limits.

## Support

If you like UniBar, leave a ⭐. Found a bug? [Open an issue](https://github.com/k-war-meltdown/unibar/issues).

## License

© 2026 k-war-meltdown. All rights reserved. You may view the code and build UniBar for your own personal use. Anything else needs permission. See [LICENSE](LICENSE).
