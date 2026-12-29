# The Bento launcher

The launcher is the Command Bar (`Services/CommandBar/*`, `UI/CommandBar/*`)
grown into a Raycast-class launcher. Its own additions live in
`Services/Launcher/*` and `UI/Launcher/*`. This page is for anyone adding
commands or sources to it.

## Adding commands from another Bento feature

Every Bento feature should be reachable from the launcher. There are two ways
to put rows in it; both are supported and both end up in the same ranked list,
the Actions category, pins, names (aliases) and per-row global shortcuts.

### 1. Register a command builder (recommended)

Call once at launch (for example from your service's `init` or your feature's
`sync`):

```swift
LauncherCommands.register(id: "power") {
    guard AppFeature.chargeLimit.isAvailable else { return [] }
    let limit = ChargeLimitService.shared.limit
    return [
        CommandBarEntry(
            id: "action.power.chargeLimit",          // stable, never reused
            title: "Set Charge Limit",
            subtitle: "Power",                       // where it lives
            keywords: "battery aldente sailing",     // extra words it answers to
            icon: .symbol("battery.75"),
            isActive: limit < 100,                   // green dot
            numericRange: 50...100,                  // "charge limit 80" passes 80
            numericIsOptional: false,
            run: { value in ChargeLimitService.shared.set(value ?? 80) }),
    ]
}
```

- The builder runs each time the bar opens, so titles and states are current.
  Keep it fast and free of I/O.
- Use an `action.<feature>.<verb>` id. Ids without a known source prefix are
  Bento actions. Never reuse an id for a different command: pins, names,
  shortcuts and learned ranking are stored by id.
- `confirmationPrompt:` makes Return ask first; `trouble: .needsPermission` or
  `.needsSetup(featureTitle:page:)` shows the orange hint and routes Return to
  Settings.
- `keepsBarOpen: true` for commands that push a page instead of closing.
- Optionally set `entry.launcher = LauncherRowDetail(primaryActionTitle: "Start")`
  to name what Return does in the footer, plus `url`, `filePath`,
  `accessory` and `copyText` for ⌘K actions and the right-edge accessory.
- `LauncherCommands.unregister(id:)` removes a builder.

### 2. Append to `CommandBarCatalog` (original path)

Existing Bento features add rows inside `CommandBarCatalog.actionEntries`.
That still works: append your block at the end of the list under a
`// Bento: <ws>` comment. Prefer path 1 for new code, because it keeps the
shared catalog file free of merge conflicts.

## Adding a source (a provider)

A provider supplies many rows from data it reads itself (bookmarks, contacts,
script commands). Conform to `LauncherProvider` and register it in
`LauncherBuiltins.registerAll()` (or from your feature at launch):

```swift
final class NotesProvider: LauncherProvider {
    let source = CommandBarSource.notes                 // add a case + idPrefix
    private(set) var searchableEntries: [CommandBarEntry] = []
    var minimumQueryLength: Int { 2 }                   // optional

    func launcherWillOpen() {                           // main thread
        DispatchQueue.global(qos: .utility).async {
            let rows = readNotes().map { note in
                CommandBarEntry(id: "note.\(note.id)", title: note.title, subtitle: "Notes",
                                icon: .symbol("note.text"), run: { _ in open(note) })
            }
            DispatchQueue.main.async {
                self.searchableEntries = rows
                LauncherRegistry.shared.providerDidChange()   // re-index, re-rank
            }
        }
    }
    func launcherDidClose() {}                          // optional
}
LauncherRegistry.shared.register(NotesProvider())
```

Rules that keep typing instant:

- `searchableEntries` is read on the main thread on every keystroke. It must
  come from memory. Do all reading in `launcherWillOpen()` off the main thread
  and keep results between openings when they are durable.
- Every row id must start with the source's `idPrefix`. The prefix decides the
  Settings switch, the category chip, the per-kind cap in mixed results and the
  ranking bias (`CommandBarPreferences.rankBias`).
- A new `CommandBarSource` case also needs a title in `LauncherSources.title`,
  a symbol, an id prefix, and decisions in `acceptsAlias`, `acceptsPin`,
  `isHubOwned` and `rankBias`. Append cases at the end: raw values are stored.
- Never prompt for a permission from `launcherWillOpen()`. Offer a row that
  asks when run (see the tab and contacts providers).

