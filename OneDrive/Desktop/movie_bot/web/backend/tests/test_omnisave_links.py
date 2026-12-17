import sys
from pathlib import Path

import pytest
from fastapi import HTTPException

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import omnisave_links as links


def test_url_validation_normalizes_host_scheme_port_and_fragment():
    original, host, normalized = links._validate_url(
        "HTTPS://WWW.NetNaijaFilm.Run:443/watch/one?x=1#player"
    )
    assert original.endswith("#player")
    assert host == "www.netnaijafilm.run"
    assert normalized == "https://www.netnaijafilm.run/watch/one?x=1"


@pytest.mark.parametrize(
    "url",
    [
        "javascript:alert(1)",
        "file:///etc/passwd",
        "https://user:pass@example.com/video",
        "http://localhost/private",
        "http://127.0.0.1/private",
        "http://192.168.1.20/private",
        "https://example.com:invalid/video",
    ],
)
def test_url_validation_rejects_unsafe_or_malformed_urls(url):
    with pytest.raises(HTTPException) as exc:
        links._validate_url(url)
    assert exc.value.status_code == 400


def test_saved_link_crud_and_normalized_duplicate_detection(tmp_path, monkeypatch):
    monkeypatch.setattr(links, "_DATA_FILE", tmp_path / "saved-links.json")

    created = links.create_saved_link(
        {"url": "https://NetNaijaFilm.run/watch/one#episode", "title": "Example", "notes": "S1 E1"}
    )["link"]
    assert created["providerId"] == "netnaija"
    assert created["status"] == "external_only"
    assert created["normalizedUrl"] == "https://netnaijafilm.run/watch/one"

    with pytest.raises(HTTPException) as exc:
        links.create_saved_link({"url": "https://netnaijafilm.run/watch/one"})
    assert exc.value.status_code == 409

    updated = links.update_saved_link(created["id"], {"title": "Updated"})["link"]
    assert updated["title"] == "Updated"
    assert updated["notes"] == "S1 E1"

    assert links.list_saved_links()["links"][0]["id"] == created["id"]
    assert links.delete_saved_link(created["id"])["id"] == created["id"]

    with pytest.raises(HTTPException) as missing:
        links.update_saved_link(created["id"], {"title": "Missing"})
    assert missing.value.status_code == 404
