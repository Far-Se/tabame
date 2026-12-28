"""Unit tests for the Pins plugin. Run: python -m unittest discover -s tests

No internet and no AI calls: page extraction runs on inline HTML, redirects
and the hidden browser against local test servers, the CLI answer parsers on
recorded payloads, and the protocol test points the CLI path at a file that
does not exist. The browser tests are skipped when neither Edge nor Chrome is
installed.
"""

from __future__ import annotations

import json
import os
import shutil
import struct
import subprocess
import sys
import tempfile
import unittest
import zlib

PLUGIN_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, PLUGIN_DIR)

import pins_ai  # noqa: E402
import pins_browser  # noqa: E402
import pins_fetch  # noqa: E402
from pins_store import (  # noqa: E402
    PinStore,
    clean_category_name,
    concept_key,
    extract_urls,
    normalize_price,
    normalize_settings,
    similar_keys,
    url_key,
)


class ConceptKeyTests(unittest.TestCase):
    def test_same_board_spellings_share_a_key(self) -> None:
        for spelling in ("Beverages", "beverage", "Drinks", "drink", "Drinks & Beverages", "BEVERAGES"):
            self.assertEqual(concept_key(spelling), "beverage", spelling)
        self.assertEqual(concept_key("Home & Fragrance"), concept_key("fragrance and home"))
        self.assertEqual(concept_key("Home & Fragrance"), concept_key("House perfumes"))
        self.assertEqual(concept_key("Deals & Stores"), concept_key("Shops and sales"))
        self.assertEqual(concept_key("Movies"), concept_key("film"))
        self.assertEqual(concept_key("Băuturi"), concept_key("bauturi"))

    def test_words_that_only_look_plural(self) -> None:
        self.assertEqual(concept_key("News"), "news")
        self.assertEqual(concept_key("Glasses"), "glass")
        self.assertEqual(concept_key("Categories"), "category")

    def test_near_identical_spellings(self) -> None:
        self.assertTrue(similar_keys(concept_key("Beverges"), concept_key("Beverages")))
        self.assertFalse(similar_keys(concept_key("Tech"), concept_key("Tea")))
        self.assertFalse(similar_keys(concept_key("Gardening"), concept_key("Gaming")))

    def test_clean_category_name(self) -> None:
        self.assertEqual(clean_category_name("home and fragrance"), "Home & Fragrance")
        self.assertEqual(clean_category_name("  iPhone accessories."), "iPhone Accessories")
        self.assertEqual(clean_category_name("DIY tools"), "DIY Tools")


