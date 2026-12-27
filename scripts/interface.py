#!/usr/bin/env python3
"""Checks the words, menus and looks of UniBar in its source. Exit code 0 means that every check passes.
scripts/check.sh runs it. Usage: scripts/interface.py [project folder]"""
import pathlib
import re
import sys

root = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else pathlib.Path(__file__).resolve().parent.parent)
# App/Control is the gallery and the test report of debug builds. No user sees it.
files = {str(p.relative_to(root)): p.read_text() for p in sorted((root / "App").rglob("*.swift")) if "App/Control/" not in str(p)}
settings = {n: t for n, t in files.items() if n.startswith("App/Settings/") and "WelcomeView" not in n}
failed = 0

STRING = r'"((?:[^"\\\n]|\\.)*)"'
SHOWN = re.compile(r'(?:Text|Label|Button|Toggle|Picker|LabeledContent|ActionItem|NativeTile|PopoverRow|PopoverPage|Note|Section|Menu|Fold'
                   r'|help|confirm|tell|sectionHeader|slider|visibility|row|button|title|hint|accessibilityLabel)'
                   r'\s*\(\s*(?:[a-z]+:\s*)?' + STRING)


def line(text, at):
    return text.count("\n", 0, at) + 1


def words(name, text):
    """Every text a person can read, with its place. Texts put together with + count as one."""
    text = re.sub(r'"\s*\n?\s*\+\s*"', "", re.sub(r"(?m)^\s*//.*$", "", text))
    for m in SHOWN.finditer(text):
        yield line(text, m.start()), re.sub(r"\\\((?:[^()]|\([^()]*\))*\)", "…", m.group(1))
    for m in re.finditer(r'case [.\w, ]+: ' + STRING, text):
        yield line(text, m.start()), m.group(1)
    for m in re.finditer(r'"""(.*?)"""', text, re.S):
        if "tell application" not in m.group(1):
            yield line(text, m.start()), " ".join(m.group(1).replace("\\\n", " ").split())


def check(name, target, found, show=4):
    global failed
    if found:
        failed += 1
    print(f"{'FAIL' if found else 'ok  '}  {name}  ({target})" + (f": {len(found)} found" if found else ""))
    for item in found[:show]:
        print(f"        {item}")
    if len(found) > show:
        print(f"        and {len(found) - show} more")


# 1. Settings
pages = re.search(r"enum SettingsTab[^{]*\{\s*case ([^\n]+)", files["App/Settings/SettingsPages.swift"]).group(1).split(",")
check("Settings has few pages", "at most 6", [f"{len(pages)} pages: {', '.join(p.strip() for p in pages)}"] if len(pages) > 6 else [])

once = {"the emergency shortcut": "ShortcutRow(id: ShortcutCenter.emergencyID", "the rescue helper": "RescueStatus(state",
        "the Screen Recording button": "CGRequestScreenCaptureAccess()", "the note about tests": "TestedNote()"}
double = []
for thing, code in once.items():
    places = [f"{n.split('/')[-1]}:{line(t, m.start())}" for n, t in settings.items() for m in re.finditer(re.escape(code), t)]
    if len(places) > 1:
        double.append(f"{thing} is in {len(places)} places: {', '.join(places)}")
if "$settings.value.previews" in "".join(settings.values()) and "$settings.value.hoverShows" in "".join(settings.values()) \
        and "hoverShows == .previews, app.settings.value.previews" in files["App/Dock/WindowsSection.swift"]:
    double.append("previews on hover need two switches")
check("Every choice has one place", "none twice", double, 6)

long = [(len(w), f"{n.split('/')[-1]}:{at}  {len(w)} letters: {w[:70]}…") for n, t in files.items() if n.startswith("App/Settings/") for at, w in words(n, t) if len(w) > 90]
check("Texts in Settings and the first start are short", "at most 90 letters", [w for _, w in sorted(long, reverse=True)])

banned = r"\bold bars?\b|\btop (?:menu )?bar\b|\btray\b|\bthe arrow\b|\bthree dots\b|\bpills?\b|“more”|\bsmall icons\b|\bstandard (?:values|order|style|keys)\b|UniBar's own order"
hits = [f"{n.split('/')[-1]}:{at}  {w[:80]}" for n, t in files.items() for at, w in words(n, t) if re.search(banned, w, re.I)]
check("One name for each thing", "no old bars, top bar, tray, pills, three dots, small icons", hits)

# UniBar restores the Dock. Whether macOS hides its menu bar is the user's own setting, and UniBar never changes it.
wrong = [f"{n.split('/')[-1]}:{line(t, m.start())}  {m.group(0)[:80]}" for n, t in files.items() for m in re.finditer(r'"[^"\n]*\bmenu bar comes? back[^"\n]*"', t)]
check("Only the Dock is promised back", "no text says that the menu bar comes back", wrong)

