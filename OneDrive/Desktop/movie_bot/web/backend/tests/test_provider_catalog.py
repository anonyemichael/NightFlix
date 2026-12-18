import unittest

from provider_catalog import parse_catalogue
from provider_metadata import ProviderMetadataError, _validated_target


class ProviderCatalogueTests(unittest.TestCase):
    def test_extracts_same_provider_catalogue_cards_only(self):
        html = """<html><head><title>Latest Movies</title></head><body>
        <a href="/movie/demo"><img src="/poster.jpg" alt="poster">Demo Film</a>
        <a href="https://evil.example/track">External</a>
        <a href="http://hianime123.me/insecure">Insecure</a>
        <a href="/movie/demo">Duplicate</a>
        <video src="https://cdn.example/video.mp4"></video>
        </body></html>"""
        result = parse_catalogue(html, "https://hianime123.me/", "hianime")
        self.assertEqual(result["pageTitle"], "Latest Movies")
        self.assertEqual(result["count"], 1)
        self.assertEqual(result["items"][0]["title"], "Demo Film")
        self.assertEqual(result["items"][0]["pageUrl"], "https://hianime123.me/movie/demo")
        self.assertEqual(result["items"][0]["image"], "https://hianime123.me/poster.jpg")
        self.assertTrue(result["catalogueOnly"])
        self.assertNotIn("streamUrl", result)
        self.assertNotIn("downloadUrl", result)

    def test_caps_results_and_ignores_empty_links(self):
        html = "".join(f'<a href="/item/{i}">Title {i}</a>' for i in range(5))
        result = parse_catalogue(html, "https://netnaijafilm.run/", "netnaija", limit=2)
        self.assertEqual(result["count"], 2)
        self.assertEqual([item["title"] for item in result["items"]], ["Title 0", "Title 1"])

    def test_provider_url_validation_rejects_unsafe_targets(self):
        for value in (
            "http://hianime123.me/",
            "https://user@hianime123.me/",
            "https://hianime123.me:444/",
            "https://hianime123.me:invalid/",
            "https://hianime123.me.attacker.example/",
            "https://unknown.example/",
        ):
            with self.subTest(value=value):
                with self.assertRaises(ProviderMetadataError):
                    _validated_target(value)


if __name__ == "__main__":
    unittest.main()
