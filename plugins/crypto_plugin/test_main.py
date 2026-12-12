import importlib.util
import unittest
from pathlib import Path

SPEC = importlib.util.spec_from_file_location(
    "tabame_crypto_plugin", Path(__file__).with_name("main.py")
)
plugin = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(plugin)


class CryptoPluginTests(unittest.TestCase):
    def setUp(self):
        self.original_http_json = plugin.http_json

        def no_network(url, params=None):
            raise AssertionError(f"unexpected network lookup: {url} {params}")

        plugin.http_json = no_network

    def tearDown(self):
        plugin.http_json = self.original_http_json

    def test_common_tickers_resolve_without_a_search_lookup(self):
        self.assertEqual(plugin.resolve_coin_id("BTC"), "bitcoin")
        self.assertEqual(plugin.resolve_coin_id("doge"), "dogecoin")

    def test_nano_resolves_by_current_and_legacy_ticker(self):
        self.assertEqual(plugin.resolve_coin_id("XNO"), "nano")
        self.assertEqual(plugin.resolve_coin_id("xno"), "nano")
        self.assertEqual(plugin.resolve_coin_id("NANO"), "nano")


if __name__ == "__main__":
    unittest.main()
