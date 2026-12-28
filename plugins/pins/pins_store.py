"""Pins data model: persistence, settings, and category/tag de-duplication.

Everything here is plain stdlib so the plugin needs no dependencies. The board
lives in ``pins.json`` next to this file (the plugin folder is the working
directory Tabame gives us) and is written atomically, so a crash mid-save can
never leave a half-written file behind.

De-duplication works on a *concept key*: accents, case, punctuation, word order,
"&"/"and", plurals and a short synonym list are all folded away, so "Beverages",
"beverage", "Drinks" and "Drinks & Beverages" collapse onto one key. A new
category or tag that maps to an existing key (or is a near-identical spelling of
one) reuses the existing display name. The AI does the semantic matching (it is
shown the existing boards and told to reuse them); this is the safety net.
"""

from __future__ import annotations

import difflib
import json
import os
import re
import shutil
import threading
import unicodedata
import urllib.parse
import uuid
from collections import Counter
from datetime import datetime
from typing import Any

PLUGIN_DIR = os.path.dirname(os.path.abspath(__file__))
DATA_FILE = os.path.join(PLUGIN_DIR, "pins.json")
SETTINGS_FILE = os.path.join(PLUGIN_DIR, "settings.json")
CACHE_DIR = os.path.join(PLUGIN_DIR, "cache")

UNSORTED = "Unsorted"
PENDING_STATUSES = ("queued", "analyzing")

PIN_TYPES = [
    "product",
    "store",
    "article",
    "news",
    "video",
    "music",
    "recipe",
    "tool",
    "software",
    "repository",
    "documentation",
    "course",
    "event",
    "place",
    "restaurant",
    "travel",
    "service",
    "company",
    "portfolio",
    "social",
    "forum",
    "reference",
    "game",
    "image",
    "document",
    "other",
]

# ---------------------------------------------------------------------------
# Small helpers


def now_iso() -> str:
    return datetime.now().astimezone().replace(microsecond=0).isoformat()


def text_value(value: Any, limit: int | None = None) -> str:
    if value is None:
        return ""
    if isinstance(value, bool):
        return ""
    if isinstance(value, (int, float)):
        text = f"{value:g}" if isinstance(value, float) else str(value)
    else:
        text = str(value)
    text = re.sub(r"\s+", " ", text).strip()
    if limit is not None and len(text) > limit:
        text = text[: max(0, limit - 1)].rstrip() + "…"
    return text


def strip_accents(text: str) -> str:
    normalized = unicodedata.normalize("NFKD", text)
    return "".join(ch for ch in normalized if not unicodedata.combining(ch))


def fold(text: Any) -> str:
    """Lowercase, accent-free text for case/diacritic-insensitive search."""

    return strip_accents(text_value(text)).lower()


def read_json(path: str, fallback: Any) -> Any:
    try:
        with open(path, "r", encoding="utf-8-sig") as handle:
            return json.load(handle)
    except FileNotFoundError:
        return fallback


def atomic_write_json(path: str, payload: Any) -> None:
    directory = os.path.dirname(path) or "."
    os.makedirs(directory, exist_ok=True)
    temp_path = f"{path}.{uuid.uuid4().hex[:8]}.tmp"
    with open(temp_path, "w", encoding="utf-8", newline="\n") as handle:
        json.dump(payload, handle, ensure_ascii=False, indent=2)
        handle.write("\n")
        handle.flush()
        os.fsync(handle.fileno())
    os.replace(temp_path, path)


# ---------------------------------------------------------------------------
# Concept keys: the heart of "no duplicate categories / tags"

_STOPWORDS = {
    "a",
    "an",
    "and",
    "at",
    "by",
    "for",
    "in",
    "of",
    "on",
    "or",
    "the",
    "to",
    "with",
    "si",
    "de",
    "la",
    "und",
    "et",
}

