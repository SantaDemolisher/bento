# Menu bar manager, clock and weather (ws/menubar)

## How macOS stores the menu bar (researched on macOS 27.2, this Mac)

| What | Where | Notes |
|---|---|---|
| Item order, macOS 27 | `com.apple.MenuBarAgent` → `TrailingItemPreferredPositions` | One dictionary for every item. Keys `status:<bundle id or process name>::<autosave name>` (apps) and `module:<Name>` (Control Center: `WiFi`, `Sound`, `Battery`, `FocusModes`, `NowPlaying`, `Clock`, `BentoBox-0`…). Value = points from the right end of the bar. Only items that were **moved at least once** are listed; it also keeps entries of apps that have quit. |
| Item order, macOS ≤ 26 | each app's domain: `NSStatusItem Preferred Position <autosave>` | Same meaning. Still written by a few apps on 27 but no longer authoritative. |
| Item visibility | each app's domain: `NSStatusItem Visible <autosave>` / `VisibleCC` | Remembered hidden state of an item. |
| "Allow in the Menu Bar" (macOS 26+) | System Settings › Menu Bar; stored by Control Center in `~/Library/Group Containers/group.com.apple.controlcenter/…plist` (`trackedApplications`, `isAllowed`) | TCC-protected (reading it from a shell fails with "Operation not permitted"). The cleanest way to remove an item for good. |
| Rendering | `MenuBarAgent` (FrontBoard scenes, workspace `com.apple.appkit.status-items`) | Status items are no longer per-app windows in `CGWindowList`: no layer-25 windows exist, so the classic window-list inventory and screen-capture-of-item approaches don't work on 27. |

What still works without any permission (verified with a probe app): a status
item that grows (`length = 10 000`) reflows the bar and pushes every item on
its left off screen. A newborn item lands to the left of existing ones, so
Bento creates chevron → hidden divider → always-hidden divider in that order
to end up as `┊ │ ‹ [Bento]`.

## macOS 27: hiding is not supported

Verified on 27.2: with the hidden divider collapsed (AX reports it 5002 pt
wide) every item to its left stays visible; MenuBarAgent no longer lets a
wide item push others off the bar. On 27+ (`MenuBarHidingSupport`) the
manager never starts, Settings › Menu Bar › Hidden items opens System
Settings › Menu Bar (Allow in the Menu Bar), and search plus the launcher's
per-item rows keep working without the dividers. The sections below describe
macOS 26 and earlier.

## Wi-Fi in Bento's status item

The `wifi` menu bar metric (Settings › Monitor, on by default, after battery)
draws the system wifi arcs filled by signal (−60/−70 dBm thresholds),
`wifi.exclamationmark` when on but not joined, `wifi.slash` when off. RSSI
needs no Location access; it is read once per monitor tick while pinned.

## What Bento does

- **Hidden / always-hidden sections**: two divider items. `│` hides
  everything to its left; `┊` (seeded far left) holds the always-hidden ones.
  The `‹` chevron toggles; ⌥-click shows everything; right-click opens a menu
  (show, show all, search, settings).
- **Reveal**: click, ⌥-click, hotkey (⌃⌥⌘B by default, recordable), hover on
  the status side of the bar (off by default), scroll on the bar (up shows,
  down hides), click on empty bar space (needs Accessibility to tell empty
  space from an icon).
- **Auto-rehide** after 3–60 s or never; an open menu or the pointer on the
  bar holds the reveal (menus are detected by on-screen pop-up-menu-level
  windows, which needs no permission).
- **Notch**: on a notched display, when hidden items would not fit right of
  the camera (`auxiliaryTopRightArea`), Bento shows the **Bento Bar**, a strip
  under the menu bar with every hidden item (and items computed to sit under
  the notch). Settings lists items "Under the notch (unreachable)".
