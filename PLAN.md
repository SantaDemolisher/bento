# Bento build plan

One app replaces every menu bar / background utility on this Mac. Each
workstream (ws) runs on its own branch `ws/<id>` in its own worktree. Read
`AGENTS.md` first. Shared definition of done for every ws:

1. Every absorbed app's real-world feature set is covered, then improved: the
   result should beat the best paid app in its category (9.5/10; launcher 11/10).
2. Built into the existing app: feature catalog entry, settings page, menu panel
   section where it belongs, launcher commands, settings backup, and a feature
   that is off costs nothing.
3. `./build.sh --dev` clean with no warnings, `--selftest` OK, new logic has
   focused tests, existing suites you touched still pass.
4. You looked at every new surface in a screenshot and fixed what looked off.
5. Final report: what shipped, what you verified and how, what needs a
   permission or the admin password in the morning, known gaps.

The menu bar end state: one Bento icon (plus optional pinned readouts the user
chooses). Apple's Wi-Fi, Bluetooth, Sound, Battery and Now Playing items get
hidden because Bento's panels are better.

---

## ws/launcher: Raycast-class launcher (the headline, 11/10)

Start from `Services/CommandBar/*` and `UI/CommandBar/*` (~17k lines: catalog,
calculator, units, dates, emoji, file search, links, menus, script runner,
system settings, query memory). Turn it into a launcher that beats Raycast:

- Root search across apps, system settings, Bento commands, files, clipboard
  history, snippets, open windows, browser tabs and bookmarks (Safari, Chrome,
  Arc, Zen/Firefox, Edge, Vivaldi profiles on this Mac), menu bar items of the
  frontmost app, contacts, calendar events, and recent documents.
- Ranking that feels psychic: typo-tolerant fuzzy matching with acronym and
  word-start bonuses, frecency learned per query prefix, instant results (< 16 ms
  per keystroke on the main thread; index in the background).
- Action panel (⌘K) on every result with keyboard shortcuts; primary/secondary
  actions; detail/preview pane (Quick Look for files, color swatches, math).
- Navigation stack: commands can push sub-views (lists, forms, detail), Esc pops.
- Aliases and global hotkeys for any command; favorites pinned on the empty
  query; fallback commands (web search engines, "Ask AI") when nothing matches.
- Quicklinks with `{query}` placeholders; currency conversion (cached rates),
  time zones ("time in tokyo"), units, dates, percentages, color formats.
- Raycast Script Commands compatibility: read `@raycast.*` metadata from script
  directories the user adds, run with arguments, show output modes
  (silent/compact/fullOutput/inline), refresh inline ones.
- AI: "Ask AI" chat and quick AI commands (fix grammar, summarize selection,
  explain) using local Ollama (`http://127.0.0.1:11434`, model picker from
  `/api/tags`) with streaming; optional Anthropic API key stored in Keychain.
  Selected text and clipboard as context.
- Built-ins: system commands (lock, sleep, empty trash, toggle dark mode, restart
  Finder, eject disks), window management commands (reuse WindowLayout),
  kill process, emoji/symbol search, color picker, timers, define word, search
  screen history (Recall: screenpipe API on localhost:3030), clipboard and
  snippet browsers, "My schedule".
- Every other Bento feature exposes its actions here (other ws add theirs; give
  them a simple provider API and document it in `docs/LAUNCHER.md`).
- Look and feel: buttery open/close (< 50 ms to first frame), Liquid Glass, crisp
  typography, keyboard-first with visible shortcut hints, beautiful empty and
  loading states, remembers last query optionally.

## ws/power: battery, charging, fans (AlDente Pro + coconutBattery + Macs Fan Control + Battery menu)

- Port Sachin's AlForno (`~/Claude/Aldente`, read its README/SPEC) into Bento:
  charge limit, sailing mode, discharge-to-limit while plugged in, top-up to 100 %
  for a trip, calibration routine, heat protection, MagSafe LED control, schedule,
  per-power-source behaviour. SMC writes go through Bento's existing privileged
  helper (`Sources/FanControlHelper`, `Services/FanControl/*`): extend it into a
  general SMC helper rather than adding a second one. Installing the helper needs
  the admin password; design the first-run flow for the morning.
- Battery panel that replaces Apple's Battery menu: charge, time remaining,
  adapter watts, live system power draw, health (design vs full charge capacity),
  cycle count, temperature, manufacture date, a charge history graph, apps using
  significant energy, Low Power Mode toggle, and connected peripheral batteries.
- Fan control at Macs Fan Control level or better: per-fan custom curves bound to
  any sensor, presets (silent/auto/full blast), sensor list. Reuse and enhance the
  existing fan feature.

## ws/connect: Wi-Fi, Bluetooth and Sound panels (replace Control Center items; SoundSource + ToothFairy/AirBuddy)

- Wi-Fi: current network, signal (RSSI/noise/SNR graph), channel/band/PHY/Tx rate,
  IP/router/DNS, nearby networks with strength, one-click join, toggle Wi-Fi,
  speed test (reuse existing), "why is my internet slow" diagnostics (ping
  router/DNS/internet, captive portal, DNS timing). CoreWLAN SSIDs need Location
  permission: handle the unauthorized state cleanly.
- Bluetooth: paired devices with battery, one-click connect/disconnect, per-device
  hotkeys, AirPods-style popup on connect with battery levels, toggle Bluetooth,
  Bluetooth off on sleep (exists: `bluetoothSleep`).
