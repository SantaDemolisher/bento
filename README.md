<p align="center">
  <img src="docs/assets/bento/icon.png" width="128" alt="Bento app icon">
</p>

<h1 align="center">Bento</h1>

<p align="center">
  <strong>Your whole menu bar, in one box.</strong><br>
  A launcher, battery and fan control, AI usage, Wi-Fi, Bluetooth, Focus, home automation and more,<br>
  behind a single icon on your Mac.
</p>

<p align="center">
  <a href="https://github.com/SantaDemolisher/bento/releases/latest"><img src="https://img.shields.io/github/v/release/SantaDemolisher/bento?label=download&color=f2606b&style=for-the-badge" alt="Download the latest release"></a>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/macOS-14%2B-1f2140" alt="macOS 14 or newer">
  <img src="https://img.shields.io/badge/Apple%20silicon-M1%20and%20newer-1f2140" alt="Apple silicon">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-GPL--3.0-1f2140" alt="GPL 3.0 license"></a>
  <img src="https://img.shields.io/github/downloads/SantaDemolisher/bento/total?color=1f2140&label=downloads" alt="Downloads">
</p>

<p align="center">
  <a href="#install">Install</a> ·
  <a href="#whats-inside">What's inside</a> ·
  <a href="#make-it-yours">Make it yours</a> ·
  <a href="#privacy">Privacy</a> ·
  <a href="#build-it-yourself">Build it yourself</a> ·
  <a href="CHANGELOG.md">Changelog</a>
</p>

<br>

<p align="center">
  <img src="docs/assets/bento/hero.png" alt="Bento's menu panel, launcher and AI usage dropdown">
</p>

<br>

Most Macs collect a row of little menu bar apps: one for the battery, one for fans, one for the clipboard, a launcher, a usage meter, a Wi-Fi tool. Bento replaces that row with one icon. Everything opens as a dropdown from the menu bar, and anything you check often can be dragged into the menu bar on its own.

It's free, it has no account and no tracking, and it updates itself.

## Install