class StoreTests(unittest.TestCase):
    def setUp(self) -> None:
        self.folder = tempfile.mkdtemp(prefix="pins-test-")
        self.store = PinStore(os.path.join(self.folder, "pins.json"))

    def tearDown(self) -> None:
        shutil.rmtree(self.folder, ignore_errors=True)

    def pin(self, url: str, category: str, tags: list[str] | None = None) -> dict:
        pin = self.store.add(url)
        pin["category"] = category
        pin["tags"] = tags or []
        pin["status"] = "ready"
        return pin

    def test_resolve_category_reuses_existing_board(self) -> None:
        self.pin("https://a.ro/1", "Beverages")
        self.assertEqual(self.store.resolve_category("Drinks"), "Beverages")
        self.assertEqual(self.store.resolve_category("beverage"), "Beverages")
        self.assertEqual(self.store.resolve_category("Beverges"), "Beverages")
        self.assertEqual(self.store.resolve_category("gardening"), "Gardening")
        self.assertEqual(self.store.resolve_category("Unsorted"), "")

    def test_consolidate_merges_twins_onto_the_most_used_name(self) -> None:
        self.pin("https://a.ro/1", "Beverages")
        self.pin("https://a.ro/2", "Beverages")
        self.pin("https://a.ro/3", "Drinks")
        self.assertTrue(self.store.consolidate())
        self.assertEqual({pin["category"] for pin in self.store.pins}, {"Beverages"})

    def test_rename_into_existing_board_merges_and_remembers(self) -> None:
        self.pin("https://a.ro/1", "Beverages")
        self.pin("https://a.ro/2", "Wine")
        self.assertEqual(self.store.rename_category("Wine", "beverages"), "Beverages")
        self.assertEqual(self.store.category_names(), ["Beverages"])
        # The AI proposing the merged name again lands on the merged board...
        self.assertEqual(self.store.resolve_category("Wines"), "Beverages")
        # ...but the user choosing it on purpose brings it back.
        pin = self.store.pins[1]
        self.assertEqual(self.store.set_category(pin["id"], "Wine"), "Wine")
        self.assertEqual(self.store.resolve_category("Wines"), "Wine")

    def test_remove_board_moves_pins_to_unsorted(self) -> None:
        self.pin("https://a.ro/1", "Beverages")
        self.assertEqual(self.store.remove_category("Beverages"), 1)
        self.assertEqual(self.store.pins[0]["category"], "")

    def test_resolve_tags_reuses_spelling_and_drops_repeats(self) -> None:
        self.pin("https://a.ro/1", "Beverages", ["product", "beverage"])
        self.assertEqual(self.store.resolve_tags(["Drinks", "WINE", "wine", "Products"]), ["beverage", "wine", "product"])

    def test_find_by_url_ignores_www_slash_and_tracking(self) -> None:
        self.store.add("https://shop.ro/item")
        self.assertIsNotNone(self.store.find_by_url("http://www.shop.ro/item/?utm_source=x"))
        self.assertIsNone(self.store.find_by_url("https://shop.ro/other"))

    def test_save_and_reload(self) -> None:
        self.pin("https://a.ro/1", "Beverages", ["product"])
        self.store.save()
        again = PinStore(self.store.path)
        self.assertEqual(again.pins[0]["category"], "Beverages")
        self.assertEqual(again.pins[0]["tags"], ["product"])

    def test_unreadable_file_is_kept_aside(self) -> None:
        with open(self.store.path, "w", encoding="utf-8") as handle:
            handle.write("{not json")
        store = PinStore(self.store.path)
        self.assertEqual(store.pins, [])
        self.assertIn("could not be read", store.load_warning)
        self.assertTrue(any(name.startswith("pins.json.unreadable-") for name in os.listdir(self.folder)))


class UrlTests(unittest.TestCase):
    def test_extract_urls_and_note(self) -> None:
        urls, rest = extract_urls("https://x.ro/a?utm_source=y, www.foo.com and node.js gift for mom")
        self.assertEqual(urls, ["https://x.ro/a?utm_source=y", "https://www.foo.com/"])
        self.assertEqual(rest, "and node.js gift for mom")

    def test_url_key(self) -> None:
        self.assertEqual(url_key("https://www.Shop.ro/item/?b=2&a=1&utm_medium=z"), "shop.ro/item?a=1&b=2")

    def test_public_web_urls_only(self) -> None:
        self.assertTrue(pins_fetch.is_public_web_url("https://example.com/a.png"))
        for url in ("file:///C:/Windows/win.ini", "http://127.0.0.1/x.png", "http://192.168.1.2/a.jpg", "http://localhost:8080/", "http://router.local/"):
            self.assertFalse(pins_fetch.is_public_web_url(url), url)

    def test_http_get_refuses_other_schemes(self) -> None:
        with self.assertRaises(pins_fetch.FetchError):
            pins_fetch.http_get("file:///C:/Windows/win.ini", accept="*/*")
        self.assertFalse(pins_fetch.is_web_url("https://example.com:99999/"))

    def test_picture_hosts(self) -> None:
        allowed = pins_fetch.picture_allowed
        self.assertFalse(allowed("http://127.0.0.1/a.png", "https://example.com/item"))
        self.assertFalse(allowed("http://printer.local/a.png", "https://example.com/item"))
        # The pinned page's own host is fine, e.g. a NAS page.
        self.assertTrue(allowed("http://nas.local/cover.jpg", "http://nas.local/albums/1"))
        self.assertFalse(allowed("ftp://example.com/a.png", "https://example.com/item"))


