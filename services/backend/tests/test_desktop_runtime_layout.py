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

        self.assertIn('--bt-max-peers={max(300, min(600, (os.cpu_count() or 4) * 50))}', backend)
        self.assertIn('"https://tracker.tamersunion.org:443/announce"', backend)
        self.assertIn('"--enable-upnp=true"', backend)
        self.assertIn("new WebTorrent({ maxConns: ADAPTIVE_PEER_LIMIT })", engine)
        self.assertIn("ADAPTIVE_PEER_LIMIT = Math.max(300, Math.min(600, LOGICAL_CPUS * 50))", engine)
        self.assertIn('"--max-connection-per-server=32"', backend)
        self.assertIn('"--split=32"', backend)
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
        self.assertIn('ARIA2_BINARY = os.environ.get("NF_ARIA2_BINARY") or shutil.which("aria2c") or "aria2c"', backend)
        prepare = ROOT / "apps" / "desktop" / "scripts" / "prepare-aria2.ps1"
        self.assertTrue(prepare.is_file())
        self.assertIn("67d015301eef0b612191212d564c5bb0a14b5b9c4796b76454276a4d28d9b288", prepare.read_text(encoding="utf-8"))
        self.assertIn("APP_DATA_DIR = Path(os.environ.get(\"NIGHTFLIX_DATA_DIR\"", backend)

    def test_desktop_catalog_has_android_style_sorting_and_type_groups(self):
        app = (ROOT / "apps" / "desktop" / "src" / "App.jsx").read_text(encoding="utf-8")

        self.assertIn("sort = 'Relevance', year = 'Any', kind = 'All'", app)
        self.assertIn("sort === 'Newest'", app)
        self.assertIn("sort === 'Top rated'", app)
        self.assertIn("['Movies', ordered.filter(m => m.type === 'movie')]", app)
        self.assertIn("['Series', ordered.filter(m => m.type === 'series')]", app)
        self.assertIn("['Anime', ordered.filter", app)
        self.assertIn('value={searchYear}', app)
        self.assertIn('value={searchKind}', app)

    def test_direct_downloads_use_the_nightflix_queue(self):
        app = (ROOT / "apps" / "desktop" / "src" / "App.jsx").read_text(encoding="utf-8")

        self.assertIn("onDownload?.({ url: href, name, filename: name })", app)
        self.assertNotIn("browser's download manager handles site files", app)


if __name__ == "__main__":
    unittest.main()