# Words that only look plural; folding them would merge unrelated concepts.
_KEEP_AS_IS = {
    "news",
    "series",
    "species",
    "gas",
    "bus",
    "plus",
    "lens",
    "chaos",
    "atlas",
    "canvas",
    "bias",
    "sms",
    "dns",
    "os",
    "ios",
    "macos",
    "aws",
    "css",
    "js",
    "ps",
    "pos",
    "vs",
    "yes",
    "this",
}

_IRREGULAR = {
    "children": "child",
    "people": "person",
    "men": "man",
    "women": "woman",
    "feet": "foot",
    "teeth": "tooth",
    "mice": "mouse",
    "geese": "goose",
    "knives": "knife",
    "leaves": "leaf",
    "wives": "wife",
    "lives": "life",
    "loaves": "loaf",
    "shelves": "shelf",
}

# Applied after singularizing. Keep this list to unambiguous equivalents: the
# AI does the semantic matching, this only catches the common spellings that
# would otherwise slip through as "new" boards or tags.
_SYNONYMS = {
    "drink": "beverage",
    "perfume": "fragrance",
    "parfum": "fragrance",
    "parfume": "fragrance",
    "scent": "fragrance",
    "jewellery": "jewelry",
    "colour": "color",
    "tech": "technology",
    "clothe": "clothing",
    "apparel": "clothing",
    "footwear": "shoe",
    "film": "movie",
    "gaming": "game",
    "coding": "programming",
    "deal": "discount",
    "sale": "discount",
    "promo": "discount",
    "promotion": "discount",
    "coupon": "discount",
    "shop": "store",
    "shopping": "store",
    "retailer": "store",
    "house": "home",
    "household": "home",
    "homeware": "home",
    "cosmetic": "beauty",
    "makeup": "beauty",
    "kid": "child",
}


def singularize(word: str) -> str:
    if word in _IRREGULAR:
        return _IRREGULAR[word]
    if len(word) <= 3 or word in _KEEP_AS_IS or word.isdigit():
        return word
    if word.endswith("ies") and len(word) > 4:
        return word[:-3] + "y"
    if word.endswith(("sses", "shes", "ches", "xes", "zes")):
        return word[:-2]
    if word.endswith(("ss", "us", "is")):
        return word
    if word.endswith("s"):
        return word[:-1]
    return word


def _canonical_token(raw: str) -> str:
    token = singularize(raw)
    token = _SYNONYMS.get(token, token)
    # "movies" singularizes to "movy" while "movie" stays "movie"; folding the
    # -ie ending the same way makes both spellings one key. Keys are never
    # shown to the user, so the odd spelling does not matter.
    if len(token) > 3 and token.endswith("ie"):
        token = token[:-2] + "y"
    return token


def concept_tokens(text: Any) -> list[str]:
    folded = fold(text)
    folded = re.sub(r"[&+/|,;:]", " ", folded)
    folded = re.sub(r"[^a-z0-9]+", " ", folded)
    tokens: list[str] = []
    for raw in folded.split():
        if raw in _STOPWORDS:
            continue
        token = _canonical_token(raw)
        if token and token not in tokens:
            tokens.append(token)
    return tokens


def concept_key(text: Any) -> str:
    """Order-, case-, accent- and plural-insensitive identity of a label."""

    return " ".join(sorted(concept_tokens(text)))


def similar_keys(left: str, right: str) -> bool:
    """True for the same concept key or a near-identical spelling (typos)."""

    if not left or not right:
        return False
    if left == right:
        return True
    if min(len(left), len(right)) < 5:
        return False
    if left.split()[0][:1] != right.split()[0][:1]:
        return False
    return difflib.SequenceMatcher(None, left, right).ratio() >= 0.88


_SMALL_WORDS = {"and", "or", "of", "the", "for", "in", "on", "to", "with", "a", "an", "at", "by"}


