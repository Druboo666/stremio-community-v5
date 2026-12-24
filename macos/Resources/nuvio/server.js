// Nuvio plugins as a local Stremio add-on.
//
// Every address starts with a secret key, so other websites and programs cannot use the server.
// The plugins themselves run in runner.js, one sandboxed process each, and reach the web only through web.js.
'use strict';
const http = require('http'), fs = require('fs'), path = require('path');
const { spawn } = require('child_process');
const web = require('./web');

const PORT = Number(process.env.NUVIO_PORT), KEY = process.env.NUVIO_KEY || '', FILE = process.env.NUVIO_CONFIG;
const APP = process.env.NUVIO_APP_ORIGIN;
if (!PORT || !FILE || !APP || !/^[a-f0-9]{32,}$/.test(KEY)) { console.error('Missing settings'); process.exit(1); }
const SELF = `http://127.0.0.1:${PORT}`;
const MAX_RUNNING = 4, SCRAPER_TIME = Number(process.env.NUVIO_SCRAPER_TIME) || 25000, TOTAL_TIME = 40000, MAX_REQUESTS = 80, MAX_SOURCES = 20, CACHE_TIME = 30 * 60000;

// MARK: Settings: [{ url, name, off: [ids], on: [ids] }]

let sources = [];
try {
  sources = JSON.parse(fs.readFileSync(FILE, 'utf8')).sources.filter((s) => s && typeof s.url === 'string')
    .map((s) => ({ url: s.url, on: [].concat(s.on || []), off: [].concat(s.off || []) }));
} catch { /* first start */ }

function save() {
  fs.writeFileSync(FILE + '.tmp', JSON.stringify({ sources }, null, 2), { mode: 0o600 });
  fs.renameSync(FILE + '.tmp', FILE);
}
const isOn = (source, s) => source.on.includes(s.id) || (s.enabled && !source.off.includes(s.id));
function turn(source, id, on) {
  source.on = source.on.filter((i) => i !== id);
  source.off = source.off.filter((i) => i !== id);
  source[on ? 'on' : 'off'].push(id);
}

// MARK: Downloads

const cache = new Map();
async function download(url, fresh) {
  const hit = cache.get(url);
  if (hit && !fresh && Date.now() - hit.at < CACHE_TIME) return hit;
  try {
    const r = await web.request(url);
    if (r.status !== 200) throw new Error(`the server answered ${r.status}`);
    const entry = { at: Date.now(), text: r.body.toString('utf8'), url: r.url };
    cache.set(url, entry);
    return entry;
  } catch (e) {
    if (hit && !fresh) return hit;
    throw e;
  }
}

const text = (v, max) => typeof v === 'string' ? v.slice(0, max) : typeof v === 'number' ? String(v) : '';

async function manifest(url, fresh, depth = 0) {
  if (!/^https:/i.test(url)) throw new Error('the address must start with https://');
  const file = await download(url, fresh);
  const body = file.text.trim();
  // Some lists are a short text file that only holds the real address.
  if (/^https:\/\/\S+$/.test(body) && depth < 3) return manifest(body, fresh, depth + 1);
  let data;
  try { data = JSON.parse(body); } catch { throw new Error('this is not a plugin list'); }
  if (!data || !Array.isArray(data.scrapers)) throw new Error('this is not a Nuvio plugin list');
  const scrapers = data.scrapers.slice(0, 200).filter((s) => s && typeof s.id === 'string' && typeof s.filename === 'string').map((s) => ({
    id: s.id.slice(0, 100), name: text(s.name, 80) || s.id.slice(0, 80), version: text(s.version, 20), description: text(s.description, 300),
    types: (Array.isArray(s.supportedTypes) ? s.supportedTypes : []).map((t) => String(t).toLowerCase()),
    enabled: s.enabled !== false, code: new URL(s.filename, file.url).href,
  }));
  return { name: text(data.name, 80) || new URL(url).hostname, version: text(data.version, 20), scrapers };
}

// MARK: Running plugins

const PROFILE = `(version 1)(deny default)
(allow process-exec (literal (param "NODE")))
(allow sysctl-read)(allow file-read-metadata)
(allow file-read* (literal "/") (literal (param "NODE")) (subpath (param "DIR"))
  (subpath "/usr/lib") (subpath "/System/Library") (subpath "/System/Volumes/Preboot/Cryptexes") (subpath "/private/var/db/dyld")
  (literal "/dev/null") (literal "/dev/random") (literal "/dev/urandom"))
(allow file-write-data (literal "/dev/null"))`;

