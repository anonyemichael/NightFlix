import React, { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import './downloads.css';

// Statuses reported by GET /api/downloads
const IN_PROGRESS = new Set(['downloading', 'connecting', 'queued', 'paused', 'error']);
const STATUS_LABEL = {
  downloading: 'Downloading',
  connecting: 'Connecting',
  queued: 'Queued',
  paused: 'Paused',
  error: 'Failed',
  complete: 'Ready',
  incomplete: 'Incomplete',
};

const formatBytes = (b) => {
  if (!b || b < 0) return '0 B';
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  const i = Math.min(units.length - 1, Math.floor(Math.log(b) / Math.log(1024)));
  return `${(b / 1024 ** i).toFixed(i >= 3 ? 2 : i === 0 ? 0 : 1)} ${units[i]}`;
};

const formatEta = (s) => {
  if (s == null || s <= 0 || s > 7 * 86400) return null;
  const h = Math.floor(s / 3600);
  const m = Math.floor((s % 3600) / 60);
  if (h) return `${h}h ${m}m left`;
  if (m) return `${m}m ${Math.floor(s % 60)}s left`;
  return `${Math.floor(s)}s left`;
};

const fileExt = (name = '') => {
  const m = name.match(/\.([a-z0-9]{2,4})$/i);
  return m ? m[1].toUpperCase() : 'VIDEO';
};

// Release names are noisy ("Movie.2023.1080p.WEB-DL.x265-GRP.mkv"); show a readable title
const prettyName = (name = '') => {
  const base = name.replace(/\.[a-z0-9]{2,4}$/i, '');
  if (/\s/.test(base)) return base;
  return base.replace(/[._]+/g, ' ').trim();
};

const Icon = ({ d, size = 16 }) => (
  <svg width={size} height={size} viewBox="0 0 24 24" fill="none" stroke="currentColor"
       strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
    {d}
  </svg>
);
const icons = {
  play: <path d="M6 4l14 8-14 8z" fill="currentColor" stroke="none" />,
  pause: <><rect x="6" y="4" width="4" height="16" rx="1" /><rect x="14" y="4" width="4" height="16" rx="1" /></>,
  resume: <path d="M6 4l14 8-14 8z" />,
  trash: <><path d="M3 6h18" /><path d="M8 6V4h8v2" /><path d="M19 6l-1 14H6L5 6" /></>,
  folder: <path d="M3 7a2 2 0 0 1 2-2h4l2 2h8a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z" />,
  external: <><path d="M14 3h7v7" /><path d="M10 14 21 3" /><path d="M21 14v5a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2h5" /></>,
  down: <><path d="M12 3v12" /><path d="m7 10 5 5 5-5" /><path d="M5 21h14" /></>,
  search: <><circle cx="11" cy="11" r="7" /><path d="m20 20-3.5-3.5" /></>,
  sweep: <><path d="M3 6h18" /><path d="M7 12h10" /><path d="M10 18h4" /></>,
  retry: <><path d="M3 12a9 9 0 1 0 3-6.7" /><path d="M3 4v5h5" /></>,
};

const SPEED_LIMITS = [[0, 'Unlimited'], [256, '256 KB/s'], [512, '512 KB/s'], [1024, '1 MB/s'], [2048, '2 MB/s'], [5120, '5 MB/s']];

// Where files go and how fast/many download at once (saved in the backend)
function DownloadSettings({ apiUrl, post, showToast, onChanged }) {
  const [s, setS] = useState(null);
  const [saving, setSaving] = useState(false);
  useEffect(() => {
    fetch(`${apiUrl}/settings`).then(r => r.json()).then(setS).catch(() => {});
  }, [apiUrl]);
  const save = async (changes, msg) => {
    setSaving(true);
    try {
      const res = await post('/settings', changes);
      if (res.status === 'success') {
        setS(res);
        if (msg) showToast?.(msg);
        onChanged?.();
      } else {
        showToast?.(res.message || 'Could not save settings');
      }
    } catch {
      showToast?.('Could not reach the NightFlix backend.');
    } finally {
      setSaving(false);
    }
  };
  const chooseFolder = async () => {
    setSaving(true);
    try {
      const res = await post('/settings/choose_folder');
      if (res.status === 'success') {
        if (s.platform === 'android') {
          setS(prev => ({ ...prev, exportFolderConfigured: res.configured === true }));
          showToast?.('Export folder saved. Downloads remain in NightFlix storage until exported.');
        } else {
          await save({ downloadDir: res.path }, 'New downloads will be saved there');
        }
      } else if (res.status === 'error') showToast?.(res.message);
    } finally {
      setSaving(false);
    }
  };
  if (!s) return null;
  const isDefault = s.downloadDir === s.defaultDir;
  return (
    <section className="dl-settings" aria-label="Download settings">
      <div className="dl-settings__where">
        <Icon d={icons.folder} size={18} />
        <div className="dl-settings__path">
          <span className="dl-settings__label">{s.platform === 'android' ? 'Downloads stored in' : 'Saving to'}</span>
          <span className="dl-settings__dir" title={s.downloadDir}>{s.downloadDir}</span>
        </div>
        {s.canChooseFolder !== false && (
          <button className="dl-btn dl-btn--ghost" onClick={chooseFolder} disabled={saving}>
            {s.platform === 'android' ? (s.exportFolderConfigured ? 'Change export folder' : 'Choose export folder') : 'Change folder'}
          </button>
        )}
        {s.platform === 'android' && <span className="dl-settings__label">{s.exportFolderConfigured ? 'Export folder ready' : 'No export folder selected'}</span>}
        {!isDefault && (
          <button className="dl-btn dl-btn--ghost" onClick={() => save({ downloadDir: s.defaultDir }, 'Back to your Downloads folder')} disabled={saving}>
            Use Downloads folder
          </button>
        )}
      </div>
      <div className="dl-settings__opts">
        <label>
          <span>At once</span>
          <select value={s.maxConcurrent} disabled={saving}
                  onChange={e => save({ maxConcurrent: Number(e.target.value) })}>
            {[1, 2, 3, 4, 5].map(n => <option key={n} value={n}>{n} download{n > 1 ? 's' : ''}</option>)}
          </select>
        </label>
        <label>
          <span>Speed limit</span>
          <select value={s.speedLimitKBps} disabled={saving}
                  onChange={e => save({ speedLimitKBps: Number(e.target.value) })}>
            {SPEED_LIMITS.map(([v, l]) => <option key={v} value={v}>{l}</option>)}
          </select>
        </label>
        {'wifiOnly' in s && (
          // Phone app: don't burn mobile data on torrents
          <label title="Pause torrents while on mobile data">
            <input type="checkbox" checked={Boolean(s.wifiOnly)} disabled={saving}
                   onChange={e => save({ wifiOnly: e.target.checked }, e.target.checked ? 'Torrents will only run on Wi-Fi' : 'Torrents can use mobile data')} />
            <span>Wi-Fi only</span>
          </label>
        )}
      </div>
    </section>
  );
}

// Library files from the same torrent folder (season packs) collapse into one card
function DownloadGroup({ folder, items, busyIds, rowProps, defaultOpen }) {
  const [open, setOpen] = useState(defaultOpen);
  const size = items.reduce((s, d) => s + (d.totalBytes || 0), 0);
  const incomplete = items.filter(d => d.status === 'incomplete').length;
  return (
    <li className={`dl-group ${open ? 'is-open' : ''}`}>
      <button className="dl-group__head" onClick={() => setOpen(o => !o)} aria-expanded={open}>
        <span className="dl-row__badge dl-group__badge" aria-hidden="true">
          <strong>{items.length}</strong><small>files</small>
        </span>
        <span className="dl-group__text">
          <span className="dl-row__title" title={folder}>{prettyName(folder)}</span>
          <span className="dl-row__meta">
            <span>{items.length} episodes</span>
            <span>{formatBytes(size)}</span>
            {incomplete > 0 && <span className="dl-group__warn">{incomplete} incomplete</span>}
          </span>
        </span>
        <span className="dl-group__chevron" aria-hidden="true">
          <Icon d={<path d="m6 9 6 6 6-6" />} size={18} />
        </span>
      </button>
      {open && (
        <ul className="dl-list dl-group__list">
          {items.map(item => <DownloadRow key={item.id} item={item} inGroup busy={busyIds.has(item.id)} {...rowProps} />)}
        </ul>
      )}
    </li>
  );
}

function DownloadRow({ item, inGroup = false, busy, isAndroid = false, onPlay, onPause, onResume, onRetry, onDelete, onOpenPlayer, onOpenFolder, onExport }) {
  const [confirming, setConfirming] = useState(false);
  const confirmTimer = useRef(null);
  useEffect(() => () => clearTimeout(confirmTimer.current), []);

  const askDelete = () => {
    if (confirming) {
      clearTimeout(confirmTimer.current);
      setConfirming(false);
      onDelete(item);
      return;
    }
    setConfirming(true);
    confirmTimer.current = setTimeout(() => setConfirming(false), 3000);
  };

  const { status } = item;
  const live = IN_PROGRESS.has(status);
  const pct = Math.max(0, Math.min(100, item.pct || 0));
  const eta = formatEta(item.etaSeconds);
  const canPlay = Boolean(item.stream_url) && status !== 'error';
  const isTorrent = item.kind === 'torrent';

  const meta = [];
  if (live && item.totalBytes > 0) meta.push(`${formatBytes(item.completedBytes)} of ${formatBytes(item.totalBytes)}`);
  else if (item.totalBytes > 0) meta.push(formatBytes(item.totalBytes));
  if (status === 'downloading') {
    meta.push(`${formatBytes(item.downloadSpeed)}/s`);
    if (eta) meta.push(eta);
  }
  if (live && item.seeds > 0) meta.push(`${item.seeds} seeds`);
  if (item.folder && !inGroup) meta.push(item.folder);
  if (item.fileCount > 1) meta.push(`${item.fileCount} files`);
  // Dolby/DTS files get a stereo AAC track so every player has sound
  const audioFixLabel = {
    queued: 'Checking audio…',
    fixing: '🔊 Adding compatible audio…',
    fixed: '🔊 Sound fixed for all players',
    busy: 'Close the player to finish the audio fix',
    failed: 'Audio fix failed (use VLC)',
  }[item.audioFix];
  if (audioFixLabel) meta.push(audioFixLabel);

  return (
    <li className={`dl-row dl-row--${status}`}>
      <div className="dl-row__badge" aria-hidden="true">{fileExt(item.file_path || item.name)}</div>

      <div className="dl-row__body">
        <div className="dl-row__top">
          <span className="dl-row__title" title={item.name}>{prettyName(item.name)}</span>
          <span className={`dl-pill dl-pill--${status}`}>{STATUS_LABEL[status] || status}</span>
        </div>

        {live && (
          <div className="dl-progress" role="progressbar" aria-valuenow={pct} aria-valuemin={0} aria-valuemax={100}>
            <div className="dl-progress__fill" style={{ transform: `scaleX(${pct / 100})` }} />
          </div>
        )}

        <div className="dl-row__meta">
          {live && <span className="dl-row__pct">{pct.toFixed(pct >= 10 ? 0 : 1)}%</span>}
          {meta.map((m, i) => <span key={i}>{m}</span>)}
        </div>
        {status === 'error' && item.error && <div className="dl-row__error">{item.error}</div>}
        {status === 'incomplete' && (
          <div className="dl-row__error dl-row__error--soft">This download stopped before finishing. Delete it and download again.</div>
        )}
      </div>

      <div className="dl-row__actions">
        {canPlay && (
          <button className="dl-btn dl-btn--primary" onClick={() => onPlay(item)} disabled={busy}>
            <Icon d={icons.play} size={14} /><span>{live ? 'Watch now' : 'Play'}</span>
          </button>
        )}
        {isTorrent && (status === 'downloading' || status === 'connecting' || status === 'queued') && (
          <button className="dl-btn dl-btn--icon" onClick={() => onPause(item)} disabled={busy} title="Pause" aria-label="Pause">
            <Icon d={icons.pause} />
          </button>
        )}
        {isTorrent && status === 'paused' && (
          <button className="dl-btn dl-btn--icon" onClick={() => onResume(item)} disabled={busy} title="Resume" aria-label="Resume">
            <Icon d={icons.resume} />
          </button>
        )}
        {isTorrent && status === 'error' && (
          <button className="dl-btn dl-btn--ghost" onClick={() => onRetry(item)} disabled={busy} title="Try this download again">
            <Icon d={icons.retry} size={14} /><span>Retry</span>
          </button>
        )}
        {!live && (
          <button className="dl-btn dl-btn--icon" onClick={() => onOpenPlayer(item)} disabled={busy}
                  title="Open in system player" aria-label="Open in system player">
            <Icon d={icons.external} />
          </button>
        )}
        {isAndroid && status === 'complete' && item.file_path && (
          <button className="dl-btn dl-btn--ghost" onClick={() => onExport(item)} disabled={busy}
                  title="Copy this completed video to the selected Android folder">
            <Icon d={icons.down} size={14} /><span>Export</span>
          </button>
        )}
        <button className="dl-btn dl-btn--icon" onClick={() => onOpenFolder(item)} title="Show in folder" aria-label="Show in folder">
          <Icon d={icons.folder} />
        </button>
        <button className={`dl-btn ${confirming ? 'dl-btn--danger' : 'dl-btn--icon'}`} onClick={askDelete} disabled={busy}
                title={live ? 'Cancel and delete' : 'Delete file'} aria-label="Delete">
          <Icon d={icons.trash} />{confirming && <span>Confirm</span>}
        </button>
      </div>
    </li>
  );
}

export default function DownloadsPage({ apiUrl, onPlay, showToast }) {
  const [items, setItems] = useState([]);
  const [stats, setStats] = useState(null);
  const [isAndroid, setIsAndroid] = useState(false);
  const [loaded, setLoaded] = useState(false);
  const [offline, setOffline] = useState(false);
  const [filter, setFilter] = useState('all');
  const [query, setQuery] = useState('');
  const [busyIds, setBusyIds] = useState(() => new Set());
  const refreshRef = useRef(() => {});
  const pollAbortRef = useRef(null);

  // Poll with a self-scheduling timeout (never overlaps a slow request), fast while
  // something is transferring, slow when idle, and not at all while the window is hidden.
  useEffect(() => {
    let timer = null;
    let controller = null;
    let stopped = false;

    const tick = async () => {
      clearTimeout(timer);
      if (stopped) return;
      if (document.hidden) { timer = setTimeout(tick, 2000); return; }
      controller?.abort();
      const mine = new AbortController();
      controller = mine;
      pollAbortRef.current = mine;
      let busy = false;
      try {
        const res = await fetch(`${apiUrl}/downloads`, { signal: mine.signal });
        const data = await res.json();
        if (stopped) return;
        const list = data.downloads || [];
        setItems(list);
        setStats(data.stats || null);
        setIsAndroid(data.stats?.platform === 'android');
        setOffline(false);
        busy = list.some(d => d.status === 'downloading' || d.status === 'connecting');
      } catch (e) {
        if (e.name === 'AbortError') {
          // Aborted by an action (not superseded by a newer poll): keep the loop alive
          if (!stopped && controller === mine) {
            clearTimeout(timer);
            timer = setTimeout(tick, 1500);
          }
          return;
        }
        if (!stopped) setOffline(true);
      } finally {
        if (!stopped) setLoaded(true);
      }
      if (!stopped) timer = setTimeout(tick, busy ? 1000 : 4000);
    };

    refreshRef.current = tick;
    const onVisible = () => { if (!document.hidden) tick(); };
    document.addEventListener('visibilitychange', onVisible);
    tick();
    return () => {
      stopped = true;
      clearTimeout(timer);
      controller?.abort();
      document.removeEventListener('visibilitychange', onVisible);
    };
  }, [apiUrl]);

  const post = useCallback(async (path, body) => {
    const res = await fetch(`${apiUrl}${path}`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify(body || {}),
    });
    return res.json();
  }, [apiUrl]);

  const withBusy = useCallback(async (item, fn) => {
    // A poll already in flight would land after the optimistic update and undo it;
    // drop it; the refresh below fetches fresh state.
    pollAbortRef.current?.abort();
    setBusyIds(prev => new Set(prev).add(item.id));
    try {
      return await fn();
    } catch {
      showToast?.('Could not reach the NightFlix engine.');
    } finally {
      setBusyIds(prev => { const n = new Set(prev); n.delete(item.id); return n; });
      refreshRef.current();
    }
  }, [showToast]);

  const patch = (id, changes) => setItems(prev => prev.map(d => (d.id === id ? { ...d, ...changes } : d)));

  const handlePause = (item) => withBusy(item, async () => {
    patch(item.id, { status: 'paused', downloadSpeed: 0 });
    await post('/downloads/pause', { gid: item.gid });
  });
  const handleResume = (item) => withBusy(item, async () => {
    patch(item.id, { status: 'connecting' });
    await post('/downloads/resume', { gid: item.gid });
  });
  const handleRetry = (item) => withBusy(item, async () => {
    patch(item.id, { status: 'connecting', error: null });
    const res = await post('/downloads/retry', { gid: item.gid });
    showToast?.(res.status === 'success' ? `Retrying "${prettyName(item.name)}"` : (res.message || 'Retry failed'));
  });
  const handleDelete = (item) => withBusy(item, async () => {
    setItems(prev => prev.filter(d => d.id !== item.id));
    const res = await post('/cancel', { gid: item.gid, delete_files: true });
    showToast?.(res.status === 'success' ? `Removed "${prettyName(item.name)}"` : (res.message || 'Delete failed'));
  });
  const handleOpenPlayer = (item) => withBusy(item, async () => {
    const res = await post('/open_player', { gid: item.gid, name: item.name });
    if (res.status !== 'success') showToast?.(res.message || 'Could not open the file');
  });
  const handleOpenFolder = (item) => post('/downloads/open_folder', item ? { gid: item.gid } : {}).catch(() => {});
  const handleExport = (item) => withBusy(item, async () => {
    const res = await post('/export_file', { path: item.file_path, name: item.name });
    showToast?.(res.status === 'success' ? `Exported "${prettyName(item.name)}"` : (res.message || 'Export failed'));
  });
  const handlePlay = (item) => onPlay?.({ url: item.stream_url, title: prettyName(item.name), fileName: item.name });

  const bulk = async (path, msg) => {
    try { await post(path); showToast?.(msg); } catch { showToast?.('Could not reach the NightFlix engine.'); }
    refreshRef.current();
  };

  const { inProgress, library, counts, storage } = useMemo(() => {
    const q = query.trim().toLowerCase();
    const match = (d) => !q || d.name.toLowerCase().includes(q) || prettyName(d.name).toLowerCase().includes(q);
    const visible = items.filter(match);
    const order = { downloading: 0, connecting: 1, paused: 2, queued: 3, error: 4 };
    return {
      inProgress: visible.filter(d => IN_PROGRESS.has(d.status)).sort((a, b) => (order[a.status] ?? 9) - (order[b.status] ?? 9)),
      library: visible.filter(d => !IN_PROGRESS.has(d.status)).sort((a, b) => (b.addedAt || 0) - (a.addedAt || 0)),
      counts: {
        all: items.length,
        active: items.filter(d => IN_PROGRESS.has(d.status)).length,
        done: items.filter(d => !IN_PROGRESS.has(d.status)).length,
      },
      storage: items.filter(d => d.kind === 'file').reduce((s, d) => s + (d.totalBytes || 0), 0),
    };
  }, [items, query]);

  const hasPaused = items.some(d => d.status === 'paused');
  const hasRunning = items.some(d => ['downloading', 'connecting', 'queued'].includes(d.status));
  const engineDown = offline || (stats && stats.engineOnline === false);

  const rowProps = {
    onPlay: handlePlay, onPause: handlePause, onResume: handleResume, onRetry: handleRetry, onDelete: handleDelete,
    onOpenPlayer: handleOpenPlayer, onOpenFolder: handleOpenFolder, onExport: handleExport, isAndroid,
  };
  const renderList = (list) => (
    <ul className="dl-list">
      {list.map(item => <DownloadRow key={item.id} item={item} busy={busyIds.has(item.id)} {...rowProps} />)}
    </ul>
  );

  // Natural sort so episode 2 comes before episode 10. Group season files even
  // when the download engine saved them as separate files instead of one folder.
  const byName = (a, b) => a.name.localeCompare(b.name, undefined, { numeric: true, sensitivity: 'base' });
  const renderLibrary = (list) => {
    const groups = new Map();
    for (const d of list) {
      const clean = prettyName(d.name || '');
      const episode = clean.match(/^(.*?)[ ._-]+S(\\d{1,2})[ ._-]*E\\d{1,3}\\b/i);
      const seasonPack = clean.match(/^(.*?)[ ._-]+S(\\d{1,2})\\b/i);
      const title = episode?.[1]?.trim() || seasonPack?.[1]?.trim();
      const season = episode?.[2] || seasonPack?.[2];
      const inferred = title && season
        ? { key: `series:${title.toLowerCase().replace(/[^a-z0-9]+/g, '')}:s${Number(season)}`,
            label: `${title} · Season ${Number(season)}` }
        : null;
      const group = d.folder
        ? { key: `dir:${d.folder}`, label: prettyName(d.folder) }
        : inferred;
      const key = group?.key || `one:${d.id}`;
      if (!groups.has(key)) groups.set(key, { label: group?.label || '', members: [] });
      groups.get(key).members.push(d);
    }
    return (
      <ul className="dl-list">
        {[...groups.entries()].map(([key, group]) => (group.members.length > 1
          ? <DownloadGroup key={key} folder={group.label} items={[...group.members].sort(byName)}
                           busyIds={busyIds} rowProps={rowProps} defaultOpen={Boolean(query.trim())} />
          : <DownloadRow key={key} item={group.members[0]} busy={busyIds.has(group.members[0].id)} {...rowProps} />))}
      </ul>
    );
  };

  return (
    <main className="dl-page">
      <header className="dl-head">
        <div className="dl-head__title">
          <h1>Downloads</h1>
          <p>Saved straight to your computer and playable offline.</p>
        </div>
        <div className="dl-stats">
          <div className="dl-stat">
            <span className="dl-stat__value">{formatBytes(stats?.downloadSpeed || 0)}/s</span>
            <span className="dl-stat__label">Speed</span>
          </div>
          <div className="dl-stat">
            <span className="dl-stat__value">{counts.active}</span>
            <span className="dl-stat__label">In progress</span>
          </div>
          <div className="dl-stat">
            <span className="dl-stat__value">{formatBytes(storage)}</span>
            <span className="dl-stat__label">On disk</span>
          </div>
        </div>
      </header>

      <DownloadSettings apiUrl={apiUrl} post={post} showToast={showToast} onChanged={() => refreshRef.current()} />

      {engineDown && loaded && (
        <div className="dl-banner" role="status">
          {offline
            ? 'Can’t reach the NightFlix backend. Make sure it’s running (start_web.bat).'
            : 'The download engine (aria2) is starting up… transfers will resume automatically.'}
        </div>
      )}

      <div className="dl-toolbar">
        <div className="dl-tabs" role="tablist">
          {[['all', 'All'], ['active', 'In progress'], ['done', 'Library']].map(([key, label]) => (
            <button key={key} role="tab" aria-selected={filter === key}
                    className={`dl-tab ${filter === key ? 'is-active' : ''}`} onClick={() => setFilter(key)}>
              {label}<span className="dl-tab__count">{counts[key]}</span>
            </button>
          ))}
        </div>
        <label className="dl-search">
          <Icon d={icons.search} size={15} />
          <input type="search" placeholder="Filter downloads" value={query} onChange={e => setQuery(e.target.value)} />
        </label>
        <div className="dl-bulk">
          {hasRunning && (
            <button className="dl-btn dl-btn--ghost" onClick={() => bulk('/downloads/pause_all', 'Paused all downloads')}>
              <Icon d={icons.pause} size={14} /><span>Pause all</span>
            </button>
          )}
          {hasPaused && (
            <button className="dl-btn dl-btn--ghost" onClick={() => bulk('/downloads/resume_all', 'Resumed all downloads')}>
              <Icon d={icons.resume} size={14} /><span>Resume all</span>
            </button>
          )}
          <button className="dl-btn dl-btn--ghost" onClick={() => bulk('/downloads/clear', 'Cleared finished transfers')}
                  title="Remove finished and failed transfers from the list (files are kept)">
            <Icon d={icons.sweep} size={14} /><span>Tidy list</span>
          </button>
          <button className="dl-btn dl-btn--ghost" onClick={() => handleOpenFolder(null)}>
            <Icon d={icons.folder} size={14} /><span>Open folder</span>
          </button>
        </div>
      </div>

      {!loaded ? (
        <ul className="dl-list" aria-busy="true">
          {[0, 1, 2].map(i => <li key={i} className="dl-row dl-row--skeleton" />)}
        </ul>
      ) : counts.all === 0 ? (
        <div className="dl-empty">
          <div className="dl-empty__icon"><Icon d={icons.down} size={28} /></div>
          <h2>No downloads yet</h2>
          <p>Open any movie or episode and choose <strong>Download</strong>. It will show up here with live progress.</p>
        </div>
      ) : (
        <>
          {filter !== 'done' && inProgress.length > 0 && (
            <section className="dl-section">
              <h2 className="dl-section__title">In progress <span>{inProgress.length}</span></h2>
              {renderList(inProgress)}
            </section>
          )}
          {filter !== 'active' && library.length > 0 && (
            <section className="dl-section">
              <h2 className="dl-section__title">Library <span>{library.length}</span></h2>
              {renderLibrary(library)}
            </section>
          )}
          {((filter === 'active' && inProgress.length === 0) || (filter === 'done' && library.length === 0)
            || (filter === 'all' && inProgress.length + library.length === 0)) && (
            <p className="dl-none">{query ? `Nothing matches “${query}”.` : 'Nothing here right now.'}</p>
          )}
        </>
      )}
    </main>
  );
}
