# Compatibility

| macOS | Result |
|---|---|
| 27.3.1 | Built and tested here |
| 27.4 beta | Not tested |
| Two displays | Not tested |

UniBar needs an Apple Silicon Mac.

## Known limits

- An app can refuse to have its menu bar panel moved. The panel then opens at the top of the screen.
- While a menu bar panel opened from UniBar is open, the real menu bar is invisible, and macOS's app-control mark inside it too.
- Some apps ignore "hide the menu bar". While one is in front, UniBar makes the menu bar invisible. Hold Option at the top edge to show it. Control-F2 does not show it.
- macOS does not let apps move a window to another desktop.
- The Dock may still show in Mission Control.
