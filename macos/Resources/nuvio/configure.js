'use strict';
const $ = (id) => document.getElementById(id);
async function call(action, params = {}) {
  const r = await (await fetch('api/' + action, { method: 'POST', body: JSON.stringify(params) })).json();
  if (r.error) throw new Error(r.error);
  return r.result;
}
function say(text, kind = '') { $('message').textContent = text; $('message').className = 'small ' + kind; }
function el(tag, props = {}, ...children) {
  const e = Object.assign(document.createElement(tag), props);
  e.append(...children);
  return e;
}
/// A button that runs an action, then shows the new state.
function button(label, work) {
  const b = el('button', { type: 'button', textContent: label });
  b.onclick = async () => {
    b.disabled = true;
    try { await work(); } catch (e) { say('Error: ' + e.message, 'bad'); }
    b.disabled = false;
  };
  return b;
}
async function show() {
  const lists = await call('state');
  $('lists').replaceChildren(...lists.map((list) => el('section', {},
    el('div', { className: 'head' },
      el('div', { className: 'grow' }, el('strong', { textContent: list.name + ' ' }), el('span', { className: 'small', textContent: list.version || '' }),
        el('div', { className: 'small', textContent: list.url }), list.error ? el('div', { className: 'small bad', textContent: 'Error: ' + list.error }) : ''),
      button('All on', async () => { await call('turn', { url: list.url, on: true }); await show(); }),
      button('All off', async () => { await call('turn', { url: list.url, on: false }); await show(); }),
      button('Remove', async () => { await call('remove', { url: list.url }); await show(); say('Removed.'); })),
    ...list.scrapers.map((s) => {
      const box = el('input', { type: 'checkbox', checked: s.enabled, ariaLabel: s.name });
      box.onchange = () => call('turn', { url: list.url, id: s.id, on: box.checked }).catch((e) => say('Error: ' + e.message, 'bad'));
      const status = el('span', { className: 'small' });
      return el('div', { className: 'row' }, box,
        el('div', { className: 'grow' }, el('div', { textContent: `${s.name} ` }, el('span', { className: 'small', textContent: s.version })), el('div', { className: 'small', textContent: s.description })),
        status,
        button('Test', async () => {
          status.className = 'small'; status.textContent = 'Testing…';
          try {
            const { found } = await call('test', { url: list.url, id: s.id });
            status.textContent = found ? `Works, ${found} found` : 'Runs, nothing found'; if (found) status.className = 'small good';
          } catch (e) { status.textContent = e.message; status.className = 'small bad'; }
        }));
    }))));
  if (!lists.length) say('No plugin lists yet.');
}
$('add').onsubmit = async (event) => {
  event.preventDefault();
  say('Loading…');
  try { await call('add', { url: $('url').value }); $('url').value = ''; await show(); say('Added.', 'good'); } catch (e) { say('Error: ' + e.message, 'bad'); }
};
show().catch((e) => say('Error: ' + e.message, 'bad'));