def clean_category_name(raw: Any) -> str:
    text = text_value(raw)
    text = text.strip(" \t\"'`.,;:!?#*_-~|/\\")
    text = re.sub(r"\s+and\s+", " & ", text, flags=re.IGNORECASE)
    text = re.sub(r"\s*&\s*", " & ", text)
    if not text:
        return ""
    words = []
    for index, word in enumerate(text.split(" ")):
        lowered = word.lower()
        if word == "&":
            words.append(word)
        elif index > 0 and lowered in _SMALL_WORDS:
            words.append(lowered)
        elif any(ch.isupper() for ch in word[1:]) or (word.isupper() and len(word) <= 4):
            # Keep deliberate casing: iPhone, YouTube, DIY, TV.
            words.append(word)
        else:
            words.append(word[:1].upper() + word[1:].lower())
    return " ".join(words)[:48].strip()


def clean_tag(raw: Any) -> str:
    text = text_value(raw).lower().replace("_", " ")
    text = text.strip(" \t\"'`.,;:!?#*~|/\\-")
    text = re.sub(r"\s+", " ", text)
    return text[:32].strip()


# ---------------------------------------------------------------------------
# URLs

_TRACKING_PARAMS = re.compile(r"^(utm_[a-z]+|fbclid|gclid|dclid|msclkid|mc_[a-z]+|igshid|yclid|_hsenc|_hsmi|ref_src)$", re.I)
_COMMON_TLDS = {
    "com",
    "net",
    "org",
    "io",
    "dev",
    "app",
    "co",
    "ai",
    "me",
    "info",
    "biz",
    "shop",
    "store",
    "online",
    "site",
    "xyz",
    "tv",
    "gg",
    "eu",
    "uk",
    "us",
    "ca",
    "au",
    "de",
    "fr",
    "it",
    "es",
    "nl",
    "be",
    "at",
    "ch",
    "se",
    "no",
    "dk",
    "fi",
    "pl",
    "cz",
    "sk",
    "hu",
    "ro",
    "md",
    "bg",
    "gr",
    "pt",
    "ie",
    "ru",
    "ua",
    "tr",
    "jp",
    "cn",
    "kr",
    "in",
    "br",
    "mx",
    "ar",
    "nz",
    "za",
    "blog",
    "news",
    "page",
    "link",
    "tech",
    "studio",
    "design",
}

_SCHEME_URL_RE = re.compile(r"https?://[^\s<>\"'`]+", re.IGNORECASE)
_BARE_URL_RE = re.compile(
    r"(?<![\w@./-])((?:www\.)?(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+([a-z]{2,24})(?::\d{2,5})?(?:[/?#][^\s<>\"'`]*)?)",
    re.IGNORECASE,
)


def normalize_url(raw: Any) -> str | None:
    text = text_value(raw).strip("<>\"'` ")
    if not text:
        return None
    if not re.match(r"^[a-z][a-z0-9+.-]*://", text, re.IGNORECASE):
        text = "https://" + text
    try:
        parts = urllib.parse.urlsplit(text)
    except ValueError:
        return None
    if parts.scheme.lower() not in ("http", "https") or not parts.hostname or "." not in parts.hostname:
        return None
    netloc = parts.netloc
    host = parts.hostname.lower()
    if parts.port:
        netloc = f"{host}:{parts.port}"
    else:
        netloc = host
    path = parts.path or "/"
    return urllib.parse.urlunsplit((parts.scheme.lower(), netloc, path, parts.query, parts.fragment))


def url_key(url: Any) -> str:
    """Identity of a link for duplicate detection (ignores www, tracking params...)."""

    normalized = normalize_url(url)
    if not normalized:
        return text_value(url).lower()
    parts = urllib.parse.urlsplit(normalized)
    host = (parts.hostname or "").lower()
    if host.startswith("www."):
        host = host[4:]
    path = parts.path.rstrip("/") or ""
    query = [
        (key, value)
        for key, value in urllib.parse.parse_qsl(parts.query, keep_blank_values=True)
        if not _TRACKING_PARAMS.match(key)
    ]
    query.sort()
    encoded = urllib.parse.urlencode(query)
    return f"{host}{path}" + (f"?{encoded}" if encoded else "")


def domain_of(url: Any) -> str:
    try:
        host = urllib.parse.urlsplit(text_value(url)).hostname or ""
    except ValueError:
        return ""
    host = host.lower()
    return host[4:] if host.startswith("www.") else host