## Pages (navigation stack)

A command can push a page with `LauncherNavigator.shared.push(_:)`; Esc pops.
While a page is on top it owns the field and the keys.

| Page | Model | Field | Return | ⌘K |
| --- | --- | --- | --- | --- |
| List | `LauncherListModel(rows:)` or `(primaryActionTitle:load:)` | filters / re-queries | runs the row | row actions |
| Detail | `LauncherDetailModel(body:actions:)` | unused | first action | all actions |
| Chat | `LauncherChatSession` | message | send (empty: paste answer) | paste, copy |
| Form | `LauncherFormModel(fields:submit:)` | current field | next / submit | — |

⌘↩ runs a page's second action, ⌘C copies when the field is empty.

## What is built in

- Root search over apps, Bento actions and switches, Settings pages, macOS
  Settings panes, windows, menu commands of the front app, clipboard history,
  snippets, saved links and scripts, files in chosen folders, emoji (`:`),
  open browser tabs (Safari, Chrome, Arc, Edge, Vivaldi, Brave), bookmarks
  (those plus Firefox and Zen), browser history (3+ letters), contacts,
  calendar events (next 7 days), recent documents (Spotlight's last-used
  dates), Raycast script commands, AI commands.
- Ranking: exact > prefix > initials ("vsc", "gc") > substring > word-start
  chunks ("gchr", "sysset") > in-word subsequence > one typo; then learned
  choices per typed prefix (`CommandBarQueryHabits`), usage frecency, running
  apps, source bias and pins. See `CommandBarSearch` and `LauncherFuzzy`.
- Wording (`LauncherWording`, `LauncherIntentMatcher`): a request of two to
  twelve words also finds the command it means when no row says it that way.
  Filler goes ("can you", "my", "please"), lengths and numbers are read as
  words or digits ("a one hour timer", "forty percent", "1h30m"), and each
  word may match the other names for the same thing ("reboot", "caffeinate",
  "bin"). It is plain word lists, with no model and no network. A row that
  matches as typed always comes first, a row that would do the opposite is
  never offered ("turn off bluetooth" while it is off), and quitting,
  deleting or powering off always asks. To teach it a word, add to `families`;
  for a saying whose words mislead, add to `phrases`. Each has a line in
  `LauncherTests.wording`.
- Answers: maths, units, dates, colors (original), plus currency
  (`100 usd to eur`, `€20`; ECB rates from frankfurter.app cached ≤ 12 h,
  fetched only after a conversion is typed), time zones (`time in tokyo`,
  `nyc time`) and definitions (`define serendipity`, macOS Dictionary).
- Fallbacks under every typed list: Ask AI, web search (Google, DuckDuckGo,
  Kagi, Bing, Perplexity), Search Screen History (screenpipe on
  localhost:3030, offered only when it answers).
- AI: Ask AI chat and quick commands (fix grammar, summarize, explain,
  improve, shorten, translate) on the selection or the clipboard. One choice
  in Settings › Command Bar, also shown on the Selection Actions page, covers
  these and the selection toolbar's Rewrite:
  Automatic (Apple's model on macOS 26 and later with Apple Intelligence on,
  else Ollama), Apple, Ollama on 127.0.0.1:11434 (model from `/api/tags`), or
  Claude through Anthropic's Messages API with a key kept in the login Keychain
  (`claude-sonnet-5-5`, `claude-opus-5-5`, `claude-haiku-5-5`). A choice
  made in 3.7.1 or earlier keeps applying to Ask AI only. Nothing is sent
  unless an AI command runs. `AppleModel` is also the shared helper for short
  structured answers (`shortAnswer`), which names screenshots.
- Raycast Script Commands: add folders in Settings › Command Bar › Launcher.
  `@raycast.title`, `mode` (silent, compact, fullOutput, inline), `argument1…3`
  (asked one at a time in a form), `packageName`, `icon`, `refreshTime`
  (inline output refreshes while the bar is open), `needsConfirmation`,
  `currentDirectoryPath`, `description`.
- Built-in commands: Restart Finder, Restart Dock, My Schedule, timers
  (5/10/25 min in the list, any length up to 12 hours when typed), plus everything the original catalog
  had (lock, sleep, restart, shut down, log out, empty Trash, eject, dark
  mode, hidden files, window layouts, kill process, uninstall…).

