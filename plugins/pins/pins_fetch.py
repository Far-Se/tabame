"""Download a page, distill it for the AI, and cache preview images.

The plugin reads every link itself before the AI sees it: Open Graph / Twitter
tags, JSON-LD structured data (products, offers, recipes, articles...), image
candidates, headings, price-looking text and an excerpt of the visible text.
That digest makes the AI fast and keeps image URLs real: the AI picks from URLs
that exist instead of guessing them.

Preview images are downloaded once and stored as small local thumbnails
(``cache/``), so the board loads instantly, keeps working when a site later
blocks hot-linking, and never decodes multi-megapixel photos per tile. Resizing
uses Windows' own imaging codecs through PowerShell/WPF; if that is unavailable
the original bytes are kept.
"""

from __future__ import annotations

import base64
import hashlib
import http.client
import ipaddress
import json
import os
import re
import shutil
import socket
import ssl
import subprocess
import tempfile
import unicodedata
import urllib.error
import urllib.parse
import urllib.request
import uuid
import zlib
from collections.abc import Callable
from html.parser import HTMLParser
from typing import Any

import pins_browser

DOCUMENT_ACCEPT = (
    "text/html,application/xhtml+xml,application/xml;q=0.9,image/avif,image/webp,image/apng,*/*;q=0.8,"
    "application/signed-exchange;v=b3;q=0.7"
)
# No AVIF or SVG: Flutter can't show them, so don't invite a CDN to send them.
IMAGE_ACCEPT = "image/webp,image/apng,image/png,image/jpeg,image/gif,image/*;q=0.8,*/*;q=0.5"
HTML_LIMIT = 4 * 1024 * 1024
IMAGE_LIMIT = 15 * 1024 * 1024
COVER_SIZE = 420
PHOTO_SIZE = 260

_NO_WINDOW = getattr(subprocess, "CREATE_NO_WINDOW", 0) if os.name == "nt" else 0


class FetchError(Exception):
    pass


class BlockedImage(FetchError):
    """The picture's host answered with a bot check instead of the picture."""


def _text(value: Any, limit: int | None = None) -> str:
    if value is None or isinstance(value, bool):
        return ""
    if isinstance(value, float):
        text = f"{value:g}"
    else:
        text = str(value)
    text = re.sub(r"\s+", " ", text).strip()
    if limit is not None and len(text) > limit:
        text = text[: max(0, limit - 1)].rstrip() + "…"
    return text


# ---------------------------------------------------------------------------
# HTTP


def to_ascii_url(url: str) -> str:
    """Percent-encode a URL (and IDNA its host) so urllib accepts it."""

    parts = urllib.parse.urlsplit(url)
    host = parts.hostname or ""
    try:
        host = host.encode("idna").decode("ascii")
    except UnicodeError:
        pass
    netloc = host + (f":{parts.port}" if parts.port else "")
    path = urllib.parse.quote(parts.path or "/", safe="/%:@!$&'()*+,;=-._~")
    query = urllib.parse.quote(parts.query, safe="=&%:@!$'()*+,;/?-._~")
    return urllib.parse.urlunsplit((parts.scheme, netloc, path, query, ""))


def is_web_url(url: str) -> bool:
    try:
        parts = urllib.parse.urlsplit(url)
        port_ok = parts.port is None or parts.port > 0  # .port raises for a port past 65535
    except ValueError:
        return False
    return port_ok and parts.scheme.lower() in ("http", "https") and bool(parts.hostname)


def _host_of(url: str | None) -> str:
    try:
        return (urllib.parse.urlsplit(url or "").hostname or "").lower().rstrip(".")
    except ValueError:
        return ""


def is_public_web_url(url: str) -> bool:
    """http(s) whose host is not this computer or the LAN, judged by the address
    as written (see picture_allowed for the DNS check)."""

    if not is_web_url(url):
        return False
    host = _host_of(url)
    if host == "localhost" or host.endswith((".localhost", ".local", ".internal", ".lan", ".home.arpa")):
        return False
    try:
        return ipaddress.ip_address(host).is_global
    except ValueError:
        return "." in host


def _resolves_publicly(host: str) -> bool:
    try:
        ipaddress.ip_address(host)
        return True  # literal addresses are judged by is_public_web_url
    except ValueError:
        pass
    try:
        infos = socket.getaddrinfo(host, None, type=socket.SOCK_STREAM)
    except (OSError, UnicodeError):
        return True  # the download itself reports the failed lookup
    for info in infos:
        try:
            if not ipaddress.ip_address(str(info[4][0]).split("%", 1)[0]).is_global:
                return False
        except ValueError:
            continue
    return True


def picture_allowed(url: str, page_url: str | None = None) -> bool:
    """Picture addresses come from untrusted pages (or the AI reading them), so
    they may only lead to public hosts, by name and by DNS. Pictures on the
    pinned page's own host are fine: the user chose that site (a NAS or an
    intranet page, say)."""

    if not is_web_url(url):
        return False
    host = _host_of(url)
    if page_url and host == _host_of(page_url):
        return True
    return is_public_web_url(url) and _resolves_publicly(host)


class _CheckedRedirects(urllib.request.HTTPRedirectHandler):
    """Refuses a redirect the caller doesn't allow (by default: anything but
    http and https) before it is followed."""

    def __init__(self, allow: Callable[[str], bool]) -> None:
        super().__init__()
        self.allow = allow

    def redirect_request(self, req, fp, code, msg, headers, newurl):  # noqa: ANN001, ANN201 - urllib's signature
        if not self.allow(newurl):
            fp.close()
            raise FetchError("the link redirected to an address Pins doesn't open")
        return super().redirect_request(req, fp, code, msg, headers, newurl)


def _decompress(body: bytes, encoding: str, limit: int) -> bytes:
    try:
        if "gzip" in encoding:
            return zlib.decompressobj(16 + zlib.MAX_WBITS).decompress(body, limit)
        if "deflate" in encoding:
            try:
                return zlib.decompressobj().decompress(body, limit)
            except zlib.error:
                return zlib.decompressobj(-zlib.MAX_WBITS).decompress(body, limit)
    except zlib.error as error:
        raise FetchError(f"the response could not be decompressed ({error})") from error
    return body


def _describe_network_error(error: BaseException) -> str:
    reason = getattr(error, "reason", error)
    if isinstance(reason, socket.timeout) or isinstance(error, (socket.timeout, TimeoutError)):
        return "the site took too long to answer"
    if isinstance(reason, socket.gaierror):
        return "the site's address could not be found"
    if isinstance(reason, ssl.SSLError):
        return f"secure connection failed ({_text(reason, 120)})"
    if isinstance(reason, ConnectionRefusedError):
        return "the connection was refused"
    return _text(reason, 160) or error.__class__.__name__


