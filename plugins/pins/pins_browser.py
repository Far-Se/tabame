"""Look like a current browser, and use a real one when a site insists.

Many shops sit behind bot shields (Cloudflare, Akamai, AWS WAF, ...). Some only
want the headers a real browser sends; those get them from request_headers(),
built for the Edge or Chrome installed on this PC so the version stays current.
Others answer anything but a real browser with a 403 or a JavaScript
challenge. For those, render() loads the page in a hidden (headless) Edge,
which every Windows 10/11 PC has, or Chrome. Each run gets a new, empty,
temporary profile, so the user's cookies and sign-ins are never used.
"""

from __future__ import annotations

import os
import re
import shutil
import subprocess
import tempfile
import threading
import time
import urllib.parse
import uuid
from collections.abc import Callable, Iterator
from contextlib import contextmanager
from typing import Any

_NO_WINDOW = getattr(subprocess, "CREATE_NO_WINDOW", 0) if os.name == "nt" else 0

# Claimed when no browser is installed: the current major version in late 2026.
FALLBACK_MAJOR = 159
DOM_LIMIT = 8 * 1024 * 1024

# Load until the page's load event (or 10 s), then save the page. Fast, and it
# copes with pages that never stop loading, but a challenge page is saved as is.
QUICK = ("--timeout=10000",)
# Let the page's scripts run for 6 s of page time: a JavaScript bot check passes
# and reloads the real page. A page that keeps loading forever stalls this
# mode, so it only runs after QUICK came back with a challenge.
SETTLE = ("--virtual-time-budget=6000",)
_HARD_LIMITS = {QUICK: 25.0, SETTLE: 30.0}
# Opened on its own, an image shows in a page titled "name.jpg (1200×800)".
_IMAGE_TITLE = re.compile(r"<title>[^<]*\((\d{1,5})\s*[×xX]\s*(\d{1,5})\)\s*</title>", re.I)
SHOT_MAX = 1200

Tracker = Callable[[subprocess.Popen[bytes] | None], None]

_VERSION_DIR = re.compile(r"^(\d+)\.\d+\.\d+\.\d+$")
_INSTALLS = (
    ("edge", ("Microsoft", "Edge", "Application", "msedge.exe")),
    ("chrome", ("Google", "Chrome", "Application", "chrome.exe")),
)
_cache: dict[str, Any] = {"at": 0.0, "browser": None}
_cache_lock = threading.Lock()

_active: set[subprocess.Popen[bytes]] = set()
_active_lock = threading.Lock()
_stopping = threading.Event()


# ---------------------------------------------------------------------------
# Finding the browser


def _install_candidates() -> list[tuple[str, str]]:
    roots = [os.environ.get(name) for name in ("ProgramFiles(x86)", "ProgramFiles", "LOCALAPPDATA")]
    return [(os.path.join(root, *parts), kind) for kind, parts in _INSTALLS for root in roots if root]


def _major_version(executable: str) -> int | None:
    """Edge and Chrome keep each version in a folder named like 159.0.4402.78
    next to the exe."""

    try:
        names = os.listdir(os.path.dirname(executable))
    except OSError:
        return None
    majors = [int(match.group(1)) for match in map(_VERSION_DIR.match, names) if match]
    return max(majors) if majors else None


def find_browser() -> dict[str, Any] | None:
    """{"path", "kind" ("edge" or "chrome"), "major"} or None. Cached for 10 minutes."""

    with _cache_lock:
        if time.monotonic() - _cache["at"] < 600 and _cache["at"]:
            return _cache["browser"]
        browser = None
        for path, kind in _install_candidates():
            if os.path.isfile(path):
                browser = {"path": path, "kind": kind, "major": _major_version(path)}
                break
        _cache.update(at=time.monotonic(), browser=browser)
        return browser


def identity() -> dict[str, str]:
    """The user agent and client-hint brands of the installed browser, or of a
    current Chrome when there is none."""

    browser = find_browser()
    kind = browser["kind"] if browser else "chrome"
    major = (browser or {}).get("major") or FALLBACK_MAJOR
    agent = f"Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/{major}.0.0.0 Safari/537.36"
    brand = "Google Chrome"
    if kind == "edge":
        agent += f" Edg/{major}.0.0.0"
        brand = "Microsoft Edge"
    return {"userAgent": agent, "brands": f'"{brand}";v="{major}", "Chromium";v="{major}", "Not_A Brand";v="24"'}


