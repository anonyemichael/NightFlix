import React, { useEffect, useMemo, useState } from 'react';

export default function OmniSavePage({ apiUrl, showToast }) {
  const [links, setLinks] = useState([]);
  const [query, setQuery] = useState('');
  const [providerFilter, setProviderFilter] = useState('all');
  const [loading, setLoading] = useState(true);
  const [saving, setSaving] = useState(false);
  const [error, setError] = useState('');
  const [showAddForm, setShowAddForm] = useState(false);
  const [draft, setDraft] = useState({ url: '', title: '', notes: '' });

  const load = async () => {
    setLoading(true);
    setError('');
    try {
      const response = await fetch(`${apiUrl}/omnisave/links`);
      if (!response.ok) throw new Error(`HTTP ${response.status}`);
      const data = await response.json();
      setLinks(Array.isArray(data.links) ? data.links : []);
    } catch {
      setError('Could not load your saved links. Check that NightFlix is running, then retry.');
    } finally {
      setLoading(false);
    }
  };

  useEffect(() => { load(); }, []);

  const visible = useMemo(() => {
    const q = query.trim().toLowerCase();
    if (!q) return links;
    return links.filter(item => {
      const sourceMatches = providerFilter === 'all' || item.providerId === providerFilter;
      const textMatches = !q || [item.title, item.providerName, item.host, item.url, item.notes].join(' ').toLowerCase().includes(q);
      return sourceMatches && textMatches;
    });
  }, [links, query, providerFilter]);

  const addLink = async (event) => {
    event?.preventDefault();
    if (!draft.url.trim()) return;
    setSaving(true);
    try {
      const response = await fetch(`${apiUrl}/omnisave/links`, {
        method: 'POST', headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ url: draft.url.trim(), title: draft.title.trim(), notes: draft.notes.trim() })
      });
      const data = await response.json();
      if (!response.ok) throw new Error(data.detail || data.message || `HTTP ${response.status}`);
      showToast?.('Link saved');
      setDraft({ url: '', title: '', notes: '' });
      setShowAddForm(false);
      await load();
    } catch (err) {
      showToast?.(err.message || 'Could not save link');
    } finally {
      setSaving(false);
    }
  };

  const detectedSource = (() => {
    try {
      const host = new URL(draft.url).hostname.toLowerCase();
      if (host === 'hianime123.me' || host.endsWith('.hianime123.me')) return 'HiAnime';
      if (host === 'netnaijafilm.run' || host.endsWith('.netnaijafilm.run')) return 'NetNaija';
      return 'External link';
    } catch { return 'Paste a valid URL to detect its source'; }
  })();

  const editLink = async (item) => {
    const title = window.prompt('Edit title:', item.title || '');
    if (title === null) return;
    const notes = window.prompt('Edit episode notes:', item.notes || '');
    if (notes === null) return;
    try {
      const response = await fetch(`${apiUrl}/omnisave/links/${encodeURIComponent(item.id)}`, {
        method: 'PATCH', headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ title: title.trim(), notes: notes.trim() })
      });
      const data = await response.json();
      if (!response.ok) throw new Error(data.detail || data.message || `HTTP ${response.status}`);
      showToast?.('Saved link updated');
      await load();
    } catch (err) { showToast?.(err.message || 'Could not update link'); }
  };

  const deleteLink = async (item) => {
    if (!window.confirm(`Delete "${item.title || item.providerName}" from OmniSave?`)) return;
    try {
      const response = await fetch(`${apiUrl}/omnisave/links/${encodeURIComponent(item.id)}`, { method: 'DELETE' });
      const data = await response.json();
      if (!response.ok) throw new Error(data.detail || data.message || `HTTP ${response.status}`);
      showToast?.('Link deleted');
      await load();
    } catch (err) { showToast?.(err.message || 'Could not delete link'); }
  };

  const openLink = (item) => {
    try {
      const url = new URL(item.url);
      if (!['http:', 'https:'].includes(url.protocol)) throw new Error('Invalid URL');
      window.open(url.href, '_blank', 'noopener,noreferrer');
    } catch { showToast?.('This saved URL is invalid'); }
  };

  return (
    <main className="omnisave-page" style={{ padding: '116px 4% 90px', minHeight: '80vh', color: '#f4f4f5' }}>
      <header style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', gap: 18, flexWrap: 'wrap', marginBottom: 24 }}>
        <div>
          <div style={{ color: '#a78bfa', fontSize: 11, fontWeight: 900, letterSpacing: 2 }}>YOUR LINK LIBRARY</div>
          <h1 style={{ fontSize: 'clamp(28px,4vw,42px)', margin: '8px 0 6px', fontWeight: 900 }}>OmniSave</h1>
          <p style={{ color: '#9ca3af', margin: 0, maxWidth: 620 }}>Save provider pages, keep episode notes, and open your links whenever you need them.</p>
        </div>
        <button onClick={() => setShowAddForm(value => !value)} disabled={saving} className="btn-main-download-opt" style={{ minHeight: 44 }}>
          {showAddForm ? 'Close form' : '＋ Save a link'}
        </button>
      </header>

      <div style={{ background: 'linear-gradient(120deg,#241b3b,#15151f)', border: '1px solid #ffffff14', borderRadius: 18, padding: 18, marginBottom: 20 }}>
        <strong style={{ display: 'block', marginBottom: 5 }}>External links only</strong>
        <span style={{ color: '#b5b5c4', fontSize: 13 }}>NightFlix stores the URL and your notes. It does not extract streams or download options from these sites.</span>
      </div>

      {showAddForm && (
        <form onSubmit={addLink} style={{ background: '#15151f', border: '1px solid #ffffff20', borderRadius: 18, padding: 18, marginBottom: 20 }}>
          <div style={{ fontWeight: 850, marginBottom: 12 }}>Add an external link</div>
          <input required type="url" value={draft.url} onChange={e => setDraft(value => ({ ...value, url: e.target.value }))}
            placeholder="https://…" style={{ width: '100%', boxSizing: 'border-box', borderRadius: 11, border: '1px solid #ffffff20', background: '#0d0e15', color: 'white', padding: '12px 14px', marginBottom: 8 }} />
          <div style={{ color: '#c4b5fd', fontSize: 12, fontWeight: 750, marginBottom: 10 }}>Detected source: {detectedSource}</div>
          <input value={draft.title} onChange={e => setDraft(value => ({ ...value, title: e.target.value }))} maxLength={200}
            placeholder="Title or show name (optional)" style={{ width: '100%', boxSizing: 'border-box', borderRadius: 11, border: '1px solid #ffffff20', background: '#0d0e15', color: 'white', padding: '12px 14px', marginBottom: 8 }} />
          <textarea value={draft.notes} onChange={e => setDraft(value => ({ ...value, notes: e.target.value }))} maxLength={2000} rows={2}
            placeholder="Season / episode notes (optional)" style={{ width: '100%', boxSizing: 'border-box', borderRadius: 11, border: '1px solid #ffffff20', background: '#0d0e15', color: 'white', padding: '12px 14px', resize: 'vertical' }} />
          <div style={{ display: 'flex', gap: 9, justifyContent: 'flex-end', marginTop: 12 }}>
            <button type="button" onClick={() => setShowAddForm(false)} className="btn-main-download-opt">Cancel</button>
            <button type="submit" disabled={saving} className="btn-main-download-opt">{saving ? 'Saving…' : 'Save link'}</button>
          </div>
        </form>
      )}

      <div style={{ display: 'flex', gap: 8, flexWrap: 'wrap', marginBottom: 14 }}>
        {[
          ['all', 'All sources'],
          ['hianime', 'HiAnime'],
          ['netnaija', 'NetNaija'],
          ['external', 'Other']
        ].map(([id, label]) => (
          <button key={id} onClick={() => setProviderFilter(id)}
            style={{ borderRadius: 22, padding: '8px 13px', border: providerFilter === id ? '1px solid #a78bfa' : '1px solid #ffffff20',
              background: providerFilter === id ? '#8b5cf633' : '#15151f', color: providerFilter === id ? '#ddd6fe' : '#a1a1aa',
              fontWeight: 750, cursor: 'pointer', fontSize: 12 }}>
            {label}
          </button>
        ))}
      </div>

      <div style={{ display: 'flex', gap: 10, marginBottom: 20, flexWrap: 'wrap' }}>
        <input value={query} onChange={e => setQuery(e.target.value)} placeholder="Search title, source or notes…"
          style={{ flex: '1 1 260px', minWidth: 0, borderRadius: 12, border: '1px solid #ffffff1c', background: '#15151f', color: 'white', padding: '13px 15px', outline: 'none' }} />
        <button onClick={load} disabled={loading} className="btn-main-download-opt">↻ Refresh</button>
      </div>

      {loading ? <div style={{ color: '#a1a1aa', padding: 35, textAlign: 'center' }}>Loading saved links…</div>
        : error ? <div style={{ color: '#fca5a5', padding: 30, textAlign: 'center' }}>{error}<br /><button onClick={load} className="btn-main-download-opt" style={{ marginTop: 12 }}>Retry</button></div>
        : visible.length === 0 ? <div style={{ border: '1px dashed #ffffff2b', borderRadius: 18, padding: 42, textAlign: 'center', color: '#a1a1aa' }}>
            <div style={{ fontSize: 32, marginBottom: 10 }}>↗</div>
            <strong style={{ color: '#f4f4f5', display: 'block', marginBottom: 6 }}>{links.length ? 'No matching links' : 'Your OmniSave library is empty'}</strong>
            <span>{links.length ? 'Try a different search.' : 'Save a website link to get started.'}</span>
          </div>
        : <div style={{ display: 'grid', gridTemplateColumns: 'repeat(auto-fill,minmax(min(100%,340px),1fr))', gap: 14 }}>
            {visible.map(item => (
              <article key={item.id} style={{ background: '#15151f', border: '1px solid #ffffff16', borderRadius: 17, padding: 17, minWidth: 0 }}>
                <div style={{ display: 'flex', alignItems: 'flex-start', gap: 12 }}>
                  <div style={{ width: 42, height: 42, flex: '0 0 42px', display: 'grid', placeItems: 'center', borderRadius: 13, background: '#8b5cf633', color: '#c4b5fd', fontSize: 20 }}>↗</div>
                  <div style={{ minWidth: 0, flex: 1 }}>
                    <strong style={{ display: 'block', overflowWrap: 'anywhere' }}>{item.title || item.providerName || 'Saved link'}</strong>
                    <span style={{ display: 'block', color: '#9ca3af', fontSize: 12, marginTop: 4 }}>{item.host}</span>
                  </div>
                  <span style={{ fontSize: 9, letterSpacing: 1, fontWeight: 900, color: '#fbbf24', background: '#fbbf2418', borderRadius: 20, padding: '6px 8px' }}>EXTERNAL</span>
                </div>
                {item.notes && <p style={{ color: '#c4c4d0', fontSize: 13, lineHeight: 1.5, margin: '14px 0 0' }}>{item.notes}</p>}
                <div style={{ color: '#8b8b9a', fontSize: 11, marginTop: 13 }}>Added {item.createdAt ? new Date(item.createdAt).toLocaleDateString() : '—'}</div>
                <div style={{ display: 'flex', gap: 8, marginTop: 14, flexWrap: 'wrap' }}>
                  <button onClick={() => openLink(item)} className="btn-main-download-opt">Open link ↗</button>
                  <button onClick={() => editLink(item)} className="btn-main-download-opt">Edit</button>
                  <button onClick={() => deleteLink(item)} className="btn-main-download-opt" style={{ color: '#fca5a5' }}>Delete</button>
                </div>
              </article>
            ))}
          </div>}
    </main>
  );
}