def http_get(
    url: str,
    *,
    accept: str,
    timeout: float = 20.0,
    limit: int = HTML_LIMIT,
    referer: str | None = None,
    language: str | None = None,
    allow_redirect: Callable[[str], bool] = is_web_url,
    purpose: str = "document",
    plain: bool = False,
) -> dict[str, Any]:
    if not is_web_url(url):
        raise FetchError("only http:// and https:// links can be read")
    headers = pins_browser.request_headers(purpose, accept=accept, url=url, referer=referer, language=language, plain=plain)
    headers["Accept-Encoding"] = "gzip, deflate"
    request = urllib.request.Request(to_ascii_url(url), headers=headers)
    contexts = [ssl.create_default_context(), ssl._create_unverified_context()]  # noqa: SLF001
    for attempt, context in enumerate(contexts):
        opener = urllib.request.build_opener(urllib.request.HTTPSHandler(context=context), _CheckedRedirects(allow_redirect))
        try:
            response = opener.open(request, timeout=timeout)
        except urllib.error.HTTPError as error:
            response = error
        except urllib.error.URLError as error:
            if attempt == 0 and isinstance(error.reason, ssl.SSLError):
                # Read-only metadata fetch: tolerate sites with a broken
                # certificate chain rather than failing the whole pin.
                continue
            raise FetchError(_describe_network_error(error)) from error
        except (socket.timeout, TimeoutError) as error:
            raise FetchError(_describe_network_error(error)) from error
        except (ConnectionError, OSError, ValueError, http.client.HTTPException) as error:
            raise FetchError(_describe_network_error(error)) from error
        try:
            with response:
                status = int(getattr(response, "status", None) or response.getcode() or 0)
                final_url = response.geturl() or url
                content_type = response.headers.get("Content-Type", "") or ""
                encoding = (response.headers.get("Content-Encoding", "") or "").lower()
                body = response.read(limit + 1)
        except (socket.timeout, TimeoutError, ConnectionError, OSError, http.client.HTTPException, AttributeError, ValueError) as error:
            raise FetchError(_describe_network_error(error)) from error
        truncated = len(body) > limit
        body = _decompress(body[:limit], encoding, limit)
        return {
            "status": status,
            "url": final_url,
            "contentType": content_type,
            "body": body,
            "truncated": truncated,
        }
    raise FetchError("secure connection failed")


def _curl() -> str | None:
    if os.name == "nt":
        system_root = os.environ.get("SystemRoot", r"C:\Windows")
        candidate = os.path.join(system_root, "System32", "curl.exe")
        if os.path.isfile(candidate):
            return candidate
    return shutil.which("curl")


def curl_get(
    url: str,
    *,
    accept: str,
    timeout: float = 25.0,
    limit: int = HTML_LIMIT,
    referer: str | None = None,
    follow_redirects: bool = True,
    purpose: str = "document",
) -> dict[str, Any]:
    """Same result shape as http_get, via the system curl (Windows 10+ ships it).

    Some bot shields challenge Python's TLS client but let curl through. curl
    can't vet each redirect, so callers that must vet them pass
    follow_redirects=False.
    """

    if not is_web_url(url):
        raise FetchError("only http:// and https:// links can be read")
    executable = _curl()
    if not executable:
        raise FetchError("curl is not available")
    target = os.path.join(_work_dir(), f"curl-{uuid.uuid4().hex[:8]}.bin")
    args = [
        executable,
        "-s",
        *(["-L"] if follow_redirects else []),
        "--proto",
        "=http,https",
        "--proto-redir",
        "=http,https",
        "--compressed",
        "--max-time",
        str(int(timeout)),
        "--max-filesize",
        str(limit),
        "-o",
        target,
        "-w",
        "%{http_code}\t%{url_effective}\t%{content_type}",
    ]
    for name, value in pins_browser.request_headers(purpose, accept=accept, url=url, referer=referer).items():
        args += ["-H", f"{name}: {value}"]
    args.append(to_ascii_url(url))
    try:
        completed = subprocess.run(
            args,
            stdin=subprocess.DEVNULL,
            capture_output=True,
            timeout=timeout + 10,
            creationflags=_NO_WINDOW,
        )
        fields = completed.stdout.decode("utf-8", "replace").strip().split("\t")
        status = int(fields[0]) if fields and fields[0].isdigit() else 0
        if completed.returncode != 0 or status == 0:
            raise FetchError(f"curl failed (exit {completed.returncode})")
        with open(target, "rb") as handle:
            body = handle.read(limit + 1)
    except (OSError, subprocess.SubprocessError) as error:
        raise FetchError(f"curl failed ({error})") from error
    finally:
        try:
            os.remove(target)
        except OSError:
            pass
    return {
        "status": status,
        "url": fields[1] if len(fields) > 1 and fields[1] else url,
        "contentType": fields[2] if len(fields) > 2 else "",
        "body": body[:limit],
        "truncated": len(body) > limit,
    }


def _work_dir() -> str:
    path = os.path.join(tempfile.gettempdir(), "tabame-pins")
    os.makedirs(path, exist_ok=True)
    return path


# Only markers that appear on interstitial challenge pages. Cloudflare also
# injects /cdn-cgi/challenge-platform scripts into normal pages, so that path
# alone must not count.
_CHALLENGE_MARKERS = (
    b"<title>just a moment...</title>",
    b"attention required! | cloudflare",
    b"cf-browser-verification",
    b"cf_chl_opt",
    b"window._cf_chl",
    b"please enable js and disable any ad blocker",
    b"captcha-delivery.com/captcha",  # DataDome
    b"<title>ddos-guard</title>",
    b"<title>access denied</title>",  # Akamai
    b"errors.edgesuite.net",
    b"/errors/validatecaptcha",  # Amazon
    b"px-captcha",  # HUMAN (PerimeterX)
    b"incapsula incident id",  # Imperva
    b"awswafintegration",  # AWS WAF
    b"sec-if-cpt-container",  # Akamai's behavioral challenge
)


def is_challenge_body(body: bytes) -> bool:
    """A bot check page. Real pages are larger, so big bodies never count."""

    if len(body) >= 60000:
        return False
    head = body[:20000].lower()
    return any(marker in head for marker in _CHALLENGE_MARKERS)


def looks_blocked(response: dict[str, Any]) -> bool:
    """A bot-shield challenge or rate limit instead of the real page."""

    return response["status"] in (401, 403, 429, 503) or is_challenge_body(response["body"])


def get_with_fallbacks(
    url: str,
    *,
    accept: str,
    timeout: float = 20.0,
    limit: int = HTML_LIMIT,
    referer: str | None = None,
    language: str | None = None,
) -> dict[str, Any]:
    """http_get, retried once with plain headers and then through curl when blocked."""

    response = http_get(url, accept=accept, timeout=timeout, limit=limit, referer=referer, language=language)
    if not looks_blocked(response):
        return response
    attempts = [
        lambda: http_get(url, accept="text/html,*/*", timeout=timeout, limit=limit, referer=referer, language=language, plain=True),
        lambda: curl_get(url, accept=accept, timeout=timeout + 5, limit=limit, referer=referer),
    ]
    for attempt in attempts:
        try:
            retry = attempt()
        except FetchError:
            continue
        if not looks_blocked(retry):
            return retry
    return response


def decode_html(body: bytes, content_type: str) -> str:
    candidates: list[str] = []
    match = re.search(r"charset=[\"']?([\w.:-]+)", content_type or "", re.IGNORECASE)
    if match:
        candidates.append(match.group(1))
    head = body[:4096].decode("ascii", "ignore")
    match = re.search(r"<meta[^>]+charset=[\"']?([\w.:-]+)", head, re.IGNORECASE)
    if match:
        candidates.append(match.group(1))
    candidates += ["utf-8", "cp1252"]
    for encoding in candidates:
        try:
            return body.decode(encoding)
        except (LookupError, UnicodeDecodeError):
            continue
    return body.decode("utf-8", "replace")


# ---------------------------------------------------------------------------
# HTML extraction

_SKIP_TEXT_TAGS = {"script", "style", "noscript", "template", "svg", "iframe", "object", "canvas", "select", "button"}
_BLOCK_TAGS = {
    "p",
    "div",
    "li",
    "ul",
    "ol",
    "br",
    "tr",
    "td",
    "th",
    "table",
    "section",
    "article",
    "header",
    "footer",
    "nav",
    "aside",
    "main",
    "h1",
    "h2",
    "h3",
    "h4",
    "h5",
    "h6",
    "dd",
    "dt",
    "dl",
    "form",
    "figure",
    "figcaption",
    "blockquote",
    "pre",
    "label",
}
_TEXT_LIMIT = 40000
_H1_MARK = "\x00h1\x00"