def user_agent() -> str:
    return identity()["userAgent"]


# ---------------------------------------------------------------------------
# Headers for plain requests


def _fetch_site(referer: str | None, url: str) -> str:
    if not referer:
        return "cross-site"
    try:
        here = (urllib.parse.urlsplit(url).hostname or "").lower()
        there = (urllib.parse.urlsplit(referer).hostname or "").lower()
    except ValueError:
        return "cross-site"
    if here == there:
        return "same-origin"
    if here.split(".")[-2:] == there.split(".")[-2:]:
        return "same-site"
    return "cross-site"


def request_headers(
    purpose: str = "document",
    *,
    accept: str,
    url: str = "",
    referer: str | None = None,
    language: str | None = None,
    plain: bool = False,
) -> dict[str, str]:
    """What the browser sends when it opens a page (purpose "document") or
    loads a picture on one ("image"). plain=True sends only the basics, for
    the odd site that objects to the full set."""

    who = identity()
    language = language or "en-US,en;q=0.9"
    if plain:
        headers = {"User-Agent": who["userAgent"], "Accept": accept, "Accept-Language": language}
        if referer:
            headers["Referer"] = referer
        return headers
    hints = {"sec-ch-ua": who["brands"], "sec-ch-ua-mobile": "?0", "sec-ch-ua-platform": '"Windows"'}
    if purpose == "image":
        headers = {
            **hints,
            "User-Agent": who["userAgent"],
            "Accept": accept,
            "Sec-Fetch-Site": _fetch_site(referer, url),
            "Sec-Fetch-Mode": "no-cors",
            "Sec-Fetch-Dest": "image",
        }
    else:
        headers = {
            **hints,
            "Upgrade-Insecure-Requests": "1",
            "User-Agent": who["userAgent"],
            "Accept": accept,
            "Sec-Fetch-Site": "none" if not referer else _fetch_site(referer, url),
            "Sec-Fetch-Mode": "navigate",
            "Sec-Fetch-User": "?1",
            "Sec-Fetch-Dest": "document",
        }
    if referer:
        headers["Referer"] = referer
    headers["Accept-Language"] = language
    return headers


# ---------------------------------------------------------------------------
# Loading a page in the browser


def _work_dir() -> str:
    path = os.path.join(tempfile.gettempdir(), "tabame-pins")
    os.makedirs(path, exist_ok=True)
    return path


def kill_tree(process: subprocess.Popen[bytes]) -> None:
    if process.poll() is not None:
        return
    if os.name == "nt":
        try:
            subprocess.run(
                ["taskkill", "/PID", str(process.pid), "/T", "/F"],
                stdin=subprocess.DEVNULL,
                capture_output=True,
                timeout=15,
                creationflags=_NO_WINDOW,
            )
        except (OSError, subprocess.SubprocessError):
            pass
    try:
        process.kill()
    except OSError:
        pass


def stop_all() -> None:
    """Close every browser Pins started, and start no more (the plugin is closing)."""

    _stopping.set()
    with _active_lock:
        processes = list(_active)
    for process in processes:
        kill_tree(process)


def _remove_profile(path: str) -> None:
    for _attempt in range(10):
        shutil.rmtree(path, ignore_errors=True)
        if not os.path.exists(path):
            return
        time.sleep(0.2)  # the browser's helper processes may still hold a file


def _remove_stale_profiles(base: str, max_age: float = 1800.0) -> None:
    """Profiles left behind when the plugin was killed mid-run."""

    try:
        names = os.listdir(base)
    except OSError:
        return
    now = time.time()
    for name in names:
        path = os.path.join(base, name)
        try:
            if name.startswith("browser-") and now - os.path.getmtime(path) > max_age:
                shutil.rmtree(path, ignore_errors=True)
        except OSError:
            continue


@contextmanager
def _profile() -> Iterator[str]:
    """A new, empty browser profile, deleted afterwards."""

    base = _work_dir()
    _remove_stale_profiles(base)
    path = os.path.join(base, f"browser-{uuid.uuid4().hex[:10]}")
    try:
        yield path
    finally:
        _remove_profile(path)


