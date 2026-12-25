import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[3]


class DesktopRuntimeLayoutTests(unittest.TestCase):
    def test_stream_engine_path_matches_restructured_repository(self):
        engine = ROOT / "apps" / "desktop" / "scripts" / "stream-engine.mjs"
        backend = (ROOT / "services" / "backend" / "api.py").read_text(encoding="utf-8")

        self.assertTrue(engine.is_file(), f"Missing desktop stream engine: {engine}")
        self.assertIn(
            'STREAM_ENGINE_SCRIPT = Path(os.environ.get("NF_STREAM_ENGINE_SCRIPT", str(BASE_DIR / "apps" / "desktop" / "scripts" / "stream-engine.mjs")))',
            backend,
        )
        self.assertNotIn('BASE_DIR / "web" / "frontend" / "scripts" / "stream-engine.mjs"', backend)

    def test_electron_launches_restructured_fastapi_module(self):
        electron = (ROOT / "apps" / "desktop" / "electron" / "main.cjs").read_text(encoding="utf-8")

        self.assertIn("'services.backend.api:app'", electron)
        self.assertNotIn("'web.backend.api:app'", electron)

    def test_desktop_torrent_runtime_is_tuned_to_android_limits(self):
        backend = (ROOT / "services" / "backend" / "api.py").read_text(encoding="utf-8")
        engine = (ROOT / "apps" / "desktop" / "scripts" / "stream-engine.mjs").read_text(encoding="utf-8")

        self.assertIn('"--bt-max-peers=300"', backend)
        self.assertIn('"https://tracker.tamersunion.org:443/announce"', backend)
        self.assertIn('"--enable-upnp=true"', backend)
        self.assertIn("new WebTorrent({ maxConns: 300 })", engine)
        self.assertIn("HEAD_BYTES = 1 * 1024 * 1024", engine)
        self.assertIn("READ_AHEAD_BYTES = 24 * 1024 * 1024", engine)
        self.assertIn("CACHE_LIMIT = 8 * 1024 ** 3", engine)

    def test_packaged_desktop_includes_relocated_backend_and_stream_engine(self):
        package = (ROOT / "apps" / "desktop" / "package.json").read_text(encoding="utf-8")
        electron = (ROOT / "apps" / "desktop" / "electron" / "main.cjs").read_text(encoding="utf-8")
        backend = (ROOT / "services" / "backend" / "api.py").read_text(encoding="utf-8")

        self.assertIn('"scripts/**/*"', package)
        self.assertIn('"from": "../../services/backend"', package)
        self.assertIn("app.isPackaged ? path.join(process.resourcesPath, 'backend')", electron)
        self.assertIn("NF_NODE_BINARY: process.execPath", electron)
        self.assertIn("NF_ARIA2_BINARY: path.join(process.resourcesPath, 'aria2', 'aria2c.exe')", electron)
        self.assertIn('"from": "runtime/aria2"', package)
        self.assertIn("APP_DATA_DIR = Path(os.environ.get(\"NIGHTFLIX_DATA_DIR\"", backend)

    def test_direct_downloads_use_the_nightflix_queue(self):
        app = (ROOT / "apps" / "desktop" / "src" / "App.jsx").read_text(encoding="utf-8")

        self.assertIn("onDownload?.({ url: href, name, filename: name })", app)
        self.assertNotIn("browser's download manager handles site files", app)


if __name__ == "__main__":
    unittest.main()