1. Download the **Bento .dmg** from the [latest release](https://github.com/SantaDemolisher/bento/releases/latest).
2. Open it and drag **Bento** into **Applications**.
3. Open Bento. macOS blocks it the first time because the app isn't notarized by Apple. Close that message, go to **System Settings → Privacy & Security**, scroll down and click **Open Anyway**. You only do this once.

Bento lives in the menu bar. Open **Settings → Set Up Bento** for a short checklist of the permissions each feature needs. Only grant the ones for features you use.

**Updates:** Bento checks this repository about once an hour and notifies you when there's a new release. Click the update in Bento to install it. Bento first verifies it's signed by the same developer. You can also check from **Settings → About**.

## What's inside

<table>
<tr>
<td width="50%" valign="top">

### A launcher that does more
Press **⌘Space** (or **⌥Space**, your choice) and type. Open apps and windows, run menu commands, jump to any setting, convert units and currencies, do math, search the web, and trigger anything Bento can do. It can take over Spotlight's shortcut while it runs, and hands it back when you quit.

</td>
<td width="50%">
<picture>
  <source media="(prefers-color-scheme: light)" srcset="docs/assets/bento/launcher-light.png">
  <img src="docs/assets/bento/launcher-dark.png" alt="The Bento launcher">
</picture>
</td>
</tr>

<tr>
<td width="50%">
<picture>
  <source media="(prefers-color-scheme: light)" srcset="docs/assets/bento/overview-light.png">
  <img src="docs/assets/bento/overview-dark.png" alt="Bento's overview panel">
</picture>
</td>
<td width="50%" valign="top">

### One panel for everything
Your next meeting, battery, Wi-Fi, Bluetooth devices, sound output, what's playing, Focus and Keep Awake, all in one glance. Tabs go deeper: system stats, network, disk, display controls and quick toggles.

</td>
</tr>

<tr>
<td width="50%" valign="top">

### AI usage, at a glance
See how much of your Claude and ChatGPT (Codex) limits you have left, right in the menu bar. The dropdown shows both side by side, with when each limit resets and what you've used today. Bento also says whether a limit will last until its reset, and can keep your Mac awake while your agents work.

</td>
<td width="50%">
<picture>
  <source media="(prefers-color-scheme: light)" srcset="docs/assets/bento/ai-usage-light.png">
  <img src="docs/assets/bento/ai-usage-dark.png" alt="Claude and Codex usage side by side">
</picture>
</td>
</tr>

<tr>
<td width="50%">
<picture>
  <source media="(prefers-color-scheme: light)" srcset="docs/assets/bento/power-light.png">
  <img src="docs/assets/bento/power-dark.png" alt="Battery, charge limit and fans">
</picture>
</td>
<td width="50%" valign="top">

### Battery and fans
Keep your battery healthier with a charge limit. Bento can discharge down to it while plugged in, top up to 100% when you need a full charge, pause when the battery is hot, and run a full calibration. Fan control has quiet, automatic, full-speed and custom curves.

On newer Macs, Bento drives macOS's own charge limit, so it works the same way Apple's does.

</td>
</tr>

<tr>
<td width="50%" valign="top">

### Home routines
Build routines that run with one click or on a schedule: dim the Hue lights, run a Shortcut, call Home Assistant, set the wallpaper, quit apps, sleep the displays. See [Make it yours](#make-it-yours).

</td>
<td width="50%">
<picture>
  <source media="(prefers-color-scheme: light)" srcset="docs/assets/bento/home-routines-light.png">
  <img src="docs/assets/bento/home-routines-dark.png" alt="A home routine with a Shortcut and a webhook">
</picture>
</td>
</tr>

<tr>
<td width="50%">
<picture>
  <source media="(prefers-color-scheme: light)" srcset="docs/assets/bento/today-light.png">
  <img src="docs/assets/bento/today-dark.png" alt="Today: calendar, weather and world clocks">
</picture>
</td>
<td width="50%" valign="top">

### Today
Your calendar with one-click meeting links, and world clocks. Join a call straight from the menu bar. Your reminders are there too, and you can add one by typing it in the launcher. The weather, in °F or °C, has its own tab and can sit in the menu bar by itself or inside the clock.

</td>
</tr>
</table>

### And the rest

| | |
|---|---|
| **Wi-Fi & Bluetooth** | Nearby networks with signal and speed, one-click device connections, battery levels for AirPods, mice and keyboards. |
| **Focus** | Timed sessions that block distracting sites and apps, with breaks and a weekly report. |
| **Keep Awake** | Keep the Mac awake for a set time, while plugged in, or with the lid closed. |
| **Sound** | Per-app volume, quick output switching, and a music app blocker. |
| **Notes** | A Scratchpad that drops down from the menu bar, with bold, lists, checkboxes and links as you type. |
| **Clipboard & snippets** | Clipboard history and text snippets, both optional and off until you turn them on. |
| **Screenshots & recording** | Capture, annotate, scroll-capture and record, plus copying text straight off the screen. |
| **Files** | Convert images and video, open archives, and send links to the right browser. |
| **Windows** | Snapping layouts, an app switcher with window previews, and Dock tweaks. |

Every feature can be switched off in **Settings → Features**, and a switched-off feature doesn't run at all.

## Make it yours

### Your own automation

Home routines have steps that work with any setup:

- **Play a playlist** opens Spotify on the playlist you paste and starts it. It also takes Apple Music links and the names of playlists in the Music app.
- **Ask Alexa** says a request out loud through your Mac's speakers, so an Echo in the room hears it. No account needed.
- **Run a Shortcut** runs any shortcut from the Shortcuts app. This is how you reach Apple Home (HomeKit) scenes and accessories.
- **Call a webhook** sends a GET or POST, for Home Assistant, IFTTT, Node-RED or anything else with a URL.
- **Run a script** runs a shell command, stopped after 30 seconds.
- **Open a URL or app link**, such as `home://` or `shortcuts://`.
- **Wait** pauses between steps.

Any routine can have its own menu bar button. For music, choose **Playlist Button** under **Settings → Home & Routines → Add Routine**: it needs only the playlist's link.

**Home Assistant:** make an automation with a Webhook trigger (ID `bento-lights-out`), then add a **Call a webhook** step:

```text
POST  http://homeassistant.local:8123/api/webhook/bento-lights-out
Content type: application/json
Body: {"room": "office"}
```

**HomeKit:** in Shortcuts, make a shortcut called `Goodnight` that sets your Goodnight scene, then add a **Run a Shortcut** step and pick it.

### Your own launcher commands

Point the launcher at a folder of scripts (**Settings → Command Bar**) and each one becomes a command you can search and run.

### Your own build

Bento is open source. If you want a feature that isn't here, the [contributing guide](CONTRIBUTING.md) explains how the app is put together, including how to add a new routine step.

## Privacy

Bento runs on your Mac and keeps your data there.

- No account, no analytics, no tracking.
- It goes online only for what you ask for: weather, currency rates, updates and AI model prices from this repository, the AI usage of tools you've signed into, and anything you point a routine at.
- Permissions are requested one at a time, from the feature that needs them. The full list and what each is for is in [docs/PERMISSIONS.md](docs/PERMISSIONS.md).

More detail in [docs/PRIVACY.md](docs/PRIVACY.md).

## Build it yourself

You need macOS 14 or newer on Apple silicon and the Xcode Command Line Tools. There's no Xcode project and no package dependencies.

```sh
git clone https://github.com/SantaDemolisher/bento.git
cd bento
./build.sh --dev      # builds "Bento (Dev)", which runs next to the real app
./build.sh --test     # runs the test suite
```

Publishing an update is one command, `Tools/release.sh`, which tests, builds, signs, tags and publishes a release that installed copies find and offer to install.

## Uninstall

Quit Bento from its menu, then drag it from Applications to the Bin. If you set up battery or fan control, turn **Manage charging with Bento** off in **Settings → Power** first so macOS's own settings are put back.

## Credits

Bento is built on [Vorssaint](https://github.com/vorssaint/vorssaint-utils), an excellent open-source Mac utility by its own author, and keeps its GPL-3.0 license. Bento is a separate app with its own name, icon and updates; it isn't an official Vorssaint build. See [TRADEMARKS.md](TRADEMARKS.md).

## License

[GPL-3.0-or-later](LICENSE). You're free to use, study, change and share Bento, and anything you share that's built on it stays open too.