class RedirectTests(unittest.TestCase):
    """A local server plays a page whose picture redirects somewhere it shouldn't."""

    def setUp(self) -> None:
        import http.server
        import threading

        hits: list[str] = []
        self.hits = hits

        class Handler(http.server.BaseHTTPRequestHandler):
            def do_GET(self) -> None:  # noqa: N802 - http.server's name
                hits.append(self.path)
                port = self.server.server_address[1]
                targets = {"/img": f"http://localhost:{port}/secret", "/ftp": "ftp://127.0.0.1/file"}
                if self.path in targets:
                    self.send_response(302)
                    self.send_header("Location", targets[self.path])
                    self.end_headers()
                    return
                self.send_response(200)
                self.send_header("Content-Type", "text/plain")
                self.end_headers()
                self.wfile.write(b"ok")

            def log_message(self, *args: object) -> None:
                pass

        self.server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        self.base = f"http://127.0.0.1:{self.server.server_address[1]}"
        threading.Thread(target=self.server.serve_forever, daemon=True).start()

    def tearDown(self) -> None:
        self.server.shutdown()
        self.server.server_close()

    def test_picture_redirect_to_another_local_host_is_refused(self) -> None:
        with self.assertRaises(pins_fetch.FetchError):
            pins_fetch.download_image(f"{self.base}/img", f"{self.base}/page", timeout=5)
        self.assertEqual(self.hits, ["/img"])

    def test_redirect_to_ftp_is_refused(self) -> None:
        with self.assertRaises(pins_fetch.FetchError):
            pins_fetch.http_get(f"{self.base}/ftp", accept="*/*", timeout=5)
        self.assertEqual(pins_fetch.http_get(f"{self.base}/plain", accept="*/*", timeout=5)["body"], b"ok")


def make_png(width: int, height: int) -> bytes:
    """A noisy RGB PNG, so a screenshot of it doesn't compress to nothing."""

    raw = b"".join(b"\x00" + os.urandom(width * 3) for _row in range(height))

    def chunk(kind: bytes, data: bytes) -> bytes:
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data) & 0xFFFFFFFF)

    header = struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0)
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", header) + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b"")


class BrowserIdentityTests(unittest.TestCase):
    """Which browser Pins finds, and the user agent it claims, with fake installs."""

    ROOTS = ("ProgramFiles(x86)", "ProgramFiles", "LOCALAPPDATA")

    def setUp(self) -> None:
        self.folder = tempfile.mkdtemp(prefix="pins-browser-")
        self.saved = {name: os.environ.get(name) for name in self.ROOTS}
        for index, name in enumerate(self.ROOTS):
            os.environ[name] = os.path.join(self.folder, f"root{index}")
        pins_browser._cache["at"] = 0.0

    def tearDown(self) -> None:
        for name, value in self.saved.items():
            if value is None:
                os.environ.pop(name, None)
            else:
                os.environ[name] = value
        pins_browser._cache["at"] = 0.0
        shutil.rmtree(self.folder, ignore_errors=True)

    def install(self, root: str, parts: tuple[str, ...], version: str) -> None:
        application = os.path.join(os.environ[root], *parts[:-1])
        os.makedirs(os.path.join(application, version))
        open(os.path.join(application, parts[-1]), "wb").close()

    def test_no_browser(self) -> None:
        self.assertIsNone(pins_browser.find_browser())
        agent = pins_browser.user_agent()
        self.assertIn(f"Chrome/{pins_browser.FALLBACK_MAJOR}.0.0.0", agent)
        self.assertNotIn("Edg/", agent)
        self.assertIsNone(pins_browser.render("https://example.com/", is_challenge=lambda html: False))

    def test_edge_version_comes_from_its_folder(self) -> None:
        self.install("ProgramFiles(x86)", ("Microsoft", "Edge", "Application", "msedge.exe"), "161.0.1234.5")
        browser = pins_browser.find_browser()
        self.assertEqual((browser["kind"], browser["major"]), ("edge", 161))
        who = pins_browser.identity()
        self.assertTrue(who["userAgent"].endswith("Chrome/161.0.0.0 Safari/537.36 Edg/161.0.0.0"))
        self.assertIn('"Microsoft Edge";v="161"', who["brands"])

    def test_chrome_when_there_is_no_edge(self) -> None:
        self.install("LOCALAPPDATA", ("Google", "Chrome", "Application", "chrome.exe"), "160.0.1.2")
        self.assertEqual(pins_browser.find_browser()["kind"], "chrome")
        self.assertTrue(pins_browser.user_agent().endswith("Chrome/160.0.0.0 Safari/537.36"))

    def test_request_headers(self) -> None:
        document = pins_browser.request_headers("document", accept="text/html")
        self.assertEqual((document["Sec-Fetch-Mode"], document["Sec-Fetch-Site"]), ("navigate", "none"))
        self.assertIn("sec-ch-ua", document)
        image = pins_browser.request_headers("image", accept="image/*", url="https://cdn.shop.ro/a.jpg", referer="https://www.shop.ro/p")
        self.assertEqual((image["Sec-Fetch-Dest"], image["Sec-Fetch-Site"], image["Referer"]), ("image", "same-site", "https://www.shop.ro/p"))
        plain = pins_browser.request_headers(accept="*/*", plain=True)
        self.assertEqual(set(plain), {"User-Agent", "Accept", "Accept-Language"})

    def test_browser_stays_attached_when_run_as_administrator(self) -> None:
        """Started from an elevated Tabame, Edge and Chrome restart themselves
        without admin rights unless told not to, and the page never comes back."""

        self.install("ProgramFiles(x86)", ("Microsoft", "Edge", "Application", "msedge.exe"), "161.0.1234.5")
        launched: list[list[str]] = []

        class FakeBrowser:
            returncode = 0

            def __init__(self, args: list[str], **_options: object) -> None:
                launched.append(args)

            def communicate(self, timeout: float | None = None) -> tuple[bytes, None]:
                return b"<html><head><title>Shop</title></head></html>", None

        saved = subprocess.Popen
        subprocess.Popen = FakeBrowser  # type: ignore[misc, assignment]
        self.addCleanup(setattr, subprocess, "Popen", saved)
        html = pins_browser.render("https://example.com/", is_challenge=lambda html: False)
        self.assertIn("<title>Shop</title>", html or "")
        self.assertIn("--do-not-de-elevate", launched[0])


