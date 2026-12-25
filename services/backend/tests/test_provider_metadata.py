import unittest

from provider_metadata import (
    ProviderMetadataError,
    _parse_metadata,
    _validated_target,
    fetch_provider_metadata,
)


class ProviderMetadataTests(unittest.TestCase):
    def test_parses_open_graph_and_title_metadata_only(self):
        html = """<html><head><title>Fallback title</title>
        <meta property="og:title" content="Example film">
        <meta property="og:description" content="A short description">
        <meta property="og:image" content="/poster.jpg">
        </head></html>"""
        result = _parse_metadata(html, "https://hianime123.me/watch/demo")
        self.assertEqual(result["title"], "Example film")
        self.assertEqual(result["description"], "A short description")
        self.assertEqual(result["image"], "https://hianime123.me/poster.jpg")
        self.assertNotIn("streamUrl", result)
        self.assertNotIn("downloadUrl", result)

    def test_rejects_external_hosts_and_non_https_schemes(self):
        for value in ("https://example.com/item", "http://hianime123.me/item", "javascript:alert(1)"):
            with self.subTest(value=value):
                with self.assertRaises(ProviderMetadataError):
                    _validated_target(value)

    def test_rejects_credentials_and_nonstandard_ports(self):
        for value in ("https://user:pass@hianime123.me/item", "https://hianime123.me:8443/item"):
            with self.subTest(value=value):
                with self.assertRaises(ProviderMetadataError):
                    _validated_target(value)

    def test_accepts_configured_provider_subdomain(self):
        _, _, host, provider = _validated_target("https://www.hianime123.me/watch/demo")
        self.assertEqual(host, "www.hianime123.me")
        self.assertEqual(provider["providerId"], "hianime")

    def test_does_not_return_unsafe_image_urls(self):
        html = '<meta property="og:image" content="http://tracker.example/pixel">'
        result = _parse_metadata(html, "https://netnaijafilm.run/")
        self.assertIsNone(result["image"])


if __name__ == "__main__":
    unittest.main()