# 2. Menus
acting = []
for n, t in files.items():
    for m in re.finditer(r"secondary: \{([^{}]*)\}", t):
        if "MenuPresenter.pop" not in m.group(1) and "BarMenu.open" not in m.group(1) and "WindowButtons.secondary" not in m.group(1) \
                and "ItemMenu" not in m.group(1) and "anchor in" not in m.group(1).split("\n")[0]:
            acting.append(f"{n.split('/')[-1]}:{line(t, m.start())} {m.group(1).split(' in ')[-1].strip()}")
check("A right click opens a menu and does nothing else", "every item", acting, 8)

small = {"a", "an", "the", "and", "or", "for", "in", "of", "on", "to", "with", "at", "by", "from", "as"}


def is_title(text):
    text = re.sub(r"\\\((?:[^()]|\([^()]*\))*\)", "X", text)          # names of apps and disks are what they are
    parts = [w for w in re.findall(r"[A-Za-z][A-Za-z'’-]*", text.replace("macOS", "MacOS").replace("“", "").replace("…", " "))]
    return all(w[0].isupper() or (w in small and 0 < i < len(parts) - 1) for i, w in enumerate(parts))


titles = []
for n, t in files.items():
    for m in list(re.finditer(r'(?:ActionItem\(|NSMenuItem\(title: |note\()' + STRING, t)) + list(re.finditer(r'case \.\w+: "((?:Left|Right|Top|Bottom|Middle|Fill|Center)[^"]*)"', t)):
        if not is_title(m.group(1)):
            titles.append(f"{n.split('/')[-1]}:{line(t, m.start())}  {m.group(1)}")
check("Menu titles are written as in macOS", "Title Case", titles)

unseen = [f"{n.split('/')[-1]}:{line(t, m.start())}  {m.group(0).strip()[:70]}" for n, t in files.items()
          for m in re.finditer(r"(?m)^.*\bitem\.image = .*$|^.*if let symbol \{ image = .*$", t)
          if "preferredImageVisibility" not in t[m.start():m.end() + 160]]
check("Pictures in menus can be seen", "macOS 27 hides them unless asked", unseen)

gray = [f"{n.split('/')[-1]}:{line(t, m.start())}  {m.group(1)}" for n, t in files.items() for m in re.finditer(r'ActionItem\(' + STRING + r", isEnabled: false\)", t) if not m.group(1).startswith("No ")]
check("No menu line that never works", "none", gray)

# 3. Looks
bar = ["App/Shell/BarView.swift", "App/TopBar/MenusSection.swift", "App/TopBar/TraySection.swift", "App/Controls/ControlButtons.swift",
       "App/Desktops/WorkspacesSection.swift", "App/Dock/DockExtras.swift"]
fixed = [f"{n.split('/')[-1]}:{line(files[n], m.start())}  size {m.group(1)}" for n in bar for m in re.finditer(r"\.system\(size: (\d+(?:\.\d+)?)[,)]", files[n])]
check("Symbols in the bar follow its size", "no fixed sizes", fixed)

stretched = [f"{n.split('/')[-1]}:{line(t, m.start())}  {m.group(0)[:80]}" for n, t in files.items() if n != "App/Design/IconView.swift"
             for m in re.finditer(r"Image\(nsImage: [^\n]*?\.resizable\(\)[^\n]*", t) if "renderingMode(.template)" not in m.group(0) and "aspectRatio" not in m.group(0)]
check("Every icon is drawn by IconView", "sharp at every size", stretched)

chosen = [f"{n.split('/')[-1]}:{line(t, m.start())}  accent color {m.group(1)}" for n, t in files.items() if not n.startswith("App/Design/")
          for m in re.finditer(r"Color\.accentColor\.opacity\((0\.[23]\d*)\)", t)]
check("A selected line looks the same everywhere", "one place in App/Design", chosen)

controls = re.sub(r"\.help\([^\n]*", "", files["App/Controls/ControlsPage.swift"])          # a tooltip is not in the way
crowded = [f"explains: {w[:75]}…" for _, w in words("", controls) if len(w) > 60]
if "MediaButtons(" in controls:
    crowded.append("has a home-made media control next to macOS's own Now Playing")
check("Controls is calm", "no explanations, nothing home-made", crowded)

sheet = bar + ["App/Dock/WindowsSection.swift", "App/Dock/DockLens.swift", "App/Shell/Anchor.swift", "App/Shell/PopoverPanel.swift", "App/Controls/ClockSection.swift"]
painted = [f"{n.split('/')[-1]}:{line(files[n], m.start())}  {m.group(0)}" for n in sheet
           for m in re.finditer(r"\bDivider\(\)|BarDivider|Gradient\w*\(|controlAccentColor", files[n])]
check("One quiet sheet", "no lines, no shine, no blue marks", painted)

print(f"\n{failed} of 14 checks fail." if failed else "\nALL INTERFACE CHECKS PASSED")
sys.exit(1 if failed else 0)
