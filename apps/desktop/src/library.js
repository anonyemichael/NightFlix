// Continue Watching + My List, kept in this browser / app (per viewer).
// Pages listen for the 'nf-library' event to refresh when either changes.

const HISTORY_KEY = 'nf:history';
const LIST_KEY = 'nf:mylist';
const MAX_HISTORY = 40;

const read = (key) => {
  try { return JSON.parse(localStorage.getItem(key) || '[]'); } catch { return []; }
};
const write = (key, value) => {
  try { localStorage.setItem(key, JSON.stringify(value)); } catch { /* private mode / quota */ }
  try { window.dispatchEvent(new Event('nf-library')); } catch { /* no window */ }
};

const card = (m) => ({
  id: m.imdb_id || m.id,
  type: m.type,
  name: m.name,
  poster: m.poster,
  background: m.background,
  year: m.year || m.releaseInfo,
});

/** Called by the player every few seconds (pos/dur in seconds; 0/0 = just started). */
export function recordProgress(movie, season, episode, pos, dur) {
  if (!movie || !(movie.imdb_id || movie.id) || !movie.name) return;
  const entry = { ...card(movie), season: season ?? null, episode: episode ?? null, pos: pos || 0, dur: dur || 0, updatedAt: Date.now() };
  let list = read(HISTORY_KEY).filter(h => h.id !== entry.id);
  // A finished movie leaves Continue Watching; a finished episode stays (next one is up)
  const finished = dur > 0 && pos > dur - 90;
  if (!(finished && movie.type !== 'series')) list.unshift(entry);
  write(HISTORY_KEY, list.slice(0, MAX_HISTORY));
}

export const getHistory = () => read(HISTORY_KEY);
export const lastWatched = (id) => read(HISTORY_KEY).find(h => h.id === id) || null;
export const removeFromHistory = (id) => write(HISTORY_KEY, read(HISTORY_KEY).filter(h => h.id !== id));

export const getList = () => read(LIST_KEY);
export const inList = (id) => read(LIST_KEY).some(m => m.id === id);
export function toggleList(movie) {
  const c = card(movie);
  const list = read(LIST_KEY);
  const has = list.some(m => m.id === c.id);
  write(LIST_KEY, has ? list.filter(m => m.id !== c.id) : [{ ...c, addedAt: Date.now() }, ...list]);
  return !has;
}

/** React hook: re-renders when history or My List change (also across tabs). */
export function useLibrary(React) {
  const [, bump] = React.useReducer(x => x + 1, 0);
  React.useEffect(() => {
    const on = () => bump();
    window.addEventListener('nf-library', on);
    window.addEventListener('storage', on);
    return () => { window.removeEventListener('nf-library', on); window.removeEventListener('storage', on); };
  }, []);
  return { history: getHistory(), list: getList() };
}
