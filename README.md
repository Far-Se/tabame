![Tabame](https://raw.githubusercontent.com/far-se/tabame/main/resources/poster.svg)

<p align="center">

[![Downloads](https://img.shields.io/github/downloads/Far-Se/tabame/total?style=flat-square&label=Downloads&color=DA2531)](https://github.com/Far-Se/tabame/releases/latest)
[![Nightly Build](https://img.shields.io/badge/Nightly-Build-0637FB?style=flat-square)](https://github.com/Far-Se/tabame/releases/tag/nightly)
![Made with Flutter](https://img.shields.io/badge/made%20with-Flutter-02569B?style=flat-square&logo=flutter&logoColor=white)
![Windows](https://img.shields.io/badge/platform-Windows-0078D4?style=flat-square&logo=windows11&logoColor=white)
![Free](https://img.shields.io/badge/price-free-purple?style=flat-square)
![License](https://img.shields.io/github/license/Far-Se/tabame?style=flat-square)

</p>

<p align="center">
<a href="https://apps.microsoft.com/detail/9pd3c6hzf5lj?referrer=githubReadme"><img src="https://get.microsoft.com/images/en-us%20dark.svg" width="200"/></a>
</p>

**Tabame** (**TA**sk**BA**r **ME**nu) is a free, open-source Windows toolbox. It started as a taskbar replacement: a popup, opened with a hotkey, that lists your windows, audio and pinned apps and nothing else. Over time it grew into a launcher with a plugin system, a music player, screenshot, recording and drawing tools, window management, a password vault, an authenticator, an activity tracker, file tools and many small utilities.

It's written in Flutter by one person. At idle it uses about 20 MB of RAM and no CPU.

| | |
| --- | --- |
| **QuickMenu** | A popup with your taskbar, audio, media, tray and pinned apps. 55 designs. |
| **Launcher** | One search box for apps, files, windows, browser tabs, bookmarks, commands and plugins. 54 designs. |
| **QuickActions** | 90+ tools you can put on the QuickMenu, bind to a hotkey or run from the Launcher. |
| **Plugins** | 89 plugins in the official gallery. Write your own in Python, Node.js or Bun. |
| **Codebase** | About 285,000 lines of Dart in 700+ files, plus a native C++ Win32 plugin. |

---

## Contents

- [Install](#-install)
- [Getting started](#-getting-started)
- [QuickMenu](#%EF%B8%8F-quickmenu)
- [Launcher](#-launcher)
- [Plugins](#-plugins)
- [QuickActions](#-quickactions)
- [Window management](#-window-management)
- [Hotkeys](#%EF%B8%8F-hotkeys)
- [QuickClick](#%EF%B8%8F-quickclick)
- [Audio & music](#-audio--music)
- [Screen tools](#%EF%B8%8F-screen-tools)
- [Productivity](#-productivity)
- [Security](#-security)
- [Trktivity](#-trktivity)
- [Wizardly](#-wizardly)
- [Designs & themes](#-designs--themes)
- [Bugs, building & support](#-bugs-building--support)

---

## 📥 Install

**Microsoft Store (recommended).** Updates install automatically. [Get it here](https://apps.microsoft.com/detail/9pd3c6hzf5lj).

**ZIP.** Download the archive from [Releases](https://github.com/Far-Se/tabame/releases/latest), extract it anywhere and run `tabame.exe`. ZIP builds check for updates and roll back if an update fails.

Settings, plugins and logs are kept in Tabame's data folder. Find it from **Settings → Integration & Maintenance**.

**Uninstall** from **Windows Settings → Apps**, or from **Tabame → Settings → Config → Uninstall**.

## 🧭 Getting started

On first run a setup screen asks for your main settings and lets you preview the designs. Then pick hotkeys that suit each tool:

| Tool | Suggested trigger |
| --- | --- |
| **QuickMenu** (mostly mouse) | A mouse side button, or an extra mouse button bound to something like `Ctrl+Alt+Shift+F9`. Without spare buttons, `Win+Shift+Z`. |
| **Launcher** (keyboard) | `Win+Space`, `Win+Shift+A`, a double `Alt` tap or `Right Alt`. |
| **QuickClick** | `Right Alt` or `Alt+,`. |
| **FancyShot** | The QuickMenu key plus a mouse movement or a long hold. |

Tip: to switch windows without opening QuickMenu, bind a hotkey to **Start Launcher with Prefix** with the prefix `.`.

---

## 🎛️ QuickMenu

<table>
<tr>
<td width="33%" align="center"><img src="https://raw.githubusercontent.com/far-se/tabame/main/resources/quickmenu1.webp" width="100%"><br/><sub><b>55 designs</b>, each one customizable</sub></td>
<td width="33%" align="center"><img src="https://raw.githubusercontent.com/far-se/tabame/main/resources/quickmenu2.webp" width="100%"><br/><sub><b>Configurable layout</b> for each bar</sub></td>
<td width="33%" align="center"><img src="https://raw.githubusercontent.com/far-se/tabame/main/resources/quickmenu3.webp" width="100%"><br/><sub><b>QuickActions</b> on the top bar</sub></td>
</tr>
</table>

The popup that opens with your hotkey. Start typing in it to switch to the Launcher.

**Top bar.** Audio, media and the QuickAction buttons you choose. Also QuickLaunch groups (a button that opens a group of apps or Launcher results), the Desktop button and Settings.

| | Left click | Right click | Middle click | Scroll |
| --- | --- | --- | --- | --- |
| **Audio** | Devices & per-app volume | Switch output device | Mute | Volume |
| **Media** | Play / pause | Next | Previous | Volume |

**Taskbar.** Your open windows, each with its icon, a sound indicator, pinned state, monitor number, title, media controls and a close button.
- Right click: move to another desktop, pin, set a size, hook windows together, or force-close.
- Drag left or right: send it to another virtual desktop.
- Middle click: open the QuickSnap zone picker.
- Sort by monitor or by activity, or show only the current monitor. Rename window titles with regex.

**Bottom bar.** Time, weather, your real tray icons (hide, pin, click, or open their exe), pinned apps and files, and system stats (CPU/RAM, LibreHardwareMonitor, or Claude/Codex usage cards).

> If the menu draws incorrectly under heavy CPU load, right-click where the Tabame logo should be to force a full redraw.

---

## 🚀 Launcher

<table>
<tr>
<td width="33%" align="center"><img src="https://raw.githubusercontent.com/far-se/tabame/main/resources/launcher1.webp" width="100%"><br/><sub><b>54 designs</b> with light and dark palettes</sub></td>
<td width="33%" align="center"><img src="https://raw.githubusercontent.com/far-se/tabame/main/resources/launcher2.webp" width="100%"><br/><sub><b>Plugins</b> rendered inside the Launcher</sub></td>
<td width="33%" align="center"><img src="https://raw.githubusercontent.com/far-se/tabame/main/resources/launcher3.webp" width="100%"><br/><sub><b>Ctrl+K</b> actions on any result</sub></td>
</tr>
</table>

One search box. With no prefix it mixes apps, files and windows, with frequently used apps ranked first. A prefix narrows the search:

| Prefix | Searches | | Prefix | Searches |
| --- | --- | --- | --- | --- |
| `.` | Open windows | | `/` | QuickActions |
| `,` | Browser tabs | | `!` | Plugins |
| `>` `?` or space | Indexed files | | `$` | Function commands |
| `'` | Apps, bookmarks & CLI | | `*hk` | Your hotkeys |
| `app ` | Apps | | `b ` | Bookmarks |
| `d ` | Desktop files | | `r ` | Recent files |
| `n ` | Notion | | `o ` | Obsidian |
| `s ` | Steam games | | `t ` | Terminal profiles |
| `ws ` | Workspaces | | `auth ` | Authenticator codes |
| `ql ` | Quicklinks | | `timer ` | New timer |
| `m ` `m1`–`m5 ` | Media control | | `sp ` / `bm ` | Spotify / browser media |

**Built-in workspaces.** Some prefixes open a full tool inside the Launcher in place of a result list:

- `mp `: the music player (local and Subsonic).
- `cli `: CLI Book. Run saved commands with a live console, then stop, rerun, or run them again in a folder.
- `crypto ` / `stock `: watchlists with quotes and charts (CoinGecko, Yahoo Finance). Add a range like `1y`.
- `wiz `: the Wizardly file tools, e.g. `wiz rename`.
- `$theme`: edit Launcher designs, palettes, fonts and backdrops with a live preview.

**Function commands.** Type `$` to see them all:
`$c` calculator with chained steps and variables (`$c 75 | x * 20% | x - y`), `$t` timer (`$t 5 stretch`), `$tr` translate (`$tr hello from en to ro`), `$unit` unit conversion, `$cur` live currency rates, `$sys` power actions, `$design` switch design, `$reindex`, `$clear`.

**Paths.** Paste or type a Windows path to open the file or list a folder's contents. Quoted paths, `file:` links, network paths and `%ENV%` variables work. Add `~name` to search every subfolder for that name, e.g. `E:\Projects ~issues`.

**Tabs and sessions.**
- `Ctrl+T` opens a new tab. `Ctrl+1`–`9` and `Ctrl+Tab` switch tabs, and `Ctrl+W` closes one.
- `Ctrl+S` saves the session, so tabs and plugins stay open after the Launcher hides or Tabame restarts.
- `Alt+V` hides the Launcher and keeps its state.
- `Ctrl+Shift+T` switches the design.
- `Ctrl+F` focuses the search box.

**Also:** file and window previews, and an indexed file search with per-folder depth and file-type filters (Docs, Images, Code or your own extensions) that stays up to date. [Quicklinks](docs/quicklinks.md) save websites, folders and searches with parameters, e.g. `google flutter widgets`. Clipboard history and the authenticator work in the Launcher too.

---

## 🧩 Plugins

A plugin is a script (Python, Node.js or Bun) in its own folder. Tabame runs it in the background and exchanges JSON lines with it over stdin and stdout. There's no SDK and no build step. Drop the folder into `plugins\<id>` and reopen the Launcher.

Plugins can show lists, grids, detail views, tables, trees, timelines, charts, forms, chats and kanban boards. They can use OAuth and store secrets. Dependencies install automatically on first run: a `pip` list for Python, `package.json` for Node.js and Bun. Installed plugins update when the Launcher opens.

**Install and manage** plugins from the **PluginManager** QuickAction, which includes the gallery. The gallery has 89 plugins, including:

| Area | Plugins |
| --- | --- |
| **Dev** | GitHub, Linear, Docker, API Client, Can I Use, Crates.io, Tailwind CSS, JSON Query, Cron, Environment Variables, WinGet, fd File Search |
| **Google & Microsoft** | Gmail, Google Calendar, Google Drive, Microsoft 365 Agenda, Mail |
| **AI** | Ask Claude, AI Agent Glossary, Pins |
| **Media** | Spotify, Trakt, Simkl, MDBList, TV Shows, yt-dlp, FFmpeg Video Converter, GIF Search, qBittorrent |
| **Files & images** | PDF Tools, Image Resizer/Converter, Background Remover, Image Palette, Search by Image, Compare Folders, CSV Analyzer |
| **Everyday** | Weather, Timezone, Currency, Crypto, Stocks, DeepL, Google Translate, Reminders, Pomodoro, To-Do, Kanban, Notes, RSS, Hacker News |
| **System** | System Monitor, PC Specs, SysNet, BC Uninstaller, Bitwarden, Home Assistant, Discord |

**Browser connection.** The Tabame Connector extension for [Chrome](https://chromewebstore.google.com/detail/tabame-connector/affgkglfpdpkdfolkogkaplllgmmkhdd) and [Firefox](https://addons.mozilla.org/en-US/firefox/addon/tabame-connector-for-firefox/) gives Tabame access to browser tabs, browser media and browser scripts. Through your browser session it also runs **Ask Claude** (keyword `ask`), so you can use Claude without an API key. **AI Agent Glossary** (keyword `aask`) uses your Claude or Codex subscription. Both support saved prompts.

**Writing plugins with AI.** The full protocol is documented in [`skills/TABAME_PLUGIN_SKILL.md`](skills/) so an AI coding assistant can follow it. Describe the keyword, the results and the actions you want, and it can build the plugin. `plugins/echo`, `plugins/linear` and `plugins/caniuse` are good examples. In this repo, Claude Code's `tbm-plugin` skill does it for you.

**Share a plugin** by [opening a submission issue](https://github.com/Far-Se/tabame/issues/new?template=plugin_submission.md). Submissions are reviewed by hand before they're added to the gallery.

---

## ⚡ QuickActions

QuickActions are the building blocks of Tabame. Put them on the QuickMenu top bar, bind them to a hotkey, or search them with `/` in the Launcher.

| Group | Actions |
| --- | --- |
| **Launch & organize** | Launcher, QuickActions Menu, QuickLaunch, Apps, Bookmarks, CLI Book, Desktop Files, Notion, Obsidian, Memos, Workspaces, Window Layouts, Plugin Manager |
| **Audio & media** | Audio, Media Control, Music Player, Spotify, Browser Media, App Audio Control 1–5, Mic Mute |
| **Capture & visual** | FancyShot, FancyShot Browser, Photo Editor, Screen Draw, Screen Recording, Rewindly, Screen Ruler, Spotlight, OCR, QR Scanner, Color Picker, Instant Color Picker, Edit Color, Image Converter, Video Converter, Present Mode, Keystrokes, Emoji |
| **System** | Task Manager, Virtual Desktop, Toggle Taskbar, Toggle Desktop, Wallpaper Mode, Windows Theme, Hide Desktop Files, Toggle Hidden Files, Always Awake, Mouse Jiggler, Mouse Control, Brightness, Monitor Input, HDR, Bluetooth, Folder Icon, Pin Window, Block Keyboard, Shutdown Scheduler, Disk Cleanup |
| **Security** | Vault, Authenticator, Clipboard History |
| **Utilities** | Timers, Countdown, Reminders, Calculator, Time Zones, Currency Converter, Universal Converter, Translator, Weather, Custom Characters, [Text Snippets](docs/snippets.md), Dev Toolbox, Wallpapers, Subscriptions, Trktivity Today |
| **Dev & downloads** | ADB, Steam, yt-dlp, AI usage (Claude, Codex, Cursor, Grok, Antigravity, OpenCode) |
| **Tabame** | QuickMenu Design, Change Theme, QuickMenu Settings, Close on Focus Loss, Changelog |

---

## 🪟 Window management

- **QuickSnap**: start dragging a window and right-click to show snap zones, or middle-click a window in the QuickMenu. There's also a standalone zone picker.
- **Hooks**: link windows so that focusing one brings the others forward too, e.g. a chat window next to your editor.
- **Window Layouts & Workspaces**: save the position and size of a set of windows and restore them with one click.
- **Predefined sizes**: resize a window to a saved size from its right-click menu.
- **Virtual desktops**: move windows between desktops by dragging them in the taskbar.
- **Pin Window**: keep any window always on top.

![QuickSnap](https://raw.githubusercontent.com/far-se/tabame/main/resources/quicksnap.gif)

---

## ⌨️ Hotkeys

**Each hotkey has triggers, and each trigger runs a chain of actions.**

- **Triggers:** press, double press, hold for a set time, mouse movement in a direction, or a click inside a region of a window (pixels or %, from any corner).
- **Conditions:** only in a certain window (by title, exe or class), or only when a variable has a certain value.
- **Keys:** mouse buttons 4/5, double `Alt`, holding a modifier on its own, chords, and left or right modifiers.
- **Actions:** send keys, send a hotkey, run a Tabame function, set a variable, or send a click. Chain as many as you need.

For example, one key can open Tabame on a tap, jump to the previous window on a double tap, and switch desktops when you move the mouse while holding it. Hotkeys can be exported and imported. Mouse gestures run in native C++ to keep CPU use low.

---

## 🖱️ QuickClick

Control the mouse from the keyboard. A grid of two-letter cells covers the screen. Type a cell's letters and the cursor jumps there.

- Keys for left click, right click, drag and scrolling, and arrow keys for fine movement.
- **Zone mode** splits the screen into quadrants for more precise aim on large monitors.
- Move the grid between monitors, hide the grid lines, and open a key cheat sheet.
- You can change every key.

![QuickClick](https://raw.githubusercontent.com/far-se/tabame/main/resources/quickclick.gif)

---

<img src="https://raw.githubusercontent.com/far-se/tabame/main/resources/music_player.webp" align="right" width="240" alt="Music player">

## 🎶 Audio & music

- Switch output and input devices, set volume per app, and set a default volume per app that applies when it opens.
- Each app that's playing sound gets its own media controls. Choose which exes always show them.
- Make the Windows volume OSD smaller, hide its media section, or turn it off.
- **App Audio Control 1–5**: control specific players (YouTube Music, MusicBee, Namida and others). Drag to seek.

**Music player.** Built into the QuickMenu and the Launcher (`mp `).
- Plays local folders and Subsonic servers.
- Browse by artist, album or folder.
- Remembers your last 10 queues. Name a queue to keep it.

<br clear="right"/>

---

## 🖥️ Screen tools

**FancyShot.** Take a screenshot and annotate it right away. Save presets with a background, padding, rounded corners and a watermark to make screenshots ready to share. Copy the result or save it to disk. FancyShot Browser lists your past captures.

![FancyShot](https://raw.githubusercontent.com/far-se/tabame/main/resources/fancyshot.gif)

**Photo Editor.** The FancyShot editor, for any image file.
- Pen, highlighter, shapes and arrows.
- Rulers, numbered steps and callout balloons.
- Text and emoji.
- Blur, pixelate, or smart delete (removes a region and fills it in).

**Screen Draw.** Draw over the desktop, for presentations. Pen, shapes, arrows, rulers, guides, step markers, text, a live magnifier, blur and pixelate, and a grid.

![Screen Draw](https://raw.githubusercontent.com/far-se/tabame/main/resources/screen_draw.gif)

**Screen Recording.** Record a region, a monitor or a window to `.mp4`.
- Audio: system, microphone or both.
- Show or hide the cursor, and set the bitrate.
- Uses Windows Graphics Capture, or your own `ffmpeg` command.

**Rewindly.** Keeps a rolling recording of all your monitors so you can save the last few minutes after something has already happened.

**And:**
- **Spotlight**: dim and blur everything except a window or region.
- **Screen Ruler**: measure pixels and angles.
- **Color Picker**: an 11×11 zoom grid.
- **OCR**: copy text from the screen.
- **QR Scanner**: read QR codes on screen.
- **Keystrokes**: show your key presses on screen.
- **Present Mode**: dim the desktop and highlight the cursor.

---

## 📚 Productivity

- **Bookmarks**: folders, links and commands in groups with emoji labels. Type `b tabame` to jump to one.
- **Apps**: your apps, sorted into categories.
- **CLI Book**: saved terminal commands with parameters. Copy them, or run them in Tabame with a live console.
- **[Text Snippets](docs/snippets.md)**: tagged templates with placeholders and inputs, keyword expansion anywhere in Windows, and JSON import/export.
- **Quicklinks**: websites, searches, files and folders, with aliases.
- **Memos, Notion, Obsidian**: notes you can search from the QuickMenu or the Launcher.
- **Clipboard History**: keeps what you copy for as many days as you choose.
- **Reminders**: one-off, daily, weekday or every N days. Get a toast, a sound, or the message read aloud. Persistent reminders keep showing a warning until you dismiss them, useful for medication.
- **Timers & Countdown**: timers survive a restart.
- **Subscriptions**: track recurring payments and their total cost.

---

## 🔐 Security

- **Vault**: API keys and secrets, optionally encrypted with a password (PBE, AES-CBC). There's no recovery, so if you lose the password the data is gone.
- **Authenticator**: 2FA codes (OTP). Add accounts from a QR code or a backup file, with optional encryption.
- **Block Keyboard**: lock input while you clean the keyboard or step away.

---

## 📝 Trktivity

An optional activity tracker. It's off by default and keeps everything on your PC as plain JSON.

- Records key presses, mouse activity and, if you add filters, the focused app or window. Separates idle time from active time.
- Views: heat maps, half-hour activity charts, daily stats, focus tables by app and title, a timeline, and repeating focus/distraction patterns.
- Clean up window titles with regex per app. One switch turns all tracking off.

---

## ✨ Wizardly

File and folder tools. Open them from the Windows right-click menu or with `wiz ` in the Launcher.

| Tool | What it does |
| --- | --- |
| **Search Text** | Search inside files with regex, case and whole-word options, and exclude folders such as `node_modules`. |
| **Project Overview** | Count lines of code, comments and blank lines, by language, for a folder or a GitHub/GitLab repo. |
| **Batch Rename** | Rename with patterns, counters and lists, e.g. `IMG_20220725_121728.jpg` to `25 July 2022.jpg`. |
| **Folder Size** | Find what's using disk space and delete it. |
| **Context Menu Cleaner** | Turn off entries that apps added to the right-click menu. |
| **Wallpaper Scheduler** | Rotate wallpapers per monitor on a schedule. |
| **Image Tools** | Center images in bulk, or split an image into a grid. |
| **Hosts Editor** | Edit the `hosts` file (needs admin). |

---

## 🎨 Designs & themes

- **55 QuickMenu designs and 54 Launcher designs**: minimal, glass, retro, terminal, anime, shader-based CRT and liquid metal, Windows XP/98 and more.
- Light and dark palettes for each design, editable colors and fonts, and Blur, Acrylic or Glass backgrounds.
- Corner styles: rounded, squircle or bezel.
- Windows' light/dark theme can switch on a schedule.
- Add your own icon and a splash image above the menu.

---

## 🛠 Bugs, building & support

**Found a bug?** [Open an issue](https://github.com/Far-Se/tabame/issues). Attach a copy of `errors.log` from the data folder, with any tokens, private paths and clipboard contents removed.

**Build it yourself:**
1. Install Flutter for Windows and, in the Visual Studio Installer, the **ATL** component.
2. Run `flutter run -d windows`, or `flutter build windows` for a release build in `build\windows\x64\runner\Release`.

**Why Tabame exists.** I built it to learn Dart and Flutter. It was only meant to be the QuickMenu, but every time I used it I thought of something else to add.

If it's useful to you, you can [buy me a coffee](https://www.buymeacoffee.com/far.se) ☕