def _trim_url_punctuation(url: str) -> str:
    url = url.rstrip(".,;:!?")
    # Drop an unbalanced closing bracket left over from prose like "(see x.com)".
    while url and url[-1] in ")]}" and url.count(url[-1]) > url.count({")": "(", "]": "[", "}": "{"}[url[-1]]):
        url = url[:-1]
    return url


def extract_urls(text: Any) -> tuple[list[str], str]:
    """Find links in free text. Returns (unique normalized urls, remaining text)."""

    raw = text_value(text)
    found: list[str] = []
    seen: set[str] = set()
    spans: list[tuple[int, int]] = []

    def add(candidate: str, start: int, end: int) -> None:
        url = normalize_url(_trim_url_punctuation(candidate))
        if not url:
            return
        spans.append((start, end))
        key = url_key(url)
        if key not in seen:
            seen.add(key)
            found.append(url)

    for match in _SCHEME_URL_RE.finditer(raw):
        add(match.group(0), match.start(), match.end())
    covered = list(spans)
    for match in _BARE_URL_RE.finditer(raw):
        if any(start <= match.start() < end for start, end in covered):
            continue
        candidate = match.group(1)
        tld = match.group(2).lower()
        has_path = any(ch in candidate for ch in "/?#")
        if candidate.lower().startswith("www.") or tld in _COMMON_TLDS or has_path:
            # "node.js" style words are not links unless they look like one.
            if tld in {"js", "ts", "py", "md", "txt", "exe", "dll", "json", "html", "css"} and not has_path:
                continue
            add(candidate, match.start(), match.end())

    remaining = raw
    for start, end in sorted(spans, reverse=True):
        remaining = remaining[:start] + " " + remaining[end:]
    return found, re.sub(r"\s+", " ", remaining).strip()


# ---------------------------------------------------------------------------
# Settings

DEFAULT_SETTINGS: dict[str, Any] = {
    "provider": "",
    "configured": False,
    "claudePath": "",
    "codexPath": "",
    # haiku describes a link in ~15 s and is plenty for this job; clear it in
    # Settings to use the Claude Code default model instead.
    "claudeModel": "haiku",
    "codexModel": "",
    "effort": "default",
    "webAccess": True,
    # Load pages that turn plain downloads away in a hidden Edge or Chrome.
    "browser": True,
    "language": "English",
    "timeout": 240,
    "parallel": 2,
    "notify": True,
    "clipboard": True,
    "view": "board",
    "sort": "recent",
    "direction": "desc",
}

EFFORTS = ("default", "low", "medium", "high")
VIEWS = ("board", "list")
SORTS = ("recent", "title", "price")


def _clamp_int(value: Any, low: int, high: int, fallback: int) -> int:
    try:
        number = int(float(value))
    except (TypeError, ValueError):
        return fallback
    return max(low, min(high, number))


def normalize_settings(data: Any) -> dict[str, Any]:
    settings = dict(DEFAULT_SETTINGS)
    if not isinstance(data, dict):
        return settings
    provider = text_value(data.get("provider")).lower()
    settings["provider"] = provider if provider in ("claude", "codex") else ""
    settings["configured"] = data.get("configured") is True
    for key in ("claudePath", "codexPath", "claudeModel", "codexModel"):
        if key in data:
            settings[key] = text_value(data.get(key))[:400]
    effort = text_value(data.get("effort")).lower()
    settings["effort"] = effort if effort in EFFORTS else "default"
    for key in ("webAccess", "browser", "notify", "clipboard"):
        if isinstance(data.get(key), bool):
            settings[key] = data[key]
    settings["language"] = text_value(data.get("language"), 40) or "English"
    settings["timeout"] = _clamp_int(data.get("timeout"), 30, 900, DEFAULT_SETTINGS["timeout"])
    settings["parallel"] = _clamp_int(data.get("parallel"), 1, 4, DEFAULT_SETTINGS["parallel"])
    view = text_value(data.get("view")).lower()
    settings["view"] = view if view in VIEWS else "board"
    sort = text_value(data.get("sort")).lower()
    settings["sort"] = sort if sort in SORTS else "recent"
    settings["direction"] = "asc" if text_value(data.get("direction")).lower() == "asc" else "desc"
    return settings