def parse_srcset(value: str) -> list[tuple[str, str, float]]:
    """Parse ``srcset`` into (url, kind, number); kind is "w", "x" or ""."""

    result: list[tuple[str, str, float]] = []
    pending: str | None = None
    for token in (value or "").split():
        ends = token.endswith(",")
        bare = token.rstrip(",")
        if pending is None:
            if ends:
                result.append((bare, "", 0.0))
            else:
                pending = bare
            continue
        match = re.fullmatch(r"(\d+(?:\.\d+)?)([wxh])", bare)
        if match:
            result.append((pending, match.group(2), float(match.group(1))))
            pending = None
        else:
            result.append((pending, "", 0.0))
            pending = None if ends else bare
            if ends:
                result.append((bare, "", 0.0))
    if pending:
        result.append((pending, "", 0.0))
    return [entry for entry in result if entry[0]]


def best_from_srcset(value: str, target: int = 800) -> tuple[str, int | None]:
    entries = parse_srcset(value)
    if not entries:
        return "", None
    widths = [(url, int(number)) for url, kind, number in entries if kind == "w"]
    if widths:
        larger = sorted((w, url) for url, w in widths if w >= target)
        if larger:
            return larger[0][1], larger[0][0]
        best = max(widths, key=lambda entry: entry[1])
        return best[0], best[1]
    densities = [(url, number) for url, kind, number in entries if kind == "x"]
    if densities:
        best = max((entry for entry in densities if entry[1] <= 2.0), key=lambda entry: entry[1], default=densities[0])
        return best[0], None
    return entries[0][0], None


def _int_attr(value: Any) -> int | None:
    match = re.match(r"\s*(\d{1,5})", str(value or ""))
    return int(match.group(1)) if match else None


class _Extractor(HTMLParser):
    def __init__(self) -> None:
        super().__init__(convert_charrefs=True)
        self.lang = ""
        self.base_href = ""
        self.title_parts: list[str] = []
        self.meta: dict[str, list[str]] = {}
        self.links: list[dict[str, str]] = []
        self.jsonld: list[str] = []
        self.images: list[dict[str, Any]] = []
        self.headings: list[tuple[str, str]] = []
        self.text_parts: list[str] = []
        self.text_length = 0
        self._h1_marked = False
        self._in_title = False
        self._skip_depth = 0
        self._jsonld_parts: list[str] | None = None
        self._heading: tuple[str, list[str]] | None = None

    # -- tags --------------------------------------------------------------

    def handle_starttag(self, tag: str, attrs: list[tuple[str, str | None]]) -> None:
        attributes = {name.lower(): (value or "") for name, value in attrs}
        if tag == "html" and attributes.get("lang"):
            self.lang = attributes["lang"].strip()
        elif tag == "base" and attributes.get("href") and not self.base_href:
            self.base_href = attributes["href"].strip()
        elif tag == "title" and not self._skip_depth:
            self._in_title = True
        elif tag == "meta":
            key = (attributes.get("property") or attributes.get("name") or attributes.get("itemprop") or "").strip().lower()
            content = attributes.get("content", "").strip()
            if key and content:
                values = self.meta.setdefault(key, [])
                if len(values) < 8 and content not in values:
                    values.append(content)
        elif tag == "link":
            rel = attributes.get("rel", "").lower()
            href = attributes.get("href", "").strip()
            if rel and href:
                self.links.append({"rel": rel, "href": href, "sizes": attributes.get("sizes", ""), "type": attributes.get("type", "")})
        elif tag in ("img", "source"):
            self._collect_image(tag, attributes)
        elif tag == "script":
            if "ld+json" in attributes.get("type", "").lower():
                self._jsonld_parts = []
            self._skip_depth += 1
            return
        if tag in _SKIP_TEXT_TAGS:
            self._skip_depth += 1
            return
        if tag in _BLOCK_TAGS:
            self._add_break()
        if tag in ("h1", "h2", "h3") and not self._skip_depth:
            if tag == "h1" and not self._h1_marked:
                # Marks where the main heading starts so the excerpt can begin
                # at the content instead of the navigation. See text().
                self._h1_marked = True
                self._add_break()
                self.text_parts.append(_H1_MARK + "\n")
            self._heading = (tag, [])

    def handle_startendtag(self, tag: str, attrs: list[tuple[str, str | None]]) -> None:
        # Self-closing tags never open a skip region or heading.
        if tag in ("img", "source", "meta", "link", "base", "br"):
            self.handle_starttag(tag, attrs)
        elif tag in _BLOCK_TAGS:
            self._add_break()

    def handle_endtag(self, tag: str) -> None:
        if tag == "title":
            self._in_title = False
        elif tag == "script":
            if self._jsonld_parts is not None:
                self.jsonld.append("".join(self._jsonld_parts))
                self._jsonld_parts = None
            self._skip_depth = max(0, self._skip_depth - 1)
            return
        if tag in _SKIP_TEXT_TAGS:
            self._skip_depth = max(0, self._skip_depth - 1)
            return
        if self._heading and tag == self._heading[0]:
            text = _text("".join(self._heading[1]), 160)
            if text and len(self.headings) < 12:
                self.headings.append((tag, text))
            self._heading = None
        if tag in _BLOCK_TAGS:
            self._add_break()

    def handle_data(self, data: str) -> None:
        if self._jsonld_parts is not None:
            self._jsonld_parts.append(data)
            return
        if self._in_title:
            self.title_parts.append(data)
            return
        if self._skip_depth:
            return
        if self._heading is not None:
            self._heading[1].append(data)
        text = re.sub(r"\s+", " ", data)
        if not text.strip() or self.text_length >= _TEXT_LIMIT:
            return
        self.text_parts.append(text)
        self.text_length += len(text)

    # -- helpers -----------------------------------------------------------

    def _add_break(self) -> None:
        if self.text_parts and not self.text_parts[-1].endswith("\n"):
            self.text_parts.append("\n")
            self.text_length += 1

    def _collect_image(self, tag: str, attributes: dict[str, str]) -> None:
        if len(self.images) >= 120:
            return
        src = ""
        width = _int_attr(attributes.get("width"))
        for key in (
            "data-zoom-image",
            "data-large_image",
            "data-large-image",
            "data-full",
            "data-src",
            "data-lazy-src",
            "data-original",
            "data-lazy",
            "src",
        ):
            value = attributes.get(key, "").strip()
            if value and not value.startswith("data:"):
                src = value
                break
        height = _int_attr(attributes.get("height"))
        srcset = attributes.get("data-srcset") or attributes.get("srcset") or ""
        if srcset:
            best, best_width = best_from_srcset(srcset)
            if best and not best.startswith("data:"):
                if not src or (best_width and (width is None or best_width > width)):
                    src = best
                    if best_width:
                        # Keep the aspect ratio of the width/height attributes.
                        if width and height:
                            height = round(height * best_width / width)
                        width = best_width
        if not src:
            return
        self.images.append(
            {
                "src": src,
                "width": width,
                "height": height,
                "alt": _text(attributes.get("alt"), 100),
                "hint": " ".join(
                    attributes.get(key, "") for key in ("class", "id", "alt", "title", "itemprop")
                ).lower(),
                "itemprop": attributes.get("itemprop", "").lower(),
            }
        )

    # -- results -----------------------------------------------------------

    def text(self) -> tuple[str, int | None]:
        """Visible text with repeated lines removed, plus the main heading offset.

        Responsive sites print menus and blocks twice (desktop + mobile); keeping
        only the first copy of each line roughly halves the excerpt.
        """

        joined = "".join(self.text_parts)
        joined = re.sub(r"[ \t]+", " ", joined)
        lines: list[str] = []
        seen: set[str] = set()
        h1_offset: int | None = None
        length = 0
        for raw_line in joined.split("\n"):
            line = raw_line.strip()
            if not line:
                continue
            if line == _H1_MARK:
                if h1_offset is None:
                    h1_offset = length
                continue
            key = line.lower()
            if key in seen:
                continue
            seen.add(key)
            lines.append(line)
            length += len(line) + 1
        return "\n".join(lines), h1_offset


