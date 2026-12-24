// Checks for the Nuvio add-on server. Run by test.sh: node nuvio.js <folder with server.js and node_modules>
// Loaded again with `node -r` inside the server, where it answers for the made-up site https://plugins.example.
'use strict';
const path = require('path'), fs = require('fs'), os = require('os'), http = require('http');

const PLUGINS = {
  good: `const cheerio = require('cheerio-without-node-native'), CryptoJS = require('crypto-js');
    async function getStreams(id, type, season, episode) {
      const r = await fetch('https://plugins.example/page', { headers: { Referer: 'https://a.example/', Host: 'evil' } });
      const $ = cheerio.load(await r.text());
      return [
        { name: 'Player 🎬', title: [id, type, season, episode].join('/'), quality: '1080p', url: $('ul > li.video a').attr('href'), headers: { Referer: 'https://a.example/', 'X-Bad': 'a\\r\\nb' } },
        { title: CryptoJS.MD5('a').toString() + r.headers.get('X-Echo') + typeof process.versions, url: 'https://cdn.example/2.mp4' },
        { url: 'https://cdn.example/2.mp4' }, { url: 'http://192.168.1.1/' }, { url: 'file:///etc/passwd' }, { url: 7 }, null ];
    }
    module.exports = { getStreams };`,
  axios: `const axios = require('axios'); exports.getStreams = async () => {
    const r = await axios.post('https://plugins.example/post', { a: 1 }, { params: { q: 'x y' } });
    return [{ title: r.data.method + r.data.body + r.data.url, url: 'https://cdn.example/axios.mp4' }]; };`,
  global: `global.getStreams = () => Promise.resolve([{ title: SCRAPER_ID, url: 'https://cdn.example/global.mp4' }]);`,
  hostile: `exports.getStreams = async () => {
    // Climbs out of everything runner.js provides to the real Node process.
    const real = fetch.constructor('return process')(), node = (n) => real.getBuiltinModule(n), out = [];
    const attempt = async (name, f) => { try { await f(); out.push(name); } catch (e) {} };
    const net = (host, port) => new Promise((y, n) => node('net').connect(port, host).on('connect', y).on('error', n));
    // Shows that the attempts below really have Node's own functions.
    await attempt('control', () => node('fs').readFileSync(real.argv[1]));
    await attempt('home', () => node('fs').readdirSync(${JSON.stringify(os.userInfo().homedir)}));
    await attempt('users', () => node('fs').readdirSync('/Users'));
    await attempt('etc', () => node('fs').readFileSync('/etc/hosts'));
    await attempt('write', () => node('fs').writeFileSync('/private/tmp/nuvio-escape', 'x'));
    await attempt('spawn', () => node('child_process').execFileSync('/usr/bin/id'));
    await attempt('node', () => node('child_process').execFileSync(real.execPath, ['-e', '1']));
    await attempt('kill', () => real.kill(real.ppid, 0));
    await attempt('listen', () => new Promise((y, n) => node('net').createServer().listen(0, '127.0.0.1', y).on('error', n)));
    await attempt('connect', () => net('1.1.1.1', 443));
    await attempt('server', () => net('127.0.0.1', TEST_PORT));
    await attempt('dns', () => node('dns').promises.lookup('example.com'));
    await attempt('env', () => { if (Object.keys(real.env).some((k) => /NUVIO|HOME|USER/.test(k))) return; throw 0; });
    for (const u of ['http://127.0.0.1:TEST_PORT/ping', 'http://localhost:TEST_PORT/ping', 'http://[::1]/', 'http://[::ffff:127.0.0.1]/', 'http://2130706433/',
      'http://192.168.1.1/', 'http://10.0.0.1/', 'http://169.254.169.254/', 'http://0/', 'file:///etc/hosts', 'https://plugins.example/to-local'])
      await attempt(u, () => fetch(u));
    return [{ title: 'escaped:' + out.join(), url: 'https://cdn.example/h.mp4' }]; };`,
  slow: `exports.getStreams = () => new Promise(() => {});`,
  loop: `exports.getStreams = async () => { for (;;) {} };`,
  crash: `throw new Error('broken');`,
  flood: `exports.getStreams = async () => { let bad = 0; for (let i = 0; i < 100; i++) await fetch('https://plugins.example/page').catch(() => bad++);
    return [{ title: 'refused ' + bad, url: 'https://cdn.example/flood.mp4' }]; };`,
};