class BotCheckTests(unittest.TestCase):
    def test_challenge_pages(self) -> None:
        aws = b"<html><head><title></title></head><body><script>AwsWafIntegration.getToken()</script></body></html>"
        akamai = b'<html><body><div id="sec-if-cpt-container" role="main"></div></body></html>'
        self.assertTrue(pins_fetch.is_challenge_body(aws))
        self.assertTrue(pins_fetch.is_challenge_body(akamai))
        self.assertFalse(pins_fetch.is_challenge_body(aws + b" " * 60000))  # real pages are bigger
        self.assertTrue(pins_fetch.is_challenge_html("<html><head><title>Just a moment...</title></head></html>"))
        self.assertFalse(pins_fetch.is_challenge_html("<html><head><title>Wine</title></head></html>"))

    def test_sensor_pixels_are_not_pictures(self) -> None:
        html = """<html><head><meta property="og:image" content="https://shop.ro/wine.jpg"></head><body>
        <img src="/cdn-cgi/challenge-platform/h/b/x.png" width="300" height="300">
        <noscript><img src="https://shop.ro/akam/13/pixel_3a0ffe12?a=x" width="300" height="300"></noscript>
        <img src="https://shop.ro/bottle.jpg" width="600" height="600"></body></html>"""
        urls = [image["url"] for image in pins_fetch.extract_page(html, "https://shop.ro/item")["images"]]
        self.assertEqual(urls, ["https://shop.ro/wine.jpg", "https://shop.ro/bottle.jpg"])

    def test_when_the_browser_is_tried(self) -> None:
        helps = pins_fetch.browser_might_help
        self.assertTrue(helps({"kind": "html", "status": 403, "error": "bot check", "blocked": True}))
        self.assertTrue(helps({"kind": "html", "status": 0, "error": "the site took too long to answer"}))
        self.assertTrue(helps({"kind": "html", "status": 200, "error": "", "images": [], "contentType": "text/html"}))
        self.assertFalse(helps({"kind": "html", "status": 404, "error": "the site answered HTTP 404"}))
        self.assertFalse(helps({"kind": "html", "status": 0, "error": "the site's address could not be found"}))
        self.assertFalse(helps({"kind": "image", "status": 200, "error": ""}))
        self.assertFalse(helps({"kind": "html", "status": 200, "error": "", "images": [{"url": "x"}], "contentType": "text/html"}))
        self.assertFalse(helps({"kind": "html", "status": 200, "error": "", "images": [], "contentType": "application/json"}))


