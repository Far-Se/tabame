# v2.5.0 - 31 Dec 2026

## New Features

- Added tabs to the Launcher. `Ctrl+T` opens a tab, `Ctrl+1`-`Ctrl+9` jumps to one, `Ctrl+Tab` and `Ctrl+Shift+Tab` cycle through them, and `Ctrl+W` or a middle-click closes one.
- Added `Ctrl+S` in the Launcher to save the session. Saved tabs, plugins, and pages stay open when the Launcher is hidden or QuickMenu switches pages, and saved tab searches come back after a restart. A bookmark button in the search field saves the session too.
- Added the `Pins` Launcher plugin. Save links to boards, with descriptions, tags, and prices written by Claude Code or Codex.
- Typing or pasting a Windows path into the Launcher shows that file and its folder, or lists everything inside a folder. Quoted paths, `file:` links, network paths, and `%ENV%` variables all work.
- Add ` ~name` after a folder path, like `E:\Projects ~issues`, to search all its subfolders for files and folders with that name. Results show their path relative to the folder you typed.
- Reminders can now repeat.
- Every Launcher design shows the date and time in its footer or status bar.

## Improvements

- `Ctrl+F` moves focus to the Launcher search field from anywhere except an open dialog.
- The timer shortcut is now `$t` and the translate shortcut is `$tr`. The `$` command list shows each command's shortcut.
- Launcher hotkey results list the new tab and session shortcuts.
- Claude and Codex usage bars are split into segments, with a marker for the time elapsed or remaining in the usage window.
- New installs start with the `Explorer` design for QuickMenu and the Launcher.

## Fixes

- Fixed typing going nowhere when a Launcher tab was shown, including plugin tabs and tabs shown when the Launcher reopens.
- Fixed the Launcher window width for a tab opened while the Launcher is visible, and fixed the Launcher staying faded when a tab closed during the fade.
- Fixed time-only fields in plugin forms opening the time picker at the wrong time.
- Fixed the Timezone plugin failing to load zones such as `Etc/UTC`, `Etc/GMT+8`, and `Etc/GMT-14`.

# v2.4.0 - 27 Dec 2026

## New Features

- CLI Book now runs commands inside Tabame, with a live console for each run, from QuickMenu or the new `cli ` Launcher view. Stop or rerun a command, or run it again in a folder it ran in before. In the Launcher, text that matches no saved command can be run as typed.
- Added the `Music Player` to the Launcher (`mp `). Browse and play local or Subsonic music with the same player as QuickMenu.
- Added `Crypto` and `Stock` watchlists to the Launcher (`crypto `, `stock `). Search by name or ticker, browse market lists, and view quotes and interactive charts from CoinGecko and Yahoo Finance. Add a period like `1y` to set the chart range. Each market keeps its own reorderable watchlist and chart period.
- Added `Wizardly Tools` to the Launcher (`wiz `): Search Text, Folder Size, Rename Files, Project Overview, Hosts Editor, Context Menu, Wallpapers, and Image Tools. Open a tool directly with its keyword, such as `wiz rename`.
- Added Launcher theme settings (`$theme`). Switch designs and edit light and dark palettes, fonts, and backdrops with a live preview.
- Added `Ctrl+Shift+T` in the Launcher to switch designs from a searchable list.
- Added `Explorer` and `Afterglow` designs for QuickMenu and Launcher.

## Improvements

- The music player in QuickMenu and the Launcher keeps your last 10 queues. Name a queue to keep it permanently.
- A music library with a single folder opens that folder directly.
- Stopping a CLI Book command sends `Ctrl+C` first, like a terminal, then ends every process the command started. Commands still running when Tabame closes are ended too.
- `Run as Administrator` now also applies when Tabame starts with Windows.
- The Crypto plugin recognizes `XNO` and `NANO` (Nano) without a search lookup.

## Fixes

- Fixed file and folder pickers hiding QuickMenu and the Launcher, or opening behind them.
- Fixed focus not returning to the previous window after a Fancyshot capture.
- Fixed message boxes opening without keyboard focus.
- Fixed Tabame closing when the `Run as Administrator` UAC prompt was declined. It now keeps running without admin rights.
- Fixed Timezone plugin times for Central Asia Standard Time (Bishkek, Urumqi), which were one hour behind.
- Fixed Timezone plugin offsets for nine zones, including Caracas, Tehran, and Mexico City, that were 30 to 60 minutes off when timezone data could not be loaded.
- Fixed the Timezone plugin rejecting an IANA zone written after a time, such as `3 PM America/Sao_Paulo`.

# v2.3.0

## New Features

- Added `Umbra`, `Folio`, `Agenda`, `Rewind`, `Frontier`, and `Sprite` designs for QuickMenu and Launcher.
- Added `Ground Glass` and `Lodestone` Launcher designs and `Lamp` and `Void` QuickMenu designs.
- Added the `Reminders` Launcher plugin. Set reminders using phrases like `tomorrow 10AM` and hear the message read aloud when it’s due.
- Added the `Weather Board` and `Weather Forecast` Launcher plugins with hourly and seven-day forecasts.
- Added Quick Actions for tracking Antigravity, Cursor, Grok, and OpenCode Go usage, and expanded Claude and Codex usage tracking.

## Improvements

- Add Launcher results to QuickLaunch groups directly from the actions panel, with easier navigation and reordering. Empty QuickLaunch buttons are hidden.
- Enable disabled Quick Action buttons from their Launcher results.
- Find Launcher plugins by partial name or keyword, with matches at the beginning ranked first.

## Fixes