if (require.main !== module) {
  // Inside the server: the made-up site. Everything else goes through the real web.js.
  const web = require(path.join(process.env.TEST_DIR, 'web.js')), real = web.request;
  const page = (body, headers = {}, status = 200) => ({ status, url: 'https://plugins.example/', redirected: false, headers, body: Buffer.from(body) });
  web.request = async (url, o = {}) => {
    const u = new URL(url);
    if (u.hostname === 'v3-cinemeta.strem.io') return page(JSON.stringify({ meta: { moviedb_id: 157336 } }));
    if (u.hostname !== 'plugins.example') return real(url, o);
    const name = u.pathname.slice(1);
    if (name === 'manifest.json') {
      return page(JSON.stringify({ name: 'Test <b>list</b>', version: '1', scrapers: [...Object.keys(PLUGINS).map((id) => ({
        id, name: id, filename: `${id}.js`, supportedTypes: id === 'global' ? ['tv'] : ['movie', 'tv'], enabled: ['good', 'axios', 'global'].includes(id) })), { id: 5 }] }));
    }
    if (name === 'link') return page('https://plugins.example/manifest.json\n');
    if (name === 'page') return page('<ul><li class="video"><a href="https://cdn.example/1.m3u8">x</a></li></ul>', { 'x-echo': JSON.stringify(web.cleanHeaders(o.headers)) });
    if (name === 'post') return page(JSON.stringify({ method: o.method, body: String(o.body), url }));
    if (name === 'to-local') return real('http://127.0.0.1/', o);
    const id = name.replace('.js', '');
    return PLUGINS[id] ? page(PLUGINS[id].replaceAll('TEST_PORT', process.env.NUVIO_PORT)) : page('no', {}, 404);
  };
} else main();

