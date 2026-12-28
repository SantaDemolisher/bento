# The Bento panel: information architecture

Owner: `ws/menubar`. Every workstream that adds a panel tab reads this first.

Bento has one menu bar icon. Clicking it opens **the panel** (392 pt wide,
`PanelMetrics`): a header, labeled tabs (icon over name, up to seven to a row, in
group order: glance · connections · monitor · tools, each group keeping the saved
order; one grid, so every tab is the same size and only the last row can end early),
one section at a time below it, and a footer (Settings, Quit). The first tab,
**Overview**, shows one line per essential state (next event, weather,
battery, Wi-Fi, Bluetooth devices, sound + now playing, Focus, Keep Awake);
each line opens its tab. The
same sections also render inside the Dynamic Island (`MenuPanelView(notchSize:)`).
Apple's Wi-Fi, Bluetooth, Sound, Battery, Focus and Now Playing items get hidden
because these tabs replace them, so each tab must answer "what would I have
clicked Apple's item for?" in one glance, without scrolling.

## Tabs and where each workstream's work goes

Canonical order for a fresh install (users can reorder and hide any tab in
Settings › Menu Bar Panel). **Reuse** means: extend the existing section and keep
its raw value (saved layouts depend on it); **new** means: add a case.

| # | Raw value (`PanelSectionID`) | Tab title | SF Symbol | Owner | Status |
|---|---|---|---|---|---|
| 0 | `overview` | Overview | `square.grid.2x2` | refine | new: one-line summary of every other tab; always installed |
| 1 | `today` | Today | `calendar` | menubar | new: date, month calendar, agenda, time zones; the weather only when it's joined to it |
| 1½ | `weather` | Weather | `cloud.sun.fill` | menubar | own tab and Overview row; now, next hours, next days |
| 2 | `focus` | Focus | `scope` | focus | new: session/Pomodoro, blocker state, one-thing, screen time today |
| 3 | `keepAwake` | Keep Awake | `moon.zzz.fill` | (existing) | reuse |
| 4 | `mixer` | Sound | `speaker.wave.2` | connect | **reuse**: output/input device switcher, per-device volume, per-app volume (existing mixer), routing, EQ, input meter |
| 5 | `wifi` | Wi-Fi | `wifi` | connect | new: current network, signal, nearby networks, diagnostics |
| 6 | `bluetooth` | Bluetooth | `dot.radiowaves.left.and.right` | connect | new: paired devices with battery, connect/disconnect, toggle |
| 7 | `power` | Battery | `bolt.fill` | power | **reuse**: battery panel replacing Apple's Battery menu (charge limit, health, history, energy apps) |
| 8 | `brightness` | Displays | `display.2` | home | **reuse**: brightness plus display extras (sync, resolution, presets) |
| 9 | `home` | Home | `house.fill` | home | new: Hue rooms/scenes, routines, RGB, auto clicker toggle |
| 10 | `system` | System | `cpu` | (existing) | reuse |
| 11 | `network` | Network | `network` | (existing) | reuse (throughput monitor; Wi-Fi details live in `wifi`) |
| 12 | `disk` | Disk | `internaldrive` | (existing) | reuse |
| 13 | `fanControl` | Fans | `fanblades.fill` | power | **reuse**: custom curves, presets, sensor list |
| 14 | `utilities` | Utilities | `wrench.and.screwdriver.fill` | (existing) | reuse; files/launcher add utility buttons here, not tabs |
| 15 | `controls` | Controls | `switch.2` | (existing) | reuse |
| 16 | `toggles` | Quick Toggles | `togglepower` | (existing) | reuse |
| 17 | `wallpaper` | Wallpaper | `photo.on.rectangle` | (existing) | reuse |

Rules of thumb:

- **One tab per Apple menu bar item it replaces** (Sound, Wi-Fi, Bluetooth,
  Battery, Focus) plus Today (clock) and Home. Everything else is a utility
  button, a quick toggle, or a launcher command, not a tab.
- ws/launcher and ws/files add **no tabs**. Their actions go into Utilities
  (`UtilitiesSection`) and the launcher.
- Don't add a second tab for something an existing tab already covers: Sound is
  the `mixer` tab, Battery is the `power` tab, Fans is `fanControl`, Displays is
  `brightness`. Change the title string, keep the raw value.
