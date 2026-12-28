#!/usr/bin/env python3
"""Pins: a Pinterest-style board of links for the Tabame launcher.

Type ``pins <link>`` (or press Add pin) and the link is saved at once. Pins
then reads the page itself and asks Claude Code or Codex (chosen in Settings)
to name it, describe it, pick a preview picture, find the price, and file it on
a board with tags. Opening the plugin shows every pin as a picture tile,
grouped by board. Boards and tags are de-duplicated (see pins_store.py).

Analysis runs on worker threads. While links are being analyzed the process
asks Tabame to keep it alive (``background retain``), so closing the launcher
does not lose work; a notification reports the result.

Protocol: newline-delimited JSON over stdin/stdout (TABAME_PLUGIN_SKILL.md).
"""

from __future__ import annotations

import json
import os
import re
import sys
import threading
import time
import traceback
import urllib.parse
import zlib
from collections import deque
from datetime import datetime
from typing import Any

import pins_ai
import pins_browser
import pins_fetch
from pins_store import (
    CACHE_DIR,
    PENDING_STATUSES,
    PIN_TYPES,
    PLUGIN_DIR,
    SORTS,
    UNSORTED,
    VIEWS,
    PinStore,
    clean_category_name,
    concept_key,
    domain_of,
    extract_urls,
    fold,
    load_settings,
    normalize_facts,
    normalize_price,
    normalize_settings,
    normalize_url,
    now_iso,
    save_settings,
    text_value,
    url_key,
)

HOME = "pins:home"
ADD_PAGE = "pins:add"
SETTINGS_PAGE = "pins:settings"
BOARDS_PAGE = "pins:boards"
BOARD_PREFIX = "pins:board:"
PIN_PREFIX = "pins:pin:"
EDIT_PREFIX = "pins:edit:"
UNSORTED_SLUG = "unsorted"
ALL = "*"
PAGE_SIZE = 60
MAX_AUTO_ATTEMPTS = 3
CLIPBOARD_REQUEST = "pins-clipboard"
IDLE_BEFORE_REFRESH = 0.9  # seconds without input before a background re-render
NATURAL_DIRECTION = {"recent": "desc", "title": "asc", "price": "asc"}

TYPE_ICONS = {
    "product": "cart",
    "store": "shop",
    "article": "document",
    "news": "document",
    "video": "video",
    "music": "music",
    "recipe": "note",
    "tool": "app",
    "software": "app",
    "repository": "code",
    "documentation": "book",
    "course": "book",
    "event": "calendar",
    "place": "location",
    "restaurant": "location",
    "travel": "map",
    "service": "globe",
    "company": "globe",
    "portfolio": "palette",
    "social": "people",
    "forum": "chat",
    "reference": "book",
    "game": "game",
    "image": "image",
    "document": "file",
    "other": "link",
}
PALETTE = ("#5B9BD5", "#E08E45", "#5FB884", "#C76BA8", "#CFAE45", "#8A7FD6", "#4FB3BF", "#D9675C", "#98AD4F", "#B88560")

STORE = PinStore()
LOCK = STORE.lock  # one re-entrant lock guards the store, settings, state and queue
SETTINGS: dict[str, Any] = load_settings()
SEND_LOCK = threading.Lock()
STOPPING = threading.Event()
REFRESH = threading.Event()

STATE: dict[str, Any] = {
    "route": [HOME],
    "query": "",
    "rev": 0,
    "limit": PAGE_SIZE,
    "board_filter": ALL,
    "tag_filter": ALL,
    "live": True,  # attached to a visible launcher
    "retained": False,  # we asked Tabame to keep the process when it closes
    "last_input": 0.0,
    "clipboard": "",
    "clipboard_done": set(),
    "add_seed": {},
    "form_errors": {},
    "settings_draft": None,
    "settings_notice": None,
    "notice_seq": 0,
    "testing": False,
}

QUEUE: deque[str] = deque()
RUNNING: dict[str, pins_ai.Job] = {}
WORKERS = {"count": 0}
BATCH: dict[str, Any] = {"total": 0, "done": 0, "ok": [], "failed": []}
CLI_CACHE: dict[tuple[str, str], tuple[float, str | None]] = {}


# ---------------------------------------------------------------------------
# Output


def log(message: str) -> None:
    try:
        sys.stderr.write(f"[pins] {message.rstrip()}\n")
        sys.stderr.flush()
    except (OSError, ValueError):
        pass


def send(payload: dict[str, Any]) -> None:
    data = (json.dumps(payload, ensure_ascii=False, separators=(",", ":")) + "\n").encode("utf-8", "replace")
    with SEND_LOCK:
        try:
            sys.stdout.buffer.write(data)
            sys.stdout.buffer.flush()
        except (OSError, ValueError):
            pass


def command(name: str, **fields: Any) -> None:
    send({"type": "command", "command": name, **fields})


def ui_command(name: str, **fields: Any) -> None:
    """UI commands are dropped by Tabame while detached; don't send them then."""

    if STATE["live"]:
        command(name, **fields)


def toast(text: str, style: str = "success") -> None:
    ui_command("toast", text=text, style=style)


def set_query(text: str) -> None:
    ui_command("setQuery", text=text)


def request_refresh() -> None:
    REFRESH.set()


# ---------------------------------------------------------------------------
# Small helpers


def plural(count: int, word: str, many: str | None = None) -> str:
    return f"{count} {word if count == 1 else (many or word + 's')}"


_MD_SPECIAL = re.compile(r"([\\`*_\[\]<>#|~])")


def md(value: Any) -> str:
    return _MD_SPECIAL.sub(r"\\\1", text_value(value))


def file_uri(path: str) -> str:
    absolute = os.path.abspath(path).replace("\\", "/")
    if not absolute.startswith("/"):
        absolute = "/" + absolute
    return "file://" + urllib.parse.quote(absolute, safe="/:")


def cache_file(name: str) -> str:
    return os.path.join(CACHE_DIR, os.path.basename(name)) if name else ""


def existing_file(name: str) -> str:
    path = cache_file(name)
    return path if path and os.path.isfile(path) else ""


def cover_path(pin: dict[str, Any]) -> str:
    return existing_file(pin.get("imageFile") or "")


def cover_uri(pin: dict[str, Any]) -> str:
    path = cover_path(pin)
    return file_uri(path) if path else ""