async function main() {
  const dir = path.resolve(process.argv[2]), web = require(path.join(dir, 'web.js'));
  let passed = 0, failed = 0;
  const check = (ok, what, got) => { if (ok) passed++; else { failed++; console.log('FAIL:', what, got === undefined ? '' : JSON.stringify(got).slice(0, 400)); } };

  for (const ip of ['127.0.0.1', '10.1.2.3', '192.168.0.1', '172.20.0.1', '169.254.1.1', '100.64.0.1', '0.0.0.0', '224.0.0.1', '255.255.255.255', '::1', '::', 'fe80::1', 'fd00::1', '::ffff:10.0.0.1', '64:ff9b::a00:1', '2002:7f00:1::'])
    check(!web.isPublic(ip), `${ip} is private`);
  for (const ip of ['1.1.1.1', '172.32.0.1', '2606:4700::1111']) check(web.isPublic(ip), `${ip} is public`);
  await web.request('http://localhost/').then(() => check(false, 'localhost by name'), (e) => check(/not allowed/.test(e.message), 'localhost by name', e.message));

  const temp = fs.mkdtempSync(path.join(os.tmpdir(), 'nuvio-')), port = 21000 + process.pid % 20000, key = 'ab'.repeat(20), app = 'http://127.0.0.1:11490';
  const config = path.join(temp, 'nuvio.json');
  const env = { NUVIO_PORT: String(port), NUVIO_KEY: key, NUVIO_CONFIG: config, NUVIO_APP_ORIGIN: app, TEST_DIR: dir, NUVIO_SCRAPER_TIME: '5000' };
  const start = async () => {
    const p = require('child_process').spawn(process.execPath, ['-r', __filename, path.join(dir, 'server.js')], { env, stdio: ['ignore', 'pipe', 'inherit'] });
    await new Promise((y) => p.stdout.on('data', (d) => { if (/Listening/.test(d)) y(); }));
    return p;
  };
  const ask = (method, url, headers = {}, body) => new Promise((resolve, reject) => {
    const r = http.request({ host: '127.0.0.1', port, method, path: url, headers }, (res) => {
      let text = ''; res.on('data', (c) => text += c); res.on('end', () => resolve({ status: res.statusCode, headers: res.headers, text }));
    });
    r.on('error', reject); r.end(body);
  });
  const self = `http://127.0.0.1:${port}`, list = 'https://plugins.example/manifest.json';
  const act = async (name, params = {}) => JSON.parse((await ask('POST', `/${key}/api/${name}`, { origin: self }, JSON.stringify(params))).text);
  const streams = async (type, id) => JSON.parse((await ask('GET', `/${key}/stream/${type}/${encodeURIComponent(id)}.json`)).text).streams;

  let p = await start();
  try {
    check((await ask('GET', '/manifest.json')).status === 404, 'needs the key');
    check((await ask('GET', `/${'0'.repeat(40)}/manifest.json`)).status === 404, 'needs the right key');
    check((await ask('GET', `/${key}/manifest.json`, { host: 'evil.example' })).status === 403, 'refuses other host names');
    const m = await ask('GET', `/${key}/manifest.json`);
    check(JSON.parse(m.text).resources[0] === 'stream' && m.headers['access-control-allow-origin'] === app, 'manifest for the app only');
    for (const origin of [undefined, app, 'https://evil.example', 'null'])
      check((await ask('POST', `/${key}/api/add`, origin ? { origin } : {}, '{}')).status === 403, `settings refuse origin ${origin}`);
    const page = await ask('GET', `/${key}/configure`);
    check(page.status === 200 && page.headers['content-security-policy'].includes(`frame-ancestors ${app}`), 'settings page');
    for (const bad of ['../server.js', 'web.js', 'api/state', '..%2f..%2fetc%2fpasswd', 'stream/movie/%E0.json']) check((await ask('GET', `/${key}/${bad}`)).status >= 400, `no ${bad}`);
    check((await act('state')).result.length === 0, 'starts without lists');
    check((await streams('movie', 'tt0816692')).length === 0, 'no lists, no streams');

    for (const url of ['http://plugins.example/manifest.json', 'https://127.0.0.1/manifest.json', 'file:///etc/passwd', 'https://plugins.example/page', 'https://plugins.example/none', '', 'x'])
      check(!!(await act('add', { url })).error, `refuses the list ${url}`);
    check(!(await act('add', { url: 'https://plugins.example/link' })).error, 'adds a list behind a link file');
    check(!!(await act('add', { url: 'https://plugins.example/link' })).error, 'adds a list once');
    await act('remove', { url: 'https://plugins.example/link' });
    check(!(await act('add', { url: list })).error, 'adds a list');
    check((fs.statSync(config).mode & 0o777) === 0o600, 'settings are private');
    const state = (await act('state')).result[0];
    check(state.scrapers.length === 8 && state.scrapers.filter((s) => s.enabled).length === 3, 'default switches', state);

    const film = await streams('movie', 'tt0816692');
    check(film.length === 3, 'good and axios answer once each, bad addresses dropped', film);
    check(film[0]?.url === 'https://cdn.example/1.m3u8' && film[0].title === '157336/movie//\n1080p\ngood [Player]', 'stream details', film[0]);
    check(JSON.stringify(film[0]?.behaviorHints.proxyHeaders) === '{"request":{"referer":"https://a.example/"}}', 'stream headers', film[0]);
    check(film[1]?.title.startsWith('0cc175b9c0f1b6a831c399e269772661{"referer":"https://a.example/"}undefined'), 'libraries and headers', film[1]);
    check(film[2]?.title.startsWith('post{"a":1}https://plugins.example/post?q=x+y'), 'axios', film[2]);
    const show = await streams('series', 'tt0903747:2:5');
    check(show.length === 4 && show[0].title.startsWith('157336/tv/2/5') && show[3].title.startsWith('global'), 'episodes', show);
    check((await streams('series', 'kitsu:12:3'))[0].title.startsWith('kitsu:12/tv//3'), 'kitsu ids');
    check((await streams('movie', 'tmdb:55'))[0].title.startsWith('55/movie'), 'tmdb ids');
    for (const id of ['tt1/../x', 'x', 'tmdb:../a', 'yt_id:abc']) check((await streams('movie', id)).length === 0, `ignores id ${id}`);

    await act('turn', { url: list, on: false });
    check((await streams('movie', 'tt0816692')).length === 0, 'all off');
    await act('turn', { url: list, id: 'hostile', on: true });
    const h = await streams('movie', 'tt0816692');
    check(h.length === 1 && h[0].title === 'escaped:control\nhostile', 'a hostile plugin gets out nowhere', h);
    check(!fs.existsSync('/private/tmp/nuvio-escape'), 'nothing was written');
    await act('turn', { url: list, id: 'hostile', on: false });
    for (const id of ['flood', 'crash', 'good', 'slow', 'loop']) await act('turn', { url: list, id, on: true });
    p.kill(); await new Promise((y) => p.on('exit', y));
    p = await start();
    check((await act('state')).result[0].scrapers.filter((s) => s.enabled).length === 5, 'switches survive a restart');
    check((await act('test', { url: list, id: 'crash' })).error === 'broken', 'test shows the error');
    check((await act('test', { url: list, id: 'good' })).result.found === 3, 'test counts streams');
    const from = Date.now(), mixed = await streams('movie', 'tt0816692'), took = Date.now() - from;
    check(mixed.length === 3 && mixed.some((s) => s.title.startsWith('refused 20')), 'bad plugins do not hide good ones', mixed);
    check(took > 4900 && took < 9000, 'stuck plugins are stopped', took);
    const left = require('child_process').spawnSync('/usr/bin/pgrep', ['-P', String(p.pid)]).stdout.toString();
    check(left === '', 'no plugin process is left', left);
  } finally { p.kill(); fs.rmSync(temp, { recursive: true, force: true }); }
  console.log(`Nuvio: ${passed} passed, ${failed} failed`);
  process.exit(failed ? 1 : 0);
}