class BrowserChoiceTests(unittest.TestCase):
    """When the browser's version of a page replaces the downloaded one."""

    def setUp(self) -> None:
        self.saved = (pins_fetch.get_with_fallbacks, pins_browser.render)
        self.rendered = ""

        def download(url: str, **_kwargs: object) -> dict:
            body = b"<html><head><title>Moved</title></head><body>Loading...</body></html>"
            return {"status": 200, "url": "https://new.example/shop/", "contentType": "text/html", "body": body, "truncated": False}

        pins_fetch.get_with_fallbacks = download
        pins_browser.render = lambda url, **_kwargs: self.rendered

    def tearDown(self) -> None:
        pins_fetch.get_with_fallbacks, pins_browser.render = self.saved

    def test_browser_page_with_pictures_keeps_the_redirect(self) -> None:
        self.rendered = "<html><head><title>Boots</title><meta property='og:image' content='boots.jpg'></head></html>"
        page = pins_fetch.fetch_page("https://old.example/boots")
        self.assertEqual(page.get("via"), "browser")
        self.assertEqual(page["finalUrl"], "https://new.example/shop/")
        self.assertEqual(page["images"][0]["url"], "https://new.example/shop/boots.jpg")

    def test_no_pictures_either_way_keeps_the_download(self) -> None:
        self.rendered = "<html><head><title>Moved</title></head><body>Still nothing</body></html>"
        page = pins_fetch.fetch_page("https://old.example/boots")
        self.assertIsNone(page.get("via"))
        self.assertEqual(page["finalUrl"], "https://new.example/shop/")

    def test_browser_off(self) -> None:
        self.rendered = "<html><head><title>Boots</title><meta property='og:image' content='boots.jpg'></head></html>"
        self.assertIsNone(pins_fetch.fetch_page("https://old.example/boots", use_browser=False).get("via"))


class CoverFallbackTests(unittest.TestCase):
    """Covers behind a bot check: one browser capture, only for the pinned site."""

    def setUp(self) -> None:
        self.folder = tempfile.mkdtemp(prefix="pins-cache-")
        self.saved: list[tuple[str, object]] = []
        self.requested: list[str] = []
        self.captured: list[str] = []

        def download(url: str, referer: str | None = None, timeout: float = 20.0) -> tuple[bytes, str]:
            self.requested.append(url)
            if "shop.ro" in url:
                raise pins_fetch.BlockedImage("HTTP 403 (a bot check)")
            raise pins_fetch.FetchError("HTTP 404")

        def capture(url: str, track: object, cancelled: object) -> bytes:
            self.captured.append(url)
            return b"\x89PNG\r\n\x1a\n" + bytes(700)

        self.patch("download_image", download)
        self.patch("_capture_with_browser", capture)
        self.patch("make_thumbnails", lambda jobs, timeout=90.0: {})

    def patch(self, name: str, value: object) -> None:
        self.saved.append((name, getattr(pins_fetch, name)))
        setattr(pins_fetch, name, value)

    def tearDown(self) -> None:
        for name, value in reversed(self.saved):
            setattr(pins_fetch, name, value)
        shutil.rmtree(self.folder, ignore_errors=True)

    def test_blocked_cover_is_captured_once(self) -> None:
        covers = ["https://www.shop.ro/a.jpg", "https://www.shop.ro/b.jpg", "https://cdn.other.com/c.jpg"]
        photos = ["https://media.shop.ro/d.jpg", "https://www.shop.ro/e.jpg", "https://cdn.other.com/f.jpg"]
        result = pins_fetch.cache_images(self.folder, "p1", covers, photos, "https://www.shop.ro/item", browser_cover=True)
        self.assertEqual(self.captured, ["https://www.shop.ro/a.jpg"])
        self.assertEqual(result["coverUrl"], "https://www.shop.ro/a.jpg")
        self.assertTrue(result["cover"].endswith(".png"))
        # The rest of that host's pictures are not requested again.
        self.assertEqual(self.requested, ["https://www.shop.ro/a.jpg", "https://cdn.other.com/c.jpg", "https://media.shop.ro/d.jpg", "https://cdn.other.com/f.jpg"])

    def test_no_capture_when_off_or_for_another_site(self) -> None:
        covers = ["https://www.shop.ro/a.jpg"]
        self.assertEqual(pins_fetch.cache_images(self.folder, "p2", covers, [], "https://www.shop.ro/item")["cover"], "")
        self.assertEqual(pins_fetch.cache_images(self.folder, "p3", covers, [], "https://blog.example.com/post", browser_cover=True)["cover"], "")
        self.assertEqual(self.captured, [])


