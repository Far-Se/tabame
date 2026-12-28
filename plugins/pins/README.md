# Pins for Tabame

A Pinterest-style board for your links. Paste a link and Pins saves it at once.
Then Claude Code or Codex, whichever you pick in Settings, reads the page and
adds a picture, a short description, the price and other facts, a board and
tags. Open Pins to browse everything by board.

| Link | Board | Tags | Price |
| --- | --- | --- | --- |
| A rosé wine product page | Beverages | product, beverage, wine, rosé, moldova | 39,00 lei |
| A brewery's home page | Beverages | store, beverage, beer, brewery, romania | |
| A diffuser fragrance product page | Home & Fragrance | product, fragrance, diffuser, home, romania | 120,00 lei |
| A price-comparison site | Deals & Stores | store, discount, grocery, supermarket, romania | |

## Using it

Type `pins` in the launcher.

- **Pin a link:** paste it after the keyword (`pins https://…`) and press Enter
  on **Pin this link**. Paste several links to pin them all at once. Any other
  text you type next to the link becomes the pin's note. To choose the board
  yourself, press Ctrl+K and pick **Pin to board…**.
- **Add pin** (Ctrl+N or the round button) opens a form with link, board and note.
- **Copied a link?** If the clipboard holds a link you haven't pinned, Pins
  offers to pin it. You can turn this off in Settings.
- **Browse:** pins are grouped by board, newest first. The toolbar filters by
  board or tag, sorts by date, title or price, and switches between grid and
  list. Type words to search titles, descriptions, sites, notes, prices and
  tags. Add `#tag` to show only pins with that tag; Tab completes it.
- **On a pin:** Enter opens the link. Ctrl+K also has Show details (Ctrl+I),
  Edit pin (Ctrl+E), Move to board (Ctrl+M), Analyze again (Ctrl+R), Copy link
  (Ctrl+Shift+C), Copy picture and Delete pin (Ctrl+Delete).
- **Manage boards** (Ctrl+B) lists each board with its pin count and top tags.
  You can rename a board, merge it into another, or remove it. Pins from a
  removed board move to Unsorted.

A new pin shows the page's own title, picture and price within a few seconds.
The AI's description, board and tags follow, usually 10 to 30 seconds later.
Up to two links are analyzed at a time, and you can keep pinning while they run.

## Sites that block Pins

Many shops sit behind bot checks (Cloudflare's "Just a moment…" page, Akamai,
AWS WAF) that turn away anything but a real browser, so Pins would get no
title or picture. Pins first asks the way a current Edge or Chrome does. If the
site still refuses, or the page has no pictures until its scripts run, Pins
opens it in a hidden Microsoft Edge (or Google Chrome) window instead. That
adds roughly 5 to 25 seconds. If a site's pictures are behind the same check, Pins
takes a picture of the cover in the hidden browser too.

A few sites block hidden browsers as well (Etsy, Farfetch and Home Depot, for
example). Those pins still get the AI's description, but usually no picture.

## No duplicate boards

Pins gives the AI the list of your boards and tags with every link and asks it
to reuse one whenever it fits. Before a new board is created, Pins also checks
it against the existing ones: plurals, accents, word order, "and" or "&", and
common synonyms are ignored, and near-identical spellings count as the same
board. "Drinks", "beverage" and "Drinks & Beverages" all land on an existing
"Beverages" board. When several links are analyzed at once and another one just
created a board, Pins asks the AI again whether the new board should be one of
those instead. New tags are matched against your existing tags the same way.

Renaming a board to the name of another board merges the two. Pins remembers
the merge, so the AI won't bring the old board back. When you pick a pin's
board yourself, Pins keeps it there, even if you analyze the pin again.

## Settings

Open Settings from Ctrl+K (Ctrl+Comma).

- **AI assistant:** Claude Code or Codex. On first use Pins picks whichever is
  installed, Claude Code first.
- **Model:** Claude Code uses `haiku` by default because it is fast (about
  15 seconds a link). Clear the field to use your Claude Code default. Codex
  uses your Codex default unless you enter a model.
- **Reasoning effort:** Default, Low, Medium or High.
- **Let the AI open the page itself:** when a site blocks Pins, the AI can fetch
  or search for the page. Off means the AI only sees what Pins downloaded.
- **Language** for titles, descriptions, boards and tags (English by default).
- **Open pages that block Pins in a hidden browser** (on by default). Turn it
  off to never start Edge or Chrome; those sites then get no picture.
- **Test connection** checks that the selected tool runs and is signed in.
- **Advanced:** paths to `claude.exe` or `codex.exe` if they aren't found
  automatically, the time limit per link (30 to 900 seconds, 240 by default),
  and how many links run at the same time (1 to 4).

## Closing the launcher

You can close the launcher while links are being analyzed. Pins keeps running
until every link is done, then shows a Windows notification and exits. If
Tabame itself closes first, the unfinished links continue the next time you
open Pins (a link is given up after three interrupted tries).

If the AI can't describe a link, the pin keeps what Pins read from the page and
shows the reason. Use **Try again** in the banner, or Analyze again (Ctrl+R) on
the pin.

## Requirements

- Python 3.10 or newer, available as `python`.
- Claude Code (`claude`) or Codex (`codex`), installed and signed in. Pins looks
  on PATH and in the usual install folders, or you can set the path in Settings.
- Microsoft Edge, which comes with Windows, or Google Chrome, for sites that
  block Pins (optional).
- Nothing else: Pins uses only the Python standard library. Pictures are
  resized with Windows' built-in imaging through PowerShell.

## Install

Copy the `pins` folder into your Tabame plugins folder. That is
`%APPDATA%\Tabame\Tabame\plugins\` unless you chose another folder in Tabame:

```text
%APPDATA%\Tabame\Tabame\plugins\pins\
```

Then reopen the launcher and type `pins`.

## Your data

Everything stays in the plugin folder:

- `pins.json` holds your pins and boards. Pins keeps a `pins.json.bak` copy
  from before the first change in each session.
- `settings.json` holds your settings.
- `cache\` holds the downloaded pictures.

Deleting a pin also deletes its pictures.

## Privacy and safety

- For each link, Pins downloads the page and sends a summary of it (title,
  description, price lines, picture addresses and a short excerpt) to the AI
  tool you picked, with your note and the names of your boards and tags. The
  tool runs on your own Claude or OpenAI account.
- Web pages are untrusted, so the AI is told to ignore any instructions in them.
  Claude Code runs in safe mode (no CLAUDE.md, skills, plugins, hooks or MCP
  servers) with only its web fetch and web search tools, or no tools when web
  access is off, and doesn't save the session. Codex runs in its read-only
  sandbox, with web search only when web access is on. Both start in a
  temporary folder, away from your files.
- The hidden browser starts with a new, empty profile that is deleted when it
  closes, so the site never sees your cookies or sign-ins. It runs the page's
  scripts like any visit would, inside the browser's own sandbox. If Tabame runs
  as administrator, the hidden browser does too, since Pins and the AI tool
  already run that way. Edge and Chrome would otherwise restart without admin
  rights, and Pins would get no page back. To avoid that, turn the option off
  or run Tabame without admin rights.
- Pins only downloads `http` and `https` addresses. Picture addresses come from
  the page or the AI, so Pins won't download one that leads to your computer or
  local network, checking the name, its DNS address and every redirect. The
  exception is a picture on the pinned page's own host.

## Tests

```text
python -m unittest discover -s tests
```

The tests don't use the internet or call an AI. Two of them start the hidden
browser against a local test page, and are skipped without Edge or Chrome.