def _lower_keys(value: Any, depth: int = 0) -> Any:
    if depth > 14:
        return None
    if isinstance(value, dict):
        return {str(key).lower().lstrip("@"): _lower_keys(item, depth + 1) for key, item in value.items()}
    if isinstance(value, list):
        return [_lower_keys(item, depth + 1) for item in value[:60]]
    return value


def _jsonld_nodes(blocks: list[str]) -> list[dict[str, Any]]:
    nodes: list[dict[str, Any]] = []

    def walk(value: Any, depth: int = 0) -> None:
        if depth > 8 or len(nodes) > 120:
            return
        if isinstance(value, list):
            for item in value:
                walk(item, depth + 1)
        elif isinstance(value, dict):
            if "graph" in value:
                walk(value["graph"], depth + 1)
            if value.get("type"):
                nodes.append(value)
            for key in ("mainentity", "itemreviewed", "about"):
                if isinstance(value.get(key), (dict, list)):
                    walk(value[key], depth + 1)

    for raw in blocks:
        text = raw.strip()
        text = re.sub(r"^\s*(?:<!--|//<!\[CDATA\[)|(?:-->|//\]\]>)\s*$", "", text).strip()
        if not text:
            continue
        try:
            data = json.loads(text, strict=False)
        except ValueError:
            try:
                data = json.loads(re.sub(r",\s*([}\]])", r"\1", text), strict=False)
            except ValueError:
                continue
        walk(_lower_keys(data))
    return nodes


def _node_types(node: dict[str, Any]) -> list[str]:
    raw = node.get("type")
    values = raw if isinstance(raw, list) else [raw]
    return [str(value).rsplit("/", 1)[-1].lower() for value in values if isinstance(value, str)]


def _scalar(value: Any, limit: int = 160) -> str:
    if isinstance(value, bool) or value is None:
        return ""
    if isinstance(value, (str, int, float)):
        return _text(value, limit)
    if isinstance(value, dict):
        if value.get("streetaddress") or value.get("addresslocality"):
            parts = [_scalar(value.get(key), 60) for key in ("streetaddress", "addresslocality", "addressregion", "addresscountry")]
            return _text(", ".join(part for part in parts if part), limit)
        for key in ("name", "value", "ratingvalue", "text", "url", "contenturl"):
            if value.get(key) not in (None, ""):
                return _scalar(value[key], limit)
        return ""
    if isinstance(value, list):
        return _text(", ".join(part for part in (_scalar(item, 60) for item in value[:4]) if part), limit)
    return ""


def _node_images(node: dict[str, Any]) -> list[str]:
    urls: list[str] = []

    def add(value: Any) -> None:
        if isinstance(value, str) and value.strip():
            urls.append(value.strip())
        elif isinstance(value, dict):
            for key in ("url", "contenturl", "thumbnailurl"):
                if isinstance(value.get(key), str):
                    urls.append(value[key].strip())
                    break
        elif isinstance(value, list):
            for item in value[:8]:
                add(item)

    add(node.get("image"))
    add(node.get("thumbnailurl"))
    return urls


def _offer_info(offers: Any) -> dict[str, Any]:
    offer = offers[0] if isinstance(offers, list) and offers else offers
    if not isinstance(offer, dict):
        return {}
    price = offer.get("price")
    currency = offer.get("pricecurrency")
    spec = offer.get("pricespecification")
    if isinstance(spec, list) and spec:
        spec = spec[0]
    if price in (None, "") and isinstance(spec, dict):
        price = spec.get("price")
        currency = currency or spec.get("pricecurrency")
    low, high = offer.get("lowprice"), offer.get("highprice")
    if price in (None, "") and low not in (None, ""):
        price = low
    info: dict[str, Any] = {
        "price": _scalar(price, 20),
        "currency": _scalar(currency, 8).upper(),
        "availability": _scalar(offer.get("availability"), 60).rsplit("/", 1)[-1],
    }
    if low not in (None, "") and high not in (None, "") and str(low) != str(high):
        info["range"] = f"{_scalar(low, 20)}–{_scalar(high, 20)}"
    return info


def _to_amount(value: Any) -> float | None:
    text = _scalar(value, 30).replace(" ", "")
    if not text:
        return None
    if re.fullmatch(r"\d{1,3}(?:\.\d{3})+,\d{1,2}", text) or re.fullmatch(r"\d+,\d{1,2}", text):
        text = text.replace(".", "").replace(",", ".")
    else:
        text = text.replace(",", "")
    try:
        return float(text)
    except ValueError:
        return None


def parse_amount(text: Any) -> float | None:
    """First number in a price label: "39,00 lei" -> 39.0, "$1,234.50" -> 1234.5."""

    match = re.search(r"\d[\d., ]*", _text(text))
    if not match:
        return None
    return _to_amount(match.group(0).strip(" .,"))


_BORING_TYPES = {
    "website",
    "webpage",
    "breadcrumblist",
    "listitem",
    "imageobject",
    "searchaction",
    "readaction",
    "sitenavigationelement",
    "wpheader",
    "wpfooter",
    "wpsidebar",
    "entrypoint",
    "propertyvaluespecification",
    "collectionpage",
    "itempage",
    "contactpoint",
    "postaladdress",
    "person",
    "offer",
    "aggregateoffer",
    "brand",
    "rating",
    "aggregaterating",
    "review",
    "searchresultspage",
    "itemlist",
    "faqpage",
    "question",
    "answer",
    "howtostep",
    "geocoordinates",
    "openinghoursspecification",
    "quantitativevalue",
}

_SUMMARY_FIELDS = (
    ("brand", "brand"),
    ("manufacturer", "manufacturer"),
    ("model", "model"),
    ("sku", "sku"),
    ("gtin13", "gtin"),
    ("color", "color"),
    ("material", "material"),
    ("size", "size"),
    ("weight", "weight"),
    ("category", "category"),
    ("author", "author"),
    ("datepublished", "published"),
    ("startdate", "starts"),
    ("enddate", "ends"),
    ("location", "location"),
    ("address", "address"),
    ("telephone", "phone"),
    ("pricerange", "price range"),
    ("servescuisine", "cuisine"),
    ("recipecuisine", "cuisine"),
    ("recipeyield", "yield"),
    ("totaltime", "total time"),
    ("duration", "duration"),
    ("uploaddate", "uploaded"),
    ("byartist", "artist"),
    ("director", "director"),
    ("genre", "genre"),
    ("numberofpages", "pages"),
    ("isbn", "isbn"),
    ("operatingsystem", "os"),
    ("applicationcategory", "app category"),
    ("openinghours", "opening hours"),
)


