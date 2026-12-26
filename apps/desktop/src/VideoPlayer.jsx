import React, { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import './player.css';

import { API_URL as BACKEND } from './api.js'; // live: follows the discovered port
import { recordProgress } from './library.js';
const HLS_SRC = 'https://cdn.jsdelivr.net/npm/hls.js@1.5.20/dist/hls.min.js';
const SPEEDS = [0.5, 0.75, 1, 1.25, 1.5, 2];
const HIDE_AFTER_MS = 2800;
const UP_NEXT_SECONDS = 10;

const store = {
  get(key) { try { return localStorage.getItem(key); } catch { return null; } },
  set(key, v) { try { localStorage.setItem(key, v); } catch { /* private mode */ } },
  del(key) { try { localStorage.removeItem(key); } catch { /* private mode */ } },
};

const fmtTime = (s) => {
  if (!Number.isFinite(s) || s < 0) s = 0;
  s = Math.floor(s);
  const h = Math.floor(s / 3600), m = Math.floor((s % 3600) / 60), sec = s % 60;
  return `${h ? `${h}:` : ''}${String(m).padStart(h ? 2 : 1, '0')}:${String(sec).padStart(2, '0')}`;
};

const I = {
  play: <path d="M7 4.5v15l13-7.5z" fill="currentColor" />,
  pause: <><rect x="6" y="4.5" width="4" height="15" rx="1" fill="currentColor" /><rect x="14" y="4.5" width="4" height="15" rx="1" fill="currentColor" /></>,
  back10: <><path d="M11 5 7 8l4 3" /><path d="M7.5 8H14a6 6 0 1 1-6 6" /><text x="14" y="17" fontSize="6.5" textAnchor="middle" fill="currentColor" stroke="none" fontWeight="700">10</text></>,
  fwd10: <><path d="m13 5 4 3-4 3" /><path d="M16.5 8H10a6 6 0 1 0 6 6" /><text x="10" y="17" fontSize="6.5" textAnchor="middle" fill="currentColor" stroke="none" fontWeight="700">10</text></>,
  vol: <><path d="M4 9h4l5-4v14l-5-4H4z" fill="currentColor" /><path d="M16.5 8.5a5 5 0 0 1 0 7M19 6a8.5 8.5 0 0 1 0 12" /></>,
  volLow: <><path d="M4 9h4l5-4v14l-5-4H4z" fill="currentColor" /><path d="M16.5 8.5a5 5 0 0 1 0 7" /></>,
  mute: <><path d="M4 9h4l5-4v14l-5-4H4z" fill="currentColor" /><path d="m17 9 5 6M22 9l-5 6" /></>,
  full: <path d="M4 9V4h5M20 9V4h-5M4 15v5h5M20 15v5h-5" />,
  exitFull: <path d="M9 4v5H4M15 4v5h5M9 20v-5H4M15 20v-5h5" />,
  pip: <><rect x="3" y="5" width="18" height="14" rx="2" /><rect x="12" y="11" width="7" height="6" rx="1" fill="currentColor" /></>,
  next: <><path d="M5 5v14l10-7z" fill="currentColor" /><rect x="16" y="5" width="3" height="14" rx="1" fill="currentColor" /></>,
  back: <path d="M15 5 8 12l7 7" />,
  gear: <><circle cx="12" cy="12" r="3" /><path d="M19.4 15a1.6 1.6 0 0 0 .3 1.8l.1.1a2 2 0 1 1-2.8 2.8l-.1-.1a1.6 1.6 0 0 0-1.8-.3 1.6 1.6 0 0 0-1 1.5V21a2 2 0 0 1-4 0v-.1a1.6 1.6 0 0 0-1-1.5 1.6 1.6 0 0 0-1.8.3l-.1.1a2 2 0 1 1-2.8-2.8l.1-.1a1.6 1.6 0 0 0 .3-1.8 1.6 1.6 0 0 0-1.5-1H3a2 2 0 0 1 0-4h.1a1.6 1.6 0 0 0 1.5-1 1.6 1.6 0 0 0-.3-1.8l-.1-.1a2 2 0 1 1 2.8-2.8l.1.1a1.6 1.6 0 0 0 1.8.3H9a1.6 1.6 0 0 0 1-1.5V3a2 2 0 0 1 4 0v.1a1.6 1.6 0 0 0 1 1.5 1.6 1.6 0 0 0 1.8-.3l.1-.1a2 2 0 1 1 2.8 2.8l-.1.1a1.6 1.6 0 0 0-.3 1.8V9a1.6 1.6 0 0 0 1.5 1H21a2 2 0 0 1 0 4h-.1a1.6 1.6 0 0 0-1.5 1z" /></>,
  ext: <><path d="M14 4h6v6" /><path d="M10 14 20 4" /><path d="M20 14v5a1 1 0 0 1-1 1H5a1 1 0 0 1-1-1V5a1 1 0 0 1 1-1h5" /></>,
};
const Icon = ({ d, size = 22 }) => (
  <svg width={size} height={size} viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2"
       strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">{d}</svg>
);

// OpenSubtitles uses ISO 639-2 codes
const LANGS = {
  eng: 'English', spa: 'Spanish', spn: 'Spanish (LatAm)', fre: 'French', fra: 'French', ger: 'German', deu: 'German',
  ita: 'Italian', por: 'Portuguese', pob: 'Portuguese (BR)', ara: 'Arabic', hin: 'Hindi', rus: 'Russian',
  jpn: 'Japanese', kor: 'Korean', chi: 'Chinese', zho: 'Chinese', zht: 'Chinese (Trad.)', tur: 'Turkish',
  dut: 'Dutch', nld: 'Dutch', pol: 'Polish', swe: 'Swedish', nor: 'Norwegian', dan: 'Danish', fin: 'Finnish',
  gre: 'Greek', ell: 'Greek', heb: 'Hebrew', hun: 'Hungarian', cze: 'Czech', ces: 'Czech', rum: 'Romanian',
  ron: 'Romanian', bul: 'Bulgarian', hrv: 'Croatian', srp: 'Serbian', ukr: 'Ukrainian', vie: 'Vietnamese',
  tha: 'Thai', ind: 'Indonesian', may: 'Malay', msa: 'Malay', per: 'Persian', fas: 'Persian', ben: 'Bengali',
  tam: 'Tamil', tel: 'Telugu', urd: 'Urdu', slv: 'Slovenian', slo: 'Slovak', est: 'Estonian', lav: 'Latvian',
  lit: 'Lithuanian', cat: 'Catalan', baq: 'Basque', glg: 'Galician', ice: 'Icelandic', alb: 'Albanian',
  mac: 'Macedonian', bos: 'Bosnian', tgl: 'Tagalog', swa: 'Swahili', hau: 'Hausa', yor: 'Yoruba', ibo: 'Igbo',
};
const langName = (code) => (code ? LANGS[code] || code.toUpperCase() : 'Subtitles');

// SRT -> WebVTT, shifting every cue by -shift seconds (for streams that start mid-file)
const srtToVtt = (srt, shift = 0) => {
  const toSec = (t) => {
    const [h, m, s] = t.replace(',', '.').split(':');
    return (+h) * 3600 + (+m) * 60 + parseFloat(s);
  };
  const fmt = (sec) => {
    const v = Math.max(0, sec);
    const h = Math.floor(v / 3600), m = Math.floor((v % 3600) / 60), s = (v % 60).toFixed(3).padStart(6, '0');
    return `${String(h).padStart(2, '0')}:${String(m).padStart(2, '0')}:${s}`;
  };
  const body = srt.replace(/^﻿/, '').replace(/\r/g, '').replace(
    /(\d{1,2}:\d{2}:\d{2}[,.]\d{1,3})\s*-->\s*(\d{1,2}:\d{2}:\d{2}[,.]\d{1,3})/g,
    (_, a, b) => `${fmt(toSec(a) - shift)} --> ${fmt(toSec(b) - shift)}`);
  return `WEBVTT\n\n${body}`;
};

export const VideoPlayer = ({ url: initialUrl, streamCandidate, streamCandidates = [], streamRequest, title, fileName, poster, onClose, movie, season, episode, episodeTitle, onNext, nextLabel }) => {
  const [url, setUrl] = useState(initialUrl || '');
  const [discoveredCandidates, setDiscoveredCandidates] = useState([]);
  useEffect(() => { setUrl(initialUrl || ''); }, [initialUrl]);
  const candidateQueue = useMemo(() => {
    const supplied = Array.isArray(streamCandidates) && streamCandidates.length
      ? streamCandidates
      : (streamCandidate ? [streamCandidate] : []);
    const list = [...supplied, ...discoveredCandidates];
    const seen = new Set();
    return list.filter(c => {
      const target = c?.url || c?.magnet || '';
      if (!/^magnet:/i.test(target) || seen.has(target)) return false;
      seen.add(target);
      return true;
    });
  }, [streamCandidate, streamCandidates, discoveredCandidates]);
  const imdbId = movie?.imdb_id || (movie?.id && String(movie.id).startsWith('tt') ? movie.id : null);
  const isSeries = movie?.type === 'series' || Boolean(season && episode);
  const sNum = parseInt(season, 10) || 1;
  const epNum = parseInt(episode, 10) || 1;

  // Third-party embed servers, kept as a fallback when we have no direct file
  const servers = useMemo(() => [
    { id: 'vidsrc', name: 'Server 1', url: imdbId ? (isSeries ? `https://vidsrc.cc/v2/embed/tv/${imdbId}/${sNum}/${epNum}` : `https://vidsrc.cc/v2/embed/movie/${imdbId}`) : null },
    { id: 'multiembed', name: 'Server 2', url: imdbId ? (isSeries ? `https://multiembed.mov/?video_id=${imdbId}&s=${sNum}&e=${epNum}` : `https://multiembed.mov/?video_id=${imdbId}`) : null },
    { id: 'autoembed', name: 'Server 3', url: imdbId ? (isSeries ? `https://autoembed.co/tv/imdb/${imdbId}/${sNum}/${epNum}` : `https://autoembed.co/movie/imdb/${imdbId}`) : null },
    { id: '2embed', name: 'Server 4', url: imdbId ? (isSeries ? `https://www.2embed.cc/embedtv/${imdbId}&s=${sNum}&e=${epNum}` : `https://www.2embed.cc/embed/${imdbId}`) : null },
  ].filter(s => s.url), [imdbId, isSeries, sNum, epNum]);

  // Our own backend stream (torrent engine or downloaded file) plays natively whatever the extension
  const isLocalStream = Boolean(url && (url.includes('/api/stream_file/') || /127\.0\.0\.1:8002\/stream\//.test(url)));
  const isHls = Boolean(url && url.includes('.m3u8'));
  const hasStreamRequest = Boolean(streamRequest?.imdbId || streamRequest?.title);
  const canNative = Boolean(candidateQueue.length || hasStreamRequest || (url && (isLocalStream || isHls || /\.(mp4|webm|m4v)(\?|$)/i.test(url))));
  const [mode, setMode] = useState(canNative ? 'native' : 'embed');

  // Inside the Android app: hand the video to the native player (libmpv), which
  // plays every codec including Dolby/DTS audio, then close this web player.
  const handedOff = useRef(false);
  const inAppHandoff = typeof window !== 'undefined' && Boolean(window.flutter_inappwebview) && canNative && Boolean(url);
  useEffect(() => {
    const bridge = typeof window !== 'undefined' && window.flutter_inappwebview;
    if (!bridge || !canNative || !url || handedOff.current) return;
    handedOff.current = true;
    // The native player doesn't report progress back; list it in Continue Watching now
    recordProgress(movie, season, episode, 0, 0);
    const subtitle = isSeries ? `S${sNum} · E${epNum}${episodeTitle ? ` · ${episodeTitle}` : ''}` : null;
    Promise.resolve(bridge.callHandler('playNative', { url, title, subtitle }))
      .then(ok => { if (ok) onClose?.(); })
      .catch(() => {});
  }, [canNative, url, title, isSeries, sNum, epNum, episodeTitle, onClose]);
  const [serverId, setServerId] = useState(servers[0]?.id || null);
  const activeServer = servers.find(s => s.id === serverId) || servers[0];

  const rootRef = useRef(null);
  const videoRef = useRef(null);
  const hlsRef = useRef(null);
  const hideTimer = useRef(null);
  const flashTimer = useRef(null);
  const lastSaved = useRef(0);

  const [playing, setPlaying] = useState(false);
  const [time, setTime] = useState(0);
  const [duration, setDuration] = useState(0);
  const [buffered, setBuffered] = useState([]);
  const [waiting, setWaiting] = useState(true);
  const [volume, setVolume] = useState(() => {
    const v = parseFloat(store.get('nf:vol'));
    return Number.isFinite(v) ? Math.min(1, Math.max(0, v)) : 1;
  });
  const [muted, setMuted] = useState(false);
  const [rate, setRate] = useState(1);
  const [fullscreen, setFullscreen] = useState(false);
  const [controlsOn, setControlsOn] = useState(true);
  const [menu, setMenu] = useState(null); // 'quality' | 'speed' | 'source' | 'subs' | null
  const [qualities, setQualities] = useState([]);
  const [selectedQuality, setSelectedQuality] = useState(-1);
  // Subtitles from OpenSubtitles (Stremio's free addon): list, chosen language, track
  const [subs, setSubs] = useState([]);
  const [subLang, setSubLang] = useState(() => store.get('nf:sublang') || null);
  const [subText, setSubText] = useState(null);
  const [subSrc, setSubSrc] = useState(null);
  const [hover, setHover] = useState(null); // { pct, t } over the seek bar
  const [scrub, setScrub] = useState(null); // seconds while dragging
  const [flash, setFlash] = useState(null);
  const [error, setError] = useState(null);
  const [notice, setNotice] = useState('');

  // If the details page has not supplied a cached source list yet, resolve it
  // from the same desktop backend while this player is already visible.
  useEffect(() => {
    if (initialUrl || candidateQueue.length || !streamRequest) return undefined;
    const id = String(streamRequest.imdbId || imdbId || '');
    const kind = String(streamRequest.mediaType || movie?.type || 'movie');
    const s = Number(streamRequest.season || season || 1);
    const ep = Number(streamRequest.episode || episode || 1);
    const queryTitle = String(streamRequest.title || title || '');
    const path = id.startsWith('tt')
      ? (kind === 'series' && streamRequest.episode != null
          ? `/episodeSources?imdb_id=${encodeURIComponent(id)}&season=${s}&episode=${ep}`
          : `/searchMovie?imdb_id=${encodeURIComponent(id)}&type=${encodeURIComponent(kind === 'series' ? 'series' : 'movie')}`)
      : `/searchAnime?query=${encodeURIComponent(kind === 'anime' && streamRequest.episode != null ? `${queryTitle} S${String(s).padStart(2, '0')}E${String(ep).padStart(2, '0')}` : queryTitle)}`;
    const controller = new AbortController();
    setError(null);
    setWaiting(true);
    fetch(`${BACKEND}${path}`, { signal: controller.signal })
      .then(response => response.ok ? response.json() : Promise.reject(new Error(`HTTP ${response.status}`)))
      .then(data => {
        const torrents = Array.isArray(data.torrents) ? data.torrents : [];
        const ranked = torrents
          .filter(item => String(item.magnet || item.url || '').startsWith('magnet:'))
          .map(item => {
            const name = `${item.name || ''} ${item.title || ''}`;
            const seeds = Number(item.seeds) || 0;
            const sizeMatch = String(item.size || '').match(/([0-9.]+)\\s*(GB|MB)/i);
            const sizeGb = sizeMatch ? Number(sizeMatch[1]) / (sizeMatch[2].toUpperCase() === 'MB' ? 1024 : 1) : null;
            let score = Math.log10(seeds + 1) * 10;
            if (/2160p|4k|dolby.?vision|\\bhdr\\b/i.test(name)) score -= 30;
            if (/1080p/i.test(name)) score += 6;
            else if (/720p/i.test(name)) score += 4;
            if (/aac/i.test(name)) score += 5;
            if (/ddp|e-?ac-?3|dts|truehd|atmos/i.test(name)) score -= 25;
            if (sizeGb != null) score -= Math.max(0, sizeGb - (kind === 'series' ? 0.8 : 2.5)) * 10;
            return { item, score };
          })
          .filter(entry => entry.score > -100)
          .sort((a, b) => b.score - a.score)
          .map(entry => entry.item);
        if (ranked.length) setDiscoveredCandidates(ranked);
        else {
          setError('No playable sources were found for this title right now.');
          setWaiting(false);
        }
      })
      .catch(error => {
        if (error.name !== 'AbortError') {
          setError('Could not find sources. Check your connection and retry.');
          setWaiting(false);
        }
      });
    return () => controller.abort();
  }, [initialUrl, candidateQueue.length, streamRequest, imdbId, movie?.type, season, episode, title]);

  // Android-style instant Watch: this player is already open while the desktop
  // WebTorrent engine resolves metadata and fetches the first playback range.
  // The engine continues its 24 MB read-ahead/cache in parallel with playback.
  useEffect(() => {
    if (initialUrl || candidateQueue.length === 0) return undefined;
    let cancelled = false;
    let timer = null;
    let candidateIndex = 0;
    setError(null);
    setWaiting(true);

    const tryCandidate = (index) => {
      if (cancelled) return;
      if (index >= candidateQueue.length) {
        setError('No source could start playback. Try another source or retry.');
        setWaiting(false);
        return;
      }
      candidateIndex = index;
      const candidate = candidateQueue[index];
      const magnet = candidate.url || candidate.magnet;
      const name = candidate.name || candidate.title || fileName || title || 'video';
      const query = new URLSearchParams({ magnet, name, action: 'watch' });
      if (candidate.fileIdx != null) query.set('fileIdx', String(candidate.fileIdx));
      const deadline = Date.now() + 65000;
      let failures = 0;

      const poll = async () => {
        if (cancelled || candidateIndex !== index) return;
        try {
          const response = await fetch(`${BACKEND}/prepare_stream?${query.toString()}`);
          if (!response.ok) throw new Error(`HTTP ${response.status}`);
          const data = await response.json();
          if (cancelled || candidateIndex !== index) return;
          failures = 0;
          if (data.status === 'ready' && data.streamUrl) {
            setError(null);
            setUrl(data.streamUrl);
            return;
          }
          if (data.status === 'error') {
            tryCandidate(index + 1);
            return;
          }
        } catch (_) {
          failures++;
        }
        if (Date.now() >= deadline || failures >= 8) {
          tryCandidate(index + 1);
          return;
        }
        timer = setTimeout(poll, 650);
      };
      poll();
    };

    tryCandidate(0);
    return () => {
      cancelled = true;
      if (timer) clearTimeout(timer);
    };
  }, [initialUrl, candidateQueue, fileName, title]);


  const [upNext, setUpNext] = useState(null); // seconds left
  const [launching, setLaunching] = useState(false);

  // Resume where the viewer left off (per file)
  const resumeKey = `nf:pos:${fileName || url || title}`;
  const resumeRef = useRef(null);
  const [resumedFrom, setResumedFrom] = useState(null);

  // Audio fix: Dolby/DTS audio is silent in Chromium, so such files play through the
  // backend's ffmpeg remux (video copied, audio -> AAC). That stream can't seek natively,
  // so we track an offset and restart it from the new time.
  const [fix, setFix] = useState(null); // { duration, offset }
  const [probing, setProbing] = useState(isLocalStream);
  const [silent, setSilent] = useState(false);
  const offset = fix ? fix.offset : 0;
  const totalDuration = fix ? fix.duration : duration;
  const position = offset + time;

  // Informational messages clear themselves; the no-sound warning stays until dismissed
  useEffect(() => {
    if (resumedFrom == null) return undefined;
    const id = setTimeout(() => setResumedFrom(null), 8000);
    return () => clearTimeout(id);
  }, [resumedFrom]);
  useEffect(() => {
    if (!notice) return undefined;
    const id = setTimeout(() => setNotice(''), 8000);
    return () => clearTimeout(id);
  }, [notice]);

  useEffect(() => {
    const saved = parseFloat(store.get(resumeKey));
    resumeRef.current = Number.isFinite(saved) && saved > 30 ? saved : null;
  }, [resumeKey]);

  // Subtitle list for this movie/episode (one per language, English first)
  useEffect(() => {
    setSubs([]);
    if (mode !== 'native' || !imdbId) return undefined;
    const ctrl = new AbortController();
    const path = isSeries ? `series/${imdbId}:${sNum}:${epNum}` : `movie/${imdbId}`;
    fetch(`https://opensubtitles-v3.strem.io/subtitles/${path}.json`, { signal: ctrl.signal })
      .then(r => r.json())
      .then(d => {
        const byLang = new Map();
        for (const s of d.subtitles || []) if (s.url && !byLang.has(s.lang)) byLang.set(s.lang, s);
        const list = [...byLang.values()].sort((a, b) => (a.lang === 'eng' ? -1 : b.lang === 'eng' ? 1 : langName(a.lang).localeCompare(langName(b.lang))));
        setSubs(list);
      })
      .catch(() => {});
    return () => ctrl.abort();
  }, [mode, imdbId, isSeries, sNum, epNum]);

  // Load the chosen language's file
  useEffect(() => {
    setSubText(null);
    const pick = subs.find(s => s.lang === subLang);
    if (!pick) return undefined;
    const ctrl = new AbortController();
    fetch(pick.url, { signal: ctrl.signal }).then(r => r.text()).then(setSubText).catch(() => {});
    return () => ctrl.abort();
  }, [subs, subLang]);

  // SRT -> WebVTT track. When audio is being fixed, the stream starts at `offset`,
  // so cue times shift by the same amount.
  useEffect(() => {
    if (!subText) { setSubSrc(null); return undefined; }
    const href = URL.createObjectURL(new Blob([srtToVtt(subText, offset)], { type: 'text/vtt' }));
    setSubSrc(href);
    return () => URL.revokeObjectURL(href);
  }, [subText, offset]);

  const chooseSubs = (lang) => {
    setSubLang(lang);
    if (lang) store.set('nf:sublang', lang); else store.del('nf:sublang');
    setMenu(null);
  };

  // Opening a title puts it in Continue Watching (embed servers report no progress)
  useEffect(() => {
    const saved = parseFloat(store.get(resumeKey));
    recordProgress(movie, season, episode, Number.isFinite(saved) ? saved : 0, 0);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [movie?.id, season, episode]);

  useEffect(() => {
    setFix(null);
    if (!isLocalStream) { setProbing(false); return undefined; }
    let cancelled = false;
    setProbing(true);
    // Never hold playback hostage to the codec check
    fetch(`${BACKEND}/probe?src=${encodeURIComponent(url)}`, { signal: AbortSignal.timeout?.(8000) })
      .then(r => (r.ok ? r.json() : null))
      .then(p => {
        if (cancelled || !p?.needsAudioFix) return;
        const start = resumeRef.current || 0;
        resumeRef.current = null;
        if (start) setResumedFrom(start);
        setFix({ duration: p.duration || 0, offset: start });
        setNotice(`Converting ${String(p.audio).toUpperCase()} audio so it plays in the app`);
      })
      .catch(() => {})
      .finally(() => { if (!cancelled) setProbing(false); });
    return () => { cancelled = true; };
  }, [url, isLocalStream]);

  const playUrl = fix ? `${BACKEND}/transcode?src=${encodeURIComponent(url)}&start=${fix.offset.toFixed(1)}` : url;

  // Attach the source
  useEffect(() => {
    const v = videoRef.current;
    if (mode !== 'native' || !v || !url) return undefined;
    setError(null);
    setWaiting(true);
    setTime(0);
    if (isHls && !fix) {
      const attach = () => {
        if (window.Hls?.isSupported()) {
          hlsRef.current?.destroy();
          const hls = new window.Hls({ enableWorker: true });
          hls.on(window.Hls.Events.MANIFEST_PARSED, () => {
            const levels = (hls.levels || []).map((level, index) => ({
              index, height: level.height || 0, bitrate: level.bitrate || 0,
            })).sort((a, b) => b.height - a.height || b.bitrate - a.bitrate);
            setQualities(levels);
            setSelectedQuality(-1);
          });
          hls.loadSource(url);
          hls.attachMedia(v);
          hlsRef.current = hls;
        } else if (v.canPlayType('application/vnd.apple.mpegurl')) {
          v.src = url;
        }
      };
      if (window.Hls) attach();
      else {
        const s = document.createElement('script');
        s.src = HLS_SRC;
        s.onload = attach;
        s.onerror = () => setError('This stream format needs a component that failed to load.');
        document.head.appendChild(s);
      }
    } else {
      v.src = playUrl;
      v.play().catch(() => {});
    }
    return () => {
      hlsRef.current?.destroy();
      hlsRef.current = null;
      setQualities([]);
      setSelectedQuality(-1);
    };
  }, [mode, url, playUrl, isHls, fix]);

  // Volume / speed follow state
  useEffect(() => {
    const v = videoRef.current;
    if (!v) return;
    v.volume = volume;
    v.muted = muted;
    store.set('nf:vol', String(volume));
  }, [volume, muted, mode]);
  useEffect(() => { if (videoRef.current) videoRef.current.playbackRate = rate; }, [rate, playUrl]);

  // No audio being decoded from a local file: say so instead of leaving silence
  useEffect(() => {
    setSilent(false);
    if (!isLocalStream || fix || mode !== 'native') return undefined;
    const id = setInterval(() => {
      const v = videoRef.current;
      if (!v || v.paused || v.readyState < 3 || v.currentTime < 4) return;
      if (typeof v.webkitAudioDecodedByteCount === 'number' && v.webkitAudioDecodedByteCount === 0 && !v.muted) setSilent(true);
      clearInterval(id);
    }, 1000);
    return () => clearInterval(id);
  }, [url, isLocalStream, fix, mode]);

  // Fullscreen tracking
  useEffect(() => {
    const onFs = () => setFullscreen(Boolean(document.fullscreenElement));
    document.addEventListener('fullscreenchange', onFs);
    return () => document.removeEventListener('fullscreenchange', onFs);
  }, []);

  // Page title + no background scroll while watching
  useEffect(() => {
    const prevTitle = document.title;
    document.title = `NightFlix — Watching ${title || 'Stream'}${isSeries ? ` (S${sNum}:E${epNum})` : ''}`;
    const prevOverflow = document.body.style.overflow;
    document.body.style.overflow = 'hidden';
    return () => {
      document.title = prevTitle;
      document.body.style.overflow = prevOverflow;
    };
  }, [title, isSeries, sNum, epNum]);

  const showFlash = (kind) => {
    setFlash(kind);
    clearTimeout(flashTimer.current);
    flashTimer.current = setTimeout(() => setFlash(null), 550);
  };

  const pokeControls = useCallback(() => {
    setControlsOn(true);
    clearTimeout(hideTimer.current);
    hideTimer.current = setTimeout(() => {
      const v = videoRef.current;
      if (v && !v.paused) { setControlsOn(false); setMenu(null); }
    }, HIDE_AFTER_MS);
  }, []);
  useEffect(() => () => { clearTimeout(hideTimer.current); clearTimeout(flashTimer.current); }, []);

  const togglePlay = useCallback(() => {
    const v = videoRef.current;
    if (!v || mode !== 'native') return;
    if (v.paused) { v.play().catch(() => {}); showFlash('play'); }
    else { v.pause(); showFlash('pause'); }
    pokeControls();
  }, [mode, pokeControls]);

  const seekTo = useCallback((t) => {
    const v = videoRef.current;
    if (!v) return;
    const max = totalDuration || v.duration || 0;
    const target = Math.max(0, Math.min(max ? max - 0.5 : t, t));
    if (fix) {
      setFix(f => ({ ...f, offset: target }));
      setTime(0);
    } else {
      v.currentTime = target;
    }
  }, [fix, totalDuration]);

  const skip = useCallback((delta) => {
    seekTo(position + delta);
    showFlash(delta > 0 ? 'fwd' : 'back');
    pokeControls();
  }, [seekTo, position, pokeControls]);

  const toggleFullscreen = useCallback(() => {
    if (document.fullscreenElement) document.exitFullscreen().catch(() => {});
    else rootRef.current?.requestFullscreen?.().catch(() => {});
  }, []);

  const togglePip = async () => {
    const v = videoRef.current;
    try {
      if (document.pictureInPictureElement) await document.exitPictureInPicture();
      else if (v && document.pictureInPictureEnabled) await v.requestPictureInPicture();
    } catch { /* not allowed for this source */ }
  };

  const launchSystemPlayer = async () => {
    setLaunching(true);
    setNotice('Opening in your system player…');
    try {
      const res = await fetch(`${BACKEND}/open_player`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ name: fileName || title || '' }),
      }).then(r => r.json());
      if (res.status === 'success') {
        videoRef.current?.pause();
        setNotice('Opened in your system player. Check the taskbar.');
      } else {
        setNotice(res.message || 'This video is not on disk yet, so it can only play here.');
      }
    } catch {
      setNotice('Could not reach the NightFlix backend.');
    }
    setLaunching(false);
  };

  const fixAudio = async () => {
    setSilent(false);
    try {
      const p = await fetch(`${BACKEND}/probe?src=${encodeURIComponent(url)}`).then(r => r.json());
      if (p.available === false) {
        setNotice('The audio fix needs ffmpeg (pip install imageio-ffmpeg). Use VLC for now.');
        return;
      }
      setFix({ duration: p.duration || totalDuration || 0, offset: position });
    } catch {
      setNotice('Could not reach the backend for the audio fix.');
    }
  };

  const goNext = useCallback(() => {
    setUpNext(null);
    store.del(resumeKey);
    onNext?.();
  }, [onNext, resumeKey]);

  // Up-next countdown after the episode ends
  useEffect(() => {
    if (upNext == null) return undefined;
    if (upNext <= 0) { goNext(); return undefined; }
    const id = setTimeout(() => setUpNext(n => (n == null ? n : n - 1)), 1000);
    return () => clearTimeout(id);
  }, [upNext, goNext]);

  // Keyboard shortcuts
  useEffect(() => {
    const onKey = (e) => {
      if (e.target instanceof HTMLElement && /^(INPUT|SELECT|TEXTAREA)$/.test(e.target.tagName) && e.target.type !== 'range') return;
      if (e.ctrlKey || e.metaKey || e.altKey) return;
      const k = e.key;
      if (k === 'Escape') {
        if (menu) { setMenu(null); return; }
        if (!document.fullscreenElement) onClose?.();
        return;
      }
      if (mode !== 'native') return;
      const v = videoRef.current;
      const handled = () => { e.preventDefault(); pokeControls(); };
      if (k === ' ' || k === 'k' || k === 'K') { togglePlay(); handled(); }
      else if (k === 'ArrowRight' || k === 'l' || k === 'L') { skip(k === 'ArrowRight' ? 10 : 30); handled(); }
      else if (k === 'ArrowLeft' || k === 'j' || k === 'J') { skip(k === 'ArrowLeft' ? -10 : -30); handled(); }
      else if (k === 'ArrowUp') { setMuted(false); setVolume(x => Math.min(1, +(x + 0.1).toFixed(2))); handled(); }
      else if (k === 'ArrowDown') { setVolume(x => Math.max(0, +(x - 0.1).toFixed(2))); handled(); }
      else if (k === 'm' || k === 'M') { setMuted(x => !x); handled(); }
      else if (k === 'f' || k === 'F') { toggleFullscreen(); handled(); }
      else if ((k === 'n' || k === 'N') && onNext) { goNext(); handled(); }
      else if (/^[0-9]$/.test(k) && totalDuration) { seekTo((totalDuration * Number(k)) / 10); handled(); }
      else if (k === '>' && v) { setRate(r => SPEEDS[Math.min(SPEEDS.length - 1, SPEEDS.indexOf(r) + 1)] || r); handled(); }
      else if (k === '<' && v) { setRate(r => SPEEDS[Math.max(0, SPEEDS.indexOf(r) - 1)] || r); handled(); }
    };
    window.addEventListener('keydown', onKey);
    return () => window.removeEventListener('keydown', onKey);
  }, [mode, menu, togglePlay, skip, toggleFullscreen, seekTo, totalDuration, onClose, onNext, goNext, pokeControls]);

  // ── Video element events ──
  const onLoadedMetadata = (e) => {
    const v = e.currentTarget;
    setDuration(v.duration);
    if (!fix && resumeRef.current && Number.isFinite(v.duration) && resumeRef.current < v.duration - 60) {
      v.currentTime = resumeRef.current;
      setResumedFrom(resumeRef.current);
    }
    resumeRef.current = null;
  };
  const onTimeUpdate = (e) => {
    const v = e.currentTarget;
    setTime(v.currentTime);
    const abs = offset + v.currentTime;
    if (Math.abs(abs - lastSaved.current) > 5) {
      lastSaved.current = abs;
      if (totalDuration && abs > totalDuration - 90) store.del(resumeKey);
      else if (abs > 30) store.set(resumeKey, String(Math.floor(abs)));
      if (abs > 30) recordProgress(movie, season, episode, Math.floor(abs), totalDuration || 0);
    }
  };
  const onProgress = (e) => {
    const v = e.currentTarget;
    const d = v.duration;
    if (fix || !Number.isFinite(d) || d <= 0) return;
    const ranges = [];
    for (let i = 0; i < v.buffered.length; i++) ranges.push([v.buffered.start(i) / d, v.buffered.end(i) / d]);
    setBuffered(ranges);
  };
  const onEnded = () => {
    setPlaying(false);
    store.del(resumeKey);
    if (onNext) setUpNext(UP_NEXT_SECONDS);
  };
  const onVideoError = () => {
    if (isLocalStream || fix) setError('This file could not be played in the app. Its format may not be supported by the browser.');
    else if (servers.length) { setMode('embed'); setNotice('Direct stream failed, switched to an online server.'); }
    else setError('This stream could not be loaded.');
  };

  // ── Seek bar ──
  const barRef = useRef(null);
  const pctFromEvent = (e) => {
    const r = barRef.current.getBoundingClientRect();
    const x = (e.touches ? e.touches[0].clientX : e.clientX) - r.left;
    return Math.max(0, Math.min(1, x / r.width));
  };
  const onBarMove = (e) => {
    if (!totalDuration) return;
    const pct = pctFromEvent(e);
    setHover({ pct, t: pct * totalDuration });
    if (scrub != null) setScrub(pct * totalDuration);
  };
  const onBarDown = (e) => {
    if (!totalDuration) return;
    e.currentTarget.setPointerCapture?.(e.pointerId);
    setScrub(pctFromEvent(e) * totalDuration);
  };
  const onBarUp = (e) => {
    if (scrub == null) return;
    const t = pctFromEvent(e) * totalDuration;
    setScrub(null);
    seekTo(t);
    pokeControls();
  };

  const shownPos = scrub ?? position;
  const playedPct = totalDuration ? Math.min(100, (shownPos / totalDuration) * 100) : 0;
  const volIcon = muted || volume === 0 ? I.mute : volume < 0.5 ? I.volLow : I.vol;
  const heading = isSeries ? `S${sNum} · E${epNum}${episodeTitle ? ` · ${episodeTitle}` : ''}` : null;
  const hideUi = mode === 'native' && !controlsOn && playing && !menu && upNext == null;

  if (inAppHandoff) {
    // The Android app's native player takes over; don't start a second stream here
    return <div className="nfp" role="status" aria-label="Opening player"><div className="nfp__spinner" /></div>;
  }

  return (
    <div
      ref={rootRef}
      className={`nfp ${hideUi ? 'nfp--idle' : ''} ${mode === 'embed' ? 'nfp--embed' : ''}`}
      onMouseMove={pokeControls}
      onTouchStart={pokeControls}
      role="dialog"
      aria-label={`Playing ${title || 'video'}`}
    >
      {mode === 'native' ? (
        <video
          ref={videoRef}
          className="nfp__video"
          poster={poster}
          playsInline
          autoPlay
          onClick={togglePlay}
          onDoubleClick={toggleFullscreen}
          onPlay={() => { setPlaying(true); pokeControls(); }}
          onPause={() => { setPlaying(false); setControlsOn(true); }}
          onWaiting={() => setWaiting(true)}
          onPlaying={() => setWaiting(false)}
          onCanPlay={() => setWaiting(false)}
          onLoadedMetadata={onLoadedMetadata}
          onTimeUpdate={onTimeUpdate}
          onProgress={onProgress}
          onEnded={onEnded}
          onError={onVideoError}
        >
          {subSrc && <track key={subSrc} kind="subtitles" src={subSrc} srcLang={subLang || 'en'} label={langName(subLang)} default />}
        </video>
      ) : (
        <iframe
          className="nfp__embed"
          src={activeServer?.url}
          title={title}
          allowFullScreen
          allow="autoplay; encrypted-media; fullscreen; picture-in-picture"
          referrerPolicy="origin"
        />
      )}

      {/* Top bar */}
      <div className="nfp__top">
        <button className="nfp__icon-btn" onClick={onClose} aria-label="Close player" title="Back (Esc)">
          <Icon d={I.back} size={26} />
        </button>
        <div className="nfp__heading">
          <span className="nfp__title">{title}</span>
          {heading && <span className="nfp__sub">{heading}</span>}
        </div>
        <div className="nfp__top-actions">
          <div className="nfp__menu-wrap">
            <button className="nfp__chip" onClick={() => setMenu(m => (m === 'source' ? null : 'source'))} aria-expanded={menu === 'source'}>
              {mode === 'native' ? (fix ? 'NightFlix · audio fix' : 'NightFlix stream') : activeServer?.name}
              <svg width="12" height="12" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2.5" aria-hidden="true"><path d="m6 9 6 6 6-6" /></svg>
            </button>
            {menu === 'source' && (
              <div className="nfp__menu nfp__menu--down" role="menu">
                {canNative && (
                  <button role="menuitem" className={mode === 'native' ? 'is-on' : ''} onClick={() => { setMode('native'); setMenu(null); }}>
                    NightFlix stream <small>direct, best quality</small>
                  </button>
                )}
                {servers.map(s => (
                  <button key={s.id} role="menuitem" className={mode === 'embed' && s.id === activeServer?.id ? 'is-on' : ''}
                          onClick={() => { setServerId(s.id); setMode('embed'); setMenu(null); }}>
                    {s.name} <small>online server</small>
                  </button>
                ))}
                <button role="menuitem" onClick={() => { setMenu(null); launchSystemPlayer(); }} disabled={launching}>
                  VLC / system player <small>if it has no sound or won't play</small>
                </button>
              </div>
            )}
          </div>
        </div>
      </div>

      {mode === 'native' && (
        <>
          {/* Centre: buffering spinner / play-pause flash */}
          {waiting && !error && <div className="nfp__spinner" aria-label="Buffering" />}
          {flash && (
            <div className={`nfp__flash nfp__flash--${flash}`} aria-hidden="true">
              <Icon d={flash === 'play' ? I.play : flash === 'pause' ? I.pause : flash === 'fwd' ? I.fwd10 : I.back10} size={44} />
            </div>
          )}
          {!playing && !waiting && !error && upNext == null && (
            <button className="nfp__big-play" onClick={togglePlay} aria-label="Play">
              <Icon d={I.play} size={44} />
            </button>
          )}

          <div className="nfp__toasts" aria-live="polite">
          {resumedFrom != null && (
            <div className="nfp__toast">
              Resumed at {fmtTime(resumedFrom)}
              <button onClick={() => { setResumedFrom(null); store.del(resumeKey); seekTo(0); }}>Start over</button>
              <button onClick={() => setResumedFrom(null)} aria-label="Dismiss">✕</button>
            </div>
          )}
          {silent && (
            <div className="nfp__toast nfp__toast--warn">
              No sound? This file uses Dolby/DTS audio the app can't decode directly.
              <button onClick={fixAudio}>Fix audio</button>
              <button onClick={launchSystemPlayer}>Open in VLC</button>
              <button onClick={() => setSilent(false)} aria-label="Dismiss">✕</button>
            </div>
          )}
          {notice && (
            <div className="nfp__toast nfp__toast--info">
              {notice}
              <button onClick={() => setNotice('')} aria-label="Dismiss">✕</button>
            </div>
          )}
          </div>

          {error && (
            <div className="nfp__error">
              <h2>Can't play this here</h2>
              <p>{error}</p>
              <div>
                <button className="nfp__btn nfp__btn--primary" onClick={launchSystemPlayer} disabled={launching}>
                  <Icon d={I.ext} size={18} /> Open in VLC / system player
                </button>
                {servers.length > 0 && (
                  <button className="nfp__btn" onClick={() => { setError(null); setMode('embed'); }}>Try an online server</button>
                )}
              </div>
            </div>
          )}

          {upNext != null && (
            <div className="nfp__upnext">
              <span className="nfp__upnext-label">Up next</span>
              <strong>{nextLabel || 'Next episode'}</strong>
              <div>
                <button className="nfp__btn nfp__btn--primary" onClick={goNext}>
                  <Icon d={I.next} size={18} /> Play now ({upNext})
                </button>
                <button className="nfp__btn" onClick={() => setUpNext(null)}>Cancel</button>
              </div>
            </div>
          )}

          {/* Bottom controls */}
          <div className="nfp__bottom" onClick={e => e.stopPropagation()}>
            <div
              ref={barRef}
              className={`nfp__bar ${scrub != null ? 'is-scrubbing' : ''}`}
              onPointerMove={onBarMove}
              onPointerLeave={() => setHover(null)}
              onPointerDown={onBarDown}
              onPointerUp={onBarUp}
              role="slider"
              aria-label="Seek"
              aria-valuemin={0}
              aria-valuemax={Math.floor(totalDuration || 0)}
              aria-valuenow={Math.floor(shownPos)}
              aria-valuetext={`${fmtTime(shownPos)} of ${fmtTime(totalDuration)}`}
              tabIndex={0}
            >
              <div className="nfp__bar-track">
                {buffered.map(([a, b], i) => (
                  <span key={i} className="nfp__bar-buffer" style={{ left: `${a * 100}%`, width: `${(b - a) * 100}%` }} />
                ))}
                <span className="nfp__bar-played" style={{ width: `${playedPct}%` }} />
                <span className="nfp__bar-thumb" style={{ left: `${playedPct}%` }} />
              </div>
              {hover && (
                <span className="nfp__bar-tip" style={{ left: `${hover.pct * 100}%` }}>{fmtTime(hover.t)}</span>
              )}
            </div>

            <div className="nfp__row">
              <div className="nfp__group">
                <button className="nfp__icon-btn" onClick={togglePlay} aria-label={playing ? 'Pause' : 'Play'} title={playing ? 'Pause (K)' : 'Play (K)'}>
                  <Icon d={playing ? I.pause : I.play} size={28} />
                </button>
                <button className="nfp__icon-btn" onClick={() => skip(-10)} aria-label="Back 10 seconds" title="Back 10s (←)">
                  <Icon d={I.back10} size={26} />
                </button>
                <button className="nfp__icon-btn" onClick={() => skip(10)} aria-label="Forward 10 seconds" title="Forward 10s (→)">
                  <Icon d={I.fwd10} size={26} />
                </button>
                <div className="nfp__volume">
                  <button className="nfp__icon-btn" onClick={() => setMuted(m => !m)} aria-label={muted ? 'Unmute' : 'Mute'} title="Mute (M)">
                    <Icon d={volIcon} size={24} />
                  </button>
                  <input type="range" min={0} max={1} step={0.05} value={muted ? 0 : volume} aria-label="Volume"
                         onChange={e => { setVolume(Number(e.target.value)); setMuted(false); }} />
                </div>
                <span className="nfp__time">{fmtTime(shownPos)} <span>/ {fmtTime(totalDuration)}</span></span>
              </div>

              <div className="nfp__group">
                {onNext && (
                  <button className="nfp__chip nfp__chip--next" onClick={goNext} title="Next episode (N)">
                    <Icon d={I.next} size={16} /> Next episode
                  </button>
                )}
                {subs.length > 0 && (
                  <div className="nfp__menu-wrap">
                    <button className="nfp__icon-btn" onClick={() => setMenu(m => (m === 'subs' ? null : 'subs'))}
                            aria-label="Subtitles" aria-expanded={menu === 'subs'} title="Subtitles">
                      <span className={`nfp__cc ${subSrc ? 'is-on' : ''}`}>CC</span>
                    </button>
                    {menu === 'subs' && (
                      <div className="nfp__menu nfp__menu--up nfp__menu--scroll" role="menu">
                        <span className="nfp__menu-title">Subtitles</span>
                        <button role="menuitemradio" aria-checked={!subLang} className={!subLang ? 'is-on' : ''} onClick={() => chooseSubs(null)}>Off</button>
                        {subs.map(s => (
                          <button key={s.lang} role="menuitemradio" aria-checked={subLang === s.lang}
                                  className={subLang === s.lang ? 'is-on' : ''} onClick={() => chooseSubs(s.lang)}>
                            {langName(s.lang)}
                          </button>
                        ))}
                      </div>
                    )}
                  </div>
                )}
                {mode === 'native' && qualities.length > 1 && (
                  <div className="nfp__menu-wrap">
                    <button className="nfp__chip" onClick={() => setMenu(m => (m === 'quality' ? null : 'quality'))}
                            aria-label="Video quality" aria-expanded={menu === 'quality'} title="Video quality">
                      {selectedQuality < 0 ? 'Auto' : `${qualities.find(q => q.index === selectedQuality)?.height || 'HD'}p`}
                    </button>
                    {menu === 'quality' && (
                      <div className="nfp__menu nfp__menu--up" role="menu">
                        <span className="nfp__menu-title">Video quality</span>
                        <button role="menuitemradio" aria-checked={selectedQuality < 0}
                                className={selectedQuality < 0 ? 'is-on' : ''}
                                onClick={() => { if (hlsRef.current) hlsRef.current.currentLevel = -1; setSelectedQuality(-1); setMenu(null); }}>
                          Auto
                        </button>
                        {qualities.map(q => (
                          <button key={q.index} role="menuitemradio" aria-checked={selectedQuality === q.index}
                                  className={selectedQuality === q.index ? 'is-on' : ''}
                                  onClick={() => { if (hlsRef.current) hlsRef.current.currentLevel = q.index; setSelectedQuality(q.index); setMenu(null); }}>
                            {q.height ? `${q.height}p` : `Level ${q.index + 1}`}
                          </button>
                        ))}
                      </div>
                    )}
                  </div>
                )}
                <div className="nfp__menu-wrap">
                  <button className="nfp__icon-btn" onClick={() => setMenu(m => (m === 'speed' ? null : 'speed'))}
                          aria-label="Playback speed" aria-expanded={menu === 'speed'} title="Speed">
                    {rate === 1 ? <Icon d={I.gear} size={22} /> : <span className="nfp__rate">{rate}×</span>}
                  </button>
                  {menu === 'speed' && (
                    <div className="nfp__menu nfp__menu--up" role="menu">
                      <span className="nfp__menu-title">Playback speed</span>
                      {SPEEDS.map(s => (
                        <button key={s} role="menuitemradio" aria-checked={rate === s} className={rate === s ? 'is-on' : ''}
                                onClick={() => { setRate(s); setMenu(null); }}>
                          {s === 1 ? 'Normal' : `${s}×`}
                        </button>
                      ))}
                    </div>
                  )}
                </div>
                {typeof document !== 'undefined' && document.pictureInPictureEnabled && !fix && (
                  <button className="nfp__icon-btn" onClick={togglePip} aria-label="Picture in picture" title="Picture in picture">
                    <Icon d={I.pip} size={22} />
                  </button>
                )}
                <button className="nfp__icon-btn" onClick={toggleFullscreen} aria-label={fullscreen ? 'Exit full screen' : 'Full screen'} title="Full screen (F)">
                  <Icon d={fullscreen ? I.exitFull : I.full} size={22} />
                </button>
              </div>
            </div>
          </div>
        </>
      )}
    </div>
  );
};

export default VideoPlayer;