def _run(browser: dict[str, Any], profile: str, tail: list[str], limit: float, track: Tracker | None) -> bytes | None:
    """Start the browser hidden, wait for it to finish, return what it printed
    (None when it failed or ran past ``limit`` seconds)."""

    args = [
        browser["path"],
        # When Tabame runs as administrator, so do Pins and this browser. Edge
        # and Chrome then restart themselves without admin rights, detached
        # from this process, so nothing would come back. No effect otherwise.
        "--do-not-de-elevate",
        "--headless=new",
        "--disable-gpu",
        "--no-first-run",
        "--no-default-browser-check",
        "--disable-sync",
        "--disable-extensions",
        "--disable-background-networking",
        "--disable-component-update",
        "--disable-default-apps",
        "--mute-audio",
        "--hide-scrollbars",
        "--lang=en-US",
        f"--user-data-dir={profile}",
        f"--user-agent={user_agent()}",
        *tail,
    ]
    try:
        process = subprocess.Popen(
            args,
            stdin=subprocess.DEVNULL,
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            cwd=_work_dir(),
            creationflags=_NO_WINDOW,
        )
    except OSError:
        return None
    with _active_lock:
        _active.add(process)
    if track is not None:
        track(process)
    try:
        try:
            stdout, _stderr = process.communicate(timeout=limit)
        except subprocess.TimeoutExpired:
            kill_tree(process)
            process.communicate()
            return None
    finally:
        with _active_lock:
            _active.discard(process)
        if track is not None:
            track(None)
    return stdout if process.returncode == 0 else None


def _dump(browser: dict[str, Any], profile: str, url: str, mode: tuple[str, ...], track: Tracker | None) -> str | None:
    stdout = _run(browser, profile, ["--window-size=1366,900", *mode, "--dump-dom", url], _HARD_LIMITS[mode], track)
    if not stdout or not stdout.strip():
        return None
    return stdout[:DOM_LIMIT].decode("utf-8", "replace")


def _load(
    browser: dict[str, Any],
    profile: str,
    url: str,
    is_challenge: Callable[[str], bool],
    track: Tracker | None,
    cancelled: Callable[[], bool] | None,
) -> str | None:
    html = _dump(browser, profile, url, QUICK, track)
    if html is not None and is_challenge(html):
        if _stopping.is_set() or (cancelled is not None and cancelled()):
            return None
        html = _dump(browser, profile, url, SETTLE, track) or html
    return html


def _usable(url: str) -> dict[str, Any] | None:
    if not url.lower().startswith(("http://", "https://")) or _stopping.is_set():
        return None
    return find_browser()


def render(
    url: str,
    *,
    is_challenge: Callable[[str], bool],
    track: Tracker | None = None,
    cancelled: Callable[[], bool] | None = None,
) -> str | None:
    """The page as the browser shows it (its HTML after scripts ran), or None
    when there is no browser or it failed. ``url`` must be an http(s) URL.

    ``track`` is called with the browser process when it starts and with None
    when it ends, so the caller can stop it.
    """

    browser = _usable(url)
    if browser is None:
        return None
    with _profile() as profile:
        return _load(browser, profile, url, is_challenge, track, cancelled)


def capture_image(
    url: str,
    path: str,
    *,
    is_challenge: Callable[[str], bool],
    track: Tracker | None = None,
    cancelled: Callable[[], bool] | None = None,
) -> bool:
    """Save the picture at ``url`` as a PNG at ``path``, for sites that only
    serve their pictures to real browsers: open the picture (getting past the
    bot check), read its size from the page title, then screenshot it at that
    size in the same profile, so the check isn't repeated."""

    browser = _usable(url)
    if browser is None:
        return False
    with _profile() as profile:
        html = _load(browser, profile, url, is_challenge, track, cancelled)
        size = _IMAGE_TITLE.search(html or "")
        if size is None or _stopping.is_set() or (cancelled is not None and cancelled()):
            return False
        width, height = int(size.group(1)), int(size.group(2))
        if width < 1 or height < 1:
            return False
        scale = min(1.0, SHOT_MAX / max(width, height))
        window = f"--window-size={max(1, round(width * scale))},{max(1, round(height * scale))}"
        tail = [window, "--force-device-scale-factor=1", *QUICK, f"--screenshot={path}", url]
        if _run(browser, profile, tail, _HARD_LIMITS[QUICK], track) is None:
            return False
    return os.path.isfile(path) and os.path.getsize(path) > 600
