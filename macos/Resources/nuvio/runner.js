// Runs one Nuvio scraper. server.js starts this inside a macOS sandbox without files,
// network or other programs. Its only connection is stdin/stdout, one JSON message per line:
// in  {code, args, id}           the job
// out {fetch: n, url, options}   a page request, answered by {fetch: n, ...response}
// out {done: streams} or {error}
'use strict';
const cheerio = require('cheerio');
const CryptoJS = require('crypto-js');

const out = process.stdout, input = process.stdin;
const send = (message) => out.write(JSON.stringify(message) + '\n');
const waiting = new Map();
let next = 0;

class Headers {
  constructor(init) {
    this.map = {};
    const list = init instanceof Headers ? Object.entries(init.map) : Array.isArray(init) ? init : Object.entries(init || {});
    for (const [k, v] of list) this.map[String(k).toLowerCase()] = v;
  }
  get(name) { const v = this.map[String(name).toLowerCase()]; return v == null ? null : [].concat(v).join(', '); }
  getSetCookie() { return [].concat(this.map['set-cookie'] || []); }
  has(name) { return this.get(name) !== null; }
  set(name, value) { this.map[String(name).toLowerCase()] = String(value); }
  append(name, value) { const old = this.get(name); this.set(name, old === null ? value : old + ', ' + value); }
  delete(name) { delete this.map[String(name).toLowerCase()]; }
  forEach(fn) { for (const k of Object.keys(this.map)) fn(this.get(k), k, this); }
  entries() { return Object.keys(this.map).map((k) => [k, this.get(k)])[Symbol.iterator](); }
  [Symbol.iterator]() { return this.entries(); }
}

function response(r) {
  const body = Buffer.from(r.body, 'base64');
  return {
    ok: r.status >= 200 && r.status < 300, status: r.status, statusText: '', url: r.url, redirected: r.redirected,
    headers: new Headers(r.headers), text: async () => body.toString('utf8'), json: async () => JSON.parse(body.toString('utf8')),
    arrayBuffer: async () => new Uint8Array(body).buffer, clone: () => response(r),
  };
}

function fetch(url, options = {}) {
  if (url && typeof url === 'object' && !(url instanceof URL)) { options = { ...url, ...options }; url = url.url; }
  const headers = new Headers(options.headers);
  let body = options.body;
  if (body instanceof URLSearchParams) {
    if (!headers.has('content-type')) headers.set('content-type', 'application/x-www-form-urlencoded;charset=UTF-8');
    body = body.toString();
  }
  const encoded = body == null ? undefined : (Buffer.isBuffer(body) ? body : ArrayBuffer.isView(body) || body instanceof ArrayBuffer
    ? Buffer.from(body.buffer || body, body.byteOffset, body.byteLength) : Buffer.from(String(body))).toString('base64');
  return new Promise((resolve, reject) => {
    const n = ++next;
    waiting.set(n, (r) => r.error ? reject(new TypeError('fetch failed: ' + r.error)) : resolve(response(r)));
    if (options.signal) {
      const stop = () => { waiting.delete(n); reject(Object.assign(new Error('The operation was aborted'), { name: 'AbortError' })); };
      if (options.signal.aborted) return stop();
      options.signal.addEventListener('abort', stop);
    }
    send({ fetch: n, url: String(url), options: { method: options.method, redirect: options.redirect, headers: headers.map, body: encoded } });
  });
}

// The part of axios that plugins use.
function makeAxios(defaults = {}) {
  const request = async (config) => {
    const c = { ...defaults, ...config, headers: { ...defaults.headers, ...config.headers } };
    const url = new URL(c.url, c.baseURL);
    for (const [k, v] of Object.entries(c.params || {})) if (v != null) url.searchParams.append(k, v);
    let body = c.data;
    if (body && typeof body === 'object' && !(body instanceof URLSearchParams) && !ArrayBuffer.isView(body)) {
      body = JSON.stringify(body);
      c.headers = { 'content-type': 'application/json', ...c.headers };
    }
    const r = await fetch(url, { method: c.method, headers: c.headers, body, signal: c.signal, redirect: c.maxRedirects === 0 ? 'manual' : undefined });
    let data = c.responseType === 'arraybuffer' ? Buffer.from(await r.arrayBuffer()) : await r.text();
    if (typeof data === 'string' && c.responseType !== 'text') try { data = JSON.parse(data); } catch { /* not JSON */ }
    const result = { data, status: r.status, statusText: '', headers: r.headers.map, config: c, request: { res: { responseUrl: r.url } } };
    if ((c.validateStatus || ((s) => s >= 200 && s < 300))(r.status)) return result;
    throw Object.assign(new Error('Request failed with status code ' + r.status), { response: result, config: c, isAxiosError: true });
  };
  const axios = (url, config) => typeof url === 'string' ? request({ ...config, url }) : request(url);
  for (const m of ['get', 'head', 'delete']) axios[m] = (url, config) => request({ ...config, url, method: m });
  for (const m of ['post', 'put', 'patch']) axios[m] = (url, data, config) => request({ ...config, url, data, method: m });
  return Object.assign(axios, { request, defaults, create: (d) => makeAxios({ ...defaults, ...d }), isAxiosError: (e) => !!(e && e.isAxiosError) });
}
const axios = makeAxios();
axios.default = axios;

const modules = {
  cheerio, 'cheerio-without-node-native': cheerio, 'react-native-cheerio': cheerio, 'crypto-js': CryptoJS, axios,
  'node-fetch': Object.assign(fetch, { default: fetch }), buffer: { Buffer }, url: { URL, URLSearchParams },
};
function pluginRequire(name) {
  if (Object.hasOwn(modules, name)) return modules[name];
  throw new Error(`Module "${name}" is not available to plugins`);
}

async function run(job) {
  // Plugins log a lot; stdout belongs to the messages above.
  const log = (...a) => process.stderr.write(a.map(String).join(' ').slice(0, 500) + '\n');
  const console = { log, info: log, warn: log, error: log, debug: log };
  Object.assign(globalThis, { fetch, Headers, console, axios, cheerio, CryptoJS, SCRAPER_ID: job.id, SCRAPER_SETTINGS: {}, __imdb_id: job.imdbId });
  const module = { exports: {} };
  // Like in the Nuvio app there is no Node "process", so plugins take their fetch() path.
  new Function('module', 'exports', 'require', 'process', 'global', 'window', job.code)
    .call(globalThis, module, module.exports, pluginRequire, { env: {} }, globalThis, undefined);
  const getStreams = module.exports.getStreams || globalThis.getStreams;
  if (typeof getStreams !== 'function') throw new Error('The plugin has no getStreams function');
  const streams = await getStreams(...job.args);
  return Array.isArray(streams) ? streams.slice(0, 200) : [];
}

const finish = (message) => out.write(JSON.stringify(message) + '\n', () => process.exit(0));
const fail = (e) => finish({ error: String((e && e.message) || e).slice(0, 300) });
process.on('uncaughtException', fail);
process.on('unhandledRejection', () => {});

let buffer = '', started = false;
input.setEncoding('utf8');
input.on('data', (chunk) => {
  buffer += chunk;
  for (let i; (i = buffer.indexOf('\n')) >= 0;) {
    const message = JSON.parse(buffer.slice(0, i));
    buffer = buffer.slice(i + 1);
    if (!started) {
      started = true;
      run(message).then((streams) => finish({ done: streams }), fail);
    } else if (waiting.has(message.fetch)) {
      const reply = waiting.get(message.fetch);
      waiting.delete(message.fetch);
      reply(message);
    }
  }
});
input.on('end', () => process.exit(0));