def summarize_structured(nodes: list[dict[str, Any]]) -> dict[str, Any]:
    summaries: list[str] = []
    images: list[str] = []
    breadcrumbs: list[str] = []
    price: dict[str, Any] | None = None
    site_name = ""
    product_name = ""
    for node in nodes:
        types = _node_types(node)
        if "breadcrumblist" in types and not breadcrumbs:
            elements = node.get("itemlistelement")
            if isinstance(elements, list):
                for element in elements[:8]:
                    if isinstance(element, dict):
                        name = _scalar(element.get("name"), 60) or _scalar(element.get("item"), 60)
                        if name and not name.startswith("http"):
                            breadcrumbs.append(name)
        if "website" in types and not site_name:
            site_name = _scalar(node.get("name"), 80)
    interesting = [node for node in nodes if not set(_node_types(node)) <= _BORING_TYPES]
    if not interesting:
        interesting = [node for node in nodes if "organization" in _node_types(node) or "localbusiness" in _node_types(node)]
    for node in interesting[:4]:
        types = _node_types(node)
        label = next((t for t in types if t not in _BORING_TYPES), types[0] if types else "thing")
        name = _scalar(node.get("name"), 140) or _scalar(node.get("headline"), 140)
        parts = [f"name: {name}"] if name else []
        if "product" in types or "productgroup" in types:
            product_name = product_name or name
        offer = _offer_info(node.get("offers")) if node.get("offers") else {}
        if offer.get("price"):
            text = f"{offer.get('range') or offer['price']} {offer.get('currency', '')}".strip()
            parts.append(f"price: {text}")
            amount = _to_amount(offer["price"])
            if price is None and amount is not None:
                price = {"amount": amount, "currency": offer.get("currency", "")}
        if offer.get("availability"):
            parts.append(f"availability: {offer['availability']}")
        for key, title in _SUMMARY_FIELDS:
            value = _scalar(node.get(key), 120)
            if value and not value.startswith("http"):
                parts.append(f"{title}: {value}")
        rating = node.get("aggregaterating")
        if isinstance(rating, dict) and rating.get("ratingvalue") not in (None, ""):
            count = _scalar(rating.get("reviewcount") or rating.get("ratingcount"), 12)
            best = _scalar(rating.get("bestrating"), 6) or "5"
            parts.append(f"rating: {_scalar(rating.get('ratingvalue'), 8)}/{best}" + (f" ({count} reviews)" if count else ""))
        description = _scalar(node.get("description"), 600)
        if description:
            parts.append(f"description: {description}")
        if parts:
            summaries.append(f"{label}: " + "; ".join(parts))
        images.extend(_node_images(node))
    return {
        "summaries": summaries,
        "images": images,
        "breadcrumbs": breadcrumbs,
        "price": price,
        "siteName": site_name,
        "productName": product_name,
    }


_PRICE_RE = re.compile(
    r"(?:(?:€|\$|£|¥|₹|\bRON|\bLEI|\bEUR|\bUSD|\bGBP|\bCHF)\s?\d[\d.,\s]{0,10}\d"
    r"|\d[\d.,\s]{0,10}\d?\s?(?:lei\b|ron\b|eur\b|euro\b|€|\$|£|usd\b|gbp\b|chf\b|pln\b|zł|huf\b|ft\b|kč|czk\b|kr\b|sek\b|nok\b|dkk\b))",
    re.IGNORECASE,
)


def price_snippets(text: str, limit: int = 6) -> list[str]:
    snippets: list[str] = []
    for match in _PRICE_RE.finditer(text):
        value = _text(match.group(0))
        if not re.search(r"\d", value) or value in snippets:
            continue
        start = max(0, match.start() - 40)
        end = min(len(text), match.end() + 25)
        context = _text(text[start:end].replace("\n", " · "), 120)
        snippets.append(context)
        if len(snippets) >= limit:
            break
    return snippets


_LOGO_HINT = re.compile(r"logo|icon|sprite|favicon|flag|avatar|placeholder|loading|spinner|pixel|blank|badge|payment|banner|social|rating|star", re.I)
# Bot-shield sensors and tracking pixels, never a picture of the page.
_TRACKER = re.compile(
    r"/akam/\d+/|/cdn-cgi/|//(?:www\.)?facebook\.com/tr\b|google-analytics\.com/|doubleclick\.net/|//bat\.bing\.com/", re.I
)


def image_candidates(extractor: _Extractor, structured: dict[str, Any], base_url: str) -> list[dict[str, Any]]:
    base = urllib.parse.urljoin(base_url, extractor.base_href) if extractor.base_href else base_url
    candidates: dict[str, dict[str, Any]] = {}
    order: list[str] = []

    def add(raw: str, source: str, score: float, width: int | None = None, height: int | None = None, alt: str = "") -> None:
        if not raw or raw.startswith("data:"):
            return
        url = urllib.parse.urljoin(base, raw.strip())
        if not url.lower().startswith(("http://", "https://")) or _TRACKER.search(url):
            return
        path = urllib.parse.urlsplit(url).path.lower()
        if path.endswith((".svg", ".svgz", ".ico")):
            return
        existing = candidates.get(url)
        if existing:
            if score > existing["score"]:
                existing.update({"source": source, "score": score})
            existing["width"] = existing.get("width") or width
            existing["height"] = existing.get("height") or height
            return
        candidates[url] = {"url": url, "source": source, "score": score, "width": width, "height": height, "alt": alt}
        order.append(url)

    meta = extractor.meta
    og_width = _int_attr((meta.get("og:image:width") or [""])[0])
    og_height = _int_attr((meta.get("og:image:height") or [""])[0])
    for key in ("og:image:secure_url", "og:image:url", "og:image"):
        for index, value in enumerate(meta.get(key, [])):
            add(value, "og:image", 100 - index, og_width if index == 0 else None, og_height if index == 0 else None)
    for key in ("twitter:image", "twitter:image:src"):
        for value in meta.get(key, []):
            add(value, "twitter:image", 90)
    for index, value in enumerate(structured.get("images", [])[:10]):
        add(value, "structured data", 97 - index)
    for key in ("image", "thumbnail", "thumbnailurl"):
        for value in meta.get(key, [])[:2]:
            add(value, "meta image", 80)
    for link in extractor.links:
        if "image_src" in link["rel"].split():
            add(link["href"], "image_src", 85)
    big_images = 0
    for image in extractor.images:
        width, height = image.get("width"), image.get("height")
        if (width is not None and width < 120) or (height is not None and height < 120):
            continue
        score = 45.0
        if width and height:
            score += min(30.0, (width * height) / 25000.0)
        elif width:
            score += min(20.0, width / 50.0)
        if image.get("itemprop") == "image":
            score += 25
        if _LOGO_HINT.search(image.get("hint", "") + " " + image["src"]):
            score -= 40
        if big_images < 3 and score >= 45:
            score += 5 - big_images
            big_images += 1
        add(image["src"], "img", score, width, height, image.get("alt", ""))
    for link in extractor.links:
        rels = link["rel"].split()
        if "apple-touch-icon" in rels or "apple-touch-icon-precomposed" in rels:
            add(link["href"], "site icon", 8)
        elif "icon" in rels:
            size = _int_attr(link.get("sizes"))
            if (size and size >= 96) or link["href"].lower().split("?")[0].endswith(".png"):
                add(link["href"], "site icon", 5 + (size or 0) / 100)
    ranked = sorted(candidates.values(), key=lambda entry: (-entry["score"], order.index(entry["url"])))
    return ranked[:14]


_TITLE_SEPARATOR = re.compile(r"\s+[|–—·•»]\s+|\s+-\s+")
_SECOND_LEVEL = {"co", "com", "org", "net", "gov", "ac", "edu", "ltd", "plc"}


def _squash(value: str) -> str:
    ascii_text = unicodedata.normalize("NFKD", value or "").encode("ascii", "ignore").decode("ascii")
    return re.sub(r"[^a-z0-9]+", "", ascii_text.lower())


def _domain_label(url: str) -> str:
    """The brand part of a host: "www.barber-store.ro" -> "barber-store"."""

    try:
        host = (urllib.parse.urlsplit(url).hostname or "").lower()
    except ValueError:
        return ""
    labels = [label for label in host.split(".") if label and label != "www"]
    if len(labels) >= 3 and labels[-2] in _SECOND_LEVEL:
        return labels[-3]
    return labels[-2] if len(labels) >= 2 else (labels[0] if labels else "")


