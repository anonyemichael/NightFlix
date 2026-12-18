import unittest
from pathlib import Path
import re
from types import SimpleNamespace

from provider_registry import (
    capability_enabled,
    get_provider,
    identify_provider,
    list_providers,
    normalize_provider_error,
)


class ProviderRegistryTests(unittest.TestCase):
    def test_hianime_uses_canonical_homepage_and_saved_link_capabilities(self):
        provider = get_provider("hianime")
        self.assertEqual(provider["homepageUrl"], "https://hianime123.me/")
        self.assertIn("save_link", provider["capabilities"])
        self.assertIn("open_external", provider["capabilities"])
        self.assertTrue(capability_enabled("hianime", "save_link"))
        self.assertTrue(capability_enabled("hianime", "open_external"))
        self.assertTrue(capability_enabled("hianime", "page_metadata"))
        self.assertFalse(capability_enabled("hianime", "catalog_search"))

    def test_netnaija_uses_canonical_homepage_and_saved_link_capabilities(self):
        provider = get_provider("netnaija")
        self.assertEqual(provider["homepageUrl"], "https://netnaijafilm.run/")
        self.assertIn("save_link", provider["capabilities"])
        self.assertIn("open_external", provider["capabilities"])
        self.assertTrue(capability_enabled("netnaija", "save_link"))
        self.assertTrue(capability_enabled("netnaija", "open_external"))
        self.assertTrue(capability_enabled("netnaija", "page_metadata"))
        self.assertFalse(capability_enabled("netnaija", "playback_handoff"))
        self.assertFalse(capability_enabled("external", "page_metadata"))

    def test_host_recognition_uses_domain_boundaries_and_normalizes_case(self):
        self.assertEqual(identify_provider("www.hianime123.me"), ("hianime", "HiAnime"))
        self.assertEqual(identify_provider("HiaNime123.Me."), ("hianime", "HiAnime"))
        self.assertEqual(identify_provider("netnaijafilm.run"), ("netnaija", "NetNaija"))
        self.assertEqual(identify_provider("www.netnaijafilm.run."), ("netnaija", "NetNaija"))
        self.assertEqual(identify_provider("notnetnaijafilm.run"), ("external", "External link"))
        self.assertEqual(identify_provider("hianime123.me.attacker.example"), ("external", "External link"))
        self.assertEqual(identify_provider("other.example"), ("external", "External link"))
        self.assertEqual(identify_provider(None), ("external", "External link"))

    def test_registry_returns_isolated_values(self):
        providers = list_providers()
        providers[0]["homepageUrl"] = "https://changed.example/"
        providers[0]["hosts"] = ("changed.example",)
        self.assertEqual(get_provider("hianime")["homepageUrl"], "https://hianime123.me/")
        self.assertEqual(get_provider("hianime")["hosts"], ("hianime123.me",))

    def test_android_registry_matches_desktop_provider_contract(self):
        android_registry = (
            Path(__file__).resolve().parents[3]
            / "movie_app_android"
            / "lib"
            / "backend"
            / "provider_registry.dart"
        ).read_text(encoding="utf-8")

        for provider in list_providers():
            provider_id = provider["providerId"]
            match = re.search(
                r"\\{\\s*'providerId': '" + re.escape(provider_id) + r"',(.*?)\\n    \\},",
                android_registry,
                re.DOTALL,
            )
            self.assertIsNotNone(match, f"Android registry missing {provider_id}")
            block = match.group(1)
            homepage = re.search(r"'homepageUrl': (null|'[^']*')", block)
            android_homepage = None if homepage.group(1) == "null" else homepage.group(1).strip("'")
            self.assertEqual(android_homepage, provider.get("homepageUrl"))

            capabilities = re.search(r"'capabilities': \\[(.*?)\\]", block, re.DOTALL)
            self.assertIsNotNone(capabilities, f"Android capabilities missing {provider_id}")
            android_capabilities = set(re.findall(r"'([^']+)'", capabilities.group(1)))
            self.assertEqual(android_capabilities, set(provider["capabilities"]))

            planned = re.search(r"'plannedCapabilities': \\[(.*?)\\]", block, re.DOTALL)
            if provider.get("plannedCapabilities"):
                self.assertIsNotNone(planned, f"Android planned capabilities missing {provider_id}")
                android_planned = set(re.findall(r"'([^']+)'", planned.group(1)))
                self.assertEqual(android_planned, set(provider["plannedCapabilities"]))

    def test_provider_errors_map_to_stable_codes(self):
        self.assertEqual(normalize_provider_error(TimeoutError()), "timeout")
        self.assertEqual(normalize_provider_error(SimpleNamespace(status_code=401)), "unauthorized")
        self.assertEqual(normalize_provider_error(SimpleNamespace(status_code=429)), "rate_limited")
        self.assertEqual(normalize_provider_error(ValueError("malformed response")), "malformed_response")
        self.assertEqual(normalize_provider_error(SimpleNamespace(status_code=404)), "unsupported")
        self.assertEqual(normalize_provider_error(RuntimeError("unexpected failure")), "unavailable")


if __name__ == "__main__":
    unittest.main()