- **Search**: `Search Menu Bar Items` (chevron menu, Settings, launcher) lists
  every item; Return opens the best match. Each item is also a launcher row by
  name ("tailscale" opens Tailscale's menu).
- **Opening an item**: with Accessibility, `AXPress` on the app's
  `AXExtrasMenuBar` child. Without it, Bento reveals the section and, for an
  item it cannot show (under the notch), opens the owning app.
- **Moving an item** (Settings › Menu Bar › Items):
  - With Accessibility: a synthesized ⌘-drag from the item to just left of the
    target divider, using live Accessibility frames.
  - Without: Bento computes new positions and, after a confirmation, writes
    them to `TrailingItemPreferredPositions` and restarts `MenuBarAgent`
    (the bar redraws in ~1 s, no app quits). "Copy Commands" gives the exact
    `defaults write … ; killall MenuBarAgent` instead.
- **Spacing**: Settings › Menu Bar › Spacing writes the global per-host
  `NSStatusItemSpacing` / `NSStatusItemSelectionPadding` (Comfortable 12/10,
  Compact 8/6, Tight 4/4, or remove both) after a confirmation and restarts
  the menu bar; it shows how many more icons fit beside the notch. Not applied
  tonight.
- **Safety**: if the chevron ever sits left of its own divider (it would hide
  itself), folding pauses and Settings offers "Place Next to Bento".

## Clock, Today and weather

- Optional Bento clock item: preset or custom `DateFormatter` pattern, ticks on
  the minute (or second if the pattern shows seconds). Click: Today dropdown;
  right-click: Calendar, Date & Time settings, Clock settings.
- Optional weather item of its own (`BentoMenuBarWeather`): glyph and
  temperature, moved and removed separately from the clock. Click: the
  forecast; right-click: Refresh, Weather Settings, Join Weather to Clock,
  Remove. Joined, the clock draws the weather and its dropdown carries the
  forecast instead.
- `WeatherPlacement` holds every rule about where the weather goes. Its own item
  wins: when a settings file has both on, the clock goes without, so the
  weather is never in the menu bar twice. The panel works the same way with its
  Weather tab and Today. People who had the weather in their clock before it
  could stand alone keep it there.
- Today (dropdown and the panel's first tab): date, weather glance, month
  grid with ISO or locale week numbers and event dots, agenda (selected day or
  "Up next") with one-click **Join** for Zoom (opens the app directly), Meet,
  Teams, Webex, FaceTime, Slack huddles, Around, Whereby; natural-language
  quick add ("Lunch with Sam fri 1pm for 90m @ Cafe Luna" with a live preview);
  world clocks.
- Weather (dropdown and the panel's own tab): now, the next hours and the next
  days. Open-Meteo, no key. Cached in preferences, refreshed at most every
  30 min while something shows it and never otherwise, 10 min back-off after a
  failure, coordinates rounded to ~1 km. Location: a typed city (Open-Meteo geocoding), Current Location
  (CoreLocation, asks once), or until either is chosen the time zone's city.
  Also shown in the Dynamic Island's calendar page.

## Scratchpad icon

- Optional icon (`BentoMenuBarScratchpad`, off by default). Turn it on in
  Settings › Quick Tools › Scratchpad, by dragging or right-clicking the
  Scratchpad tile in the panel, or with the launcher's Add Scratchpad to Menu
  Bar. Click: the pad drops down with the caret ready. Click again, click
  elsewhere or press Esc: it closes and saves. Right-click: New Note, Open as
  Floating Pad, Settings, Remove.
- It is the same document the floating pad and the island edit, stored as the
  same plain Markdown. Opening one of the pads puts the other away.
- The editor (`MarkdownTextView`, in all three places) draws that Markdown as it
  is typed. Marks in front of a line become its bullet, number, checkbox, bar or
  size. Marks around words are hidden until the caret is on them.
  `ScratchpadLine` reads one line, `ScratchpadEditing` and
  `ScratchpadInlineText` decide what each key does to the text, and
  `MarkdownTheme` how it looks. None of them ever changes the text by itself.
- An edit restyles only the lines it touches, after AppKit has finished with the
  edit (`didChangeText`). Styling any earlier makes AppKit lay out the rest of
  the note again on every key, and moves the caret.
- Keys: ⌘B, ⌘I, ⌘U, ⇧⌘X strikethrough, ⌘E code, ⌘K link, ⇧⌘H heading, ⇧⌘7
  bullets, ⇧⌘9 numbers, ⇧⌘L checklist, ⌘' quote. Return continues a list and ends
  an empty item, Shift-Return is only a new line, and Tab and Shift-Tab nest.
- Underline is stored as `<u>…</u>`, since Markdown has none.

## Morning checklist (owner / orchestrator)

1. **Accessibility** for Bento (System Settings › Privacy & Security ›
   Accessibility): enables opening items from the search/Bento Bar, drag
   moves, click-on-empty-bar reveal, and the complete measured inventory.
2. **Calendar** access: click "Allow Calendar Access" in Today.
3. Optional **Location** for weather ("Use Current Location"); otherwise type
   a city or keep the time-zone default (New York).
4. Turn on Settings › Menu Bar › Hide menu bar items. The `‹ │ ┊` appear left
   of the Bento icon. ⌘-drag DisplayLink, Tailscale, Google Drive, OneDrive,
   Grammarly, uniFLOW, Karabiner, Malwarebytes, VPNs, MacWhisper, screenpipe,
   Ollama left of `│`.
5. Remove Apple's Wi-Fi, Bluetooth, Sound, Battery, Focus and Now Playing
   items in System Settings › Menu Bar (Bento's panel replaces them) and set
   the clock to analog/hidden if the Bento clock is on.
6. To apply a whole layout at once without Accessibility, use Settings › Menu
   Bar › Items › move…, which writes MenuBarAgent's positions after a
   confirmation (or copy the commands and run them).

## Known limits

- Without Accessibility the item list only contains items macOS has a saved
  position for (moved at least once) and has no live frames; with it, the
  list is complete and measured.
- Item images are app icons (or SF Symbols for Control Center modules), not
  pixel captures of the item; capturing needs Screen Recording and isn't
  worth a second permission for this.
- The first-run placement of the chevron relies on macOS placing newborn items
  left of existing ones (observed on 27.2). If it ever lands wrong, the safety
  check pauses folding and offers the repair.