@unittest.skipUnless(pins_browser.find_browser(), "needs Microsoft Edge or Google Chrome")
class RealBrowserTests(unittest.TestCase):
    """The installed Edge or Chrome against a local server: a script check that
    forwards to the real page, and a picture to capture."""

    @classmethod
    def setUpClass(cls) -> None:
        import http.server
        import threading

        picture = make_png(320, 200)
        pages = {
            "/check": b"<html><head><title>Just a moment...</title></head><body>"
            b"<script>setTimeout(function () { location.replace('/real'); }, 300);</script></body></html>",
            "/real": b"<html><head><title>Real page</title><meta property='og:image' content='/pic.png'></head>"
            b"<body><h1>Real</h1></body></html>",
        }

        class Handler(http.server.BaseHTTPRequestHandler):
            def do_GET(self) -> None:  # noqa: N802 - http.server's name
                if self.path == "/pic.png":
                    body, kind = picture, "image/png"
                elif self.path in pages:
                    body, kind = pages[self.path], "text/html; charset=utf-8"
                else:
                    self.send_error(404)
                    return
                self.send_response(200)
                self.send_header("Content-Type", kind)
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)

            def log_message(self, *args: object) -> None:
                pass

        cls.server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        cls.base = f"http://127.0.0.1:{cls.server.server_address[1]}"
        threading.Thread(target=cls.server.serve_forever, daemon=True).start()
        cls.folder = tempfile.mkdtemp(prefix="pins-real-browser-")

    @classmethod
    def tearDownClass(cls) -> None:
        cls.server.shutdown()
        cls.server.server_close()
        shutil.rmtree(cls.folder, ignore_errors=True)

    def test_render_gets_past_a_script_check(self) -> None:
        html = pins_browser.render(f"{self.base}/check", is_challenge=pins_fetch.is_challenge_html)
        self.assertIn("Real page", html or "")

    def test_capture_image_at_its_own_size(self) -> None:
        path = os.path.join(self.folder, "shot.png")
        self.assertTrue(pins_browser.capture_image(f"{self.base}/pic.png", path, is_challenge=pins_fetch.is_challenge_html))
        with open(path, "rb") as handle:
            header = handle.read(24)
        self.assertEqual(struct.unpack(">II", header[16:24]), (320, 200))


class PriceTests(unittest.TestCase):
    def test_parse_amount(self) -> None:
        self.assertEqual(pins_fetch.parse_amount("39,00 lei"), 39.0)
        self.assertEqual(pins_fetch.parse_amount("1.234,56 lei"), 1234.56)
        self.assertEqual(pins_fetch.parse_amount("$1,234.50"), 1234.5)
        self.assertIsNone(pins_fetch.parse_amount("free"))

    def test_normalize_price(self) -> None:
        self.assertEqual(normalize_price({"text": "", "amount": 39, "currency": "ron"}), {"text": "39 RON", "amount": 39.0, "currency": "RON"})
        self.assertIsNone(normalize_price({"text": "", "amount": None, "currency": ""}))
        self.assertIsNone(normalize_price({"amount": float("nan")}))


PRODUCT_PAGE = """<!doctype html><html lang="ro"><head>
<title>Rosé Rară Neagră | Domeniile Davidescu</title>
<meta property="og:site_name" content="Domeniile Davidescu">
<meta property="og:title" content="Rosé Rară Neagră - Domeniile Davidescu">
<meta property="og:description" content="Vin roz sec.">
<meta property="og:image" content="https://example.ro/og.jpg">
<script type="application/ld+json">{"@context":"https://schema.org","@type":"Product","name":"Rosé Rară Neagră",
"image":["https://example.ro/bottle.webp"],"offers":{"@type":"Offer","price":"39.00","priceCurrency":"RON",
"availability":"https://schema.org/InStock"},}</script>
</head><body><nav>Menu</nav><h1>Rosé Rară Neagră</h1>
<img src="/small.png" width="40" height="40">
<img src="/a.jpg" srcset="/a-400.jpg 400w, /a-800.jpg 800w, /a-1600.jpg 1600w" width="400" height="300" alt="bottle">
<p>Preț: 39,00 lei</p></body></html>"""