- Sound: output/input device switcher with per-device volume, per-app volume (exists:
  mixer) plus per-app output routing and a system equalizer with presets, input
  level meter, mic mute (exists). Reuse the mixer's process taps.
- These become first-class tabs/sections of the Bento panel, so the matching Apple
  menu bar items can be hidden.

## ws/menubar: menu bar manager, clock and calendar, weather (Ice/Bartender + Itsycal/Dato + Dozer)

- Menu bar manager: hidden section behind a chevron, an always-hidden section, reveal
  on hover/click/scroll/hotkey, search across all menu bar items, auto-rehide,
  spacing control, works with the notch (items that would sit under the notch move
  to the hidden bar). Start from `App/MenuBarAllowanceSupport.swift`,
  `MenuBarSpacingSupport.swift`, `StatusItemController.swift`.
- Clock and calendar: an optional Bento clock item with custom format, dropdown
  month calendar, upcoming events with join-meeting buttons, multiple time zones,
  quick event creation (natural language), week numbers.
- Weather: current conditions and forecast via Open-Meteo (no key), shown in the
  clock dropdown and the notch; location from CoreLocation or a typed city.
- The one-icon experience: Bento's own status item and panel layout should feel
  like the hub of the Mac. Polish the panel's information architecture so the new
  tabs from other ws (power, connect, focus, home) have obvious homes; define the
  tab/section slots for them early and document them in `docs/PANEL.md`.

## ws/focus: blocking, focus sessions, screen time (ScreenZen + SelfControl + FocusGuard + One Thing + Today)

- Read Sachin's FocusGuard (`~/Claude/FocusGuard`, Mac target) for intent.
- Blocker: app and website block lists, ScreenZen-style mindful pause (wait N
  seconds and see today's opens before a distracting app/site opens), scheduled
  blocks, hard mode that cannot be undone until the timer ends (SelfControl-style,
  `/etc/hosts` or pf via the privileged helper), browser URL detection for Safari,
  Chrome, Arc, Zen, Edge, Vivaldi.
- Focus sessions and Pomodoro with the notch timer, Do Not Disturb hooks, session
  history.
- Screen time: per-app and per-site usage tracking (local only), daily/weekly
  report with charts, limits per app.
- "One thing" intention text and today's agenda shown in the notch / panel instead
  of separate menu bar items.

## ws/home: lights, routines, input tools, displays (Lights Out + Night Switch + BTT clone + Tap Autoclicker + Lunar/BetterDisplay)

- Port Lights Out (`~/Claude/LightsOut/App`: Hue bridge, routine, Galaxy keyboard,
  mouse hold) and Night Switch (`~/Documents/Codex/2026-08-29/can/work/NightSwitch`:
  scheduled night routine, mouse RGB) into a Home & Routines feature: full Hue
  control (rooms, scenes, brightness, colour), scheduled routines that chain
  lights, keyboard/mouse RGB, Keep Awake, Do Not Disturb, wallpaper and app quits.
- Merge the BetterTouchTool clone (`~/Claude/To do list/bettertouchtool-clone`)
  into Bento's existing mouse buttons, gestures and radial menu: whatever it does
  that Bento lacks (trackpad gestures, per-app triggers, AppleScript actions).
- Auto clicker: interval, click type, position mode, hotkey start/stop, limits.
- Displays: Lunar/BetterDisplay-class extras on top of the existing brightness
  features: sync external brightness to the built-in display, resolution and HiDPI
  mode picker, per-display presets, quick toggles.

## ws/files: converters, archives, text and links (File Converter + AirDrop Converter + UnzipOne + Clop + PopClip + TextSniper + Velja + CodexBar + Recall)

- Converter: images, video, audio and documents between common formats with
  quality presets; drop on the Shelf, Finder Quick Action/Service, launcher command.
  Absorb Sachin's AirDrop Converter (HEIC/MOV received via AirDrop in Downloads
  auto-copied to JPG/MP4; sources near
  `~/Documents/Codex/2026-09-04/can-x20/`) as a watch-folder rule.
- Archives: open/extract zip, tar(.gz/.xz/.bz2), 7z and rar (libarchive via `bsdtar`),
  preview contents, compress selection.
- Clop-style optimizer: shrink copied images and videos, optimize screenshots.
- Text selection bar (PopClip-class): actions on selected text (copy, search,
  translate, AI rewrite via launcher AI, open link, define, count).
- OCR (TextSniper-class) on top of the existing screen OCR: QR codes, keep line
  breaks, tables.
- Browser picker (Velja-class): Bento as default browser that routes links by
  rules (domain, source app) to Arc, Zen, Chrome, Safari, Edge, Vivaldi, with a
  picker on modifier. Setting the default asks the user once; that is fine.
- AI usage (CodexBar): compare with the existing Agents feature and close the gaps
  so CodexBar can go.
- Recall: panel and launcher entry for Sachin's screenpipe-based Recall
  (`~/Claude/hindsight`): search screen history, open timeline.

---

Not in scope: NJ Transit alert, Workout Reminder. Kept as separate services with
icons hidden by the menu bar manager: DisplayLink, Tailscale, Google Drive,
OneDrive, Grammarly, uniFLOW, Karabiner core, Malwarebytes, VPNs, MacWhisper,
screenpipe, Ollama. A firewall (LuLu-class) needs a Network Extension entitlement
that this signing setup cannot provide.
