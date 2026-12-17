import unittest

from provider_metadata_scraper import parse_metadata, _provider_for


class ProviderMetadataScraperTests(unittest.TestCase):
    def test_netnaija_open_graph_metadata(self):
        html = """
        <html><head>
          <meta property="og:title" content="Sample Film">
          <meta property="og:description" content="A public synopsis">
          <meta property="og:image" content="/images/poster.jpg">
        </head><body><h1>Player</h1></body></html>
        """
        result = parse_metadata(html, "https://netnaijafilm.run/play/sample", "netnaija")
        self.assertEqual(result["title"], "Sample Film")
        self.assertEqual(result["description"], "A public synopsis")
        self.assertEqual(result["poster"], "https://netnaijafilm.run/images/poster.jpg")
        self.assertTrue(result["metadataOnly"])

    def test_hianime_jsonld_metadata(self):
        html = """
        <html><head><title>Fallback</title>
        <script type="application/ld+json">
        {"@type":"TVEpisode","name":"Episode One","description":"Episode synopsis",
         "image":"https://cdn.example.test/poster.jpg"}
        </script></head></html>
        """
        result = parse_metadata(html, "https://hianime123.me/play/example", "hianime")
        self.assertEqual(result["title"], "Episode One")
        self.assertEqual(result["description"], "Episode synopsis")
        self.assertEqual(result["poster"], "https://cdn.example.test/poster.jpg")

    def test_rejects_unknown_host_http_credentials_and_nonstandard_port(self):
        for url in (
            "https://example.com/movie",
            "http://netnaijafilm.run/movie",
            "https://user:pass@netnaijafilm.run/movie",
            "https://netnaijafilm.run:8443/movie",
        ):
            with self.subTest(url=url):
                with self.assertRaises(ValueError):
                    _provider_for(url)

    def test_rejects_unsafe_metadata_urls(self):
        html = """
        <html><head>
          <meta property="og:title" content="Sample">
          <meta property="og:url" content="https://attacker.example/redirect">
          <meta property="og:image" content="javascript:alert(1)">
        </head></html>
        """
        result = parse_metadata(html, "https://netnaijafilm.run/play/sample", "netnaija")
        self.assertEqual(result["pageUrl"], "https://netnaijafilm.run/play/sample")
        self.assertIsNone(result["poster"])


if __name__ == "__main__":
    unittest.main()