- Fixed dropped frames when opening QuickMenu on Windows by refreshing the render surface without resizing the window.
- Fixed certificate verification for weather plugin requests.
- Fixed currency conversion by updating the exchange-rate source and adding a fallback host.

# v2.2.0 - 21 Oct 2026

## New Features

- Added QuickLaunch buttons.
- Added `Browser Media` QuickAction button.
- Added Hotkeys Export.
- Added App results to File Search.
- Added Launcher Shortcut Info.
- Added Design Preview to the First Configuration Menu.
- Added GIF Search and PDF Tools plugins.

## Improvements

- Added `Alt+V` to hide the Launcher while preserving its state.
- Integrated Clipboard History natively into the Launcher.
- Improved Mouse Gestures to use significantly less CPU.
- Added auto-scrolling when dragging Quick Actions from QuickSettings.
- Added DateTime support to all Launcher designs.
- Changed the default Glass backdrop to `Blur`.
- Centralized the Changelog.

## Fixes

- Fixed Project Overview.
- Fixed QuickSnap Standalone.
- Fixed Microsoft Store roaming folder handling.
- Fixed Clipboard History entries.
- Fixed plugin installation for Microsoft Store users.
- Fixed Microsoft Store initial configuration.
- Fixed colors in the `Cyber` QuickMenu design.

# v2.1.0 - 1 Oct 2026

## UI

- Added Blur/Acrylic Background
- Fixed Issues with QuickMenu Focus
- Added Multiple Launcher/QuickMenu Designs
- Added QuickLinks to Launcher
- Added Squircles and Bezel QuickMenu/Launcher corners

## Plugins

- Added Pomodoro Timer
- Expanded Symbols Plugin

# v2.0 - 29 Sept 2026

## UI

Refactor the whole UI, added more QuickMenu Designs.

## Launcher

Added Launcher, that can be trigger by typing in QuickMenu. Plus plugins and a lot of new designs.

## QuickMenu

Redone the whole QuickMenu

## QuickActions

Adapted the modals, added multiple Quick Actions Buttons.

## Interface Settings

New Settings panel. Re-aranged and modernized all pages.

## Other features

QuickClick, Fancyshot capture/record, Screen Tools, and all the other features.

# v1.3 - 9 Nov 2022

## Reminders change

- Persistent Reminders: You will see a warning sign on QuickMenu when a persistent reminder triggers, its good for meds reminder.
- Periodic Reminders: It will trigger each X days. For example if you set each other 5 days since Monday, it will trigger on Saturday (+5 days) Thursday (+5 days) Tuesday, etc.

## QuickActions Improvement

All QuickActions Buttons are now listed in QuickActions Menu, easier rather than scrolling the TopBar on QuickMenu

### Added new QuickActions:

- CharMap: You can save custom characters or browse between currency, math characters or language accents.
- Shut Down Scheduler: You can schedule a shutdown.
- Memos: Save your memos.

## Wizardly Hosts Editor

Now you can edit Hosts file directly in Wizardly, you neeed to run Tabame with Admin Privilieges to save the file.

### Other:

Now timers save after restart

## Other Features and Changes

- Orbit Launcher Design (spacecraft guidance HUD).
- Move Window To Desktop done in PowerShell.
- Move Tasks above Trktivity.

# v1.2 - 25 Oct 2022

## **Added Fancyshot**

With Fancyshot you can make screenshots that are social media friendly. You can set custom background, round corners and padding, a company logo or a watermark and blur regions.
You can create Profiles so you only need to set it once.

## **Added QuickActions Menu**

You can add quick actions in a separate menu so it's easier to access. You can run commands, trigger special actions, manage volume and audio devices.

### **Added Predefined Sizes**

You can set a specific size to a window. Create a list of sizes from Settings -> Views then right click a window in QuickMenu and select the new size.

### **New Quick Actions Buttons:**

- Fancyshot - Screen Capture with editor.
- Bookmarks - See your saved Bookmarks.
- Countdown - A countdown for quick access.
- Timers - Create Quick Timers.
- QuickActionsMenu - A dedicated menu with Quick Actions.
- Close on Focus Loss - If you want to keep QuickMenu on screen, toggle this.

Added Persistent Reminders, good for pill reminders

## Fixes

- Hooks resizes maximized windows.
- Trktivity timeline not reseting/cleaning.
- Fix Double escape.
- Fancyshot copy transparency.
- Bookmarks wont open.

## Other Features and Changes

- Default profiles for Fancyshot.
- Fancyshot skew image.
- ESC closes QuickMenu.
- QuickActions PowerShell.
- QuickMenu timer, countdown, and bookmarks widgets.
- Two column right click menu.
- Move QuickMenu and QuickAction in the same tab.

# v1.1 - 29 Aug 2022

## **Added Views**

With Views you can place and resize a window on the screen based on a grid. It is like PowerToys FancyZone, but you can control everything with your mouse.

### **Added Hooks**

You can hook windows togheter, so when you focus the main one, other will appear on foreground as well. You can access this by right clicking a window in QuickMenu.

---

## **Added Audio Tab**

All Audio Settings were spread over all tabs so I've moved them on their own tab.

Now you can set which type is changed when you change default Audio device (Multimedia, Console, Communications)

Now you can set default Volume for apps, for example if you open a game, and usually you keep your volume at 25, you can set that automatically.

### Other Features:

- You can load GitHub and GitLab repositories directly from Project Overview.
- Change Hide Desktop Files: left click to toggle, right to hide, middle to show desktop files.
- Way faster Project Overview and Scan Folder because now it uses Queue.

### Fixes:

- Fixed Wizardly ContextMenu. For some people it crashed because the Registry Path was missing.

# v1.0 - 15 Aug 2022

### Public release with all main features implemented.
