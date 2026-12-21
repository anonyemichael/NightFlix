import tempfile
import unittest
from pathlib import Path

from saved_links_store import SavedLinksStore, is_local_client_host


class SavedLinksStoreTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.store = SavedLinksStore(Path(self.temp.name) / "saved_links.json")

    def tearDown(self):
        self.temp.cleanup()

    def test_create_recognizes_hianime_and_keeps_submitted_url(self):
        link = self.store.create({"url": "https://hianime123.me/watch/demo?id=5#player", "title": "Demo"})
        self.assertEqual(link["providerId"], "hianime")
        self.assertEqual(link["providerHomepage"], "https://hianime123.me/")
        self.assertEqual(link["host"], "hianime123.me")
        self.assertEqual(link["url"], "https://hianime123.me/watch/demo?id=5#player")
        self.assertEqual(link["normalizedUrl"], "https://hianime123.me/watch/demo?id=5")

    def test_create_recognizes_netnaija_homepage(self):
        link = self.store.create({"url": "https://netnaijafilm.run/"})
        self.assertEqual(link["providerId"], "netnaija")
        self.assertEqual(link["providerHomepage"], "https://netnaijafilm.run/")

    def test_duplicate_is_rejected_without_dropping_query_parameters(self):
        self.store.create({"url": "https://example.com/item?id=2#one"})
        with self.assertRaises(FileExistsError):
            self.store.create({"url": "https://example.com/item?id=2#two"})
        self.assertEqual(len(self.store.list()), 1)

    def test_edit_and_delete_are_persistent(self):
        link = self.store.create({"url": "https://example.com/item", "title": "Before"})
        self.store.update(link["id"], {"title": "After", "notes": "Saved note"})
        self.assertEqual(self.store.list()[0]["title"], "After")
        self.assertTrue(self.store.delete(link["id"]))
        self.assertEqual(self.store.list(), [])

    def test_rejects_unsupported_schemes_and_embedded_credentials(self):
        for url in ("javascript:alert(1)", "file:///tmp/a", "https://user:pass@example.com/"):
            with self.subTest(url=url):
                with self.assertRaises(ValueError):
                    self.store.create({"url": url})

    def test_rejects_malformed_ports_and_whitespace(self):
        for url in ("https://example.com:99999/item", "https://example.com:abc/item", "https://exa mple.com/item"):
            with self.subTest(url=url):
                with self.assertRaises(ValueError):
                    self.store.create({"url": url})

    def test_normalizes_default_ports_case_and_fragments_consistently(self):
        first = self.store.create({"url": "HTTPS://EXAMPLE.COM:443/item?q=1#section"})
        self.assertEqual(first["normalizedUrl"], "https://example.com/item?q=1")
        second = self.store.create({"url": "http://example.com:80/item?q=1#other"})
        self.assertEqual(second["normalizedUrl"], "http://example.com/item?q=1")

    def test_update_refreshes_updated_at(self):
        link = self.store.create({"url": "https://example.com/item", "title": "Before"})
        created = link["updatedAt"]
        updated = self.store.update(link["id"], {"title": "After", "notes": "Edited"})
        self.assertGreaterEqual(updated["updatedAt"], created)

    def test_limits_title_and_notes(self):
        with self.assertRaises(ValueError):
            self.store.create({"url": "https://example.com", "title": "x" * 181})


class SavedLinksClientBoundaryTests(unittest.TestCase):
    def test_accepts_only_loopback_peer_addresses(self):
        for host in ("127.0.0.1", "::1", "localhost"):
            with self.subTest(host=host):
                self.assertTrue(is_local_client_host(host))
        for host in ("192.0.2.10", "10.0.0.4", "", "example.com"):
            with self.subTest(host=host):
                self.assertFalse(is_local_client_host(host))


if __name__ == "__main__":
    unittest.main()
