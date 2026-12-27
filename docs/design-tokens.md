# Design tokens

The values live in `App/Design/Metrics.swift`. "UniBar" marks our own choice; these are not Apple's measurements. Apple's macOS 27 Figma kit needs a sign-in and was not opened.

| Token | Small | Medium | Large | From |
|---|---|---|---|---|
| Bar height | 36 | 44 | 56 | UniBar |
| App icon, also beside names, folders, Trash | 18 | 24 | 32 | macOS 27 |
| Menu bar icon | 16 | 18 | 24 | macOS 27 |
| Corner radius | standard: 0 | 0 | 0 | UniBar, a floating bar is adjustable from square to round |
| Gap between sections, no lines | 8 | 10 | 14 | UniBar |
| Gap between open, closed and recent apps, no lines | 12 | 12 | 12 | UniBar |
| Shape behind an app: height, corner, space beside it | 28, 8, 2 | 34, 10, 3 | 44, 12, 4 | UniBar |
| Shape behind text and small icons: height, corner | 24, 7 | 28, 9 | 36, 11 | UniBar |
| Desktops: dot, the one in use | 5, 13 wide | 6, 16 wide | 7, 19 wide | UniBar |
| Desktops: icons of their apps, at most three | 16 | 16 | 18 | macOS 27 |
| Kept menu command: shape at rest, widest | text color 5.5 %, 150 | same | same | UniBar |
| Window button with title, wide | 150 | 180 | 210 | UniBar |
| Window button with title, short | 96 | 110 | 130 | UniBar |
| Position | standard: edge to edge | same | same | UniBar. A floating bar starts with 8 at the sides and 6 below, adjustable |
| Menu text | `NSFont.menuBarFont` | same | same | macOS |
| Text and accent colors | system colors | same | same | macOS |
| Glass | `NSGlassEffectView`: frosted, clear or none. It follows the glass strength of macOS (`NSGlassTintAmount`) | same | same | macOS |
| Background, 3D effect, color | standard: 0 %, 0 %, none | same | same | UniBar, adjustable |
| Symbols between small icons, medium weight | 12 | 14 | 16 | UniBar |
| Symbols between apps, medium weight | 11 | 14 | 19 | UniBar |
| Badge: text, height | 9, 13 | 10, 15 | 12, 18 | UniBar |
| Popover: corner, distance, inner corner | 20, 10, 10 | same | same | UniBar |
| Row, tall row, symbol column | 32, 34, 24 | same | same | UniBar |
| Popover widths | 260, 300, 440 | same | same | UniBar |
| Chosen row, row under the pointer | light: black 10 %, 5.5 %; dark: white 20 %, 8 % | same | same | UniBar |
| Mark of an open app without a name | gray dot, 4 | same | same | UniBar |

**One quiet sheet.** The bar is one even sheet: no painted shine, no lines between groups, no colored marks. Space separates the groups. Color only means something: a switch that is on, unread, needs you, today, the keyboard focus. The app in front has a semibold name on a white shape; other names and the date have 72 % of the text color, minimized apps 45 %.

States (`BarStyle.shade`, painted by `ItemPaint` for the bar and the lens): under the pointer black 5.5 % or white 8 % in dark mode, in front white 62 % or 14 %, open and pressed black 10 % or white 20 %. On a bar that hides the wallpaper, the app in front is black 8 %, because white on white would not show. A pressed button shrinks to 92 %. The keyboard focus is a 2-point ring in the accent color. Popovers have a corner radius of 20 and open 8 points above the bar, like menus. If their content grows, they grow upwards.

**Desktops.** Each one shows the icons of its apps. The one in use has the shape of an open button; the others have 60 % and get full color under the pointer. A desktop without windows is a dot. When space is short, all are dots, and then only the number of the current one is left. Icons keep their places, whatever is used last.

**What an app has to say** stands at the upper left corner of its icon: an orange "!" when it asks, an accent-colored check when its progress ran to the end, a bell when progress stopped early or a watched window changed. macOS tells this for a whole app, so only the first of its windows shows it.

**Menu bar icons** are cut out of macOS's own hidden top bar (`IconCamera`). A symbol in one color takes the text color of the bar, a colored one stays as it is, and an icon that cannot be cut out shows the app's own icon. A picture is taken when an icon comes, goes or was clicked, and otherwise every 30 seconds. It needs Screen Recording, and macOS shows its purple dot for that moment. An icon with a live text shows only the text. This can be turned off under Menu Bar, Fine-tuning.

"Increase contrast" adds a 1-point border to the bar, to popovers, and to the shape of the app in front and of the chosen row. Popovers and an edge-to-edge bar have no painted rim, because glass draws its own. With "Reduce motion", popovers fade in 0.08 seconds and movements inside the bar take 0.24 instead of 0.34 seconds, without a bounce.

Dock hover: only apps that are not open, folders and the Trash react. Open apps keep their look and size, and still show their name and previews. Next to buttons with names, closed apps are lifted instead of growing. Otherwise the icon under the pointer grows to between 1.15 and 2 times its size (standard 1.53), and icons grow up to 2.7 buttons away from the pointer. Strength, movement, delay and what shows above the icon are settings. macOS handles "Reduce transparency" for the glass.

**Icons.** macOS 27 has app icons at 16, 18, 24, 32, 128, 256, 512 and 1024 points, each also for Retina displays. UniBar uses only these sizes, and `IconView` is the only way it draws an icon: made for exactly the pixels it covers (`IconRule`, `App/Design/IconView.swift`). An app whose small versions show something else than its large icon gets the large one, made smaller. In a check of 115 apps these were noise in one and an old logo in another.
