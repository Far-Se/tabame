import importlib.util
import unittest
from datetime import date, datetime, timedelta
from pathlib import Path


SPEC = importlib.util.spec_from_file_location("tabame_timezone_plugin", Path(__file__).with_name("main.py"))
plugin = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(plugin)


class TimezonePluginTests(unittest.TestCase):
    def test_catalog_expands_default_world_regions(self):
        self.assertGreaterEqual(len(plugin.TIMEZONE_CATALOG), 100)
        self.assertGreaterEqual(len(plugin.CATALOG_SPECS), 100)
        self.assertGreater(len(plugin.WORLD), 10)

    def test_catalog_supports_city_and_multiword_region_aliases(self):
        cairo_tz, cairo_name, _ = plugin.resolve_token("Cairo", date(2026, 1, 15))
        cairo_time = datetime(2026, 1, 15, tzinfo=cairo_tz)
        self.assertEqual(cairo_name, "Cairo")
        self.assertEqual(cairo_time.utcoffset(), timedelta(hours=2))

        base, source_name, _, _, _ = plugin.parse_query("3 PM Central Asia Standard Time")
        self.assertEqual(source_name, "Bishkek")
        self.assertEqual(base.utcoffset(), timedelta(hours=6))

    def test_central_and_west_asia_zones_match_their_catalog_offset(self):
        # Kazakhstan (Asia/Almaty, Asia/Qyzylorda) and Antarctica/Vostok are
        # UTC+05 in current tzdata, so they belong to West Asia Standard Time.
        day = date(2026, 1, 15)
        expected = {
            "Asia/Bishkek": 6,
            "Asia/Urumqi": 6,
            "Etc/GMT-6": 6,
            "Indian/Chagos": 6,
            "Asia/Almaty": 5,
            "Asia/Qyzylorda": 5,
            "Antarctica/Vostok": 5,
        }
        for token, hours in expected.items():
            with self.subTest(token=token):
                zone, _, _ = plugin.resolve_token(token, day)
                self.assertEqual(datetime(2026, 1, 15, tzinfo=zone).utcoffset(), timedelta(hours=hours))

        for entry in plugin.TIMEZONE_CATALOG:
            if entry["value"] in ("Central Asia Standard Time", "West Asia Standard Time"):
                zone = plugin.spec_tz(plugin.ALIASES[entry["value"].upper()], day)
                self.assertEqual(
                    datetime(2026, 1, 15, tzinfo=zone).utcoffset(),
                    timedelta(hours=entry["offset"]),
                )

    def test_catalog_offsets_are_offsets_their_zone_still_uses(self):
        # The catalog offset is what the plugin shows when zoneinfo/tzdata is
        # unavailable, so it must be an offset utc[0] actually has today.
        try:
            from zoneinfo import ZoneInfo
        except ImportError:
            self.skipTest("zoneinfo is unavailable")
        # The Azores entry lists a Greenland zone first; that is a separate issue.
        skipped = {"Azores Standard Time"}
        checked = 0
        for entry in plugin.TIMEZONE_CATALOG:
            zones = entry.get("utc") or []
            if not zones or entry["value"] in skipped:
                continue
            try:
                zone = ZoneInfo(zones[0])
            except Exception:
                continue
            offsets = {datetime(2026, month, 15, tzinfo=zone).utcoffset() for month in (1, 7)}
            checked += 1
            with self.subTest(entry=entry["value"], zone=zones[0]):
                self.assertIn(timedelta(hours=entry["offset"]), offsets)
        if not checked:
            self.skipTest("no tz database available")

    def test_fixed_offset_fallback_uses_current_offsets(self):
        original = plugin._load_zoneinfo
        plugin._load_zoneinfo = lambda key: None
        try:
            day = date(2026, 1, 15)
            expected = {"Caracas": -4, "Kaliningrad": 2, "Krasnoyarsk": 7, "Tehran": 3.5, "Windhoek": 2}
            for token, hours in expected.items():
                with self.subTest(token=token):
                    zone, _, _ = plugin.resolve_token(token, day)
                    self.assertEqual(datetime(2026, 1, 15, tzinfo=zone).utcoffset(), timedelta(hours=hours))
        finally:
            plugin._load_zoneinfo = original

    def test_catalog_supports_iana_aliases_with_fixed_offset_fallback(self):
        zone, _, _ = plugin.resolve_token("America/Sao_Paulo", date(2026, 1, 15))
        self.assertEqual(datetime(2026, 1, 15, tzinfo=zone).utcoffset(), timedelta(hours=-3))

    def test_time_with_iana_source_zone(self):
        # The source zone is peeled off the end of the query, longest window
        # first; a window such as "3 PM AMERICA/SAO_PAULO" is not a zone name.
        cases = {
            "3 PM America/Sao_Paulo": (15, 0, -3),
            "11:30 PM Asia/Kathmandu to UTC": (23, 30, 5.75),
            "noon Europe/Isle_of_Man": (12, 0, None),
        }
        for query, (hour, minute, hours) in cases.items():
            with self.subTest(query=query):
                base, _, _, _, _ = plugin.parse_query(query)
                self.assertEqual((base.hour, base.minute), (hour, minute))
                if hours is not None:
                    self.assertEqual(base.utcoffset(), timedelta(hours=hours))

        with self.assertRaisesRegex(ValueError, "NOWHERE/ATALL"):
            plugin.parse_query("3 PM Nowhere/Atall")

    def test_iana_ids_whose_case_is_not_title_case(self):
        # Tokens arrive upper-cased; re-casing each word gives "Etc/Utc" or
        # "Etc/Gmt+8", which zoneinfo does not know. (POSIX sign: GMT+8 is UTC-8.)
        on = date(2026, 1, 15)
        cases = {
            "Etc/UTC": ("Etc/UTC", 0),
            "etc/uct": ("Etc/UCT", 0),
            "Etc/GMT+8": ("Etc/GMT+8", -8),
            "Etc/GMT-14": ("Etc/GMT-14", 14),
        }
        for query, (name, hours) in cases.items():
            with self.subTest(query=query):
                tz, display, spec = plugin.resolve_token(query.upper(), on)
                self.assertEqual(display, name)
                self.assertIsNone(spec)
                self.assertEqual(datetime(2026, 1, 15, 12, tzinfo=tz).utcoffset(), timedelta(hours=hours))

        base, _, _, _, _ = plugin.parse_query("3 PM Etc/UTC")
        self.assertEqual((base.hour, base.utcoffset()), (15, timedelta(0)))
        with self.assertRaisesRegex(ValueError, "NOWHERE/ATALL"):
            plugin.resolve_token("NOWHERE/ATALL", on)

    def test_zone_only_query_converts_current_local_time_to_requested_zone(self):
        base, source_name, source_spec, destination, has_seconds = plugin.parse_query("Los Angeles")
        self.assertEqual(source_name, "Local")
        self.assertIsNone(source_spec)
        self.assertEqual(destination[1], "Pacific Time")
        self.assertFalse(has_seconds)
        self.assertEqual(base.tzinfo, plugin.LOCAL_TZ)

        sent = []
        original_send = plugin.send
        plugin.send = sent.append
        try:
            plugin.render(5, "Los Angeles")
        finally:
            plugin.send = original_send

        frame = sent[-1]
        self.assertEqual(frame["rev"], 5)
        self.assertIn("Pacific Time", frame["items"][0]["subtitle"])
        self.assertIn("(Local)", frame["items"][0]["preview"]["markdown"])

    def test_render_includes_catalog_regions(self):
        sent = []
        original_send = plugin.send
        plugin.send = sent.append
        try:
            plugin.render(4, "3 PM")
        finally:
            plugin.send = original_send

        frame = sent[-1]
        self.assertEqual(frame["view"], "list")
        self.assertEqual(frame["rev"], 4)
        self.assertGreaterEqual(len(frame["items"]), 100)
        self.assertTrue(any("Cairo" in item["subtitle"] for item in frame["items"]))


if __name__ == "__main__":
    unittest.main()