let running = 0;
const queue = [];
const children = new Set();
function slot() {
  if (running < MAX_RUNNING) { running++; return Promise.resolve(); }
  return new Promise((go) => queue.push(go));
}
function release() { const go = queue.shift(); if (go) go(); else running--; }

/// Resolves to the plugin's raw results; rejects on errors and after SCRAPER_TIME.
async function runPlugin(scraper, args, imdbId, signal) {
  await slot();
  let child, timer;
  const stop = new AbortController();
  try {
    if (signal.aborted) throw new Error('stopped');
    const code = (await download(scraper.code)).text;
    if (signal.aborted) throw new Error('stopped');
    return await new Promise((resolve, reject) => {
      const node = fs.realpathSync(process.execPath);
      child = spawn('/usr/bin/sandbox-exec', ['-D', `NODE=${node}`, '-D', `DIR=${__dirname}`, '-p', PROFILE, node,
        '--max-old-space-size=192', path.join(__dirname, 'runner.js')], { env: {}, cwd: '/', stdio: ['pipe', 'pipe', 'pipe'] });
      children.add(child);
      timer = setTimeout(() => reject(new Error('took too long')), SCRAPER_TIME);
      signal.addEventListener('abort', () => reject(new Error('stopped')), { once: true });
      child.on('error', reject);
      child.on('exit', (c, s) => reject(new Error(`stopped early (${s || c})`)));
      child.stdin.on('error', () => {});
      const reply = (m) => { if (child.stdin.writable) child.stdin.write(JSON.stringify(m) + '\n'); };

      let requests = 0, parts = [], size = 0;
      child.stdout.on('data', (chunk) => {
        size += chunk.length;
        if (size > 16 * 1024 * 1024) return reject(new Error('sent too much data'));
        for (let i; (i = chunk.indexOf(10)) >= 0;) {
          const line = Buffer.concat([...parts, chunk.subarray(0, i)]).toString('utf8');
          parts = [];
          chunk = chunk.subarray(i + 1);
          let m;
          try { m = JSON.parse(line); } catch { return reject(new Error('sent bad data')); }
          if (m && m.done) resolve(Array.isArray(m.done) ? m.done : []);
          else if (m && typeof m.error === 'string') reject(new Error(m.error));
          else if (m && Number.isInteger(m.fetch)) {
            const n = m.fetch, o = m.options || {};
            if (++requests > MAX_REQUESTS) { reply({ fetch: n, error: 'too many requests' }); continue; }
            web.request(String(m.url), { method: o.method, headers: o.headers, redirect: o.redirect, signal: stop.signal,
              body: typeof o.body === 'string' ? Buffer.from(o.body, 'base64') : undefined })
              .then((r) => reply({ fetch: n, status: r.status, url: r.url, redirected: r.redirected, headers: r.headers, body: r.body.toString('base64') }),
                (e) => reply({ fetch: n, error: String(e.message).slice(0, 200) }));
          }
        }
        if (chunk.length) parts.push(chunk);
      });
      let logged = 0;
      child.stderr.on('data', (d) => {
        if (process.env.NUVIO_DEBUG && (logged += d.length) < 20000) process.stdout.write(`[${scraper.id}] ${d}`);
      });
      child.stdin.write(JSON.stringify({ code, args, id: scraper.id, imdbId }) + '\n');
    });
  } finally {
    clearTimeout(timer);
    stop.abort();
    if (child) { children.delete(child); child.kill('SIGKILL'); }
    release();
  }
}

// MARK: Streams

/// Stremio ids: tt123, tt123:1:2, tmdb:123, tmdb:123:1:2, kitsu:12:3
function parseId(id) {
  const p = id.split(':');
  const number = (v) => { const n = parseInt(v, 10); return n > 0 ? n : 1; };
  if (p[0] === 'kitsu' && /^\d+$/.test(p[1])) return { id: `kitsu:${p[1]}`, season: null, episode: number(p[2]) };
  const tmdb = p[0] === 'tmdb', id0 = tmdb ? p[1] : p[0], rest = p.slice(tmdb ? 2 : 1);
  if (!(tmdb ? /^\d+$/ : /^tt\d+$/).test(id0)) return null;
  return { id: id0, tmdb, season: rest.length ? parseInt(rest[0], 10) || 0 : null, episode: rest.length ? number(rest[1]) : null };
}