- Tabs show their `navigationTitle` (keep it ≤ 10 characters) and group by
  `PanelNavigationSupport.group(for:)`; add the raw value there if the
  default group (tools) is wrong. Add a line to the Overview when the tab
  replaces an Apple menu item.

## How a section registers (checklist)

All edits to shared files go at the **end** of each list or switch, under a
`// Bento: <ws>` comment, one arm per line, so parallel branches merge with
"keep both".

1. `Sources/Bento/UI/MenuPanel/PanelLayout.swift`
   - `PanelSectionID`: add `case <id>` on its own line under `// Bento: <ws>`,
     using the raw value from the table above.
   - Add an arm to `title(_:)`, `symbolName`, `visibilityKey`, `featureGate`.
   - Nothing else: the canonical order (`PanelLayout.canonicalOrder`, a list of
     raw strings) already lists every id above, so a new case slots into its
     place on fresh installs **and** into existing saved orders, after its
     nearest canonical predecessor. Unknown raw strings are ignored, so the
     list can name tabs whose branch has not merged yet.
2. `Sources/Bento/Core/Defaults.swift`: a `panelShow<Name>` key (default
   `true`) next to the other `panelShow*` keys, under `// Bento: <ws>`.
3. `Sources/Bento/UI/MenuPanel/MenuPanelView.swift`
   - `section(for:)`: one arm rendering your view, e.g.
     `case .wifi: WiFiSection(collapsible: collapsible)`.
   - `estimatedNavigableContentHeight`: one arm (first-frame height guess).
   - `isSectionVisible`: if your visibility key is not covered there, add an
     `@AppStorage` for it and read it in that tuple so the strip refreshes.
4. `Sources/Bento/UI/Settings/PanelLayoutEditor.swift`: one arm in the
   `PanelSectionID.description(_:)` switch (one line describing the tab).
5. Your view lives in your own file under `UI/MenuPanel/` (or your own folder).
   Wrap it in `PanelSection(.<id>, title:, collapsible:)` like the existing
   sections, use `panelCard()`, `PanelToggleRow`, `PanelRowGroup` and the
   `Theme.swift` type scale. Width is `PanelMetrics.contentWidth` (368 pt); keep the first screen useful
   without scrolling (aim for ≤ 420 pt tall).
6. Start live sampling only while your tab is the active one (see
   `monitorNeeds` / `.menuPanelWillShow` in `MenuPanelView`), and stop when the
   popover closes. A tab that is not visible costs nothing.

## Layout of a tab (house style)

```
┌ Header (Bento mark, date · weather glance) ─────────┐
│ [tab strip: icons, active one tinted accent]         │
│ ┌ hero card ───────────────────────────────────────┐ │
│ │ the one thing Apple's menu shows: state + toggle │ │
│ └──────────────────────────────────────────────────┘ │
│ ┌ list card (devices / networks / apps) ───────────┐ │
│ │ row · row · row  (PanelRowGroup)                  │ │
│ └──────────────────────────────────────────────────┘ │
│ secondary details, collapsible                       │
│ [Settings]  [Quit]                                   │
└──────────────────────────────────────────────────────┘
```

- Hero first: on/off switch and current state (network name, output device,
  charge %), matching what Apple's own menu leads with.
- Lists second, using existing row components so hover, selection and
  keyboard focus behave the same everywhere.
- A "…Settings" link at the bottom of the tab goes to the feature's settings
  page (`SettingsRouter.shared.page`), like Apple's "Wi-Fi Settings…".
- Empty and permission states: one sentence and one button (e.g. "Bento needs
  Location access to show network names. [Open Settings]").

## Menu bar items Bento owns (ws/menubar)

- The Bento icon (opens the panel).
- Optional pinned readouts the user chooses (metrics, existing).
- Optional clock item (opens the Today dropdown on its own).
- The hidden-section chevron and separators of the menu bar manager.

**Drag to pin** (ws/pin): any Overview row or tab chip with a menu bar readout
can be dragged onto the menu bar of any display to pin it; right-click pins or
unpins. Pins write the same preferences Settings ›
Monitor, the clock and AI Usage already use. The mapping (Overview row id or
tab raw value → readout) lives in `MenuBarPinSupport`; a new tab with a
readout adds its metrics to `pins(forSection:)`.

Other workstreams do **not** add status items. If something needs a live
readout in the bar (a focus timer, charge %), expose it as a pinned readout
through the existing metric item path or the Dynamic Island, and say so in your
final report so menubar can wire it in.
