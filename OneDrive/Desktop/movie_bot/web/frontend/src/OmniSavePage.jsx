import React, { useCallback, useEffect, useState } from 'react';
import { API_URL } from './api.js';

const styles = {
  page: { maxWidth: 1120, margin: '0 auto', padding: '34px 24px 90px', color: '#f5f3fa' },
  heading: { fontSize: 28, fontWeight: 900, margin: '0 0 8px' },
  muted: { color: '#a9b1bf', lineHeight: 1.5 },
  panel: { background: '#12121c', border: '1px solid #292638', borderRadius: 18, padding: 20 },
  input: { width: '100%', boxSizing: 'border-box', border: '1px solid #39344a', borderRadius: 12, padding: '13px 14px', background: '#090a12', color: '#fff', outline: 'none' },
  button: { border: 0, borderRadius: 12, padding: '12px 16px', background: '#8b6cff', color: '#fff', fontWeight: 800, cursor: 'pointer' },
  secondary: { border: '1px solid #4a455a', borderRadius: 10, padding: '8px 12px', background: 'transparent', color: '#eee', cursor: 'pointer' },
};

export default function OmniSavePage() {
  const [links, setLinks] = useState([]);
  const [url, setUrl] = useState('');
  const [title, setTitle] = useState('');
  const [notes, setNotes] = useState('');
  const [filter, setFilter] = useState('');
  const [providerFilter, setProviderFilter] = useState('all');
  const [loading, setLoading] = useState(true);
  const [saving, setSaving] = useState(false);
  const [error, setError] = useState('');
  const [editing, setEditing] = useState(null);
  const [metadata, setMetadata] = useState(null);
  const [previewing, setPreviewing] = useState(false);\n  const [catalogue, setCatalogue] = useState(null);\n  const [catalogueLoading, setCatalogueLoading] = useState(false);

  const load = useCallback(async () => {
    setLoading(true);
    try {
      const response = await fetch(API_URL + '/saved-links');
      const data = await response.json();
      if (!response.ok || data.status !== 'success') throw new Error(data.detail || 'Could not load saved links.');
      setLinks(Array.isArray(data.links) ? data.links : []);
      setError('');
    } catch (err) {
      setError(err.message || 'Could not connect to the NightFlix backend.');
    } finally {
      setLoading(false);
    }
  }, []);

  useEffect(() => { load(); }, [load]);

  const previewMetadata = async () => {
    if (previewing || !url.trim()) return;
    setPreviewing(true);
    setError('');
    setMetadata(null);
    const requestedUrl = url.trim();
    try {
      const response = await fetch(API_URL + '/providers/metadata?url=' + encodeURIComponent(requestedUrl));
      const data = await response.json();
      if (!response.ok || data.status !== 'success') {
        const detail = typeof data.detail === 'string' ? data.detail : data.detail?.message;
        throw new Error(detail || 'Could not preview provider metadata.');
      }
      if (url.trim() !== requestedUrl) return;
      setMetadata(data);
      if (!title.trim() && data.title) setTitle(data.title);
    } catch (err) {
      setError(err.message || 'Could not preview provider metadata.');
    } finally {
      setPreviewing(false);
    }
  };

  const browseCatalogue = async () => {
    if (catalogueLoading || !url.trim()) return;
    setCatalogueLoading(true);
    setCatalogue(null);
    setError('');
    const requestedUrl = url.trim();
    try {
      const response = await fetch(API_URL + '/providers/catalogue?url=' + encodeURIComponent(requestedUrl) + '&limit=40');
      const data = await response.json();
      if (!response.ok || data.status !== 'success') {
        const detail = typeof data.detail === 'string' ? data.detail : data.detail?.message;
        throw new Error(detail || 'Could not load this provider catalogue.');
      }
      if (url.trim() === requestedUrl) setCatalogue(data);
    } catch (err) {
      setError(err.message || 'Could not load this provider catalogue.');
    } finally {
      setCatalogueLoading(false);
    }
  };

  const save = async (event) => {
    event.preventDefault();
    if (saving) return;
    setSaving(true);
    setError('');
    try {
      const response = await fetch(API_URL + '/saved-links', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ url, title, notes }),
      });
      const data = await response.json();
      if (!response.ok) throw new Error(data.detail || 'Could not save this link.');
      setLinks((current) => [data.link, ...current]);
      setUrl('');
      setTitle('');
      setNotes('');
      setMetadata(null);
    } catch (err) {
      setError(err.message || 'Could not save this link.');
    } finally {
      setSaving(false);
    }
  };

  const update = async (event) => {
    event.preventDefault();
    if (!editing) return;
    try {
      const response = await fetch(API_URL + '/saved-links/' + encodeURIComponent(editing.id), {
        method: 'PATCH',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ title: editing.title, notes: editing.notes }),
      });
      const data = await response.json();
      if (!response.ok) throw new Error(data.detail || 'Could not update this link.');
      setLinks((current) => current.map((item) => item.id === editing.id ? data.link : item));
      setEditing(null);
      setError('');
    } catch (err) {
      setError(err.message || 'Could not update this link.');
    }
  };

  const remove = async (link) => {
    if (!window.confirm('Delete this saved link from this desktop?')) return;
    try {
      const response = await fetch(API_URL + '/saved-links/' + encodeURIComponent(link.id), { method: 'DELETE' });
      const data = await response.json();
      if (!response.ok || data.deleted !== true) throw new Error(data.detail || 'Could not delete this link.');
      setLinks((current) => current.filter((item) => item.id !== link.id));
      setError('');
    } catch (err) {
      setError(err.message || 'Could not delete this link.');
    }
  };

  const visibleLinks = links.filter((link) => {
    const query = filter.trim().toLowerCase();
    const matchesQuery = !query || [link.providerName, link.providerId, link.title, link.notes, link.url, link.host, link.status].some((value) => String(value || '').toLowerCase().includes(query));
    const matchesProvider = providerFilter === 'all' || link.providerId === providerFilter;
    return matchesQuery && matchesProvider;
  });

  const open = (link) => {
    const target = window.open(link.url, '_blank', 'noopener,noreferrer');
    if (!target) setError('The browser blocked opening this link. Allow pop-ups for NightFlix and try again.');
  };

  return (
    <section style={styles.page}>
      <div style={{ marginBottom: 24 }}>
        <div style={{ color: '#b8a6ff', fontSize: 11, fontWeight: 900, letterSpacing: 2, marginBottom: 9 }}>YOUR LINK LIBRARY</div>
        <h1 style={styles.heading}>OmniSave</h1>
        <p style={{ ...styles.muted, margin: 0 }}>Save provider homepages and individual links in one place. Your submitted URL stays separate from its recognized provider.</p>
      </div>

      <form onSubmit={save} style={{ ...styles.panel, marginBottom: 28 }}>
        <h2 style={{ margin: '0 0 7px', fontSize: 16, letterSpacing: 1 }}>SAVE A LINK</h2>
        <p style={{ ...styles.muted, margin: '0 0 16px', fontSize: 13 }}>HiAnime and NetNaija are recognized by their canonical hostnames. Other HTTP/HTTPS links are saved as external links.</p>
        <div style={{ display: 'grid', gap: 11 }}>
          <input required type="url" value={url} onChange={(e) => { setUrl(e.target.value); setMetadata(null); }} placeholder="Paste an HTTP or HTTPS URL" style={styles.input} />
          <div style={{ display: 'flex', justifyContent: 'flex-start' }}>
            <div style={{ display: 'flex', gap: 8, flexWrap: 'wrap' }}>
              <button type="button" disabled={previewing || !url.trim()} onClick={previewMetadata} style={styles.secondary}>
                {previewing ? 'Checking metadata…' : 'Preview metadata'}
              </button>
              <button type="button" disabled={catalogueLoading || !url.trim()} onClick={browseCatalogue} style={styles.button}>
                {catalogueLoading ? 'Loading catalogue…' : 'Browse catalogue'}
              </button>
            </div>
          </div>
          {catalogue && (
            <div style={{ ...styles.panel, display: 'grid', gap: 12 }}>
              <div>
                <strong>{catalogue.pageTitle || 'Provider catalogue'}</strong>
                <p style={{ ...styles.muted, fontSize: 12, margin: '5px 0 0' }}>{catalogue.count} catalogue entries · metadata only</p>
              </div>
              {catalogue.items?.length ? catalogue.items.map((item) => (
                <article key={item.pageUrl} style={{ display: 'flex', gap: 12, alignItems: 'center', borderTop: '1px solid #292638', paddingTop: 10 }}>
                  {item.image && <img src={item.image} alt="" loading="lazy" referrerPolicy="no-referrer" style={{ width: 54, height: 72, objectFit: 'cover', borderRadius: 7 }} />}
                  <div style={{ minWidth: 0, flex: 1 }}><strong>{item.title}</strong><div style={{ ...styles.muted, fontSize: 11, overflowWrap: 'anywhere', marginTop: 4 }}>{item.pageUrl}</div></div>
                  <button type="button" style={styles.secondary} onClick={() => { const target = window.open(item.pageUrl, '_blank', 'noopener,noreferrer'); if (!target) setError('The browser blocked opening this provider page.'); }}>Open page ↗</button>
                </article>
              )) : <p style={styles.muted}>No catalogue entries were found on this page.</p>}
              <p style={{ ...styles.muted, fontSize: 11, margin: 0 }}>NightFlix lists public titles and page links only. It does not extract video streams or download links.</p>
            </div>
          )}
          {metadata && (
            <div style={{ display: 'flex', gap: 14, alignItems: 'flex-start', padding: 12, borderRadius: 12, background: '#0b0c14', border: '1px solid #39344a' }}>
              {metadata.image && <img src={metadata.image} alt="" loading="lazy" referrerPolicy="no-referrer" style={{ width: 84, height: 112, objectFit: 'cover', borderRadius: 8, flex: '0 0 auto' }} />}
              <div style={{ minWidth: 0 }}>
                <strong>{metadata.title || metadata.providerName}</strong>
                {metadata.description && <p style={{ ...styles.muted, fontSize: 13, margin: '6px 0 0' }}>{metadata.description}</p>}
                <div style={{ ...styles.muted, fontSize: 11, marginTop: 7 }}>Metadata only · no playback or download links are extracted.</div>
              </div>
            </div>
          )}
          <input value={title} onChange={(e) => setTitle(e.target.value)} maxLength={180} placeholder="Title (optional)" style={styles.input} />
          <textarea value={notes} onChange={(e) => setNotes(e.target.value)} maxLength={2000} rows={3} placeholder="Notes (optional)" style={{ ...styles.input, resize: 'vertical' }} />
          <div style={{ display: 'flex', justifyContent: 'flex-end' }}>
            <button type="submit" disabled={saving} style={{ ...styles.button, opacity: saving ? .65 : 1 }}>{saving ? 'Saving…' : 'Save link'}</button>
          </div>
        </div>
      </form>

      {error && <div role="alert" style={{ marginBottom: 18, padding: 13, borderRadius: 12, background: '#351c2a', color: '#ffbdc7' }}>{error}</div>}

      <div style={{ display: 'grid', gridTemplateColumns: 'minmax(0, 1fr) minmax(150px, 220px)', gap: 10, marginBottom: 14 }}>
        <input value={filter} onChange={(e) => setFilter(e.target.value)} placeholder="Search title, provider, URL or notes" style={styles.input} />
        <select value={providerFilter} onChange={(e) => setProviderFilter(e.target.value)} style={styles.input}>
          <option value="all">All providers</option>
          <option value="hianime">HiAnime</option>
          <option value="netnaija">NetNaija</option>
          <option value="external">External links</option>
        </select>
      </div>
      <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', marginBottom: 14 }}>
        <h2 style={{ margin: 0, fontSize: 14, letterSpacing: 1.4 }}>SAVED LINKS</h2>
        <span style={styles.muted}>{visibleLinks.length} / {links.length}</span>
      </div>

      {loading ? <p style={styles.muted}>Loading saved links…</p> : links.length === 0 ? (
        <div style={{ ...styles.panel, textAlign: 'center', padding: 34 }}>
          <div style={{ fontSize: 30, marginBottom: 10 }}>↗</div>
          <strong>No saved links yet</strong>
          <p style={{ ...styles.muted, marginBottom: 0 }}>Links you save will appear here and remain on this desktop.</p>
        </div>
      ) : visibleLinks.length === 0 ? (
        <div style={{ ...styles.panel, textAlign: 'center', padding: 28 }}><p style={styles.muted}>No links match this filter.</p></div>
      ) : (
        <div style={{ display: 'grid', gap: 12 }}>
          {visibleLinks.map((link) => (
            <article key={link.id} style={styles.panel}>
              <div style={{ display: 'flex', gap: 12, alignItems: 'flex-start', justifyContent: 'space-between', flexWrap: 'wrap' }}>
                <div style={{ minWidth: 0, flex: '1 1 420px' }}>
                  <div style={{ color: '#b8a6ff', fontSize: 11, fontWeight: 900, letterSpacing: 1.2, marginBottom: 7 }}>{link.providerName || 'External link'}</div>
                  {editing?.id === link.id ? (
                    <form onSubmit={update} style={{ display: 'grid', gap: 9 }}>
                      <input value={editing.title} maxLength={180} onChange={(e) => setEditing({ ...editing, title: e.target.value })} placeholder="Title" style={styles.input} />
                      <textarea value={editing.notes} maxLength={2000} rows={2} onChange={(e) => setEditing({ ...editing, notes: e.target.value })} placeholder="Notes" style={{ ...styles.input, resize: 'vertical' }} />
                      <div style={{ display: 'flex', gap: 8 }}>
                        <button type="submit" style={styles.button}>Save changes</button>
                        <button type="button" onClick={() => setEditing(null)} style={styles.secondary}>Cancel</button>
                      </div>
                    </form>
                  ) : (
                    <>
                      <h3 style={{ margin: '0 0 6px', fontSize: 16 }}>{link.title || link.providerName || 'Saved link'}</h3>
                      {link.notes && <p style={{ ...styles.muted, margin: '0 0 8px', fontSize: 13 }}>{link.notes}</p>}
                      <div style={{ ...styles.muted, fontSize: 12, overflowWrap: 'anywhere' }}>{link.url}</div>
                      <div style={{ ...styles.muted, fontSize: 11, marginTop: 8 }}>{(link.createdAt || '').split('T')[0]}</div>
                    </>
                  )}
                </div>
                {editing?.id !== link.id && (
                  <div style={{ display: 'flex', gap: 7, flexWrap: 'wrap' }}>
                    {link.providerHomepage && <button type="button" onClick={() => open({ ...link, url: link.providerHomepage })} style={styles.secondary}>Provider homepage ↗</button>}
                    <button type="button" onClick={() => open(link)} style={styles.button}>Open saved link ↗</button>
                    <button type="button" onClick={() => setEditing({ id: link.id, title: link.title || '', notes: link.notes || '' })} style={styles.secondary}>Edit</button>
                    <button type="button" onClick={() => remove(link)} style={styles.secondary}>Delete</button>
                  </div>
                )}
              </div>
            </article>
          ))}
        </div>
      )}
    </section>
  );
}