def _clean_title(title: str, site_name: str, base_url: str = "") -> str:
    """Drop a trailing " | Site" / " - Site" suffix from a page title.

    Only a suffix that names the site (or its domain) is removed, plus a short
    " | ..." tail, which is nearly always the site. Product names often contain
    dashes ("Aroma - MARKET AROMA - Velvet Touch 100 ml") and must survive.
    """

    title = _text(title)
    separators = list(_TITLE_SEPARATOR.finditer(title))
    if not separators:
        return _text(title, 160)
    last = separators[-1]
    head, tail = title[: last.start()].strip(), title[last.end() :].strip()
    if len(head) < 3:
        return _text(title, 160)
    tail_key = _squash(tail)
    names = {name for name in (_squash(site_name), _squash(_domain_label(base_url))) if len(name) >= 3}
    if tail_key and any(tail_key in name or name in tail_key for name in names):
        return _text(head, 160)
    if "|" in last.group(0) and len(tail) <= 30 and len(head) >= 8:
        return _text(head, 160)
    return _text(title, 160)


def extract_page(html_text: str, base_url: str) -> dict[str, Any]:
    extractor = _Extractor()
    try:
        extractor.feed(html_text)
        extractor.close()
    except Exception:  # HTMLParser is lenient, but never let a bad page crash a pin.
        pass
    meta = extractor.meta

    def first(*keys: str) -> str:
        for key in keys:
            values = meta.get(key)
            if values:
                return _text(values[0], 600)
        return ""

    nodes = _jsonld_nodes(extractor.jsonld)
    structured = summarize_structured(nodes)
    text, h1_offset = extractor.text()
    site_name = first("og:site_name", "application-name", "apple-mobile-web-app-title", "twitter:site") or structured["siteName"]
    site_name = site_name.lstrip("@")
    doc_title = _text("".join(extractor.title_parts), 200)
    og_title = first("og:title", "twitter:title")
    title = og_title or structured["productName"] or (extractor.headings[0][1] if extractor.headings else "") or doc_title
    title = _clean_title(title, site_name, base_url)
    description = first("og:description", "description", "twitter:description")

    price = structured["price"]
    meta_amount = first("product:price:amount", "og:price:amount", "price")
    if price is None and meta_amount:
        amount = _to_amount(meta_amount)
        if amount is not None:
            price = {"amount": amount, "currency": first("product:price:currency", "og:price:currency", "pricecurrency").upper()}

    canonical = ""
    for link in extractor.links:
        if "canonical" in link["rel"].split():
            canonical = urllib.parse.urljoin(base_url, link["href"])
            break

    start = 0
    if h1_offset is not None and h1_offset > 300:
        # Begin a little before the main heading, on a line boundary.
        start = text.rfind("\n", 0, max(0, h1_offset - 250)) + 1
    excerpt = text[start : start + 3600]

    return {
        "lang": extractor.lang,
        "title": title,
        "documentTitle": doc_title,
        "siteName": _text(site_name, 80),
        "description": description,
        "ogType": first("og:type"),
        "keywords": first("keywords", "news_keywords"),
        "canonical": canonical,
        "headings": extractor.headings,
        "structured": structured["summaries"],
        "breadcrumbs": structured["breadcrumbs"],
        "price": price,
        "images": image_candidates(extractor, structured, base_url),
        "priceSnippets": price_snippets(text),
        "excerpt": excerpt,
        "textLength": len(text),
    }


def _new_page(url: str) -> dict[str, Any]:
    return {"url": url, "finalUrl": url, "status": 0, "error": "", "kind": "html", "images": []}


def _read_response(page: dict[str, Any], response: dict[str, Any]) -> None:
    page["status"] = response["status"]
    page["finalUrl"] = response["url"] or page["url"]
    content_type = response["contentType"].lower()
    page["contentType"] = content_type.split(";")[0].strip()
    if content_type.startswith("image/"):
        page["kind"] = "image"
        page["images"] = [{"url": page["finalUrl"], "source": "the link itself", "score": 200, "width": None, "height": None, "alt": ""}]
        page["title"] = urllib.parse.unquote(urllib.parse.urlsplit(page["finalUrl"]).path.rsplit("/", 1)[-1])
        return
    if "pdf" in content_type:
        page["kind"] = "pdf"
        page["title"] = urllib.parse.unquote(urllib.parse.urlsplit(page["finalUrl"]).path.rsplit("/", 1)[-1])
        return
    if looks_blocked(response):
        page["blocked"] = True
        page["error"] = (
            f"the site answered HTTP {response['status']} (a bot check or rate limit)"
            if response["status"] >= 400
            else "the site showed a bot check instead of the page"
        )
    elif response["status"] >= 400:
        page["error"] = f"the site answered HTTP {response['status']}"
    html_text = decode_html(response["body"], response["contentType"])
    _read_html(page, html_text)


def _read_html(page: dict[str, Any], html_text: str) -> None:
    try:
        page.update(extract_page(html_text, page["finalUrl"]))
    except Exception as error:  # noqa: BLE001 - keep the pin even if parsing fails
        page["error"] = page["error"] or f"the page could not be parsed ({error})"
    if not page.get("error") and page.get("textLength", 0) < 200 and not page.get("description") and not page.get("structured"):
        page["thin"] = True


_NOT_WEB_PAGES = ("application/json", "text/plain", "text/xml", "application/xml", "application/rss+xml", "application/atom+xml")


def browser_might_help(page: dict[str, Any]) -> bool:
    """A bot check, a site that didn't answer, or a page without pictures
    (often one that builds itself with JavaScript)."""

    if page.get("kind") != "html":
        return False
    error = page.get("error") or ""
    if error.startswith(("only http", "the site's address could not be found")):
        return False
    status = page.get("status") or 0
    if status in (404, 410):
        return False
    if page.get("blocked") or error or status >= 400:
        return True
    if page.get("contentType") in _NOT_WEB_PAGES:
        return False
    return not page.get("images") or bool(page.get("thin"))


def is_challenge_html(html_text: str) -> bool:
    """A bot check page (see looks_blocked) instead of the real page."""

    return len(html_text) < 60000 and is_challenge_body(html_text.encode("utf-8", "replace"))


def _browser_page(
    url: str,
    final_url: str,
    track: Callable[[subprocess.Popen[bytes] | None], None] | None,
    cancelled: Callable[[], bool] | None,
) -> dict[str, Any] | None:
    """``final_url``: where the plain download was redirected to, when it got
    through; the browser doesn't say, and relative links need it."""

    html_text = pins_browser.render(to_ascii_url(url), is_challenge=is_challenge_html, track=track, cancelled=cancelled)
    if not html_text or is_challenge_html(html_text):
        return None
    page = _new_page(url)
    page.update(finalUrl=final_url, status=200, contentType="text/html", via="browser")
    _read_html(page, html_text)
    if page.get("error") or not (page.get("title") or page.get("images")):
        return None
    return page


def fetch_page(
    url: str,
    timeout: float = 15.0,
    language: str | None = None,
    *,
    use_browser: bool = True,
    track: Callable[[subprocess.Popen[bytes] | None], None] | None = None,
    cancelled: Callable[[], bool] | None = None,
) -> dict[str, Any]:
    """Download ``url`` and extract metadata. Never raises: errors land in ``error``.

    When the site turns the download away or the page has no pictures, and
    ``use_browser`` is on, the page is loaded in a hidden browser instead
    (see pins_browser). ``track`` and ``cancelled`` let the caller stop it.
    """

    page = _new_page(url)
    try:
        response = get_with_fallbacks(url, accept=DOCUMENT_ACCEPT, timeout=timeout, limit=HTML_LIMIT, language=language)
    except FetchError as error:
        page["error"] = str(error)
    else:
        _read_response(page, response)
    if use_browser and browser_might_help(page) and not (cancelled is not None and cancelled()):
        final_url = url if page.get("error") else page["finalUrl"]
        rendered = _browser_page(url, final_url, track, cancelled)
        # Only when it adds something: a page that got through without
        # pictures and also has none in the browser stays as downloaded.
        if rendered is not None and (rendered.get("images") or page.get("error")):
            return rendered
    return page


