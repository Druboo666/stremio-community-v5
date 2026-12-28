(function () {
  'use strict';

  if (window.self !== window.top) return;
  if (window.__stremioCustomNuvioManager) return;
  window.__stremioCustomNuvioManager = true;

  const NUVIO_LOGO = 'data:image/svg+xml,' + encodeURIComponent('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 32 32"><circle cx="16" cy="16" r="16" fill="#7c3aed"/><path d="M10 23V9l12 14V9" fill="none" stroke="#fff" stroke-width="3" stroke-linecap="round" stroke-linejoin="round"/></svg>');

  const STYLE_ID = 'stremio-custom-nuvio-style';
  const OVERLAY_ID = 'mystremio-nuvio-manager-root';
  const NAV_CONTAINER_CLASS = 'mystremio-nuvio-nav-container';
  const NAV_TAB_CLASS = 'mystremio-nuvio-nav-tab';

  let observer = null;

  function injectStyles() {
    if (document.getElementById(STYLE_ID)) return;
    const style = document.createElement('style');
    style.id = STYLE_ID;
    style.textContent = `
      .${NAV_CONTAINER_CLASS} {
        display: inline-flex !important;
        align-items: center !important;
        justify-content: center !important;
        background: transparent !important;
        border: none !important;
        box-shadow: none !important;
        padding: 0 !important;
        margin: 0 !important;
      }
      .${NAV_TAB_CLASS} {
        display: flex !important;
        flex-direction: row !important;
        flex-wrap: nowrap !important;
        align-items: center !important;
        justify-content: center !important;
        padding: 7px 10px !important;
        white-space: nowrap !important;
        position: relative !important;
        background: rgba(70, 70, 70, 0.45) !important;
        border-radius: 999px !important;
        border: 1px solid rgba(255, 255, 255, 0.04) !important;
        box-shadow:
          0 10px 36px rgba(0, 0, 0, 0.28),
          0 2px 12px rgba(0, 0, 0, 0.12),
          inset 0 1px 0 rgba(255, 255, 255, 0.15),
          inset 0 -1px 0 rgba(0, 0, 0, 0.1) !important;
        cursor: pointer !important;
        color: #fff !important;
        text-decoration: none !important;
        user-select: none !important;
        transition: all 0.2s ease !important;
      }
      .${NAV_TAB_CLASS}:hover {
        background: rgba(70, 70, 70, 0.65) !important;
        border-color: rgba(255, 255, 255, 0.18) !important;
        box-shadow:
          0 12px 40px rgba(0, 0, 0, 0.35),
          0 4px 16px rgba(0, 0, 0, 0.18),
          inset 0 1px 0 rgba(255, 255, 255, 0.25) !important;
      }
      .${NAV_TAB_CLASS} img {
        display: inline-block !important;
        width: 16px !important;
        height: 16px !important;
        border-radius: 50% !important;
        margin-left: 2px !important;
        margin-right: 2px !important;
        vertical-align: middle !important;
      }
      .${NAV_TAB_CLASS} span {
        display: inline !important;
        white-space: nowrap !important;
        overflow: visible !important;
        font-weight: 600 !important;
        font-size: inherit !important;
        padding: 0 5px !important;
        color: var(--primary-accent-color, #fff) !important;
      }

      #${OVERLAY_ID} {
        position: fixed;
        top: 0; left: 0; right: 0; bottom: 0;
        z-index: 9999;
        display: none;
        flex-direction: column;
        background: rgba(8, 9, 14, 0.92);
        backdrop-filter: blur(20px);
        -webkit-backdrop-filter: blur(20px);
        font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, Helvetica, Arial, sans-serif;
      }
      #${OVERLAY_ID}.nuvio-open {
        display: flex;
      }
      #${OVERLAY_ID} .nuvio-overlay-header {
        display: flex;
        align-items: center;
        justify-content: space-between;
        padding: 0.75rem 1.25rem;
        background: rgba(18, 20, 30, 0.85);
        border-bottom: 1px solid rgba(255, 255, 255, 0.1);
        box-shadow: 0 4px 20px rgba(0, 0, 0, 0.3);
      }
      #${OVERLAY_ID} .nuvio-header-title {
        display: flex;
        align-items: center;
        gap: 0.65rem;
        font-size: 1.05rem;
        font-weight: 700;
        color: #ffffff;
        letter-spacing: 0.2px;
      }
      #${OVERLAY_ID} .nuvio-header-title img {
        width: 24px;
        height: 24px;
        border-radius: 50%;
        box-shadow: 0 0 8px rgba(124, 58, 237, 0.5);
      }
      #${OVERLAY_ID} .nuvio-header-actions {
        display: flex;
        align-items: center;
        gap: 0.65rem;
      }
      #nuvio-btn-on,
      #nuvio-btn-install {
        background: linear-gradient(135deg, rgba(124, 58, 237, 0.85), rgba(99, 102, 241, 0.85));
        color: #ffffff;
        border: 1px solid rgba(255, 255, 255, 0.2);
        padding: 0.45rem 1rem;
        border-radius: 8px;
        font-weight: 600;
        font-size: 0.85rem;
        font-family: inherit;
        cursor: pointer;
        transition: all 0.2s ease;
        display: inline-flex;
        align-items: center;
        gap: 0.4rem;
        box-shadow: 0 2px 8px rgba(124, 58, 237, 0.25);
      }
      #nuvio-btn-on:hover,
      #nuvio-btn-install:hover {
        background: linear-gradient(135deg, rgba(139, 92, 246, 0.95), rgba(99, 102, 241, 0.95));
        transform: translateY(-1px);
        box-shadow: 0 4px 14px rgba(124, 58, 237, 0.4);
      }
      #nuvio-btn-install:active {
        transform: translateY(0);
      }
      #nuvio-btn-off,
      #nuvio-btn-close {
        background: rgba(255, 255, 255, 0.08);
        color: rgba(255, 255, 255, 0.85);
        border: 1px solid rgba(255, 255, 255, 0.15);
        padding: 0.45rem 0.9rem;
        border-radius: 8px;
        font-weight: 600;
        font-size: 0.85rem;
        font-family: inherit;
        cursor: pointer;
        transition: all 0.2s ease;
      }
      #nuvio-btn-close:hover {
        background: rgba(239, 68, 68, 0.85);
        color: #ffffff;
        border-color: rgba(239, 68, 68, 0.9);
      }
      #${OVERLAY_ID} .nuvio-overlay-body {
        flex: 1;
        overflow: auto;
      }
      #${OVERLAY_ID} .nuvio-intro {
        max-width: 560px;
        margin: 12vh auto 0;
        padding: 0 24px;
        color: rgba(255, 255, 255, 0.8);
        font-size: 1rem;
        line-height: 1.55;
      }
      #${OVERLAY_ID} .nuvio-intro p { margin-bottom: 1rem; }
      #${OVERLAY_ID} [hidden] { display: none !important; }
      #${OVERLAY_ID} iframe {
        width: 100%; height: 100%; border: none;
      }
    `;
    (document.head || document.documentElement).appendChild(style);
  }

  function ensureOverlay() {
    if (document.getElementById(OVERLAY_ID)) return;
    const overlay = document.createElement('div');
    overlay.id = OVERLAY_ID;
    overlay.innerHTML = `
      <div class="nuvio-overlay-header">
        <div class="nuvio-header-title">
          <img src="${NUVIO_LOGO}" alt="Nuvio" />
          <span>Nuvio Plugins</span>
        </div>
        <div class="nuvio-header-actions">
          <button id="nuvio-btn-install">Install in Stremio</button>
          <button id="nuvio-btn-off">Turn Off</button>
          <button id="nuvio-btn-close">Close</button>
        </div>
      </div>
      <div class="nuvio-overlay-body"></div>
    `;
    
    overlay.querySelector('#nuvio-btn-close').addEventListener('click', closeOverlay);
    overlay.querySelector('#nuvio-btn-install').addEventListener('click', installAddon);
    overlay.querySelector('#nuvio-btn-off').addEventListener('click', () => turn(false));
    document.body.appendChild(overlay);
  }

  /// The address holds the secret key, so it only comes from the app.
  const api = () => window.StremioEnhancedAPI;

  /// Opens Stremio's own install dialog.
  async function installAddon() {
    const { url } = await api().nuvioStatus();
    if (!url) return;
    closeOverlay();
    location.hash = `#/addons?addon=${encodeURIComponent(url + 'manifest.json')}`;
    document.dispatchEvent(new CustomEvent('stremio-custom-route-change'));
  }

  async function turn(on) {
    await api().nuvioSetEnabled(on);
    await render();
  }

  async function serverAnswers(url) {
    for (let i = 0; i < 30; i++) {
      try {
        if ((await fetch(url + 'manifest.json')).ok) return true;
      } catch (_) {}
      await new Promise((r) => setTimeout(r, 200));
    }
    return false;
  }

  function note(body, text) {
    const box = document.createElement('div');
    box.className = 'nuvio-intro';
    for (const line of text) box.appendChild(document.createElement('p')).textContent = line;
    body.replaceChildren(box);
    return box;
  }

  async function render() {
    const overlay = document.getElementById(OVERLAY_ID);
    const body = overlay.querySelector('.nuvio-overlay-body');
    const { enabled, url } = await api().nuvioStatus();
    overlay.querySelector('#nuvio-btn-off').hidden = !enabled;
    overlay.querySelector('#nuvio-btn-install').hidden = !url;
    if (!enabled) {
      const box = note(body, [
        'Nuvio plugins look for streams on websites. They are small programs written by other people, so they are off until you turn them on.',
        'Each plugin runs locked down: it cannot read your files, start programs or reach your home network. The websites it contacts still see your internet address.',
        'No plugins are included. You add the lists you want, then install the add-on in Stremio.',
      ]);
      const start = box.appendChild(document.createElement('button'));
      start.id = 'nuvio-btn-on';
      start.textContent = 'Turn On';
      start.addEventListener('click', () => turn(true));
      return;
    }
    if (!url || !(await serverAnswers(url))) {
      note(body, ['The plugin server did not start. Turn it off and on again.']);
      return;
    }
    const iframe = document.createElement('iframe');
    iframe.src = url + 'configure';
    body.replaceChildren(iframe);
  }

  function openOverlay() {
    ensureOverlay();
    const overlay = document.getElementById(OVERLAY_ID);
    overlay.classList.add('nuvio-open');
    render().catch((e) => console.error('[StremioCustom] Nuvio:', String(e)));
  }

  function closeOverlay() {
    const overlay = document.getElementById(OVERLAY_ID);
    if (!overlay) return;
    overlay.querySelector('.nuvio-overlay-body').replaceChildren();
    overlay.classList.remove('nuvio-open');
  }

  function isElementVisible(el) {
    if (!el || !el.isConnected) return false;
    let curr = el;
    while (curr) {
      const style = window.getComputedStyle(curr);
      if (style.display === 'none' || style.visibility === 'hidden' || style.opacity === '0') {
        return false;
      }
      curr = curr.parentElement;
    }
    const rect = el.getBoundingClientRect();
    return rect.width > 0 && rect.height > 0;
  }

  let isInjectingNavTab = false;

  function injectNavTab() {
    if (isInjectingNavTab) return;
    isInjectingNavTab = true;
    try {
      // 1. Determine active visible navbar parent (prioritize liquid glass transition host if active)
      const transitionHost = document.getElementById('stremio-custom-nav-transition-host');
      let targetParent = null;

      if (transitionHost && !transitionHost.hidden) {
        targetParent = transitionHost.querySelector('[class*="vertical-nav-bar"]');
      }

      if (!targetParent) {
        const visibleSettingsTabs = Array.from(document.querySelectorAll('a[href^="#/settings"]')).filter(isElementVisible);
        const visibleVertNavs = Array.from(document.querySelectorAll('[class*="vertical-nav-bar"]')).filter(isElementVisible);

        if (visibleSettingsTabs.length > 0) {
          targetParent = visibleSettingsTabs[0].parentElement;
        } else if (visibleVertNavs.length > 0) {
          targetParent = visibleVertNavs[0];
        }
      }

      if (!targetParent) return;

      // 2. If targetParent already contains a Nuvio container, we're done
      if (targetParent.querySelector('.' + NAV_CONTAINER_CLASS)) return;

      // 3. Clean up Nuvio containers that are NOT in targetParent
      const allContainers = Array.from(document.querySelectorAll('.' + NAV_CONTAINER_CLASS));
      allContainers.forEach((c) => {
        if (c.parentElement !== targetParent) {
          c.remove();
        }
      });

      // 4. Create and attach Nuvio Plugins tab container
      const container = document.createElement('div');
      container.className = NAV_CONTAINER_CLASS;

      const link = document.createElement('a');
      link.className = NAV_TAB_CLASS;
      link.href = '#';
      link.dataset.scNavHostWired = '1';
      link.dataset.scNavWired = '1';
      link.innerHTML = `<img src="${NUVIO_LOGO}" alt="Nuvio" /><span>Nuvio Plugins</span>`;

      link.addEventListener('click', (e) => {
        e.preventDefault();
        e.stopPropagation();
        openOverlay();
      });

      container.appendChild(link);
      targetParent.appendChild(container);
    } finally {
      isInjectingNavTab = false;
    }
  }

  function scheduleMount() {
    injectStyles();
    injectNavTab();
  }

  let mountScheduled = false;

  function handleMutation() {
    if (isInjectingNavTab || mountScheduled) return;
    // No menu during playback; the route change on leaving mounts the tab again.
    if (/^#\/player/.test(location.hash)) return;

    const transitionHost = document.getElementById('stremio-custom-nav-transition-host');
    let targetParent = null;
    if (transitionHost && !transitionHost.hidden) {
      targetParent = transitionHost.querySelector('[class*="vertical-nav-bar"]');
    }
    if (targetParent && targetParent.querySelector('.' + NAV_CONTAINER_CLASS)) {
      return; // Already present in active transition host, NO DOM MUTATION NEEDED!
    }

    mountScheduled = true;
    requestAnimationFrame(() => {
      mountScheduled = false;
      scheduleMount();
    });
  }

  window.__stremioCustomNuvioManagerEnsure = scheduleMount;

  document.addEventListener('click', (e) => {
    const nuvioTab = e.target.closest('.' + NAV_TAB_CLASS);
    if (nuvioTab) {
      e.preventDefault();
      e.stopPropagation();
      if (typeof e.stopImmediatePropagation === 'function') {
        e.stopImmediatePropagation();
      }
      openOverlay();
    }
  }, true);

  observer = new MutationObserver(handleMutation);

  window.addEventListener('hashchange', scheduleMount);
  window.addEventListener('popstate', scheduleMount);
  document.addEventListener('stremio-custom-route-change', scheduleMount);

  const boot = () => {
    const root = document.body || document.documentElement;
    if (!root) {
      window.setTimeout(boot, 200);
      return;
    }
    observer.observe(root, { childList: true, subtree: true });
    scheduleMount();
  };
  boot();
})();
