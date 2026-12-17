import sys
import tempfile
import unittest
from pathlib import Path

from fastapi import HTTPException

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import omnisave_links as links


class OmniSaveLinksTests(unittest.TestCase):
    def setUp(self):
        self.temp_dir = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp_dir.cleanup)
        self.original_data_file = links._DATA_FILE
        links._DATA_FILE = Path(self.temp_dir.name) / "saved-links.json"
        self.addCleanup(self._restore_data_file)

    def _restore_data_file(self):
        links._DATA_FILE = self.original_data_file

    def test_url_validation_normalizes_host_scheme_port_and_fragment(self):
        original, host, normalized = links._validate_url(
            "HTTPS://WWW.NetNaijaFilm.Run:443/watch/one?x=1#player"
        )
        self.assertTrue(original.endswith("#player"))
        self.assertEqual(host, "www.netnaijafilm.run")
        self.assertEqual(normalized, "https://www.netnaijafilm.run/watch/one?x=1")

    def test_url_validation_rejects_unsafe_or_malformed_urls(self):
        invalid_urls = [
            "javascript:alert(1)",
            "file:///etc/passwd",
            "https://user:pass@example.com/video",
            "http://localhost/private",
            "http://127.0.0.1/private",
            "http://192.168.1.20/private",
            "https://example.com:invalid/video",
        ]
        for url in invalid_urls:
            with self.subTest(url=url):
                with self.assertRaises(HTTPException) as raised:
                    links._validate_url(url)
                self.assertEqual(raised.exception.status_code, 400)

    def test_saved_link_crud_and_normalized_duplicate_detection(self):
        created = links.create_saved_link({
            "url": "https://NetNaijaFilm.run/watch/one#episode",
            "title": "Example",
            "notes": "S1 E1",
        })["link"]
        self.assertEqual(created["providerId"], "netnaija")
        self.assertEqual(created["status"], "external_only")
        self.assertEqual(created["normalizedUrl"], "https://netnaijafilm.run/watch/one")

        with self.assertRaises(HTTPException) as duplicate:
            links.create_saved_link({"url": "https://www.netnaijafilm.run/watch/one"})
        self.assertEqual(duplicate.exception.status_code, 409)

        updated = links.update_saved_link(created["id"], {"title": "Updated"})["link"]
        self.assertEqual(updated["title"], "Updated")
        self.assertEqual(updated["notes"], "S1 E1")
        self.assertEqual(links.list_saved_links()["links"][0]["id"], created["id"])
        self.assertEqual(links.delete_saved_link(created["id"])["id"], created["id"])

        with self.assertRaises(HTTPException) as missing:
            links.update_saved_link(created["id"], {"title": "Missing"})
        self.assertEqual(missing.exception.status_code, 404)


if __name__ == "__main__":
    unittest.main()