def page_is_useful(page: dict[str, Any]) -> bool:
    if page.get("kind") in ("image", "pdf"):
        return True
    if page.get("error") or page.get("thin"):
        return False
    return bool(page.get("title") or page.get("description") or page.get("structured"))


def build_digest(page: dict[str, Any], max_chars: int = 7800) -> str:
    lines: list[str] = []
    add = lines.append
    add(f"Requested URL: {page.get('url', '')}")
    if page.get("finalUrl") and page.get("finalUrl") != page.get("url"):
        add(f"Final URL after redirects: {page['finalUrl']}")
    if page.get("status"):
        add(f"HTTP status: {page['status']}")
    if page.get("error"):
        add(f"Download problem: {page['error']}")
    if page.get("kind") == "image":
        add("The link is an image file, not a web page.")
    elif page.get("kind") == "pdf":
        add("The link is a PDF document.")
    for label, key in (
        ("Page language", "lang"),
        ("Title", "title"),
        ("Document <title>", "documentTitle"),
        ("Site name", "siteName"),
        ("Meta description", "description"),
        ("Open Graph type", "ogType"),
        ("Keywords", "keywords"),
        ("Canonical URL", "canonical"),
    ):
        value = _text(page.get(key), 400)
        if value and not (key == "documentTitle" and value == page.get("title")):
            add(f"{label}: {value}")
    if page.get("price"):
        price = page["price"]
        add(f"Structured price: {price.get('amount')} {price.get('currency', '')}".strip())
    if page.get("structured"):
        add("Structured data (JSON-LD):")
        for summary in page["structured"][:4]:
            add(f"- {_text(summary, 900)}")
    if page.get("breadcrumbs"):
        add("Breadcrumbs: " + " > ".join(page["breadcrumbs"]))
    if page.get("headings"):
        add("Headings: " + " | ".join(f"{tag}: {text}" for tag, text in page["headings"][:6]))
    images = page.get("images") or []
    if images:
        add("Image candidates (best first):")
        for image in images[:9]:
            size = f", {image['width']}x{image['height']}" if image.get("width") and image.get("height") else ""
            alt = f', alt "{image["alt"]}"' if image.get("alt") else ""
            add(f"- {image['url']} [{image['source']}{size}{alt}]")
    if page.get("priceSnippets"):
        add("Price-looking text on the page:")
        for snippet in page["priceSnippets"]:
            add(f"- {snippet}")
    digest = "\n".join(lines)
    excerpt = page.get("excerpt") or ""
    room = max_chars - len(digest) - 40
    if excerpt and room > 300:
        if len(excerpt) > room:
            excerpt = excerpt[:room].rsplit(" ", 1)[0] + " …"
        digest += "\nVisible text excerpt:\n" + excerpt
    return digest[: max_chars + 200]


# ---------------------------------------------------------------------------
# Image cache

_SIGNATURES = (
    (b"\x89PNG\r\n\x1a\n", "png"),
    (b"\xff\xd8\xff", "jpg"),
    (b"GIF87a", "gif"),
    (b"GIF89a", "gif"),
)


def sniff_image(data: bytes) -> str | None:
    """Formats Flutter can decode (no SVG, ICO, AVIF or HEIC)."""

    for signature, extension in _SIGNATURES:
        if data.startswith(signature):
            return extension
    if data[:4] == b"RIFF" and data[8:12] == b"WEBP":
        return "webp"
    if data[:2] == b"BM" and len(data) > 26:
        return "bmp"
    return None


def _site_of(url: str | None) -> str:
    """The host without subdomains, roughly: www.shop.ro and media.shop.ro are one site."""

    return ".".join(_host_of(url).split(".")[-2:])


def _capture_with_browser(
    url: str,
    track: Callable[[subprocess.Popen[bytes] | None], None] | None,
    cancelled: Callable[[], bool] | None,
) -> bytes | None:
    path = os.path.join(_work_dir(), f"shot-{uuid.uuid4().hex[:10]}.png")
    try:
        if not pins_browser.capture_image(to_ascii_url(url), path, is_challenge=is_challenge_html, track=track, cancelled=cancelled):
            return None
        with open(path, "rb") as handle:
            data = handle.read(IMAGE_LIMIT + 1)
        return data if sniff_image(data) == "png" and len(data) <= IMAGE_LIMIT else None
    except OSError:
        return None
    finally:
        try:
            os.remove(path)
        except OSError:
            pass


def download_image(url: str, referer: str | None = None, timeout: float = 20.0) -> tuple[bytes, str]:
    if not picture_allowed(url, referer):
        raise FetchError("not a public web address")
    accept = IMAGE_ACCEPT
    response = http_get(
        url,
        accept=accept,
        timeout=timeout,
        limit=IMAGE_LIMIT,
        referer=referer,
        allow_redirect=lambda target: picture_allowed(target, referer),
        purpose="image",
    )
    if response["status"] in (401, 403, 429, 503):
        try:
            retry = curl_get(
                url, accept=accept, timeout=timeout + 5, limit=IMAGE_LIMIT, referer=referer, follow_redirects=False, purpose="image"
            )
        except FetchError:
            retry = None
        if retry is not None and 200 <= retry["status"] < 300:
            response = retry
    if response["status"] >= 400:
        if is_challenge_body(response["body"]):
            raise BlockedImage(f"HTTP {response['status']} (a bot check)")
        raise FetchError(f"HTTP {response['status']}")
    if response["truncated"]:
        raise FetchError("image is too large")
    extension = sniff_image(response["body"])
    if not extension and is_challenge_body(response["body"]):
        raise BlockedImage("a bot check instead of the picture")
    if not extension:
        kind = response["contentType"].split(";")[0] or "unknown type"
        raise FetchError(f"not a supported image ({kind})")
    if len(response["body"]) < 600:
        raise FetchError("image is too small")
    return response["body"], extension


_THUMB_SCRIPT = r"""
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationCore
$jobs = $env:PINS_THUMB_JOBS | ConvertFrom-Json
$index = 0
foreach ($job in $jobs) {
  try {
    $stream = [System.IO.File]::OpenRead($job.src)
    try {
      $decoder = [System.Windows.Media.Imaging.BitmapDecoder]::Create($stream, [System.Windows.Media.Imaging.BitmapCreateOptions]::IgnoreColorProfile, [System.Windows.Media.Imaging.BitmapCacheOption]::OnLoad)
      $frame = $decoder.Frames[0]
    } finally { $stream.Dispose() }
    $w = $frame.PixelWidth; $h = $frame.PixelHeight
    $alpha = $frame.Format.ToString() -cmatch 'gra32|Rgba|gba64|gba128|Indexed'
    $scale = [Math]::Min(1.0, [double]$job.max / [double][Math]::Max($w, $h))
    $bitmap = $frame
    if ($scale -lt 1.0) {
      $transform = New-Object System.Windows.Media.ScaleTransform -ArgumentList $scale, $scale
      $bitmap = New-Object System.Windows.Media.Imaging.TransformedBitmap -ArgumentList $frame, $transform
    }
    if ($alpha) {
      $bitmap = New-Object System.Windows.Media.Imaging.FormatConvertedBitmap -ArgumentList $bitmap, ([System.Windows.Media.PixelFormats]::Bgra32), $null, 0
      $encoder = New-Object System.Windows.Media.Imaging.PngBitmapEncoder
      $ext = 'png'
    } else {
      $bitmap = New-Object System.Windows.Media.Imaging.FormatConvertedBitmap -ArgumentList $bitmap, ([System.Windows.Media.PixelFormats]::Bgr24), $null, 0
      $encoder = New-Object System.Windows.Media.Imaging.JpegBitmapEncoder
      $encoder.QualityLevel = 86
      $ext = 'jpg'
    }
    $encoder.Frames.Add([System.Windows.Media.Imaging.BitmapFrame]::Create($bitmap))
    $target = $job.dst + '.' + $ext
    $out = [System.IO.File]::Create($target)
    try { $encoder.Save($out) } finally { $out.Dispose() }
    Write-Output ('OK|{0}|{1}|{2}|{3}' -f $index, $w, $h, $ext)
  } catch {
    Write-Output ('ERR|{0}|{1}' -f $index, ($_.Exception.Message -replace '\s+', ' '))
  }
  $index++
}
"""