def load_settings(path: str = SETTINGS_FILE) -> dict[str, Any]:
    try:
        return normalize_settings(read_json(path, {}))
    except (OSError, ValueError):
        return dict(DEFAULT_SETTINGS)


def save_settings(settings: dict[str, Any], path: str = SETTINGS_FILE) -> None:
    atomic_write_json(path, normalize_settings(settings))


# ---------------------------------------------------------------------------
# Pins


def new_pin_id() -> str:
    return "p" + uuid.uuid4().hex[:11]


def _string_list(value: Any, limit: int, item_limit: int = 400) -> list[str]:
    if not isinstance(value, list):
        return []
    result: list[str] = []
    for entry in value:
        text = text_value(entry, item_limit)
        if text and text not in result:
            result.append(text)
        if len(result) >= limit:
            break
    return result


def normalize_price(value: Any) -> dict[str, Any] | None:
    if not isinstance(value, dict):
        return None
    text = text_value(value.get("text"), 40)
    currency = text_value(value.get("currency"), 8).upper()
    amount = value.get("amount")
    if isinstance(amount, str):
        try:
            amount = float(amount.replace(" ", "").replace(",", "."))
        except ValueError:
            amount = None
    if isinstance(amount, bool) or not isinstance(amount, (int, float)):
        amount = None
    elif amount != amount or amount < 0:  # NaN or negative
        amount = None
    if not text and amount is None:
        return None
    if not text and amount is not None:
        text = f"{amount:,.2f}".rstrip("0").rstrip(".") + (f" {currency}" if currency else "")
    return {"text": text, "amount": float(amount) if amount is not None else None, "currency": currency}


def normalize_facts(value: Any) -> list[dict[str, str]]:
    if not isinstance(value, list):
        return []
    facts: list[dict[str, str]] = []
    seen: set[str] = set()
    for entry in value:
        if not isinstance(entry, dict):
            continue
        label = text_value(entry.get("label"), 32)
        fact = text_value(entry.get("value"), 160)
        if not label or not fact:
            continue
        key = fold(label)
        if key in seen:
            continue
        seen.add(key)
        facts.append({"label": label[:1].upper() + label[1:], "value": fact})
        if len(facts) >= 8:
            break
    return facts


def normalize_pin(data: dict[str, Any]) -> dict[str, Any]:
    url = normalize_url(data.get("url")) or text_value(data.get("url"))
    status = text_value(data.get("status")).lower()
    if status not in ("queued", "analyzing", "ready", "failed"):
        status = "ready" if data.get("analyzedAt") else "queued"
    pin_type = text_value(data.get("type")).lower()
    created = text_value(data.get("created")) or now_iso()
    pin: dict[str, Any] = {
        "id": text_value(data.get("id")) or new_pin_id(),
        "url": url,
        "finalUrl": text_value(data.get("finalUrl")),
        "title": text_value(data.get("title"), 160),
        "site": text_value(data.get("site"), 80),
        "domain": text_value(data.get("domain")) or domain_of(url),
        "description": text_value(data.get("description"), 900),
        "type": pin_type if pin_type in PIN_TYPES else ("" if status != "ready" else "other"),
        "category": clean_category_name(data.get("category")),
        "tags": [tag for tag in (clean_tag(t) for t in (data.get("tags") or []) if isinstance(t, str)) if tag][:10],
        "price": normalize_price(data.get("price")),
        "facts": normalize_facts(data.get("facts")),
        "image": text_value(data.get("image")),
        "imageFile": text_value(data.get("imageFile")),
        "photos": _string_list(data.get("photos"), 6),
        "photoFiles": _string_list(data.get("photoFiles"), 6),
        "note": text_value(data.get("note"), 600),
        "status": status,
        "error": text_value(data.get("error"), 600),
        "provider": text_value(data.get("provider")),
        "model": text_value(data.get("model"), 60),
        "created": created,
        "updated": text_value(data.get("updated")) or created,
        "analyzedAt": text_value(data.get("analyzedAt")),
        "attempts": _clamp_int(data.get("attempts"), 0, 99, 0),
        "lockedCategory": data.get("lockedCategory") is True,
    }
    if pin["category"] == UNSORTED:
        pin["category"] = ""
    return pin