/// Plugins expect a TMDB number; Cinemeta knows it for most titles.
async function tmdbId(imdb, type) {
  try {
    const r = await download(`https://v3-cinemeta.strem.io/meta/${type}/${imdb}.json`);
    const id = JSON.parse(r.text).meta.moviedb_id;
    if (id) return String(id);
  } catch { /* use the IMDb number */ }
  return imdb;
}

const clean = (v, max) => text(v, max * 2).replace(/[\p{Extended_Pictographic}\u{FE0F}\u{1F1E6}-\u{1F1FF}\p{Cc}]/gu, ' ').replace(/\s+/g, ' ').trim().slice(0, max);

function toStream(s, scraper, sourceName) {
  if (!s || typeof s.url !== 'string') return null;
  let url;
  try { url = web.checkURL(s.url).href; } catch { return null; }
  const headers = web.cleanHeaders(s.headers || s.behaviorHints?.proxyHeaders?.request);
  const player = clean(s.name, 80), quality = clean(s.quality, 30), size = clean(s.size, 30);
  const lines = [clean(s.title, 200) || 'Stream', [quality, size].filter(Boolean).join(' · '),
    scraper.name + (player && player !== scraper.name ? ` [${player}]` : '')];
  return {
    name: sourceName, title: lines.filter(Boolean).join('\n'), url,
    behaviorHints: { notWebReady: true, bingeGroup: `nuvio-${scraper.id}-${quality}`, ...(Object.keys(headers).length && { proxyHeaders: { request: headers } }) },
  };
}

const kinds = { movie: ['movie', 'movies', 'film'], tv: ['tv', 'series', 'show', 'shows', 'anime'] };

async function streams(type, rawId, signal) {
  const parsed = parseId(rawId);
  if (!parsed || !sources.length) return [];
  const kind = type === 'movie' ? 'movie' : 'tv';
  const lists = await Promise.all(sources.map(async (source) => {
    try {
      const m = await manifest(source.url);
      return m.scrapers.filter((s) => isOn(source, s) && (!s.types.length || s.types.some((t) => kinds[kind].includes(t)))).map((s) => [s, m.name]);
    } catch (e) { console.log(`${source.url}: ${e.message}`); return []; }
  }));
  const jobs = lists.flat();
  if (!jobs.length) return [];
  const id = parsed.id.startsWith('tt') ? await tmdbId(parsed.id, kind === 'movie' ? 'movie' : 'series') : parsed.id;
  const found = jobs.map(() => []);
  // Answer with what is there when time runs out: one slow plugin must not hide the others.
  const late = new AbortController();
  const timer = setTimeout(() => late.abort(), TOTAL_TIME);
  const all = AbortSignal.any([signal, late.signal]);
  await Promise.all(jobs.map(async ([scraper, name], i) => {
    try {
      found[i] = (await runPlugin(scraper, [id, kind, parsed.season, parsed.episode], parsed.id, all)).map((s) => toStream(s, scraper, name)).filter(Boolean);
      console.log(`${scraper.id}: ${found[i].length} streams`);
    } catch (e) { console.log(`${scraper.id}: ${e.message}`); }
  }));
  clearTimeout(timer);
  const seen = new Set();
  return found.flat().filter((s) => !seen.has(s.url) && seen.add(s.url));
}

// MARK: Settings page API

