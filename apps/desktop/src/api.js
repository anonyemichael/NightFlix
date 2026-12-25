// Where the NightFlix backend lives. It normally runs on 127.0.0.1:8000, but
// moves to the next free port (8001, 8003…) when another app holds 8000, so
// the UI asks each port's /api/health and only accepts one that says it is
// NightFlix. An online build sets VITE_API_URL to the hosted backend instead.
// `API_URL` is a live binding: modules that import it see the found port.

const CANDIDATE_PORTS = [8000, 8001, 8003, 8004, 8005, 8006, 8007, 8008, 8009]; // 8002 = stream engine
const LOCAL = 'http://127.0.0.1:8000/api';

const configured = import.meta.env?.VITE_API_URL || '';
const inPhoneApp = typeof window !== 'undefined' && Boolean(window.flutter_inappwebview);

export let API_URL = configured || LOCAL;

const isNightflix = async (base) => {
  try {
    const r = await fetch(`${base}/health`, { signal: AbortSignal.timeout?.(1500) });
    if (!r.ok) return false;
    return (await r.json())?.service === 'nightflix';
  } catch {
    return false;
  }
};

let discovery = null;

/** Find the backend once at startup; later calls reuse the result. */
export function discoverBackend() {
  // The phone app's own server is always on 8000; a hosted build is fixed too
  if (configured || inPhoneApp) return Promise.resolve(API_URL);
  if (!discovery) {
    discovery = (async () => {
      let saved = null;
      try { saved = localStorage.getItem('nf_api_url'); } catch { /* storage blocked */ }
      if (saved && await isNightflix(saved)) return (API_URL = saved);
      const bases = CANDIDATE_PORTS.map(p => `http://127.0.0.1:${p}/api`);
      const found = await Promise.all(bases.map(isNightflix));
      const hit = bases[found.indexOf(true)];
      if (hit) {
        API_URL = hit;
        try { localStorage.setItem('nf_api_url', hit); } catch { /* storage blocked */ }
      }
      return API_URL;
    })();
  }
  return discovery;
}
