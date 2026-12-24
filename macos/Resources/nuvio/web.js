// Web requests on behalf of plugins. Only public http(s) addresses: never this Mac or the home network.
'use strict';
const http = require('http'), https = require('https'), dns = require('dns'), net = require('net'), zlib = require('zlib');

const MAX_BODY = 5 * 1024 * 1024, TIMEOUT = 15000, MAX_REDIRECTS = 5;
const AGENT = 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/139.0.0.0 Safari/537.36';
// Set by the connection itself, or able to confuse it.
const DROP = new Set(['host', 'connection', 'content-length', 'transfer-encoding', 'accept-encoding', 'upgrade', 'keep-alive', 'te', 'trailer', 'expect', 'proxy-authorization', 'proxy-connection']);

const blocked = new net.BlockList();
for (const [ip, bits] of [['0.0.0.0', 8], ['10.0.0.0', 8], ['100.64.0.0', 10], ['127.0.0.0', 8], ['169.254.0.0', 16], ['172.16.0.0', 12],
  ['192.0.0.0', 24], ['192.0.2.0', 24], ['192.168.0.0', 16], ['198.18.0.0', 15], ['198.51.100.0', 24], ['203.0.113.0', 24], ['224.0.0.0', 3]]) blocked.addSubnet(ip, bits, 'ipv4');
const publicV6 = new net.BlockList();
publicV6.addSubnet('2000::', 3, 'ipv6');
// Tunnels that carry an IPv4 address inside.
for (const [ip, bits] of [['2001::', 32], ['2002::', 16], ['2001:db8::', 32]]) blocked.addSubnet(ip, bits, 'ipv6');

function isPublic(ip) {
  if (net.isIPv4(ip)) return !blocked.check(ip, 'ipv4');
  return net.isIPv6(ip) && publicV6.check(ip, 'ipv6') && !blocked.check(ip, 'ipv6');
}

/// Checks the address that is really connected to, so a DNS answer cannot change in between.
function lookup(host, options, callback) {
  dns.lookup(host, { ...options, all: true }, (err, found) => {
    if (err) return callback(err);
    const ok = found.filter((a) => isPublic(a.address));
    if (!ok.length) return callback(new Error('address not allowed'));
    options.all ? callback(null, ok) : callback(null, ok[0].address, ok[0].family);
  });
}

function checkURL(text) {
  const url = new URL(text);
  if (url.protocol !== 'http:' && url.protocol !== 'https:') throw new Error('address not allowed');
  const host = url.hostname.replace(/^\[|\]$/g, '');
  if (net.isIP(host) && !isPublic(host)) throw new Error('address not allowed');
  return url;
}

function cleanHeaders(headers) {
  const clean = {};
  for (const [k, v] of Object.entries(headers || {})) {
    const name = k.toLowerCase();
    if (v == null || DROP.has(name)) continue;
    try { http.validateHeaderName(name); http.validateHeaderValue(name, String(v)); } catch { continue; }
    clean[name] = String(v);
  }
  return clean;
}

function once(url, method, headers, body, signal) {
  return new Promise((resolve, reject) => {
    const lib = url.protocol === 'https:' ? https : http;
    const req = lib.request(url, { method, headers: { ...headers, 'accept-encoding': 'gzip, deflate, br' }, lookup, signal }, (res) => {
      const encoding = res.headers['content-encoding'];
      const unzip = encoding === 'gzip' || encoding === 'deflate' ? zlib.createUnzip() : encoding === 'br' ? zlib.createBrotliDecompress() : null;
      const source = unzip ? res.pipe(unzip) : res;
      const chunks = [];
      let size = 0;
      const done = () => resolve({ status: res.statusCode, headers: res.headers, body: Buffer.concat(chunks) });
      source.on('data', (c) => {
        size += c.length;
        // Enough for any page. A video that a plugin only probes ends up here too.
        if (size > MAX_BODY) { done(); req.destroy(); } else chunks.push(c);
      });
      source.on('end', done);
      source.on('error', reject);
      res.on('error', reject);
    });
    req.on('error', reject);
    req.end(body);
  });
}

async function request(address, { method = 'GET', headers = {}, body, redirect, signal } = {}) {
  let url = checkURL(address);
  method = String(method).toUpperCase();
  if (!/^(GET|HEAD|POST|PUT|PATCH|DELETE|OPTIONS)$/.test(method)) throw new Error('method not allowed');
  headers = { 'user-agent': AGENT, accept: '*/*', ...cleanHeaders(headers) };
  const limit = AbortSignal.any([AbortSignal.timeout(TIMEOUT), ...(signal ? [signal] : [])]);
  for (let hops = 0; ; hops++) {
    const r = await once(url, method, headers, body, limit);
    const target = r.headers.location;
    if (![301, 302, 303, 307, 308].includes(r.status) || !target || redirect === 'manual') return { ...r, url: url.href, redirected: hops > 0 };
    if (hops >= MAX_REDIRECTS || redirect === 'error') throw new Error('too many redirects');
    const to = checkURL(new URL(target, url));
    if (to.origin !== url.origin) { delete headers.authorization; delete headers.cookie; }
    if (r.status === 303 || (r.status < 303 && method === 'POST')) { method = 'GET'; body = undefined; delete headers['content-type']; }
    url = to;
  }
}

module.exports = { request, checkURL, cleanHeaders, isPublic };