def human_date(value: Any) -> str:
    try:
        moment = datetime.fromisoformat(text_value(value))
    except ValueError:
        return text_value(value)
    now = datetime.now(moment.tzinfo) if moment.tzinfo else datetime.now()
    seconds = (now - moment).total_seconds()
    if seconds < 60:
        return "just now"
    if seconds < 3600:
        return f"{int(seconds // 60)} min ago"
    if seconds < 86400:
        return plural(int(seconds // 3600), "hour") + " ago"
    days = int(seconds // 86400)
    if days == 1:
        return "yesterday"
    if days < 7:
        return f"{days} days ago"
    return moment.strftime("%d %b %Y").lstrip("0")


def board_color(name: str) -> str:
    if not name or name == UNSORTED:
        return "#8B9099"
    return PALETTE[zlib.crc32(concept_key(name).encode("utf-8")) % len(PALETTE)]


def board_slug(name: str) -> str:
    if not name or name == UNSORTED:
        return UNSORTED_SLUG
    return concept_key(name).replace(" ", "-") or "board"


def board_from_slug(slug: str) -> str | None:
    if slug == UNSORTED_SLUG:
        return UNSORTED
    for name in STORE.category_names():
        if board_slug(name) == slug:
            return name
    return None


def board_of(pin: dict[str, Any]) -> str:
    return pin["category"] or UNSORTED


def display_title(pin: dict[str, Any]) -> str:
    return pin["title"] or pin["site"] or pin["domain"] or pin["url"]


def active_provider() -> str:
    return SETTINGS.get("provider") or "claude"


def provider_name(provider: str | None = None) -> str:
    return pins_ai.provider_label(provider or active_provider())


def locate_cli(provider: str | None = None, custom: str | None = None) -> str | None:
    """find_cli with a short cache: board renders ask on every keystroke."""

    provider = provider or active_provider()
    custom = SETTINGS.get(f"{provider}Path", "") if custom is None else custom
    key = (provider, custom)
    now = time.monotonic()
    cached = CLI_CACHE.get(key)
    if cached and now - cached[0] < 20:
        return cached[1]
    found = pins_ai.find_cli(provider, custom)
    CLI_CACHE[key] = (now, found)
    return found


def auto_pick_provider() -> None:
    """First run: use whichever CLI is installed so pins work right away."""

    if SETTINGS.get("provider"):
        return
    for name in ("claude", "codex"):
        if locate_cli(name, ""):
            SETTINGS["provider"] = name
            try:
                save_settings(SETTINGS)
            except OSError as error:
                log(f"settings could not be saved: {error}")
            return


def page_info(
    page_id: str,
    title: str,
    history: str = "none",
    breadcrumbs: list[dict[str, str]] | None = None,
    preserve: bool = True,
) -> dict[str, Any]:
    info: dict[str, Any] = {"id": page_id, "title": title, "history": history, "preserveState": preserve}
    if breadcrumbs:
        info["breadcrumbs"] = breadcrumbs
    return info


def crumb(page_id: str, label: str) -> dict[str, str]:
    return {"id": page_id, "label": text_value(label, 40)}


def int_value(value: Any, fallback: int = 0) -> int:
    try:
        return int(value)
    except (TypeError, ValueError):
        return fallback


# ---------------------------------------------------------------------------
# Searching and ordering


def search_terms(query: str) -> tuple[list[str], list[str]]:
    terms: list[str] = []
    tag_keys: list[str] = []
    for word in query.split():
        if word.startswith("#"):
            key = concept_key(word[1:])
            if key:
                tag_keys.append(key)
        else:
            folded = fold(word)
            if folded:
                terms.append(folded)
    return terms, tag_keys


def haystack(pin: dict[str, Any]) -> str:
    parts = [
        pin["title"],
        pin["site"],
        pin["domain"],
        pin["description"],
        board_of(pin),
        pin["note"],
        pin["url"],
        pin["type"],
        " ".join(pin["tags"]),
    ]
    if pin["price"]:
        parts.append(pin["price"]["text"])
    parts.extend(f"{fact['label']} {fact['value']}" for fact in pin["facts"])
    return fold(" ".join(part for part in parts if part))


def pin_matches(pin: dict[str, Any], terms: list[str], tag_keys: list[str]) -> bool:
    if tag_keys:
        keys = [concept_key(tag) for tag in pin["tags"]]
        for wanted in tag_keys:
            if not any(key == wanted or key.startswith(wanted) for key in keys):
                return False
    if terms:
        text = haystack(pin)
        return all(term in text for term in terms)
    return True


def has_price(pin: dict[str, Any]) -> bool:
    return bool(pin["price"]) and pin["price"].get("amount") is not None


def sorted_pins(pins: list[dict[str, Any]]) -> list[dict[str, Any]]:
    sort = SETTINGS["sort"]
    descending = SETTINGS["direction"] == "desc"
    if sort == "title":
        return sorted(pins, key=lambda pin: fold(display_title(pin)), reverse=descending)
    if sort == "price":
        priced = sorted((p for p in pins if has_price(p)), key=lambda p: p["price"]["amount"], reverse=descending)
        rest = sorted((p for p in pins if not has_price(p)), key=lambda p: p["created"], reverse=True)
        return priced + rest
    return sorted(pins, key=lambda pin: pin["created"], reverse=descending)


def board_groups(pins: list[dict[str, Any]], single: str | None = None) -> list[tuple[str, list[dict[str, Any]]]]:
    """Sections for the board: links being analyzed first, then one per board."""

    pending = [pin for pin in pins if pin["status"] in PENDING_STATUSES]
    settled = [pin for pin in pins if pin["status"] not in PENDING_STATUSES]
    groups: list[tuple[str, list[dict[str, Any]]]] = []
    if pending:
        groups.append(("Pinning now", sorted(pending, key=lambda pin: pin["created"], reverse=True)))
    if single is not None:
        if settled:
            groups.append((single, sorted_pins(settled)))
        return groups
    by_board: dict[str, list[dict[str, Any]]] = {}
    for pin in settled:
        by_board.setdefault(board_of(pin), []).append(pin)
    for name in sorted(by_board, key=lambda name: (name == UNSORTED, fold(name))):
        groups.append((name, sorted_pins(by_board[name])))
    return groups


# ---------------------------------------------------------------------------
# Items


def status_line(pin: dict[str, Any]) -> str:
    if pin["status"] == "queued":
        return f"_Waiting for {provider_name()}…_"
    if pin["status"] == "analyzing":
        return f"_{provider_name()} is reading this link…_"
    if pin["status"] == "failed":
        return f"**Couldn't analyze:** {md(pin['error'] or 'unknown error')}\n\nPress **Ctrl+R** to try again."
    return ""


def pin_subtitle(pin: dict[str, Any]) -> str:
    if pin["status"] == "queued":
        return "Waiting…"
    if pin["status"] == "analyzing":
        return "Analyzing…"
    if pin["status"] == "failed" and not pin["analyzedAt"]:
        return "Couldn't analyze"
    price = pin["price"]["text"] if pin["price"] else ""
    return " · ".join(part for part in (price, pin["site"] or pin["domain"]) if part)


def board_param(value: str = "", required: bool = True, label: str = "Board") -> dict[str, Any]:
    return {
        "id": "board",
        "type": "combobox",
        "label": label,
        "allowCustom": True,
        "required": required,
        "value": value,
        "placeholder": "Board name",
        "options": STORE.category_names(),
    }


def pin_actions(pin: dict[str, Any], in_detail: bool = False) -> list[dict[str, Any]]:
    pending = pin["status"] in PENDING_STATUSES
    actions: list[dict[str, Any]] = [{"id": "open", "title": "Open link", "icon": "open"}]
    if not in_detail:
        actions.append({"id": "details", "title": "Show details", "icon": "info", "shortcut": "ctrl+i"})
    actions += [
        {"id": "edit", "title": "Edit pin", "icon": "edit", "shortcut": "ctrl+e"},
        {
            "id": "move",
            "title": "Move to board…",
            "icon": "folder",
            "shortcut": "ctrl+m",
            "parameters": [board_param(label="Move to board")],
        },
    ]
    if pending:
        actions.append({"id": "stop", "title": "Stop analyzing", "icon": "close"})
    else:
        title = "Try again" if pin["status"] == "failed" else "Analyze again"
        actions.append({"id": "reanalyze", "title": title, "icon": "refresh", "shortcut": "ctrl+r"})
    actions.append({"id": "copy-link", "title": "Copy link", "icon": "copy", "shortcut": "ctrl+shift+c"})
    if cover_path(pin):
        actions.append({"id": "copy-image", "title": "Copy picture", "icon": "image"})
    actions.append(
        {
            "id": "delete",
            "title": "Delete pin",
            "icon": "trash",
            "shortcut": "ctrl+delete",
            "destructive": True,
            "confirm": {"title": "Delete this pin?", "message": display_title(pin), "confirmLabel": "Delete"},
        }
    )
    return actions


def pin_metadata(pin: dict[str, Any], compact: bool) -> list[dict[str, Any]]:
    rows: list[dict[str, Any]] = [{"label": "Board", "text": board_of(pin), "color": board_color(pin["category"])}]
    if pin["type"] and pin["type"] != "other":
        rows.append({"label": "Type", "text": pin["type"].capitalize(), "icon": TYPE_ICONS.get(pin["type"], "link")})
    if pin["tags"]:
        rows.append({"label": "Tags", "text": "  ".join("#" + tag for tag in pin["tags"]), "icon": "tag"})
    if pin["price"]:
        rows.append({"label": "Price", "text": pin["price"]["text"], "icon": "money"})
    for fact in pin["facts"][: 4 if compact else 8]:
        rows.append({"label": fact["label"], "text": fact["value"]})
    rows.append({"separator": True})
    rows.append({"label": "Link", "text": pin["domain"] or pin["url"], "url": pin["url"]})
    rows.append({"label": "Added", "text": human_date(pin["created"])})
    if not compact and pin["analyzedAt"]:
        by = provider_name(pin["provider"] or None) + (f" · {pin['model']}" if pin["model"] else "")
        rows.append({"label": "Analyzed", "text": f"{human_date(pin['analyzedAt'])} by {by}"})
    return rows


def pin_byline(pin: dict[str, Any]) -> str:
    parts = []
    if pin["price"]:
        parts.append(f"**{md(pin['price']['text'])}**")
    if pin["site"] or pin["domain"]:
        parts.append(md(pin["site"] or pin["domain"]))
    return " · ".join(parts)


def pin_preview(pin: dict[str, Any]) -> dict[str, Any]:
    parts = []
    cover = cover_uri(pin)
    if cover:
        parts.append(f"![]({cover})")
    parts.append("### " + md(display_title(pin)))
    byline = pin_byline(pin)
    if byline:
        parts.append(byline)
    if pin["description"]:
        parts.append(md(pin["description"]))
    if pin["note"]:
        parts.append("> " + md(pin["note"]))
    status = status_line(pin)
    if status:
        parts.append(status)
    return {"markdown": "\n\n".join(parts), "metadata": pin_metadata(pin, compact=True)}


def pin_item(pin: dict[str, Any], section: str | None, list_view: bool) -> dict[str, Any]:
    cover = cover_uri(pin)
    if cover:
        icon = cover
    elif pin["status"] in PENDING_STATUSES:
        icon = "sync"
    elif pin["status"] == "failed" and not pin["analyzedAt"]:
        icon = "warning"
    else:
        icon = TYPE_ICONS.get(pin["type"], "link")
    item: dict[str, Any] = {
        "id": pin["id"],
        "title": display_title(pin),
        "subtitle": pin_subtitle(pin),
        "icon": icon,
        "actions": pin_actions(pin),
        "preview": pin_preview(pin),
    }
    if section:
        item["section"] = section
    if list_view:
        accessories: list[Any] = []
        if pin["status"] in PENDING_STATUSES:
            accessories.append({"text": "Analyzing" if pin["status"] == "analyzing" else "Queued", "icon": "sync"})
        elif pin["status"] == "failed":
            accessories.append({"text": "Failed", "icon": "warning", "color": "#D9675C"})
        accessories.extend({"text": "#" + tag} for tag in pin["tags"][1:3])
        if accessories:
            item["accessories"] = accessories
    return item


def link_items(urls: list[str], note: str, list_view: bool) -> list[dict[str, Any]]:
    """Tiles for links pasted into the search field."""

    fresh = [url for url in urls if not STORE.find_by_url(url)]
    hint = (
        f"**Enter** saves it to your board. {provider_name()} then names it, picks a picture, "
        "finds the price and files it on the right board with tags."
    )
    if note:
        hint += f"\n\nYour note: {md(note)}"
    items: list[dict[str, Any]] = []
    section = "New pin" if len(fresh) == 1 else "New pins"
    if len(fresh) > 1:
        items.append(
            {
                "id": "new:all",
                "title": f"Pin {len(fresh)} links",
                "subtitle": ", ".join(domain_of(url) for url in fresh[:3]),
                "icon": "pin",
                "section": section,
                "preview": {"markdown": "### Pin all of these\n\n" + "\n".join(f"- `{url}`" for url in fresh) + "\n\n" + hint},
            }
        )
    for index, url in enumerate(urls):
        existing = STORE.find_by_url(url)
        if existing:
            items.append(pin_item(existing, "Already pinned", list_view))
            continue
        items.append(
            {
                "id": f"new:{index}",
                "title": "Pin this link",
                "subtitle": domain_of(url) or url,
                "icon": "pin",
                "section": section,
                "preview": {"markdown": f"### Pin this link\n\n`{url}`\n\n{hint}"},
                "actions": [
                    {"id": "pin", "title": "Pin this link", "icon": "pin"},
                    {
                        "id": "pin-to",
                        "title": "Pin to board…",
                        "icon": "folder",
                        "parameters": [board_param(label="Pin to board")],
                    },
                ],
            }
        )
    return items


# ---------------------------------------------------------------------------
# Frame pieces shared by the board pages


def board_toolbar(include_board_filter: bool) -> dict[str, Any]:
    filters: list[dict[str, Any]] = []
    if include_board_filter:
        boards = STORE.categories()
        options = [{"value": ALL, "label": "All boards"}]
        options += [{"value": entry["name"], "label": f"{entry['name']} ({entry['count']})"} for entry in boards]
        unsorted = sum(1 for pin in STORE.pins if not pin["category"])
        if unsorted:
            options.append({"value": UNSORTED, "label": f"{UNSORTED} ({unsorted})"})
        if STATE["board_filter"] not in {option["value"] for option in options}:
            STATE["board_filter"] = ALL
        filters.append({"id": "board", "label": "Board", "options": options, "value": STATE["board_filter"]})
    tags = STORE.tag_counts()[:40]
    if tags:
        options = [{"value": ALL, "label": "All tags"}] + [{"value": tag, "label": f"#{tag} ({count})"} for tag, count in tags]
        if STATE["tag_filter"] not in {option["value"] for option in options}:
            STATE["tag_filter"] = ALL
        filters.append({"id": "tag", "label": "Tag", "options": options, "value": STATE["tag_filter"]})
    return {
        "filters": filters,
        "sort": {
            "value": SETTINGS["sort"],
            "direction": SETTINGS["direction"],
            "options": [
                {"value": "recent", "label": "Date added"},
                {"value": "title", "label": "Title"},
                {"value": "price", "label": "Price"},
            ],
        },
        "view": {
            "value": SETTINGS["view"],
            "options": [
                {"value": "board", "label": "Board", "icon": "grid"},
                {"value": "list", "label": "List", "icon": "list"},
            ],
        },
    }


def operation_info() -> dict[str, Any] | None:
    active = len(RUNNING) + len(QUEUE)
    if not active:
        return None
    titles = []
    for pin_id in list(RUNNING)[:2]:
        pin = STORE.get(pin_id)
        if pin:
            titles.append(text_value(pin["title"] or pin["domain"], 48))
    detail = ("Reading " + ", ".join(titles)) if titles else "Starting…"
    if QUEUE:
        detail += f" · {len(QUEUE)} waiting"
    operation: dict[str, Any] = {
        "id": "analysis",
        "title": f"Pinning {plural(active, 'link')} with {provider_name()}",
        "detail": detail,
        "cancellable": True,
    }
    total = max(BATCH["total"], BATCH["done"] + active)
    if total > 1:
        operation["progress"] = max(0.0, min(1.0, BATCH["done"] / total))
    return operation


def board_banners() -> list[dict[str, Any]]:
    banners: list[dict[str, Any]] = []
    settings_action = {"id": "settings", "title": "Settings", "icon": "settings"}
    if STORE.load_warning:
        banners.append(
            {
                "id": "load-warning",
                "style": "error",
                "title": "Saved pins could not be read",
                "message": STORE.load_warning,
                "dismissible": True,
            }
        )
    if not locate_cli():
        configured = bool(SETTINGS.get("provider"))
        banners.append(
            {
                "id": "no-cli",
                "style": "warning",
                "title": f"{provider_name()} was not found" if configured else "No AI assistant found",
                "message": "Pins uses the Claude Code or Codex command-line tool to describe links. "
                "Install one, or set its path in Settings. Links you add are kept until then.",
                "actions": [settings_action],
            }
        )
    elif not SETTINGS.get("configured"):
        other = "Codex" if active_provider() == "claude" else "Claude Code"
        banners.append(
            {
                "id": "auto-provider",
                "style": "info",
                "title": f"Pins describes links with {provider_name()}",
                "message": f"It was found on this PC. You can switch to {other} or pick a model in Settings.",
                "dismissible": True,
                "actions": [settings_action],
            }
        )
    clip = STATE["clipboard"]
    if clip and clip not in STATE["clipboard_done"] and not STORE.find_by_url(clip):
        banners.append(
            {
                "id": "clip-" + format(zlib.crc32(clip.encode("utf-8")), "x"),
                "style": "info",
                "icon": "pin",
                "title": "Pin the link you copied?",
                "message": text_value(clip, 90),
                "dismissible": True,
                "actions": [{"id": "pin-clipboard", "title": "Pin it", "icon": "pin"}],
            }
        )
    failed = [pin for pin in STORE.pins if pin["status"] == "failed"]
    if failed and not QUEUE and not RUNNING:
        latest = max(failed, key=lambda pin: pin["updated"])
        banners.append(
            {
                "id": f"failed-{len(failed)}-{latest['id']}",
                "style": "warning",
                "title": f"{plural(len(failed), 'link')} couldn't be analyzed",
                "message": text_value(f"{latest['domain']}: {latest['error']}", 160),
                "dismissible": True,
                "actions": [{"id": "retry-failed", "title": "Try again", "icon": "refresh"}],
            }
        )
    return banners


def frame_actions(board: str | None = None) -> list[dict[str, Any]]:
    actions: list[dict[str, Any]] = [{"id": "add", "title": "Add pin", "icon": "add", "shortcut": "ctrl+n"}]
    if board and board != UNSORTED:
        others = [name for name in STORE.category_names() if name != board]
        actions.append(
            {
                "id": "rename-board",
                "title": f"Rename “{board}”…",
                "icon": "edit",
                "parameters": [{"id": "name", "type": "text", "label": "New name", "required": True, "value": board}],
            }
        )
        if others:
            actions.append(
                {
                    "id": "merge-board",
                    "title": f"Merge “{board}” into…",
                    "icon": "folder",
                    "parameters": [
                        {"id": "target", "type": "dropdown", "label": "Merge into", "required": True, "options": others}
                    ],
                }
            )
    actions.append({"id": "boards", "title": "Manage boards", "icon": "folder", "shortcut": "ctrl+b"})
    failed = sum(1 for pin in STORE.pins if pin["status"] == "failed")
    if failed:
        actions.append({"id": "retry-failed", "title": f"Try {plural(failed, 'failed link')} again", "icon": "refresh"})
    if QUEUE or RUNNING:
        actions.append({"id": "cancel-all", "title": "Stop analyzing", "icon": "close"})
    actions.append({"id": "settings", "title": "Settings", "icon": "settings", "shortcut": "ctrl+comma"})
    return actions


# ---------------------------------------------------------------------------
# Pages


def board_frame(rev: int, history: str, board: str | None = None, select_id: str | None = None) -> dict[str, Any]:
    """The home board (``board`` None) or one board's page."""

    list_view = SETTINGS["view"] == "list"
    query = STATE["query"]
    urls, note = extract_urls(query)
    has_more = False
    if urls:
        items = link_items(urls, note, list_view)
    else:
        terms, tag_keys = search_terms(query)
        scope = board if board is not None else (STATE["board_filter"] if STATE["board_filter"] != ALL else None)
        pins = [pin for pin in STORE.pins if pin_matches(pin, terms, tag_keys)]
        if scope is not None:
            pins = [pin for pin in pins if board_of(pin) == scope]
        if STATE["tag_filter"] != ALL:
            wanted = concept_key(STATE["tag_filter"])
            pins = [pin for pin in pins if wanted in {concept_key(tag) for tag in pin["tags"]}]
        items = []
        for name, group in board_groups(pins, scope):
            label = f"{name} · {len(group)}"
            for pin in group:
                items.append(pin_item(pin, label, list_view))
        if len(items) > STATE["limit"]:
            items = items[: STATE["limit"]]
            has_more = True

    if board is None:
        page = page_info(HOME, "Pins", history)
        placeholder = "Search pins or #tags, or paste a link to pin it"
    else:
        page = page_info(BOARD_PREFIX + board_slug(board), board, history, [crumb(HOME, "Pins"), crumb(BOARD_PREFIX + board_slug(board), board)])
        placeholder = f"Search {board}, or paste a link to pin it"

    if not STORE.pins:
        empty = {
            "icon": "pin",
            "title": "No pins yet",
            "hint": "Type “pins” and a link, or press Add pin. Pins saves it, and the AI adds a picture, the price, a board and tags.",
            "action": {"id": "add", "title": "Add pin", "icon": "add"},
        }
    elif board is not None and not query and STATE["tag_filter"] == ALL:
        empty = {"icon": "folder", "title": f"{board} is empty", "hint": "Pins you move here show up on this board."}
    else:
        empty = {
            "icon": "search",
            "title": "No pins match",
            "hint": "Try other words, or clear the filters.",
            "action": {"id": "clear-filters", "title": "Clear search and filters", "icon": "close"},
        }

    frame: dict[str, Any] = {
        "type": "render",
        "rev": rev,
        "view": "list" if list_view else "grid",
        "page": page,
        "placeholder": placeholder,
        "grid": {"columns": 4, "aspectRatio": 0.8},
        "preview": {"enabled": True, "resizable": True, "initialWidth": 330, "minWidth": 260, "maxWidth": 520},
        "toolbar": board_toolbar(include_board_filter=board is None),
        "banners": board_banners() if board is None else [],
        "floatingAction": {"id": "add", "title": "Add pin", "icon": "add"},
        "actions": frame_actions(board),
        "items": items,
        "hasMore": has_more,
        "empty": empty,
    }
    operation = operation_info()
    if operation:
        frame["operation"] = operation
    if select_id:
        frame["selectId"] = select_id
    return frame


def boards_frame(rev: int, history: str, select_id: str | None = None) -> dict[str, Any]:
    needle = fold(STATE["query"])
    items: list[dict[str, Any]] = []
    for entry in sorted(STORE.categories(), key=lambda entry: (-entry["count"], fold(entry["name"]))):
        name = entry["name"]
        top_tags = [tag for tag, _count in entry["tags"].most_common(4)]
        if needle and needle not in fold(name + " " + " ".join(top_tags)):
            continue
        others = [other for other in STORE.category_names() if other != name]
        actions: list[dict[str, Any]] = [
            {"id": "open", "title": "Open board", "icon": "open"},
            {
                "id": "rename",
                "title": "Rename…",
                "icon": "edit",
                "shortcut": "ctrl+e",
                "parameters": [{"id": "name", "type": "text", "label": "New name", "required": True, "value": name}],
            },
        ]
        if others:
            actions.append(
                {
                    "id": "merge",
                    "title": "Merge into…",
                    "icon": "folder",
                    "shortcut": "ctrl+m",
                    "parameters": [{"id": "target", "type": "dropdown", "label": "Merge into", "required": True, "options": others}],
                }
            )
        actions.append(
            {
                "id": "remove",
                "title": "Remove board",
                "icon": "trash",
                "shortcut": "ctrl+delete",
                "destructive": True,
                "confirm": {
                    "title": f"Remove “{name}”?",
                    "message": f"Its {plural(entry['count'], 'pin')} move to {UNSORTED}. No pin is deleted.",
                    "confirmLabel": "Remove board",
                },
            }
        )
        items.append(
            {
                "id": "board:" + board_slug(name),
                "title": name,
                "icon": board_color(name),
                "cells": {
                    "count": str(entry["count"]),
                    "tags": "  ".join("#" + tag for tag in top_tags),
                    "latest": human_date(entry["latest"]),
                },
                "actions": actions,
            }
        )
    unsorted = [pin for pin in STORE.pins if not pin["category"]]
    if unsorted and (not needle or needle in fold(UNSORTED)):
        latest = max(pin["created"] for pin in unsorted)
        items.append(
            {
                "id": "board:" + UNSORTED_SLUG,
                "title": UNSORTED,
                "icon": board_color(""),
                "cells": {"count": str(len(unsorted)), "tags": "", "latest": human_date(latest)},
                "actions": [{"id": "open", "title": "Open board", "icon": "open"}],
            }
        )
    frame: dict[str, Any] = {
        "type": "render",
        "rev": rev,
        "view": "table",
        "page": page_info(BOARDS_PAGE, "Boards", history, [crumb(HOME, "Pins"), crumb(BOARDS_PAGE, "Boards")]),
        "placeholder": "Filter boards",
        "columns": [
            {"id": "title", "label": "Board", "minWidth": 160},
            {"id": "count", "label": "Pins", "align": "end", "width": 64},
            {"id": "tags", "label": "Top tags", "minWidth": 180},
            {"id": "latest", "label": "Last added", "width": 120},
        ],
        "items": items,
        "actions": [
            {"id": "add", "title": "Add pin", "icon": "add", "shortcut": "ctrl+n"},
            {"id": "settings", "title": "Settings", "icon": "settings", "shortcut": "ctrl+comma"},
        ],
        "empty": {"icon": "folder", "title": "No boards yet", "hint": "Boards appear as the AI files your pins."},
    }
    if select_id:
        frame["selectId"] = select_id
    return frame


def pin_detail_frame(pin: dict[str, Any], history: str) -> dict[str, Any]:
    parts = []
    cover = cover_uri(pin)
    if cover:
        parts.append(f"![]({cover})")
    parts.append("# " + md(display_title(pin)))
    byline = pin_byline(pin)
    if byline:
        parts.append(byline)
    if pin["description"]:
        parts.append(md(pin["description"]))
    photos = [file_uri(path) for path in (existing_file(name) for name in pin["photoFiles"]) if path]
    if photos:
        parts.append(" ".join(f"![]({uri})" for uri in photos))
    if pin["note"]:
        parts.append("> " + md(pin["note"]))
    status = status_line(pin)
    if status:
        parts.append(status)
    page_id = PIN_PREFIX + pin["id"]
    board = board_of(pin)
    return {
        "type": "render",
        "rev": 0,
        "view": "detail",
        "page": page_info(
            page_id,
            text_value(display_title(pin), 60),
            history,
            [crumb(HOME, "Pins"), crumb(BOARD_PREFIX + board_slug(board), board), crumb(page_id, display_title(pin))],
        ),
        "detail": {"markdown": "\n\n".join(parts), "metadata": pin_metadata(pin, compact=False), "wide": True},
        "floatingAction": {"id": "open", "title": "Open link", "icon": "open"},
        "actions": pin_actions(pin, in_detail=True),
    }


def field_error(field: dict[str, Any]) -> dict[str, Any]:
    error = STATE["form_errors"].get(field["id"])
    if error:
        field["error"] = error
    return field


def add_frame(history: str) -> dict[str, Any]:
    seed = STATE["add_seed"]
    fields = [
        {
            "id": "url",
            "type": "text",
            "label": "Link",
            "required": True,
            "value": seed.get("url", ""),
            "placeholder": "https://…",
            "description": "Paste several links to pin them all.",
        },
        {
            "id": "board",
            "type": "combobox",
            "label": "Board",
            "allowCustom": True,
            "value": seed.get("board", ""),
            "placeholder": "Let the AI decide",
            "options": STORE.category_names(),
            "description": "Leave empty and the AI picks the best board, or starts a new one.",
        },
        {
            "id": "note",
            "type": "textarea",
            "label": "Note",
            "value": seed.get("note", ""),
            "placeholder": "Optional. Why you saved it; the AI reads it too.",
        },
    ]
    return {
        "type": "render",
        "rev": 0,
        "view": "form",
        "page": page_info(ADD_PAGE, "Add pin", history, [crumb(HOME, "Pins"), crumb(ADD_PAGE, "Add pin")], preserve=False),
        "form": {"title": "Add pin", "submitLabel": "Pin it", "fields": [field_error(field) for field in fields]},
        "actions": [{"id": "settings", "title": "Settings", "icon": "settings", "shortcut": "ctrl+comma"}],
    }


def edit_frame(pin: dict[str, Any], history: str) -> dict[str, Any]:
    tag_options = [tag for tag, _count in STORE.tag_counts()[:12]]
    fields = [
        {"id": "url", "type": "text", "label": "Link", "required": True, "value": pin["url"]},
        {"id": "title", "type": "text", "label": "Title", "value": pin["title"], "placeholder": pin["domain"]},
        {
            "id": "board",
            "type": "combobox",
            "label": "Board",
            "allowCustom": True,
            "value": pin["category"],
            "placeholder": UNSORTED,
            "options": STORE.category_names(),
            "description": "Pick a board or type a new one. A name that means the same as an existing board joins it.",
        },
        {
            "id": "tags",
            "type": "text",
            "label": "Tags",
            "value": ", ".join(pin["tags"]),
            "placeholder": "product, beverage, wine",
            "description": "Separated by commas." + (f" Often used: {', '.join(tag_options)}." if tag_options else ""),
        },
        {
            "id": "price",
            "type": "text",
            "label": "Price",
            "value": pin["price"]["text"] if pin["price"] else "",
            "placeholder": "39,00 lei",
        },
        {"id": "description", "type": "textarea", "label": "Description", "value": pin["description"]},
        {"id": "note", "type": "textarea", "label": "Your note", "value": pin["note"]},
    ]
    page_id = EDIT_PREFIX + pin["id"]
    return {
        "type": "render",
        "rev": 0,
        "view": "form",
        "page": page_info(
            page_id,
            "Edit pin",
            history,
            [crumb(HOME, "Pins"), crumb(PIN_PREFIX + pin["id"], display_title(pin)), crumb(page_id, "Edit")],
            preserve=False,
        ),
        "form": {
            "title": "Edit pin",
            "fields": [field_error(field) for field in fields],
            "buttons": [{"id": "save", "label": "Save"}, {"id": "reanalyze", "label": "Save and analyze again"}],
        },
    }


def settings_values() -> dict[str, Any]:
    draft = STATE["settings_draft"]
    if draft:
        return draft
    values = dict(SETTINGS)
    values["provider"] = active_provider()
    return values


def settings_frame(history: str) -> dict[str, Any]:
    values = settings_values()
    claude = locate_cli("claude", values.get("claudePath", ""))
    codex = locate_cli("codex", values.get("codexPath", ""))
    browser = pins_browser.find_browser()
    browser_name = {"edge": "Microsoft Edge", "chrome": "Google Chrome"}.get((browser or {}).get("kind", ""), "")

    def found(path: str | None) -> str:
        return path if path else "not found"

    fields: list[dict[str, Any]] = [
        {
            "id": "provider",
            "type": "radio",
            "label": "Describe links with",
            "section": "ai",
            "value": values["provider"],
            "options": [{"value": "claude", "label": "Claude Code"}, {"value": "codex", "label": "Codex"}],
            "description": f"Claude Code: {found(claude)}\nCodex: {found(codex)}",
        },
        {
            "id": "claudeModel",
            "type": "combobox",
            "label": "Claude model",
            "section": "ai",
            "allowCustom": True,
            "value": values.get("claudeModel", ""),
            "placeholder": "Your Claude Code default",
            "options": [
                {"value": "haiku", "label": "haiku (fastest, cheapest)"},
                {"value": "sonnet", "label": "sonnet"},
                {"value": "opus", "label": "opus"},
                {"value": "fable", "label": "fable"},
            ],
            "description": "Leave empty to use your Claude Code default. haiku is plenty for describing links.",
            "visibleWhen": {"field": "provider", "equals": "claude"},
        },
        {
            "id": "codexModel",
            "type": "text",
            "label": "Codex model",
            "section": "ai",
            "value": values.get("codexModel", ""),
            "placeholder": "Your Codex default",
            "visibleWhen": {"field": "provider", "equals": "codex"},
        },
        {
            "id": "effort",
            "type": "dropdown",
            "label": "Reasoning effort",
            "section": "ai",
            "value": values.get("effort", "default"),
            "options": [
                {"value": "default", "label": "Default"},
                {"value": "low", "label": "Low (fastest)"},
                {"value": "medium", "label": "Medium"},
                {"value": "high", "label": "High"},
            ],
        },
        {
            "id": "webAccess",
            "type": "checkbox",
            "label": "Let the AI open the page itself when Pins can't read it",
            "section": "ai",
            "value": values.get("webAccess", True),
            "description": "Helps with sites that block downloads. Claude Code only gets its web fetch and search "
            "tools; Codex runs in its read-only sandbox with web search.",
        },
        {
            "id": "language",
            "type": "text",
            "label": "Language for titles, descriptions, boards and tags",
            "section": "ai",
            "value": values.get("language", "English"),
            "placeholder": "English",
        },
        {
            "id": "browser",
            "type": "checkbox",
            "label": "Open pages that block Pins in a hidden browser",
            "section": "board",
            "value": values.get("browser", True),
            "description": (
                f"Many shops only show their pages to real browsers. Pins then loads the page in {browser_name}, "
                "hidden, with an empty temporary profile, so your cookies and sign-ins are never used. "
                "It takes a few extra seconds."
                if browser_name
                else "Needs Microsoft Edge or Google Chrome, and neither was found."
            ),
        },
        {
            "id": "clipboard",
            "type": "checkbox",
            "label": "Offer to pin a link I copied",
            "section": "board",
            "value": values.get("clipboard", True),
        },
        {
            "id": "notify",
            "type": "checkbox",
            "label": "Notify me when links finish after the launcher is closed",
            "section": "board",
            "value": values.get("notify", True),
        },
        {
            "id": "claudePath",
            "type": "text",
            "label": "Claude Code executable",
            "section": "advanced",
            "value": values.get("claudePath", ""),
            "placeholder": claude or "claude.exe",
            "description": "Leave empty to find it automatically.",
            "visibleWhen": {"field": "provider", "equals": "claude"},
        },
        {
            "id": "codexPath",
            "type": "text",
            "label": "Codex executable",
            "section": "advanced",
            "value": values.get("codexPath", ""),
            "placeholder": codex or "codex.exe",
            "description": "Leave empty to find it automatically.",
            "visibleWhen": {"field": "provider", "equals": "codex"},
        },
        {
            "id": "timeout",
            "type": "number",
            "label": "Time limit per link (seconds)",
            "section": "advanced",
            "value": values.get("timeout", 240),
            "min": 30,
            "max": 900,
        },
        {
            "id": "parallel",
            "type": "number",
            "label": "Links analyzed at the same time",
            "section": "advanced",
            "value": values.get("parallel", 2),
            "min": 1,
            "max": 4,
        },
    ]
    frame: dict[str, Any] = {
        "type": "render",
        "rev": 0,
        "view": "form",
        "page": page_info(SETTINGS_PAGE, "Settings", history, [crumb(HOME, "Pins"), crumb(SETTINGS_PAGE, "Settings")], preserve=False),
        "form": {
            "title": "Pins settings",
            "sections": [
                {"id": "ai", "title": "AI assistant", "description": "Pins runs this command-line tool in the background to describe each link."},
                {"id": "board", "title": "Pinning"},
                {"id": "advanced", "title": "Advanced", "collapsible": True},
            ],
            "fields": fields,
            "buttons": [{"id": "save", "label": "Save"}, {"id": "test", "label": "Test connection"}],
        },
        "actions": [{"id": "open-folder", "title": "Open the Pins folder", "icon": "folder"}],
    }
    notice = STATE["settings_notice"]
    if notice:
        frame["banners"] = [{"id": f"notice-{STATE['notice_seq']}", "dismissible": True, **notice}]
    return frame


# ---------------------------------------------------------------------------
# Routing


def current_route() -> str:
    return STATE["route"][-1] if STATE["route"] else HOME


def is_board_route(route: str) -> bool:
    return route in (HOME, BOARDS_PAGE) or route.startswith(BOARD_PREFIX)


def render_route(route: str, rev: int = 0, history: str = "none", refresh: bool = False, select_id: str | None = None) -> None:
    if route == HOME:
        send(board_frame(rev, history, None, select_id))
    elif route.startswith(BOARD_PREFIX):
        board = board_from_slug(route[len(BOARD_PREFIX) :])
        if board is None:
            reset_home(rev)
            return
        send(board_frame(rev, history, board, select_id))
    elif route == BOARDS_PAGE:
        send(boards_frame(rev, history, select_id))
    elif route.startswith(PIN_PREFIX):
        pin = STORE.get(route[len(PIN_PREFIX) :])
        if pin is None:
            reset_home(rev)
            return
        send(pin_detail_frame(pin, history))
    elif refresh:
        return  # never re-render a form under the user's hands
    elif route.startswith(EDIT_PREFIX):
        pin = STORE.get(route[len(EDIT_PREFIX) :])
        if pin is None:
            reset_home(rev)
            return
        send(edit_frame(pin, history))
    elif route == ADD_PAGE:
        send(add_frame(history))
    elif route == SETTINGS_PAGE:
        send(settings_frame(history))
    else:
        reset_home(rev)


def reset_home(rev: int = 0, select_id: str | None = None) -> None:
    STATE["route"] = [HOME]
    send(board_frame(rev, "replace", None, select_id))


def clear_query() -> None:
    STATE["limit"] = PAGE_SIZE
    if STATE["query"]:
        STATE["query"] = ""
        set_query("")


def go(route: str, history: str = "push", select_id: str | None = None, keep_query: bool = False) -> None:
    stack = STATE["route"]
    if route in stack:
        del stack[stack.index(route) + 1 :]
    elif history == "replace" and stack:
        stack[-1] = route
    else:
        stack.append(route)
    if not keep_query:
        clear_query()
    render_route(route, 0, history, select_id=select_id)


def go_back(select_id: str | None = None) -> None:
    stack = STATE["route"]
    if len(stack) > 1:
        stack.pop()
    clear_query()
    render_route(current_route(), 0, "none", select_id=select_id)


def leave_forms() -> None:
    STATE["form_errors"] = {}
    STATE["settings_draft"] = None
    STATE["settings_notice"] = None


def on_back(message: dict[str, Any]) -> None:
    target = text_value(message.get("toPageId"))
    stack = STATE["route"]
    if target and target in stack:
        del stack[stack.index(target) + 1 :]
    elif target:
        STATE["route"] = [HOME] if target == HOME else [HOME, target]
    elif len(stack) > 1:
        stack.pop()
    leave_forms()
    clear_query()
    render_route(current_route(), 0, "none")


def on_navigate(message: dict[str, Any]) -> None:
    target = text_value(message.get("targetPageId")) or HOME
    leave_forms()
    go(target, "push")


# ---------------------------------------------------------------------------
# Analysis queue


def has_work() -> bool:
    return bool(QUEUE or RUNNING)


def enqueue(pin: dict[str, Any], reset_attempts: bool = False) -> bool:
    pin_id = pin["id"]
    if pin_id in RUNNING or pin_id in QUEUE:
        return False
    pin["status"] = "queued"
    pin["error"] = ""
    if reset_attempts:
        pin["attempts"] = 0
    QUEUE.append(pin_id)
    BATCH["total"] += 1
    return True


def ensure_workers() -> None:
    with LOCK:
        if STOPPING.is_set():
            return
        while WORKERS["count"] < SETTINGS["parallel"] and WORKERS["count"] - len(RUNNING) < len(QUEUE):
            WORKERS["count"] += 1
            threading.Thread(target=worker, name="pins-worker", daemon=True).start()
        if has_work() and STATE["live"] and not STATE["retained"]:
            # Keep this process (and its queue) alive when the launcher closes.
            command("background", retain=True)
            STATE["retained"] = True


def resume_pending() -> None:
    with LOCK:
        changed = False
        for pin in STORE.pins:
            if pin["status"] not in PENDING_STATUSES:
                continue
            changed = True
            if pin["attempts"] >= MAX_AUTO_ATTEMPTS:
                pin["status"] = "failed"
                pin["error"] = f"Stopped after {MAX_AUTO_ATTEMPTS} attempts."
            else:
                pin["status"] = "queued"
                enqueue(pin)
        if changed:
            STORE.save()
    ensure_workers()


def worker() -> None:
    drained = False
    while True:
        with LOCK:
            if STOPPING.is_set() or not QUEUE:
                WORKERS["count"] -= 1
                drained = not STOPPING.is_set() and not QUEUE and not RUNNING and WORKERS["count"] == 0
                break
            pin_id = QUEUE.popleft()
            pin = STORE.get(pin_id)
            if pin is None:
                continue
            job = pins_ai.Job()
            RUNNING[pin_id] = job
            pin["status"] = "analyzing"
            pin["attempts"] += 1
            pin["error"] = ""
            STORE.save()
        request_refresh()
        try:
            analyze_pin(pin_id, job)
        except Exception as error:  # noqa: BLE001 - every failure becomes a visible pin error
            if not isinstance(error, (pins_ai.AnalysisError, pins_fetch.FetchError)):
                log(traceback.format_exc())
            fail_pin(pin_id, error, job)
        finally:
            with LOCK:
                RUNNING.pop(pin_id, None)
                BATCH["done"] += 1
            request_refresh()
    if drained:
        on_drained()


def apply_page_basics(pin: dict[str, Any], page: dict[str, Any]) -> None:
    final = text_value(page.get("finalUrl"))
    if final and url_key(final) != url_key(pin["url"]):
        pin["finalUrl"] = final
    if not pin["title"]:
        pin["title"] = text_value(page.get("title"), 160)
    if not pin["site"]:
        pin["site"] = text_value(page.get("siteName"), 80)
    if not pin["description"]:
        pin["description"] = text_value(page.get("description"), 900)
    if not pin["price"]:
        structured = page.get("price") or {}
        if structured.get("amount") is not None:
            pin["price"] = normalize_price({"amount": structured["amount"], "currency": structured.get("currency", "")})


def discard_files(names: list[str]) -> None:
    for name in names:
        path = existing_file(name)
        if path:
            try:
                os.remove(path)
            except OSError:
                pass


def cancel_jobs(jobs: list[pins_ai.Job]) -> None:
    """Killing a CLI process tree can take a moment; never block the UI on it."""

    for job in jobs:
        threading.Thread(target=job.cancel, name="pins-cancel", daemon=True).start()


def unique(values: list[str]) -> list[str]:
    result: list[str] = []
    for value in values:
        if value and value not in result:
            result.append(value)
    return result


def read_answer(answer: dict[str, Any], page: dict[str, Any]) -> dict[str, Any]:
    pin_type = text_value(answer.get("type")).lower()
    if pin_type not in PIN_TYPES:
        pin_type = "other"
    tags = [tag for tag in (answer.get("tags") or []) if isinstance(tag, str)]
    if pin_type != "other":
        # The first tag is always the kind of page ("product", "store"...).
        type_key = concept_key(pin_type)
        tags = [pin_type] + [tag for tag in tags if concept_key(tag) != type_key]
    price = normalize_price(answer.get("price"))
    structured = page.get("price") or {}
    if price is not None:
        if price["amount"] is None and structured.get("amount") is not None:
            price["amount"] = float(structured["amount"])
        if not price["currency"] and structured.get("currency"):
            price["currency"] = text_value(structured["currency"], 8).upper()
    elif structured.get("amount") is not None:
        price = normalize_price({"amount": structured["amount"], "currency": structured.get("currency", "")})
    image = text_value(answer.get("image"))
    images = [text_value(url) for url in (answer.get("images") or []) if isinstance(url, str)]
    return {
        "title": text_value(answer.get("title"), 160),
        "site": text_value(answer.get("site_name"), 80),
        "description": text_value(answer.get("description"), 900),
        "type": pin_type,
        "category": clean_category_name(answer.get("category")),
        "tags": tags,
        "price": price,
        "facts": normalize_facts(answer.get("facts"))[:6],
        "image": image if pins_fetch.is_public_web_url(image) else "",
        "images": [url for url in images if pins_fetch.is_public_web_url(url)][:4],
    }


def recheck_board(pin_id: str, result: dict[str, Any], seen: set[str], settings: dict[str, Any], job: pins_ai.Job) -> None:
    """Avoid twin boards from links analyzed in parallel (see pins_ai.pick_board)."""

    with LOCK:
        pin = STORE.get(pin_id)
        if pin is None or pin["lockedCategory"] or not result["category"]:
            return
        current = STORE.category_names()
        proposed = STORE.resolve_category(result["category"])
        newcomers = [name for name in current if name not in seen]
        if not proposed or proposed in current or not newcomers:
            return
    summary = "\n".join(
        f"{label}: {value}"
        for label, value in (
            ("Title", result["title"]),
            ("Site", result["site"]),
            ("Type", result["type"]),
            ("Tags", ", ".join(result["tags"])),
            ("Description", text_value(result["description"], 300)),
        )
        if value
    )
    try:
        choice = clean_category_name(pins_ai.pick_board(settings, summary, proposed, current, job))
    except pins_ai.AnalysisError as error:
        if job.cancelled:
            raise
        log(f"board re-check failed, keeping “{proposed}”: {pins_ai.describe_error(error)}")
        return
    if choice:
        result["category"] = choice


def analyze_pin(pin_id: str, job: pins_ai.Job) -> None:
    with LOCK:
        pin = STORE.get(pin_id)
        if pin is None:
            return
        url, note = pin["url"], pin["note"]
        settings = dict(SETTINGS)
        settings["provider"] = settings.get("provider") or "claude"
        had_cover = bool(cover_path(pin))

    # Stage 1: read the page ourselves; show its title and picture right away.
    def track(process: Any) -> None:
        with job.lock:
            job.process = process
            cancelled = job.cancelled
        if cancelled and process is not None:
            pins_browser.kill_tree(process)

    use_browser = bool(settings.get("browser", True))
    page = pins_fetch.fetch_page(url, use_browser=use_browser, track=track, cancelled=lambda: job.cancelled)
    if page.get("via") == "browser":
        log(f"read {url} with the browser")
    if job.cancelled:
        raise pins_ai.AnalysisError("Cancelled.")
    referer = text_value(page.get("finalUrl")) or url
    candidates = [image["url"] for image in page.get("images") or []]
    with LOCK:
        pin = STORE.get(pin_id)
        if pin is None:
            return
        apply_page_basics(pin, page)
        pin["updated"] = now_iso()
        STORE.save()
    request_refresh()
    if not had_cover and candidates:
        early = pins_fetch.cache_images(
            CACHE_DIR,
            pin_id,
            candidates[:4],
            [],
            referer,
            max_photos=0,
            browser_cover=use_browser,
            track=track,
            cancelled=lambda: job.cancelled,
        )
        if job.cancelled:
            discard_files([early["cover"]])
            raise pins_ai.AnalysisError("Cancelled.")
        if early["cover"]:
            with LOCK:
                pin = STORE.get(pin_id)
                if pin is None:
                    pins_fetch.remove_pin_files(CACHE_DIR, pin_id)
                    return
                if not cover_path(pin):
                    pin["imageFile"], pin["image"] = early["cover"], early["coverUrl"]
                    pin["updated"] = now_iso()
                    STORE.save()
            request_refresh()
    with LOCK:
        categories = [(entry["name"], entry["count"]) for entry in STORE.categories()]
        tags = STORE.tag_counts()
        current = STORE.get(pin_id)
        has_cover = bool(current and cover_path(current))

    # Stage 2: the AI names, describes, prices and files it.
    if not pins_ai.find_cli(settings["provider"], settings.get(f"{settings['provider']}Path", "")):
        raise pins_ai.AnalysisError(f"{provider_name(settings['provider'])} is not installed or its path is wrong (see Settings).")
    prompt = pins_ai.build_prompt(
        url,
        pins_fetch.build_digest(page),
        pins_fetch.page_is_useful(page),
        text_value(page.get("error")),
        categories,
        tags,
        settings.get("language") or "English",
        bool(settings.get("webAccess", True)),
        note,
    )
    answer, info = pins_ai.analyze(settings, prompt, job)
    if job.cancelled:
        raise pins_ai.AnalysisError("Cancelled.")
    result = read_answer(answer, page)
    recheck_board(pin_id, result, {name for name, _count in categories}, settings, job)

    covers = unique([result["image"], *candidates])
    structured_photos = [image["url"] for image in page.get("images") or [] if image.get("source") == "structured data"]
    photos = unique([*result["images"], *structured_photos])
    cached = pins_fetch.cache_images(
        CACHE_DIR,
        pin_id,
        covers[:6],
        photos[:8],
        referer,
        max_photos=3,
        browser_cover=use_browser and not has_cover,
        track=track,
        cancelled=lambda: job.cancelled,
    )
    if job.cancelled:
        discard_files([cached["cover"], *cached["photos"]])
        raise pins_ai.AnalysisError("Cancelled.")

    with LOCK:
        pin = STORE.get(pin_id)
        if pin is None:
            pins_fetch.remove_pin_files(CACHE_DIR, pin_id)
            return
        pin["title"] = result["title"] or pin["title"]
        pin["site"] = result["site"] or pin["site"]
        pin["description"] = result["description"] or pin["description"]
        pin["type"] = result["type"]
        if not pin["lockedCategory"]:
            pin["category"] = STORE.resolve_category(result["category"])
        pin["tags"] = STORE.resolve_tags(result["tags"], limit=8)
        pin["price"] = result["price"] or pin["price"]
        pin["facts"] = result["facts"]
        if cached["cover"]:
            pin["imageFile"], pin["image"] = cached["cover"], cached["coverUrl"]
        pin["photoFiles"], pin["photos"] = cached["photos"], cached["photoUrls"]
        keep = {name for name in (pin["imageFile"], *pin["photoFiles"]) if name}
        pins_fetch.remove_pin_files(CACHE_DIR, pin_id, keep)
        pin["status"] = "ready"
        pin["error"] = ""
        pin["attempts"] = 0
        pin["provider"] = settings["provider"]
        pin["model"] = text_value(info.get("model"), 60)
        pin["analyzedAt"] = pin["updated"] = now_iso()
        STORE.consolidate()
        STORE.save()
        board = board_of(pin)
        BATCH["ok"].append((display_title(pin), board))
        toast(f"Pinned to {board}: {text_value(display_title(pin), 60)}")


def fail_pin(pin_id: str, error: BaseException, job: pins_ai.Job) -> None:
    with LOCK:
        if STOPPING.is_set():
            return  # shutting down: the pin stays queued for next time
        pin = STORE.get(pin_id)
        if pin is None:
            return
        if job.cancelled:
            message = "Stopped."
        elif isinstance(error, pins_ai.AnalysisError):
            message = pins_ai.describe_error(error)
        else:
            message = text_value(f"{error.__class__.__name__}: {error}", 300)
        pin["status"] = "failed"
        pin["error"] = message
        pin["updated"] = now_iso()
        STORE.save()
        if not job.cancelled:
            BATCH["failed"].append(display_title(pin))
            toast(f"Couldn't analyze {pin['domain'] or 'the link'}: {text_value(message, 90)}", "error")


def on_drained() -> None:
    """The queue is empty: release the process, or report and exit if detached."""

    with LOCK:
        if has_work():
            return
        ok, failed = list(BATCH["ok"]), list(BATCH["failed"])
        BATCH.update({"total": 0, "done": 0, "ok": [], "failed": []})
        if STATE["live"]:
            if STATE["retained"]:
                command("background", retain=False)
                STATE["retained"] = False
            request_refresh()
            return
        if SETTINGS.get("notify", True) and (ok or failed):
            command("notify", title=summary_title(ok, failed), text=summary_text(ok, failed))
    # Detached and idle: nothing more to do until the user opens Pins again.
    time.sleep(0.6)
    with LOCK:
        if STATE["live"] or has_work():
            return  # reattached in the meantime
        STOPPING.set()
        try:
            STORE.save()
        except OSError:
            pass
    os._exit(0)


def summary_title(ok: list[tuple[str, str]], failed: list[str]) -> str:
    if len(ok) == 1 and not failed:
        return f"Pinned to {ok[0][1]}"
    if ok:
        return f"{plural(len(ok), 'link')} pinned"
    return f"{plural(len(failed), 'link')} couldn't be analyzed"


def summary_text(ok: list[tuple[str, str]], failed: list[str]) -> str:
    if len(ok) == 1 and not failed:
        return ok[0][0]
    lines = [f"{text_value(title, 50)} → {board}" for title, board in ok[:3]]
    if len(ok) > 3:
        lines.append(f"and {len(ok) - 3} more")
    if failed and ok:
        lines.append(f"{plural(len(failed), 'link')} couldn't be analyzed.")
    elif failed:
        lines.append(", ".join(text_value(title, 40) for title in failed[:3]))
    return "\n".join(lines)


def cancel_all() -> None:
    with LOCK:
        for pin_id in list(QUEUE):
            pin = STORE.get(pin_id)
            if pin:
                pin["status"] = "failed"
                pin["error"] = "Stopped."
        QUEUE.clear()
        jobs = list(RUNNING.values())
        STORE.save()
    cancel_jobs(jobs)
    toast("Stopped analyzing", "info")
    request_refresh()


def stop_pin(pin: dict[str, Any]) -> None:
    pin_id = pin["id"]
    job = RUNNING.get(pin_id)
    if pin_id in QUEUE:
        QUEUE.remove(pin_id)
        pin["status"] = "failed"
        pin["error"] = "Stopped."
        STORE.save()
    if job is not None:
        cancel_jobs([job])


def shutdown() -> None:
    if STOPPING.is_set() and not RUNNING:
        return
    STOPPING.set()
    with LOCK:
        jobs = list(RUNNING.values())
        for pin in STORE.pins:
            if pin["status"] == "analyzing":
                pin["status"] = "queued"  # picked up again next time Pins starts
        if STORE.pins:  # every change is saved as it happens; this keeps the requeue
            try:
                STORE.save()
            except OSError as error:
                log(f"pins could not be saved: {error}")
    for job in jobs:
        with job.lock:
            job.cancelled = True
    pins_ai.stop_all()
    pins_browser.stop_all()


# ---------------------------------------------------------------------------
# Mutations


def add_pins(urls: list[str], note: str = "", board: str = "") -> list[dict[str, Any]]:
    added: list[dict[str, Any]] = []
    for url in urls:
        if STORE.find_by_url(url):
            continue
        pin = STORE.add(url, note=text_value(note, 600), category=board)
        enqueue(pin, reset_attempts=True)
        added.append(pin)
        STATE["clipboard_done"].add(url)
    if added:
        STORE.save()
        ensure_workers()
    return added


def added_toast(added: list[dict[str, Any]]) -> None:
    if not added:
        return
    what = added[0]["domain"] if len(added) == 1 else plural(len(added), "link")
    if locate_cli():
        toast(f"Pinning {what} with {provider_name()}…", "info")
    else:
        toast(f"Saved {what}. Set up Claude Code or Codex in Settings to describe it.", "info")


def requeue(pin: dict[str, Any]) -> None:
    if pin["id"] in RUNNING or pin["id"] in QUEUE:
        toast("Already analyzing this pin", "info")
        return
    enqueue(pin, reset_attempts=True)
    STORE.save()
    ensure_workers()
    toast(f"Analyzing {pin['domain'] or 'the link'} again…", "info")


def delete_pin(pin: dict[str, Any]) -> None:
    pin_id = pin["id"]
    if pin_id in QUEUE:
        QUEUE.remove(pin_id)
    job = RUNNING.get(pin_id)
    if job is not None:
        cancel_jobs([job])
    STORE.remove(pin_id)
    STORE.save()
    pins_fetch.remove_pin_files(CACHE_DIR, pin_id)
    toast("Pin deleted")


def move_pin(pin: dict[str, Any], target: Any) -> None:
    name = STORE.set_category(pin["id"], text_value(target))
    STORE.consolidate()
    STORE.save()
    toast(f"Moved to {name or UNSORTED}")


def rename_board(old: str, new: Any) -> str:
    existed = {concept_key(name) for name in STORE.category_names() if name != old}
    target = STORE.rename_category(old, text_value(new))
    if not target:
        toast("Enter a board name", "error")
        return ""
    STORE.save()
    if target == old:
        toast(f"“{old}” kept its name")
    elif concept_key(target) in existed:
        toast(f"Merged “{old}” into “{target}”")
    else:
        toast(f"Renamed to “{target}”")
    return target


def retry_failed() -> None:
    failed = [pin for pin in STORE.pins if pin["status"] == "failed"]
    for pin in failed:
        enqueue(pin, reset_attempts=True)
    if failed:
        STORE.save()
        ensure_workers()
        toast(f"Trying {plural(len(failed), 'link')} again…", "info")


def parse_tags(text: Any) -> list[str]:
    raw = text_value(text)
    parts = re.split(r"[,;\n]+", raw) if re.search(r"[,;]", raw) else raw.split()
    return [part.strip().lstrip("#") for part in parts if part.strip().lstrip("#")]


_CURRENCY_HINTS = (
    ("lei", "RON"),
    ("ron", "RON"),
    ("€", "EUR"),
    ("eur", "EUR"),
    ("£", "GBP"),
    ("gbp", "GBP"),
    ("$", "USD"),
    ("usd", "USD"),
    ("chf", "CHF"),
    ("mdl", "MDL"),
    ("zł", "PLN"),
    ("pln", "PLN"),
    ("huf", "HUF"),
    ("czk", "CZK"),
    ("¥", "JPY"),
    ("₹", "INR"),
)


def price_from_text(text: Any, previous: dict[str, Any] | None) -> dict[str, Any] | None:
    label = text_value(text, 40)
    if not label:
        return None
    if previous and previous.get("text") == label:
        return previous
    lowered = label.lower()
    currency = next((code for hint, code in _CURRENCY_HINTS if hint in lowered), "")
    if not currency and previous:
        currency = previous.get("currency", "")
    return normalize_price({"text": label, "amount": pins_fetch.parse_amount(label), "currency": currency})


# ---------------------------------------------------------------------------
# Message handlers


def on_init(message: dict[str, Any]) -> None:
    STATE["query"] = str(message.get("query") or "")
    auto_pick_provider()
    resume_pending()
    render_route(current_route(), 0, "replace")
    request_clipboard()


def request_clipboard() -> None:
    if SETTINGS.get("clipboard", True):
        ui_command("clipboardRead", requestId=CLIPBOARD_REQUEST)


def on_clipboard(message: dict[str, Any]) -> None:
    if message.get("requestId") != CLIPBOARD_REQUEST:
        return
    text = str(message.get("text") or "")
    url = ""
    if text and len(text) <= 2000:
        urls, _rest = extract_urls(text)
        url = urls[0] if urls else ""
    if url == STATE["clipboard"]:
        return
    STATE["clipboard"] = url
    if url and current_route() == HOME and not STORE.find_by_url(url):
        render_route(HOME, 0)


def on_query(message: dict[str, Any]) -> None:
    STATE["query"] = str(message.get("text") or "")
    STATE["rev"] = int_value(message.get("rev"))
    STATE["limit"] = PAGE_SIZE
    route = current_route()
    if is_board_route(route):
        render_route(route, STATE["rev"])


def on_load_more(message: dict[str, Any]) -> None:
    STATE["limit"] += PAGE_SIZE
    route = current_route()
    if is_board_route(route):
        render_route(route, int_value(message.get("rev"), STATE["rev"]))


def on_toolbar(message: dict[str, Any]) -> None:
    control = text_value(message.get("id"))
    value = text_value(message.get("value"))
    if control == "board":
        STATE["board_filter"] = value or ALL
    elif control == "tag":
        STATE["tag_filter"] = value or ALL
    elif control == "sort" and value in SORTS:
        if value != SETTINGS["sort"]:
            SETTINGS["sort"] = value
            SETTINGS["direction"] = NATURAL_DIRECTION[value]
        else:
            SETTINGS["direction"] = "asc" if message.get("direction") == "asc" else "desc"
        save_settings_quietly()
    elif control == "view" and value in VIEWS:
        SETTINGS["view"] = value
        save_settings_quietly()
    STATE["limit"] = PAGE_SIZE
    route = current_route()
    if is_board_route(route):
        render_route(route, int_value(message.get("rev"), STATE["rev"]))


def save_settings_quietly() -> None:
    try:
        save_settings(SETTINGS)
    except OSError as error:
        log(f"settings could not be saved: {error}")


def on_tab(message: dict[str, Any]) -> None:
    query = STATE["query"]
    match = re.search(r"(?:^|\s)#([^\s#]*)$", query)
    if not match:
        return
    fragment = fold(match.group(1))
    for tag, _count in STORE.tag_counts():
        candidate = tag.replace(" ", "-")
        if fold(candidate).startswith(fragment) and fold(candidate) != fragment:
            set_query(query[: match.start(1)] + candidate + " ")
            return


def on_attach() -> None:
    STATE["live"] = True
    STATE["retained"] = True  # Tabame re-arms retention when it reattaches us
    STATE["route"] = [HOME]
    STATE["query"] = ""
    STATE["limit"] = PAGE_SIZE
    leave_forms()
    if not has_work():
        command("background", retain=False)
        STATE["retained"] = False
    request_clipboard()


def on_detach() -> bool:
    STATE["live"] = False
    return has_work()  # nothing running: exit now


def on_cancel(message: dict[str, Any]) -> None:
    if text_value(message.get("id")) == "analysis":
        cancel_all()


def on_action(message: dict[str, Any]) -> None:
    item_id = text_value(message.get("id"))
    action = text_value(message.get("action")) or "default"
    raw_params = message.get("parameters")
    params: dict[str, Any] = raw_params if isinstance(raw_params, dict) else {}
    route = current_route()
    if item_id.startswith("new:"):
        pin_new_links(item_id, action, params)
    elif item_id.startswith("board:"):
        board_item_action(item_id[len("board:") :], action, params)
    elif item_id:
        pin = STORE.get(item_id)
        if pin is None:
            render_route(route, 0)
            return
        pin_action(pin, action, params)
    else:
        frame_action(action, params, route)


def pin_new_links(item_id: str, action: str, params: dict[str, Any]) -> None:
    urls, note = extract_urls(STATE["query"])
    if item_id == "new:all":
        targets = urls
    else:
        index = int_value(item_id.split(":", 1)[1], -1)
        targets = [urls[index]] if 0 <= index < len(urls) else []
    board = text_value(params.get("board")) if action == "pin-to" else ""
    added = add_pins(targets, note, board)
    STATE["query"] = ""
    set_query("")
    STATE["route"] = [HOME]
    render_route(HOME, 0, "replace", select_id=added[0]["id"] if added else None)
    added_toast(added)


def pin_action(pin: dict[str, Any], action: str, params: dict[str, Any]) -> None:
    route = current_route()
    if action in ("default", "open"):
        command("open", url=pin["url"])
        command("hide")
    elif action == "details":
        go(PIN_PREFIX + pin["id"])
    elif action == "edit":
        STATE["form_errors"] = {}
        go(EDIT_PREFIX + pin["id"])
    elif action == "move":
        move_pin(pin, params.get("board"))
        render_route(route, 0, select_id=pin["id"] if not route.startswith(PIN_PREFIX) else None)
    elif action == "reanalyze":
        requeue(pin)
        render_route(route, 0)
    elif action == "stop":
        stop_pin(pin)
        render_route(route, 0)
    elif action == "copy-link":
        command("copy", text=pin["url"])
    elif action == "copy-image":
        path = cover_path(pin)
        if path:
            command("copyImage", path=path)
        else:
            toast("This pin has no picture yet", "info")
    elif action == "delete":
        delete_pin(pin)
        if route.startswith((PIN_PREFIX, EDIT_PREFIX)):
            STATE["route"] = [page for page in STATE["route"] if not page.endswith(":" + pin["id"])] or [HOME]
            render_route(current_route(), 0, "replace")
        else:
            render_route(route, 0)


def board_item_action(slug: str, action: str, params: dict[str, Any]) -> None:
    name = board_from_slug(slug)
    if name is None:
        render_route(current_route(), 0)
        return
    if action in ("default", "open"):
        go(BOARD_PREFIX + slug)
        return
    if name == UNSORTED:
        return
    if action == "rename":
        target = rename_board(name, params.get("name"))
        render_route(BOARDS_PAGE, 0, select_id="board:" + board_slug(target) if target else None)
    elif action == "merge":
        target = rename_board(name, params.get("target"))
        render_route(BOARDS_PAGE, 0, select_id="board:" + board_slug(target) if target else None)
    elif action == "remove":
        moved = STORE.remove_category(name)
        STORE.save()
        toast(f"Removed “{name}”. {plural(moved, 'pin')} moved to {UNSORTED}.")
        render_route(BOARDS_PAGE, 0)


def frame_action(action: str, params: dict[str, Any], route: str) -> None:
    if route.startswith(PIN_PREFIX):
        pin = STORE.get(route[len(PIN_PREFIX) :])
        if pin is not None and action in {"default", "open", "edit", "move", "reanalyze", "stop", "copy-link", "copy-image", "delete"}:
            pin_action(pin, action, params)
            return
    board = board_from_slug(route[len(BOARD_PREFIX) :]) if route.startswith(BOARD_PREFIX) else None
    if action == "add":
        open_add_form(board if board and board != UNSORTED else "")
    elif action == "boards":
        go(BOARDS_PAGE)
    elif action == "settings":
        leave_forms()
        go(SETTINGS_PAGE)
    elif action == "retry-failed":
        retry_failed()
        render_route(route, 0)
    elif action == "cancel-all":
        cancel_all()
        render_route(route, 0)
    elif action == "pin-clipboard":
        url = STATE["clipboard"]
        added = add_pins([url]) if url else []
        STATE["clipboard_done"].add(url)
        render_route(route, 0, select_id=added[0]["id"] if added else None)
        added_toast(added)
    elif action == "clear-filters":
        STATE["board_filter"] = ALL
        STATE["tag_filter"] = ALL
        STATE["query"] = ""
        set_query("")
        render_route(route, 0)
    elif action in ("rename-board", "merge-board") and board and board != UNSORTED:
        target = rename_board(board, params.get("name") if action == "rename-board" else params.get("target"))
        if target:
            STATE["route"] = [HOME, BOARD_PREFIX + board_slug(target)]
            render_route(current_route(), 0, "replace")
    elif action == "open-folder":
        command("open", path=PLUGIN_DIR)
    else:
        render_route(route, 0)


def open_add_form(board: str = "") -> None:
    urls, note = extract_urls(STATE["query"])
    clip = STATE["clipboard"]
    if not urls and clip and not STORE.find_by_url(clip):
        urls = [clip]
    STATE["add_seed"] = {"url": "\n".join(urls) if len(urls) > 1 else (urls[0] if urls else ""), "board": board, "note": note if urls else ""}
    STATE["form_errors"] = {}
    go(ADD_PAGE)


def on_submit(message: dict[str, Any]) -> None:
    raw_values = message.get("values")
    values: dict[str, Any] = raw_values if isinstance(raw_values, dict) else {}
    button = text_value(message.get("button"))
    route = current_route()
    if route == ADD_PAGE:
        submit_add(values)
    elif route.startswith(EDIT_PREFIX):
        pin = STORE.get(route[len(EDIT_PREFIX) :])
        if pin is None:
            reset_home()
        else:
            submit_edit(pin, values, button)
    elif route == SETTINGS_PAGE:
        submit_settings(values, button)


def submit_add(values: dict[str, Any]) -> None:
    urls, _rest = extract_urls(values.get("url"))
    STATE["add_seed"] = {key: text_value(values.get(key)) for key in ("url", "board", "note")}
    if not urls:
        STATE["form_errors"] = {"url": "Enter a web address, like https://example.com/page"}
        render_route(ADD_PAGE, 0)
        return
    fresh = [url for url in urls if not STORE.find_by_url(url)]
    if not fresh:
        existing = STORE.find_by_url(urls[0])
        where = board_of(existing) if existing else UNSORTED
        STATE["form_errors"] = {"url": f"Already pinned on {where}."}
        render_route(ADD_PAGE, 0)
        return
    added = add_pins(fresh, text_value(values.get("note")), text_value(values.get("board")))
    STATE["form_errors"] = {}
    STATE["add_seed"] = {}
    STATE["route"] = [HOME]
    clear_query()
    render_route(HOME, 0, "replace", select_id=added[0]["id"] if added else None)
    added_toast(added)


def submit_edit(pin: dict[str, Any], values: dict[str, Any], button: str) -> None:
    url = normalize_url(values.get("url"))
    if not url:
        STATE["form_errors"] = {"url": "Enter a web address, like https://example.com/page"}
        render_route(current_route(), 0)
        return
    other = STORE.find_by_url(url)
    if other is not None and other["id"] != pin["id"]:
        STATE["form_errors"] = {"url": f"Another pin already has this link ({display_title(other)})."}
        render_route(current_route(), 0)
        return
    url_changed = url_key(url) != url_key(pin["url"])
    pin["url"] = url
    if url_changed:
        pin["finalUrl"] = ""
        pin["domain"] = domain_of(url)
    pin["title"] = text_value(values.get("title"), 160)
    board = clean_category_name(values.get("board"))
    if board != pin["category"]:
        STORE.set_category(pin["id"], board)
    pin["tags"] = STORE.resolve_tags(parse_tags(values.get("tags")), limit=10)
    pin["price"] = price_from_text(values.get("price"), pin["price"])
    pin["description"] = text_value(values.get("description"), 900)
    pin["note"] = text_value(values.get("note"), 600)
    pin["updated"] = now_iso()
    STORE.consolidate()
    STORE.save()
    STATE["form_errors"] = {}
    if button == "reanalyze" or url_changed:
        requeue(pin)
    else:
        toast("Pin saved")
    go_back(select_id=pin["id"])


def settings_from_form(values: dict[str, Any]) -> dict[str, Any]:
    merged = dict(SETTINGS)
    for key in ("provider", "claudeModel", "codexModel", "effort", "language", "claudePath", "codexPath"):
        if key in values:
            merged[key] = text_value(values.get(key))
    for key in ("webAccess", "browser", "clipboard", "notify"):
        if isinstance(values.get(key), bool):
            merged[key] = values[key]
    for key in ("timeout", "parallel"):
        if values.get(key) is not None:
            merged[key] = values[key]
    return normalize_settings(merged)


def submit_settings(values: dict[str, Any], button: str) -> None:
    draft = settings_from_form(values)
    draft["provider"] = draft["provider"] or active_provider()
    if button == "test":
        start_connection_test(draft)
        return
    draft["configured"] = True
    SETTINGS.clear()
    SETTINGS.update(draft)
    CLI_CACHE.clear()
    try:
        save_settings(SETTINGS)
    except OSError as error:
        STATE["settings_draft"] = draft
        STATE["notice_seq"] += 1
        STATE["settings_notice"] = {"style": "error", "title": "Settings could not be saved", "message": str(error)}
        render_route(SETTINGS_PAGE, 0)
        return
    ensure_workers()  # "parallel" may have grown
    if not locate_cli():
        STATE["settings_draft"] = None
        STATE["notice_seq"] += 1
        STATE["settings_notice"] = {
            "style": "warning",
            "title": f"Saved, but {provider_name()} was not found",
            "message": "Install it, or enter the full path of its executable under Advanced.",
        }
        render_route(SETTINGS_PAGE, 0)
        return
    leave_forms()
    toast("Settings saved")
    go_back()


def start_connection_test(draft: dict[str, Any]) -> None:
    if STATE["testing"]:
        return
    STATE["testing"] = True
    STATE["settings_draft"] = draft
    STATE["notice_seq"] += 1
    label = pins_ai.provider_label(draft["provider"])
    STATE["settings_notice"] = {
        "style": "info",
        "title": f"Testing {label}…",
        "message": "Sending it a one-word request. This can take up to a minute.",
    }
    render_route(SETTINGS_PAGE, 0)

    def run() -> None:
        try:
            ok, text = pins_ai.test_connection(draft)
        except Exception as error:  # noqa: BLE001
            ok, text = False, pins_ai.describe_error(error)
        with LOCK:
            STATE["testing"] = False
            STATE["notice_seq"] += 1
            STATE["settings_notice"] = {
                "style": "success" if ok else "error",
                "title": f"{label} works" if ok else f"{label} did not answer",
                "message": text,
            }
            if STATE["live"] and current_route() == SETTINGS_PAGE:
                render_route(SETTINGS_PAGE, 0)
            else:
                toast(f"{label} works" if ok else f"{label} test failed: {text_value(text, 80)}", "success" if ok else "error")

    threading.Thread(target=run, name="pins-test", daemon=True).start()


def handle_message(message: dict[str, Any]) -> bool:
    kind = message.get("type")
    if kind == "close":
        return False
    if kind == "init":
        on_init(message)
    elif kind == "query":
        on_query(message)
    elif kind == "select":
        pass  # the host keeps the highlight by item id
    elif kind == "action":
        on_action(message)
    elif kind == "submit":
        on_submit(message)
    elif kind == "toolbarChange":
        on_toolbar(message)
    elif kind == "loadMore":
        on_load_more(message)
    elif kind == "back":
        on_back(message)
    elif kind == "navigate":
        on_navigate(message)
    elif kind == "tab":
        on_tab(message)
    elif kind == "clipboard":
        on_clipboard(message)
    elif kind == "cancel":
        on_cancel(message)
    elif kind == "attach":
        on_attach()
    elif kind == "detach":
        return on_detach()
    return True


def show_error(error: BaseException) -> None:
    log(traceback.format_exc())
    toast(f"Pins hit an error: {text_value(error, 120)}", "error")
    try:
        render_route(current_route(), 0)
    except Exception:  # noqa: BLE001 - last resort: a readable page instead of nothing
        STATE["route"] = [HOME]
        send(
            {
                "type": "render",
                "rev": 0,
                "view": "detail",
                "page": page_info("pins:error", "Error", "replace"),
                "detail": {"markdown": f"# Pins hit an error\n\n```text\n{traceback.format_exc()[-1800:]}\n```"},
            }
        )


# ---------------------------------------------------------------------------
# Main loop


def ui_loop() -> None:
    """Coalesce background re-renders and hold them while the user is typing.

    A frame that lands while a query is still on its way could take the Enter
    meant for the new results, so refreshes wait for a short idle gap.
    """

    while not STOPPING.is_set():
        REFRESH.wait()
        if STOPPING.is_set():
            return
        while True:
            idle = time.monotonic() - STATE["last_input"]
            if idle >= IDLE_BEFORE_REFRESH:
                break
            time.sleep(IDLE_BEFORE_REFRESH - idle)
        REFRESH.clear()
        try:
            with LOCK:
                if STATE["live"]:
                    render_route(current_route(), 0, "none", refresh=True)
        except Exception:  # noqa: BLE001
            log(traceback.format_exc())
        time.sleep(0.3)


def decode_line(raw: bytes) -> str:
    try:
        return raw.decode("utf-8")
    except UnicodeDecodeError:
        try:
            return raw.decode("mbcs")  # Windows ANSI code page
        except (LookupError, UnicodeDecodeError):
            return raw.decode("latin-1")


def main() -> None:
    threading.Thread(target=ui_loop, name="pins-ui", daemon=True).start()
    try:
        for raw in sys.stdin.buffer:
            line = decode_line(raw).strip()
            if not line:
                continue
            try:
                message = json.loads(line)
            except ValueError as error:
                log(f"invalid JSON from Tabame: {error}")
                continue
            if not isinstance(message, dict):
                continue
            STATE["last_input"] = time.monotonic()
            keep = True
            with LOCK:
                try:
                    keep = handle_message(message)
                except Exception as error:  # noqa: BLE001 - never crash on one bad message
                    show_error(error)
            if not keep:
                break
    finally:
        shutdown()
    try:
        sys.stdout.flush()
    except (OSError, ValueError):
        pass
    os._exit(0)


if __name__ == "__main__":
    main()