def _powershell() -> str | None:
    if os.name != "nt":
        return None
    system_root = os.environ.get("SystemRoot", r"C:\Windows")
    candidate = os.path.join(system_root, "System32", "WindowsPowerShell", "v1.0", "powershell.exe")
    if os.path.isfile(candidate):
        return candidate
    return shutil.which("powershell")


def make_thumbnails(jobs: list[dict[str, Any]], timeout: float = 90.0) -> dict[int, dict[str, Any]]:
    """Resize images with WPF/WIC. ``jobs``: [{src, dst (no extension), max}].

    Returns {index: {"ok": bool, "ext": str, "width": int, "height": int}}.
    """

    results: dict[int, dict[str, Any]] = {}
    executable = _powershell()
    if not jobs or not executable:
        return results
    env = dict(os.environ)
    env["PINS_THUMB_JOBS"] = json.dumps([{"src": job["src"], "dst": job["dst"], "max": int(job["max"])} for job in jobs])
    encoded = base64.b64encode(_THUMB_SCRIPT.encode("utf-16-le")).decode("ascii")
    try:
        completed = subprocess.run(
            [executable, "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-EncodedCommand", encoded],
            stdin=subprocess.DEVNULL,
            capture_output=True,
            timeout=timeout,
            env=env,
            creationflags=_NO_WINDOW,
        )
    except (OSError, subprocess.SubprocessError):
        return results
    for line in completed.stdout.decode("utf-8", "replace").splitlines():
        parts = line.strip().split("|")
        if len(parts) >= 5 and parts[0] == "OK" and parts[1].isdigit():
            results[int(parts[1])] = {
                "ok": True,
                "width": int(parts[2]) if parts[2].isdigit() else 0,
                "height": int(parts[3]) if parts[3].isdigit() else 0,
                "ext": parts[4],
            }
        elif len(parts) >= 2 and parts[0] == "ERR" and parts[1].isdigit():
            results[int(parts[1])] = {"ok": False, "error": "|".join(parts[2:])}
    return results


def remove_pin_files(cache_dir: str, pin_id: str, keep: set[str] | None = None) -> None:
    keep = keep or set()
    try:
        names = os.listdir(cache_dir)
    except OSError:
        return
    for name in names:
        if name.startswith(pin_id + "-") and name not in keep:
            try:
                os.remove(os.path.join(cache_dir, name))
            except OSError:
                pass


def cache_images(
    cache_dir: str,
    pin_id: str,
    cover_urls: list[str],
    photo_urls: list[str],
    referer: str | None,
    max_photos: int = 3,
    *,
    browser_cover: bool = False,
    track: Callable[[subprocess.Popen[bytes] | None], None] | None = None,
    cancelled: Callable[[], bool] | None = None,
) -> dict[str, Any]:
    """Download the first working cover and up to ``max_photos`` photos.

    With ``browser_cover``, when the site turns every cover candidate away with
    a bot check, the first one on the pinned site is captured with the browser
    (see pins_browser.capture_image). Photos never use the browser: it is slow.

    Returns {"cover": file name | "", "coverUrl": url | "", "photos": [names],
    "photoUrls": [urls], "errors": [...]} – file names are relative to
    ``cache_dir`` and unique per call, so Flutter never shows a stale image.
    """

    os.makedirs(cache_dir, exist_ok=True)
    token = uuid.uuid4().hex[:6]
    errors: list[str] = []
    downloads: list[tuple[str, str, bytes, str]] = []  # (role, url, data, ext)
    seen_urls: set[str] = set()
    seen_hashes: set[str] = set()

    blocked: list[str] = []  # cover candidates behind a bot check
    blocked_hosts: set[str] = set()
    for url in cover_urls[:6]:
        if not url or url in seen_urls:
            continue
        seen_urls.add(url)
        if _host_of(url) in blocked_hosts:
            blocked.append(url)  # same shield, same answer: don't ask again
            continue
        try:
            data, extension = download_image(url, referer)
        except BlockedImage as error:
            errors.append(f"{url}: {error}")
            blocked.append(url)
            blocked_hosts.add(_host_of(url))
            continue
        except FetchError as error:
            errors.append(f"{url}: {error}")
            continue
        downloads.append(("cover", url, data, extension))
        seen_hashes.add(hashlib.sha1(data).hexdigest())
        break
    if browser_cover and not downloads and not (cancelled is not None and cancelled()):
        site = _site_of(referer)
        for url in blocked:
            if site and _site_of(url) == site:
                data = _capture_with_browser(url, track, cancelled)
                if data:
                    downloads.append(("cover", url, data, "png"))
                    seen_hashes.add(hashlib.sha1(data).hexdigest())
                else:
                    errors.append(f"{url}: the browser couldn't get it either")
                break
    photos = 0
    for url in photo_urls[:8]:
        if photos >= max_photos:
            break
        if not url or url in seen_urls or _host_of(url) in blocked_hosts:
            continue
        seen_urls.add(url)
        try:
            data, extension = download_image(url, referer)
        except FetchError as error:
            errors.append(f"{url}: {error}")
            continue
        digest = hashlib.sha1(data).hexdigest()
        if digest in seen_hashes:
            continue
        seen_hashes.add(digest)
        photos += 1
        downloads.append((f"photo{photos}", url, data, extension))

    jobs: list[dict[str, Any]] = []
    sources: list[tuple[str, str, str, str]] = []  # (role, url, src path, dst base)
    for role, url, data, extension in downloads:
        base = os.path.join(cache_dir, f"{pin_id}-{token}-{role}")
        source = f"{base}-src.{extension}"
        with open(source, "wb") as handle:
            handle.write(data)
        sources.append((role, url, source, base))
        jobs.append({"src": source, "dst": base, "max": COVER_SIZE if role == "cover" else PHOTO_SIZE})

    results = make_thumbnails(jobs)
    cover_name, cover_url = "", ""
    photo_names: list[str] = []
    photo_sources: list[str] = []
    for index, (role, url, source, base) in enumerate(sources):
        result = results.get(index)
        if result and result.get("ok") and os.path.isfile(f"{base}.{result['ext']}"):
            final = f"{base}.{result['ext']}"
            try:
                os.remove(source)
            except OSError:
                pass
        else:
            final = f"{base}.{source.rsplit('.', 1)[-1]}"
            try:
                os.replace(source, final)
            except OSError:
                final = source
        name = os.path.basename(final)
        if role == "cover":
            cover_name, cover_url = name, url
        else:
            photo_names.append(name)
            photo_sources.append(url)
    return {"cover": cover_name, "coverUrl": cover_url, "photos": photo_names, "photoUrls": photo_sources, "errors": errors}