class StoreLoadError(Exception):
    pass


class PinStore:
    """Thread-safe board state. Call ``save()`` after mutating."""

    def __init__(self, path: str = DATA_FILE) -> None:
        self.path = path
        self.lock = threading.RLock()
        self.pins: list[dict[str, Any]] = []
        self.aliases: dict[str, str] = {}
        self.load_warning = ""
        self._backed_up = False
        self.load()

    # -- persistence -------------------------------------------------------

    def load(self) -> None:
        with self.lock:
            try:
                data = read_json(self.path, {})
            except (OSError, ValueError) as exc:
                backup = f"{self.path}.unreadable-{datetime.now().strftime('%Y%m%d-%H%M%S')}"
                try:
                    shutil.copy2(self.path, backup)
                except OSError:
                    backup = ""
                self.load_warning = (
                    f"pins.json could not be read ({exc}). "
                    + (f"A copy was kept as {os.path.basename(backup)}." if backup else "")
                ).strip()
                data = {}
            raw_pins = data.get("pins") if isinstance(data, dict) else None
            self.pins = [normalize_pin(pin) for pin in raw_pins if isinstance(pin, dict)] if isinstance(raw_pins, list) else []
            raw_aliases = data.get("aliases") if isinstance(data, dict) else None
            self.aliases = {}
            if isinstance(raw_aliases, dict):
                for key, value in raw_aliases.items():
                    name = clean_category_name(value)
                    if isinstance(key, str) and key and name:
                        self.aliases[key] = name
            if self.consolidate():
                self.save()

    def save(self) -> None:
        with self.lock:
            if not self._backed_up and os.path.exists(self.path) and not self.load_warning:
                try:
                    shutil.copy2(self.path, self.path + ".bak")
                except OSError:
                    pass
                self._backed_up = True
            atomic_write_json(self.path, {"version": 1, "pins": self.pins, "aliases": self.aliases})

    # -- lookup ------------------------------------------------------------

    def get(self, pin_id: str) -> dict[str, Any] | None:
        with self.lock:
            for pin in self.pins:
                if pin["id"] == pin_id:
                    return pin
        return None

    def find_by_url(self, url: str) -> dict[str, Any] | None:
        key = url_key(url)
        with self.lock:
            for pin in self.pins:
                if url_key(pin["url"]) == key or (pin.get("finalUrl") and url_key(pin["finalUrl"]) == key):
                    return pin
        return None

    def categories(self) -> list[dict[str, Any]]:
        """Categories in use: name, key, count, latest created, and a cover pin."""

        with self.lock:
            groups: dict[str, dict[str, Any]] = {}
            for pin in self.pins:
                name = pin["category"]
                if not name:
                    continue
                entry = groups.setdefault(
                    name,
                    {"name": name, "key": concept_key(name), "count": 0, "latest": "", "cover": None, "tags": Counter()},
                )
                entry["count"] += 1
                if pin["created"] > entry["latest"]:
                    entry["latest"] = pin["created"]
                if pin.get("imageFile") and (entry["cover"] is None or pin["created"] > entry["cover"]["created"]):
                    entry["cover"] = pin
                entry["tags"].update(pin["tags"][1:] if len(pin["tags"]) > 1 else pin["tags"])
            return sorted(groups.values(), key=lambda entry: entry["name"].lower())

    def category_names(self) -> list[str]:
        return [entry["name"] for entry in self.categories()]

    def tag_counts(self) -> list[tuple[str, int]]:
        with self.lock:
            counter: Counter[str] = Counter()
            for pin in self.pins:
                counter.update(pin["tags"])
            return sorted(counter.items(), key=lambda item: (-item[1], item[0]))

    # -- de-duplication ----------------------------------------------------

    def resolve_category(self, proposed: Any, exclude: str | None = None, use_aliases: bool = True) -> str:
        """Map a proposed category onto an existing one when it is the same concept.

        ``aliases`` remember merges the user made ("Wine" merged into
        "Beverages"), so the AI cannot bring a merged board back. A category the
        user types on purpose skips them (``use_aliases=False``).
        """

        name = clean_category_name(proposed)
        if not name or concept_key(name) in ("", concept_key(UNSORTED)):
            return ""
        key = concept_key(name)
        with self.lock:
            existing = {concept_key(cat): cat for cat in self.category_names() if cat != exclude}
            alias = self.aliases.get(key) if use_aliases else None
            if alias and (not exclude or alias != exclude):
                alias_key = concept_key(alias)
                return existing.get(alias_key, alias)
            if key in existing:
                return existing[key]
            best_name, best_score = "", 0.0
            for existing_key, existing_name in existing.items():
                if similar_keys(key, existing_key):
                    score = difflib.SequenceMatcher(None, key, existing_key).ratio()
                    if score > best_score:
                        best_name, best_score = existing_name, score
            return best_name or name

    def resolve_tags(self, proposed: Any, limit: int = 8) -> list[str]:
        """Clean tags and reuse the spelling of an existing equivalent tag."""

        values = proposed if isinstance(proposed, list) else []
        with self.lock:
            vocabulary: dict[str, str] = {}
            for tag, _count in self.tag_counts():
                vocabulary.setdefault(concept_key(tag), tag)
        result: list[str] = []
        keys: list[str] = []
        for value in values:
            tag = clean_tag(value)
            key = concept_key(tag)
            if not tag or not key:
                continue
            canonical = vocabulary.get(key)
            if canonical is None:
                for vocab_key, vocab_tag in vocabulary.items():
                    if similar_keys(key, vocab_key):
                        canonical = vocab_tag
                        key = vocab_key
                        break
            canonical = canonical or tag
            if key in keys:
                continue
            keys.append(key)
            result.append(canonical)
            if len(result) >= limit:
                break
        return result

    def consolidate(self) -> bool:
        """Merge categories/tags that are the same concept. Returns True if changed."""

        changed = False
        with self.lock:
            # Categories: one display name per concept (aliases win, then the
            # most used spelling, then the oldest).
            usage: dict[str, Counter[str]] = {}
            first_seen: dict[str, str] = {}
            for pin in sorted(self.pins, key=lambda p: p["created"]):
                name = pin["category"]
                if not name:
                    continue
                key = concept_key(name)
                alias = self.aliases.get(key)
                if alias:
                    key = concept_key(alias)
                    usage.setdefault(key, Counter())[alias] += 0
                usage.setdefault(key, Counter())[name] += 1
                first_seen.setdefault(name, pin["created"])
            # Fold near-identical keys together (typos, alternate spellings).
            keys = sorted(usage, key=lambda k: -sum(usage[k].values()))
            merged_into: dict[str, str] = {}
            for index, key in enumerate(keys):
                if key in merged_into:
                    continue
                for other in keys[index + 1 :]:
                    if other not in merged_into and similar_keys(key, other):
                        merged_into[other] = key
                        usage[key].update(usage[other])
            canonical: dict[str, str] = {}
            for key in keys:
                if key in merged_into:
                    continue
                names = usage[key]
                alias_targets = [n for n in names if n in self.aliases.values()]
                if alias_targets:
                    best = alias_targets[0]
                else:
                    best = sorted(names, key=lambda n: (-names[n], first_seen.get(n, ""), n))[0]
                canonical[key] = best
            for pin in self.pins:
                name = pin["category"]
                if not name:
                    continue
                key = concept_key(name)
                alias = self.aliases.get(key)
                if alias:
                    key = concept_key(alias)
                key = merged_into.get(key, key)
                target = canonical.get(key, name)
                if target != name:
                    pin["category"] = target
                    changed = True

            # Tags: one spelling per concept across the board, no repeats per pin.
            tag_usage: dict[str, Counter[str]] = {}
            for pin in self.pins:
                for tag in pin["tags"]:
                    tag_usage.setdefault(concept_key(tag), Counter())[tag] += 1
            tag_keys = sorted(tag_usage, key=lambda k: -sum(tag_usage[k].values()))
            tag_merged: dict[str, str] = {}
            for index, key in enumerate(tag_keys):
                if key in tag_merged:
                    continue
                for other in tag_keys[index + 1 :]:
                    if other not in tag_merged and similar_keys(key, other):
                        tag_merged[other] = key
                        tag_usage[key].update(tag_usage[other])
            tag_canonical = {
                key: sorted(names, key=lambda n: (-names[n], n))[0]
                for key, names in tag_usage.items()
                if key not in tag_merged
            }
            for pin in self.pins:
                new_tags: list[str] = []
                for tag in pin["tags"]:
                    key = concept_key(tag)
                    if not key:
                        continue
                    key = tag_merged.get(key, key)
                    target = tag_canonical.get(key, tag)
                    if target not in new_tags:
                        new_tags.append(target)
                if new_tags != pin["tags"]:
                    pin["tags"] = new_tags
                    changed = True
        return changed

    # -- mutations ---------------------------------------------------------

    def add(self, url: str, note: str = "", category: str = "") -> dict[str, Any]:
        with self.lock:
            stamp = now_iso()
            pin = normalize_pin(
                {
                    "id": new_pin_id(),
                    "url": url,
                    "note": note,
                    "status": "queued",
                    "created": stamp,
                    "updated": stamp,
                }
            )
            resolved = self.resolve_category(category, use_aliases=False) if category else ""
            if resolved:
                self.aliases.pop(concept_key(resolved), None)
                pin["category"] = resolved
                pin["lockedCategory"] = True
            self.pins.append(pin)
            return pin

    def remove(self, pin_id: str) -> dict[str, Any] | None:
        with self.lock:
            for index, pin in enumerate(self.pins):
                if pin["id"] == pin_id:
                    return self.pins.pop(index)
        return None

    def set_category(self, pin_id: str, proposed: str) -> str:
        """User-chosen category: still de-duplicated, but never alias-redirected."""

        with self.lock:
            pin = self.get(pin_id)
            if not pin:
                return ""
            resolved = self.resolve_category(proposed, use_aliases=False)
            if resolved:
                # Choosing a name again on purpose undoes an earlier merge of it.
                self.aliases.pop(concept_key(resolved), None)
            pin["category"] = resolved
            pin["lockedCategory"] = bool(resolved)
            pin["updated"] = now_iso()
            return resolved

    def rename_category(self, old: str, new: str) -> str:
        """Rename (or merge, when ``new`` is an existing concept). Returns the target."""

        with self.lock:
            target = self.resolve_category(new, exclude=old)
            if not target:
                return ""
            if concept_key(target) != concept_key(old):
                self.aliases[concept_key(old)] = target
            for key, value in list(self.aliases.items()):
                if value == old:
                    self.aliases[key] = target
            self.aliases.pop(concept_key(target), None)
            for pin in self.pins:
                if pin["category"] == old:
                    pin["category"] = target
                    pin["updated"] = now_iso()
            self.consolidate()
            return target

    def remove_category(self, name: str) -> int:
        """Move every pin of ``name`` to Unsorted. Returns how many moved."""

        moved = 0
        with self.lock:
            for pin in self.pins:
                if pin["category"] == name:
                    pin["category"] = ""
                    pin["lockedCategory"] = False
                    pin["updated"] = now_iso()
                    moved += 1
            key = concept_key(name)
            self.aliases = {k: v for k, v in self.aliases.items() if v != name and k != key}
        return moved