const actions = {
  async state() {
    return Promise.all(sources.map(async (source) => {
      try {
        const m = await manifest(source.url);
        return { url: source.url, name: m.name, version: m.version, scrapers: m.scrapers.map((s) => ({ ...s, code: undefined, enabled: isOn(source, s) })) };
      } catch (e) { return { url: source.url, name: source.url, error: e.message, scrapers: [] }; }
    }));
  },
  async add({ url }) {
    url = web.checkURL(String(url).trim()).href;
    if (sources.some((s) => s.url === url)) throw new Error('this list is already added');
    if (sources.length >= MAX_SOURCES) throw new Error('there are too many lists');
    await manifest(url, true);
    sources.push({ url, on: [], off: [] });
    save();
  },
  async remove({ url }) { sources = sources.filter((s) => s.url !== url); save(); },
  async turn({ url, id, on }) {
    const source = find(url), { scrapers } = await manifest(url);
    for (const s of scrapers) if (id === undefined || s.id === id) turn(source, s.id, on === true);
    save();
  },
  async refresh() { cache.clear(); },
  async test({ url, id }) {
    find(url);
    const scraper = (await manifest(url)).scrapers.find((s) => s.id === id);
    if (!scraper) throw new Error('unknown plugin');
    // Interstellar, or the first episode of Breaking Bad.
    const args = !scraper.types.length || scraper.types.some((t) => kinds.movie.includes(t)) ? ['157336', 'movie', null, null] : ['1396', 'tv', 1, 1];
    const list = await runPlugin(scraper, args, args[1] === 'movie' ? 'tt0816692' : 'tt0903747', new AbortController().signal);
    return { found: list.map((s) => toStream(s, scraper, '')).filter(Boolean).length };
  },
};
function find(url) {
  const source = sources.find((s) => s.url === url);
  if (!source) throw new Error('unknown list');
  return source;
}

// MARK: HTTP

const MANIFEST = {
  id: 'community.stremio.nuvio', version: '1.0.0', name: 'Nuvio Plugins', description: 'Runs your Nuvio plugins on this Mac.',
  resources: ['stream'], types: ['movie', 'series'], catalogs: [], idPrefixes: ['tt', 'tmdb:', 'kitsu:'],
};

const server = http.createServer(async (req, res) => {
  const reply = (status, type, body, headers = {}) => {
    res.writeHead(status, { 'content-type': type, 'cache-control': 'no-store', 'x-content-type-options': 'nosniff', 'referrer-policy': 'no-referrer', ...headers });
    res.end(body);
  };
  const json = (body, headers, status = 200) => reply(status, 'application/json; charset=utf-8', JSON.stringify(body), headers);
  try {
    // The host check stops websites that point their own name at 127.0.0.1.
    if (req.headers.host !== `127.0.0.1:${PORT}`) return reply(403, 'text/plain', '');
    if (req.url === '/ping') return reply(200, 'text/plain', 'nuvio');
    const [, key, ...rest] = req.url.split('?')[0].split('/');
    if (key !== KEY) return reply(404, 'text/plain', '');
    const route = rest.join('/');
    const cors = { 'access-control-allow-origin': APP, vary: 'Origin' };

    if (req.method === 'POST' && rest[0] === 'api' && Object.hasOwn(actions, rest[1])) {
      if (req.headers.origin !== SELF) return reply(403, 'text/plain', '');
      let body = '';
      for await (const c of req) if ((body += c).length > 10000) return reply(413, 'text/plain', '');
      try { return json({ result: await actions[rest[1]](JSON.parse(body || '{}')) }); } catch (e) { return json({ error: e.message }); }
    }
    if (req.method !== 'GET') return reply(405, 'text/plain', '');
    if (route === 'manifest.json') return json(MANIFEST, cors);
    if (route === 'configure') {
      return reply(200, 'text/html; charset=utf-8', fs.readFileSync(path.join(__dirname, 'configure.html')), {
        'content-security-policy': `default-src 'none'; style-src 'unsafe-inline'; script-src 'self'; connect-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors ${APP}`,
      });
    }
    if (route === 'configure.js') return reply(200, 'text/javascript; charset=utf-8', fs.readFileSync(path.join(__dirname, 'configure.js')));
    const m = /^stream\/(movie|series|anime)\/([^/]+)\.json$/.exec(route);
    if (m) {
      const gone = new AbortController();
      res.on('close', () => gone.abort());
      return json({ streams: await streams(m[1], decodeURIComponent(m[2]), gone.signal) }, cors);
    }
    reply(404, 'text/plain', '');
  } catch (e) {
    console.log('Error:', e.message);
    if (!res.headersSent) reply(500, 'text/plain', '');
  }
});
server.on('error', (e) => { console.error(e.message); process.exit(1); });
server.listen(PORT, '127.0.0.1', () => console.log(`Listening on ${SELF}`));
function quit() { for (const c of children) c.kill('SIGKILL'); process.exit(0); }
process.on('SIGTERM', quit);
process.on('SIGINT', quit);
