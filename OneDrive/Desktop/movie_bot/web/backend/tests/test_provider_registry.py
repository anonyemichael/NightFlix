import unittest

from provider_registry import capability_enabled, get_provider, identify_provider, list_providers


class ProviderRegistryTests(unittest.TestCase):
    def test_hianime_uses_canonical_homepage_and_saved_link_capabilities(self):
        provider = get_provider("hianime")
        self.assertEqual(provider["homepageUrl"], "https://hianime123.me/")
        self.assertIn("save_link", provider["capabilities"])
        self.assertIn("open_external", provider["capabilities"])
        self.assertTrue(capability_enabled("hianime", "save_link"))
        self.assertTrue(capability_enabled("hianime", "open_external"))
        self.assertFalse(capability_enabled("hianime", "catalog_search"))

    def test_netnaija_uses_canonical_homepage_and_saved_link_capabilities(self):
        provider = get_provider("netnaija")
        self.assertEqual(provider["homepageUrl"], "https://netnaijafilm.run/")
        self.assertIn("save_link", provider["capabilities"])
        self.assertIn("open_external", provider["capabilities"])
        self.assertTrue(capability_enabled("netnaija", "save_link"))
        self.assertTrue(capability_enabled("netnaija", "open_external"))
        self.assertFalse(capability_enabled("netnaija", "playback_handoff"))

    def test_host_recognition_uses_domain_not_individual_url_path(self):
        self.assertEqual(identify_provider("www.hianime123.me"), ("hianime", "HiAnime"))
        self.assertEqual(identify_provider("netnaijafilm.run"), ("netnaija", "NetNaija"))
        self.assertEqual(identify_provider("other.example"), ("external", "External link"))

    def test_registry_returns_isolated_values(self):
        providers = list_providers()
        providers[0]["homepageUrl"] = "https://changed.example/"
        self.assertEqual(get_provider("hianime")["homepageUrl"], "https://hianime123.me/")


if __name__ == "__main__":
    unittest.main()