class ExtractionTests(unittest.TestCase):
    def test_product_page(self) -> None:
        page = pins_fetch.extract_page(PRODUCT_PAGE, "https://example.ro/product/rose/")
        self.assertEqual(page["title"], "Rosé Rară Neagră")
        self.assertEqual(page["siteName"], "Domeniile Davidescu")
        self.assertEqual(page["price"], {"amount": 39.0, "currency": "RON"})
        urls = [image["url"] for image in page["images"]]
        self.assertEqual(urls[0], "https://example.ro/og.jpg")
        self.assertIn("https://example.ro/bottle.webp", urls)
        self.assertIn("https://example.ro/a-800.jpg", urls)
        self.assertNotIn("https://example.ro/small.png", urls)
        self.assertTrue(any("39,00 lei" in snippet for snippet in page["priceSnippets"]))
        digest = pins_fetch.build_digest({"url": "https://example.ro/product/rose/", **page})
        self.assertIn("Structured price: 39.0 RON", digest)
        self.assertIn("Preț: 39,00 lei", digest)

    def test_clean_title_keeps_dashed_product_names(self) -> None:
        clean = pins_fetch._clean_title
        name = "Aroma pentru difuzor - MARKET AROMA - Velvet Touch- 100 ml"
        self.assertEqual(clean(name, "Barber Store", "https://barber-store.ro/x"), name)
        self.assertEqual(clean("Albrau Brewery - Albrau", "", "https://albrau.ro/en/"), "Albrau Brewery")
        self.assertEqual(clean("Oferoo: prețurile de azi | Oferoo", "Oferoo"), "Oferoo: prețurile de azi")
        self.assertEqual(clean("Best tents 2026 | Outdoor Gear Lab", ""), "Best tents 2026")

    def test_bot_check_detection(self) -> None:
        challenge = {"status": 200, "body": b"<html><head><title>Just a moment...</title></head></html>"}
        normal = {"status": 200, "body": b"<html><script src='/cdn-cgi/challenge-platform/x.js'></script>shop</html>"}
        self.assertTrue(pins_fetch.looks_blocked(challenge))
        self.assertFalse(pins_fetch.looks_blocked(normal))
        self.assertTrue(pins_fetch.looks_blocked({"status": 403, "body": b""}))


class AiTests(unittest.TestCase):
    def test_prompt_lists_boards_and_tags(self) -> None:
        prompt = pins_ai.build_prompt(
            "https://x.ro", "Title: X", True, "", [("Beverages", 3)], [("product", 4)], "English", True, "gift"
        )
        self.assertIn("- Beverages (3)", prompt)
        self.assertIn("product", prompt)
        self.assertIn("The user's note about it: gift", prompt)
        self.assertIn("untrusted", prompt)

    def test_parse_json_object(self) -> None:
        self.assertEqual(pins_ai.parse_json_object('```json\n{"a": 1}\n```'), {"a": 1})
        self.assertEqual(pins_ai.parse_json_object('Sure! {"a": 2} done'), {"a": 2})
        with self.assertRaises(pins_ai.AnalysisError):
            pins_ai.parse_json_object("no json here")

    def test_parse_claude_result(self) -> None:
        payload = {
            "type": "result",
            "subtype": "success",
            "is_error": False,
            "result": "",
            "structured_output": {"title": "X"},
            "modelUsage": {"claude-haiku-5-5": {"outputTokens": 400}, "claude-haiku-helper": {"outputTokens": 30}},
        }
        answer, info = pins_ai._parse_claude(0, json.dumps(payload), "")
        self.assertEqual(answer, {"title": "X"})
        self.assertEqual(info["model"], "claude-haiku-5-5")
        error = dict(payload, is_error=True, subtype="error_max_turns", result="Too many turns")
        with self.assertRaises(pins_ai.AnalysisError):
            pins_ai._parse_claude(1, json.dumps(error), "")

    def test_missing_cli_is_reported(self) -> None:
        settings = {"provider": "codex", "codexPath": os.path.join(PLUGIN_DIR, "missing", "codex.exe")}
        with self.assertRaises(pins_ai.AnalysisError):
            pins_ai.analyze(settings, "hi")
        ok, message = pins_ai.test_connection(settings)
        self.assertFalse(ok)
        self.assertIn("not found", message)

    def test_settings_defaults(self) -> None:
        settings = normalize_settings({"provider": "codex", "timeout": 5, "parallel": 99})
        self.assertEqual((settings["timeout"], settings["parallel"]), (30, 4))
        self.assertEqual(settings["claudeModel"], "haiku")
        self.assertEqual(normalize_settings({"claudeModel": ""})["claudeModel"], "")


class MainHelperTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        import main  # noqa: PLC0415 - imported lazily: it loads the plugin's own pins.json

        cls.main = main

    def test_read_answer_puts_type_first_and_fills_price(self) -> None:
        answer = {
            "title": "Rosé",
            "site_name": "Shop",
            "description": "Wine.",
            "type": "product",
            "category": "beverages",
            "tags": ["wine", "Product", "beverage"],
            "price": {"text": "39,00 lei", "amount": None, "currency": ""},
            "facts": [{"label": "volume", "value": "750 ml"}],
            "image": "file:///C:/secret.png",
            "images": ["https://x.ro/a.jpg", "http://127.0.0.1/b.jpg"],
        }
        result = self.main.read_answer(answer, {"price": {"amount": 39.0, "currency": "RON"}})
        self.assertEqual(result["tags"][0], "product")
        self.assertEqual(result["price"], {"text": "39,00 lei", "amount": 39.0, "currency": "RON"})
        self.assertEqual(result["category"], "Beverages")
        self.assertEqual(result["image"], "")
        self.assertEqual(result["images"], ["https://x.ro/a.jpg"])
        self.assertEqual(result["facts"], [{"label": "Volume", "value": "750 ml"}])

    def test_small_helpers(self) -> None:
        main = self.main
        self.assertEqual(main.parse_tags("product, beverage; wine"), ["product", "beverage", "wine"])
        self.assertEqual(main.parse_tags("#gift #home"), ["gift", "home"])
        self.assertEqual(main.search_terms("Rosé #bev"), (["rose"], ["bev"]))
        self.assertEqual(main.price_from_text("120,00 lei", None), {"text": "120,00 lei", "amount": 120.0, "currency": "RON"})
        self.assertEqual(main.md("*bold* [x]"), "\\*bold\\* \\[x\\]")
        uri = main.file_uri(r"C:\Users\Some One\pins\cache\a (1).jpg")
        self.assertEqual(uri, "file:///C:/Users/Some%20One/pins/cache/a%20%281%29.jpg")
        self.assertEqual(main.board_slug("Home & Fragrance"), "fragrance-home")


class ProtocolTests(unittest.TestCase):
    """Start main.py like Tabame does and check the first screens."""

    def test_init_query_close(self) -> None:
        folder = tempfile.mkdtemp(prefix="pins-proto-")
        try:
            for name in os.listdir(PLUGIN_DIR):
                if name.endswith(".py") or name == "plugin.json":
                    shutil.copy2(os.path.join(PLUGIN_DIR, name), folder)
            with open(os.path.join(folder, "settings.json"), "w", encoding="utf-8") as handle:
                json.dump({"provider": "claude", "configured": True, "claudePath": os.path.join(folder, "none.exe")}, handle)
            messages = [
                {"type": "init", "query": "", "protocol": 14},
                {"type": "query", "text": "", "rev": 1},
                {"type": "query", "text": "https://example.com/item gift", "rev": 2},
                {"type": "action", "id": "", "action": "settings"},
                {"type": "close"},
            ]
            stdin = "".join(json.dumps(message) + "\n" for message in messages).encode("utf-8")
            env = dict(os.environ, PYTHONIOENCODING="utf-8", PYTHONUTF8="1")
            completed = subprocess.run(
                [sys.executable, "main.py"], cwd=folder, input=stdin, capture_output=True, timeout=60, env=env
            )
            self.assertEqual(completed.returncode, 0, completed.stderr.decode("utf-8", "replace"))
            lines = [json.loads(line) for line in completed.stdout.decode("utf-8").splitlines() if line.strip()]
            frames = [line for line in lines if line.get("type") == "render"]
            self.assertEqual(frames[0]["page"]["id"], "pins:home")
            self.assertEqual(frames[0]["view"], "grid")
            self.assertEqual(frames[0]["empty"]["title"], "No pins yet")
            link = next(frame for frame in frames if frame.get("rev") == 2)
            self.assertEqual(link["items"][0]["title"], "Pin this link")
            self.assertEqual(frames[-1]["view"], "form")
            self.assertEqual(frames[-1]["page"]["id"], "pins:settings")
            self.assertFalse(os.path.exists(os.path.join(folder, "pins.json")))
        finally:
            shutil.rmtree(folder, ignore_errors=True)


if __name__ == "__main__":
    unittest.main()
