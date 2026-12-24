(function () {
  'use strict';

  if (window.__stremioCustomMpvSettingsBridge) return;
  window.__stremioCustomMpvSettingsBridge = true;

  const STYLE_ID = 'mystremio-mpv-settings-bridge-style';
  const SECTION_ID = 'mystremio-mpv-processing-section';
  const MPV_CLI_VERSION = 'v0.41.0';
  const LIBMPV_VERSION = '2.5.0';

  function isSettingsPage() {
    return /#\/settings(?:[/?#]|$)/.test(location.hash || '');
  }

  function sendMpvCommand(cmd, args) {
    try {
      if (typeof window.__mystremioNativePostMessage === 'function') {
        window.__mystremioNativePostMessage(JSON.stringify(["mpv-command", [cmd, ...(args || [])]]));
      } else if (window.chrome && window.chrome.webview && window.chrome.webview.postMessage) {
        window.chrome.webview.postMessage(JSON.stringify(["mpv-command", [cmd, ...(args || [])]]));
      }
    } catch (e) {
      console.error('[MpvSettingsBridge] Failed to send MPV command', e);
    }
  }

  function sendMpvProperty(prop, value) {
    try {
      if (typeof window.__mystremioNativePostMessage === 'function') {
        window.__mystremioNativePostMessage(JSON.stringify(["mpv-set-prop", [prop, value]]));
      } else if (window.chrome && window.chrome.webview && window.chrome.webview.postMessage) {
        window.chrome.webview.postMessage(JSON.stringify(["mpv-set-prop", [prop, value]]));
      }
    } catch (e) {
      console.error('[MpvSettingsBridge] Failed to send MPV property', e);
    }
  }

  function injectStyles() {
    if (document.getElementById(STYLE_ID)) return;
    const style = document.createElement('style');
    style.id = STYLE_ID;
    style.textContent = `
      #${SECTION_ID} {
        display: flex;
        flex-direction: column;
        gap: 1.25rem;
        margin-top: 2rem;
        padding-top: 1.5rem;
        border-top: 1px solid rgba(255, 255, 255, 0.1);
        max-width: 56rem;
        width: 100%;
        box-sizing: border-box;
      }
      #${SECTION_ID} .mpv-section-header {
        font-size: 1.2rem;
        font-weight: 700;
        letter-spacing: 0.01em;
        color: var(--primary-foreground-color, #fff);
        opacity: 0.95;
        margin-bottom: 0.5rem;
      }
      #${SECTION_ID} .mpv-setting-row {
        display: flex;
        align-items: center;
        justify-content: space-between;
        gap: 2rem;
        padding: 0.5rem 0;
        width: 100%;
        box-sizing: border-box;
      }
      #${SECTION_ID} .mpv-setting-info {
        display: flex;
        flex-direction: column;
        gap: 0.25rem;
        flex: 1;
        min-width: 0;
      }
      #${SECTION_ID} .mpv-setting-label {
        font-size: 1.05rem;
        font-weight: 600;
        color: var(--primary-foreground-color, #fff);
      }
      #${SECTION_ID} .mpv-setting-desc {
        font-size: 0.82rem;
        color: rgba(255, 255, 255, 0.55);
        line-height: 1.35;
      }
      #${SECTION_ID} .mpv-select-wrapper {
        position: relative;
        display: inline-flex;
        align-items: center;
        flex-shrink: 0;
      }
      #${SECTION_ID} .mpv-select-control {
        appearance: none;
        -webkit-appearance: none;
        min-width: 13.5rem;
        max-width: 18rem;
        padding: 0.55rem 2.5rem 0.55rem 1.25rem;
        border-radius: 999px;
        background: rgba(255, 255, 255, 0.1);
        color: var(--primary-foreground-color, #fff);
        border: 1px solid rgba(255, 255, 255, 0.12);
        font-family: inherit;
        font-size: 0.92rem;
        font-weight: 600;
        cursor: pointer;
        outline: none;
        transition: background 0.15s ease, border-color 0.15s ease;
        box-shadow: inset 0 1px 0 rgba(255, 255, 255, 0.08);
      }
      #${SECTION_ID} .mpv-select-control:hover,
      #${SECTION_ID} .mpv-select-control:focus {
        background: rgba(255, 255, 255, 0.18);
        border-color: rgba(255, 255, 255, 0.25);
      }
      #${SECTION_ID} .mpv-select-control option {
        background: #1c1c1e;
        color: #fff;
      }
      #${SECTION_ID} .mpv-select-wrapper::after {
        content: "";
        position: absolute;
        right: 1.15rem;
        pointer-events: none;
        width: 0.42rem;
        height: 0.42rem;
        border-right: 2px solid var(--primary-foreground-color, #fff);
        border-bottom: 2px solid var(--primary-foreground-color, #fff);
        transform: translateY(-2px) rotate(45deg);
        opacity: 0.75;
      }
      .mystremio-mpv-sidebar-line {
        color: rgb(255, 255, 255) !important;
        font-size: 16px !important;
        font-family: Inter, TwemojiFlags, sans-serif !important;
        opacity: 0.3 !important;
        line-height: normal !important;
        margin-top: 8px !important;
        margin-bottom: 8px !important;
      }
    `;
    (document.head || document.documentElement).appendChild(style);
  }

  const ALL_SETTINGS = [
    // --- Profiles & Audio ---
    {
      id: 'profile_mode',
      label: 'Playback Profile',
      desc: 'Optimize rendering shaders & filters for video content type',
      key: 'mystremio_profile_mode',
      default: 'auto',
      options: [
        { value: 'auto', label: 'Auto Mode' },
        { value: 'anime', label: 'Anime Mode' },
        { value: 'movie', label: 'Movie Mode' },
        { value: 'tv', label: 'TV Show Mode' }
      ],
      onChange: (val) => {
        sendMpvCommand('script-message-to', ['profile_mode', 'set', val]);
      }
    },
    {
      id: 'audio_passthrough',
      label: 'Bit-Perfect Audio Passthrough',
      desc: 'Pass raw Dolby Atmos / DTS audio directly to external receiver',
      key: 'mystremio_audio_passthrough',
      default: 'off',
      options: [
        { value: 'off', label: 'Disabled (PCM Mix)' },
        { value: 'on', label: 'Enabled (Bit-Perfect)' }
      ],
      onChange: (val) => {
        sendMpvCommand('script-message-to', ['audio_unified', 'toggle', val]);
      }
    },
    {
      id: 'cinema_audio',
      label: 'Cinema Audio Enhancement',
      desc: 'Dynamic Range Compression & Dialogue Clarity Booster',
      key: 'mystremio_cinema_audio',
      default: 'off',
      options: [
        { value: 'off', label: 'Disabled (Off)' },
        { value: 'on', label: 'Enabled (On)' }
      ],
      onChange: (val) => {
        sendMpvCommand('script-message', ['cinema-audio-toggle', val]);
      }
    },

    // --- Smooth motion ---
    {
      id: 'interpolation',
      label: 'Smooth Motion (SVP)',
      desc: 'Adds in-between frames to 24-30 fps video. Uses more processor power',
      key: 'mystremio_interpolation',
      default: 'off',
      options: [
        { value: 'off', label: 'Disabled (Off)' },
        { value: '2x', label: 'Double (48 / 50 / 60 fps)' },
        { value: '60', label: '60 fps' },
        { value: 'display', label: 'Match Display' }
      ],
      onChange: (val) => sendMpvCommand('script-message-to', ['interpolation', 'set-mode', val])
    },
    {
      id: 'interpolation_engine',
      label: 'Smooth Motion Engine',
      desc: 'Automatic uses SVPflow and falls back to MVTools',
      key: 'mystremio_interpolation_engine',
      default: 'auto',
      options: [
        { value: 'auto', label: 'Automatic' },
        { value: 'svpflow', label: 'SVPflow' },
        { value: 'mvtools', label: 'MVTools' }
      ],
      onChange: (val) => sendMpvCommand('script-message-to', ['interpolation', 'set-engine', val])
    },
    {
      id: 'interpolation_quality',
      label: 'Smooth Motion Quality',
      desc: 'For the MVTools engine. High is slower',
      key: 'mystremio_interpolation_quality',
      default: 'balanced',
      options: [
        { value: 'fast', label: 'Fast' },
        { value: 'balanced', label: 'Balanced' },
        { value: 'high', label: 'High' }
      ],
      onChange: (val) => sendMpvCommand('script-message-to', ['interpolation', 'set-quality', val])
    },

    // --- Shaders & Markers ---
    {
      id: 'glsl_shaders',
      label: 'GLSL Shader Preset',
      desc: 'GPU upscaling and sharpening. All presets: Control+Option+Shift+N in the player',
      key: 'mystremio_shader_preset',
      default: 'quality',
      options: [
        { value: 'quality', label: 'Quality (No Shaders)' },
        { value: 'performance', label: 'Performance' },
        { value: 'anime', label: 'Anime4K (Balanced)' },
        { value: 'anime4k_eye_candy_hq', label: 'Anime4K (High Quality)' },
        { value: 'fsr-balanced', label: 'AMD FSR' },
        { value: 'fsrcnnx-x2', label: 'FSRCNNX x2' },
        { value: 'fsrcnnx-adaptsharpen', label: 'FSRCNNX x2 + Sharpen' },
        { value: 'ssim-superres', label: 'SSim Super Resolution' },
        { value: 'denoise-restore-dr', label: 'Denoise & Restore' },
        { value: 'off', label: 'Off' }
      ],
      onChange: (val) => sendMpvCommand('script-message-to', ['shader_loader', 'apply', val])
    },
    {
      id: 'intro_marker',
      label: 'Skip Marked Intros',
      desc: 'Skip to the intro end you marked with Control+Option+Shift+K when a video starts',
      key: 'mystremio_intro_marker',
      default: 'on',
      options: [
        { value: 'off', label: 'Disabled (Off)' },
        { value: 'on', label: 'Enabled (On)' }
      ],
      onChange: (val) => {
        sendMpvCommand('script-message-to', ['intro_marker', 'toggle-intro', val]);
      }
    }
  ];

  function createSettingRow(cfg) {
    const row = document.createElement('div');
    row.className = 'mpv-setting-row';

    const info = document.createElement('div');
    info.className = 'mpv-setting-info';

    const label = document.createElement('div');
    label.className = 'mpv-setting-label';
    label.textContent = cfg.label;

    const desc = document.createElement('div');
    desc.className = 'mpv-setting-desc';
    desc.textContent = cfg.desc;

    info.append(label, desc);

    const wrapper = document.createElement('div');
    wrapper.className = 'mpv-select-wrapper';

    const select = document.createElement('select');
    select.className = 'mpv-select-control';
    select.id = `mystremio-select-${cfg.id}`;

    const currentVal = localStorage.getItem(cfg.key) || cfg.default;

    for (const opt of cfg.options) {
      const option = document.createElement('option');
      option.value = opt.value;
      option.textContent = opt.label;
      if (opt.value === currentVal) {
        option.selected = true;
      }
      select.appendChild(option);
    }

    select.addEventListener('change', (e) => {
      const val = e.target.value;
      localStorage.setItem(cfg.key, val);
      try {
        cfg.onChange(val);
      } catch (err) {
        console.error(`[MpvSettingsBridge] Error applying ${cfg.id}`, err);
      }
    });

    wrapper.appendChild(select);
    row.append(info, wrapper);
    return row;
  }

  // Once per start: mpv forgets these when the app quits.
  function applySavedSettings() {
    for (const cfg of ALL_SETTINGS) {
      const saved = localStorage.getItem(cfg.key) || cfg.default;
      if (saved !== cfg.default) cfg.onChange(saved);
    }
  }

  function injectMpvSection() {
    if (document.getElementById(SECTION_ID)) return;

    const targetContainer =
      document.getElementById('mystremio-settings-section') ||
      document.querySelector('[data-mystremio-quick-section="1"]') ||
      document.querySelector('[class*="settings-content"] [class*="sections-container"]') ||
      document.querySelector('[class*="sections-container"]');

    if (!targetContainer) return;

    const section = document.createElement('div');
    section.id = SECTION_ID;

    const title = document.createElement('div');
    title.className = 'mpv-section-header';
    title.textContent = 'MPV Video Processing';
    section.appendChild(title);

    for (const cfg of ALL_SETTINGS) {
      const row = createSettingRow(cfg);
      section.appendChild(row);
    }

    targetContainer.appendChild(section);
    console.info('[StremioCustom] All input.conf features exposed in native-styled Settings UI.');
  }

  function injectMpvVersionSidebar() {
    const existingMpv = document.getElementById('mystremio-mpv-cli-version');
    if (existingMpv) return;

    const labels = document.querySelectorAll('[class*="version-info-label"], [class*="info-label"]');
    let shellVersionEl = null;

    for (const el of labels) {
      if (el.textContent.includes('Shell Version') || el.textContent.includes('Server Version')) {
        shellVersionEl = el;
        break;
      }
    }

    if (shellVersionEl && shellVersionEl.parentElement) {
      const parent = shellVersionEl.parentElement;

      // Line 5: MPV Version
      const mpvCliEl = document.createElement('div');
      mpvCliEl.id = 'mystremio-mpv-cli-version';
      mpvCliEl.className = shellVersionEl.className + ' mystremio-mpv-sidebar-line';
      mpvCliEl.textContent = `MPV Version: ${MPV_CLI_VERSION}`;

      // Line 6: libmpv Version
      const libmpvEl = document.createElement('div');
      libmpvEl.id = 'mystremio-libmpv-version';
      libmpvEl.className = shellVersionEl.className + ' mystremio-mpv-sidebar-line';
      libmpvEl.textContent = `libmpv Version: ${LIBMPV_VERSION}`;

      parent.appendChild(mpvCliEl);
      parent.appendChild(libmpvEl);
      console.info('[StremioCustom] Split MPV & libmpv version lines injected into Settings sidebar.');
    }
  }

  function checkAndInject() {
    if (!isSettingsPage()) return;
    injectStyles();
    injectMpvSection();
    injectMpvVersionSidebar();
  }

  window.__stremioCustomMpvSettingsBridgeEnsure = checkAndInject;

  window.addEventListener('hashchange', checkAndInject);
  document.addEventListener('stremio-custom-bootstrap-ready', checkAndInject);
  document.addEventListener('stremio-custom-route-change', checkAndInject);

  const observer = new MutationObserver(() => {
    if (!isSettingsPage()) return;
    checkAndInject();
  });

  const boot = () => {
    const root = document.body || document.documentElement;
    if (!root) {
      setTimeout(boot, 200);
      return;
    }
    observer.observe(root, { childList: true, subtree: true });
    checkAndInject();
  };
  boot();
  applySavedSettings();

  console.info('[StremioCustom] All input.conf features & split version lines ready.');
})();