## Measuring latency (Developer builds)

`Tools/LauncherDev.swift` drives a Developer build over a distributed
notification, so the launcher can be opened and typed into without its global
shortcut (no Accessibility needed):

```sh
swift Tools/LauncherDev.swift launcher open "type:visual studio" wait:1 "metrics:/tmp/launcher.json"
```

`LauncherMetrics` records, in memory only: ranking time per keystroke,
keystroke → committed frame, shortcut → panel ordered, and shortcut → first
committed frame. `metrics:<path>` writes median, p95 and max as JSON (write
to `/tmp`; the app cannot write into another process's private temp folder).

Developer builds compile at `-Onone`, which makes SwiftUI and the ranking
several times slower than the shipped app. For numbers that mean something,
build the Developer variant optimized:

```sh
BENTO_DEV_OPTIMIZE=1 BENTO_DEV_SUFFIX=launcher ./build.sh --dev
```

A fresh Developer build starts with every feature unavailable until the
first-run setup is done; for a quick test, make the Command Bar available in
that build's own domain while it runs:
`defaults write com.sachinmitra.bento.dev.<suffix> featureAvailable.commandBar -bool true`.

To compare two builds, measure the work instead of the clock. The bench opens
an invisible launcher that never takes the keyboard, types into it and prints
main-thread CPU time, wall time and instructions for opening, the home screen,
the first key and later keys. Instructions barely move with the Mac's load:

```sh
"build/stage.noindex/Bento (Dev launcher).app/Contents/MacOS/BentoDeveloper" \
  --launcher-bench -featureAvailable.commandBar YES   # and the features to list
```

`parts` after the flag splits a key into search, layout and what follows it;
`ask <file>` prints what each line of a file would list, to compare wordings;
`typing` types for a profiler. Run it from the bundle, as above: the bare
executable has no Info.plist, so macOS runs AutoFill on its field.

Offscreen renders of every launcher state (also while the screen is locked):
`./build/BentoDeveloper --render-snapshots /tmp/bento-launcher-snaps launcher`.

## Performance design

- Every row's folded text is joined, split and given a character mask once
  per opening (`CommandBarPreparedText`, cached in the service and rebuilt
  only for rows whose text changed). A keystroke ANDs the query's letters
  against each mask, so most of a large pool is rejected without reading it.
- Provider rows are folded once per change and cached by id, so a provider
  landing again only folds rows that are new.
- Deep sources (history, bookmarks, contacts, recent documents, events, tabs)
  match literally: no typo rescue across thousands of URLs, which is both
  faster and less noisy. History joins only from three letters.
- Providers read on background queues and never block the keystroke path.
- Home's chips and examples stay built while they are folded away
  (`CommandBarFoldingRow`), and every fixed row is `Equatable`, so a key that
  only changes the results leaves them alone.
- The window takes its height from the pass that lays the bar out
  (`CommandBarPanelContent`). Constraints laid it out twice.
- `CommandBarRowPainter` keeps each line of text once it is typeset, for the
  appearance it was drawn in, and draws only the rows in view.
- `NSAutoFillRequiresTextContentTypeForOneTimeCodeOnMac` in Info.plist turns
  off one-time code AutoFill, which messaged another process and moved a
  hidden window on every key.

### Measured (2026-11-26, Developer build at -O, M-series Mac under heavy load)

Six other builds were running in parallel (load average 30-60), so these are
pessimistic. 3,448 rows in the pool (apps, actions, Settings, history,
bookmarks, recent documents).

| What | Median | p95 | Max |
| --- | --- | --- | --- |
| Shortcut → panel ordered | 13.6 ms | 16.2 ms | 16.2 ms |
| Shortcut → first frame (field on screen) | 16.0 ms | 19.2 ms | 19.2 ms |
| Shortcut → Home rows drawn | 125 ms | 132 ms | 132 ms |
| Keystroke → ranked (main thread) | 7.3 ms | 10.6 ms | 13.7 ms |
| Keystroke → frame showing the results | 19.8 ms | 46 ms | 88 ms |

Ranking alone, 8,000 rows, CPU time at -O: 3-11 ms per query (the
pre-launcher scorer: 12-21 ms on the same pool).

