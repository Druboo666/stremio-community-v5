(function () {
  'use strict';

  if (window.__stremioCustomShortcutsBridge) return;
  window.__stremioCustomShortcutsBridge = true;

  const GROUP_ID = 'mystremio-custom-shortcuts-group';

  function isShortcutsPage() {
    return /#\/settings(?:\/shortcuts)?(?:[/?#]|$)/.test(location.hash || '');
  }

  const CUSTOM_SHORTCUTS = [
    { label: 'Cycle Playback Profile Mode', keys: [['Control', 'Option', 'Shift', 'L']] },
    { label: 'Force Anime Profile', keys: [['Control', 'Option', 'Shift', '1']] },
    { label: 'Force Movie Profile', keys: [['Control', 'Option', 'Shift', '2']] },
    { label: 'Force TV Show Profile', keys: [['Control', 'Option', 'Shift', '3']] },
    { label: 'Force Auto Profile', keys: [['Control', 'Option', 'Shift', '4']] },
    { label: 'Toggle Custom OSD Overlay', keys: [['Control', 'Option', 'Shift', 'O']] },
    { label: 'Toggle Tech Info Panel', keys: [['Control', 'Option', 'Shift', 'T']] },
    { label: 'Next Shader Preset', keys: [['Control', 'Option', 'Shift', 'N']] },
    { label: 'Previous Shader Preset', keys: [['Control', 'Option', 'Shift', 'B']] },
    { label: 'Show Shader Status', keys: [['Control', 'Option', 'Shift', 'F11']] },
    { label: 'Clear GLSL Shaders', keys: [['Control', 'Option', 'Shift', '0']] },
    { label: 'Toggle Smooth Motion', keys: [['Control', 'Option', 'Shift', 'F10']] },
    { label: 'Switch Smooth Motion Engine', keys: [['Control', 'Option', 'Shift', 'F8']] },
    { label: 'Show Smooth Motion Status', keys: [['Control', 'Option', 'Shift', 'F9']] },
    { label: 'Bit-Perfect Audio Passthrough', keys: [['Control', 'Option', 'Shift', 'X']] },
    { label: 'Toggle Smart Intro Marker', keys: [['Control', 'Option', 'Shift', 'K']] },
    { label: 'Perform Smart Intro / Outro Skip', keys: [['Tab']] },
    { label: 'Cycle Subtitle Filter Mode', keys: [['Control', 'Shift', 'G']] },
    { label: 'Toggle Cinema Audio Booster', keys: [['Control', 'Option', 'Shift', 'F1']] }
  ];

  function createComboElement(keysList) {
    const combo = document.createElement('div');
    combo.className = 'combo-i2l7g';

    for (let i = 0; i < keysList.length; i++) {
      const kbd = document.createElement('kbd');
      kbd.textContent = keysList[i];
      combo.appendChild(kbd);

      if (i < keysList.length - 1) {
        const sep = document.createElement('div');
        sep.className = 'separator-uSn0j';
        sep.textContent = '+';
        combo.appendChild(sep);
      }
    }
    return combo;
  }

  function createShortcutRow(cfg) {
    const row = document.createElement('div');
    row.className = 'shortcut-swbky';

    const label = document.createElement('div');
    label.className = 'label-WnVj8';
    label.textContent = cfg.label;

    const combos = document.createElement('div');
    combos.className = 'combos-TF23d';

    for (let i = 0; i < cfg.keys.length; i++) {
      const combo = createComboElement(cfg.keys[i]);
      combos.appendChild(combo);

      if (i < cfg.keys.length - 1) {
        const sep = document.createElement('div');
        sep.className = 'separator-KiYac';
        sep.textContent = 'or';
        combos.appendChild(sep);
      }
    }

    row.append(label, combos);
    return row;
  }

  function injectShortcutsGroup() {
    if (document.getElementById(GROUP_ID)) return;

    // Find the Shortcuts section in Settings content
    const sections = Array.from(document.querySelectorAll('[class*="section-"]'));
    const shortcutsSection = sections.find(s => {
      const label = s.querySelector('[class*="label-"]');
      return label && label.textContent.trim() === 'Shortcuts';
    });

    if (!shortcutsSection) return;

    const group = document.createElement('div');
    group.id = GROUP_ID;
    group.className = 'shortcuts-group-lFLEk shortcuts-group-LbRfT';

    const title = document.createElement('div');
    title.className = 'title-eToYZ';
    title.textContent = 'MyStremio & MPV Enhancements';
    group.appendChild(title);

    const shortcutsList = document.createElement('div');
    shortcutsList.className = 'shortcuts-tQ93G';

    for (const cfg of CUSTOM_SHORTCUTS) {
      const row = createShortcutRow(cfg);
      shortcutsList.appendChild(row);
    }

    group.appendChild(shortcutsList);
    shortcutsSection.appendChild(group);
    console.info('[StremioCustom] MyStremio & MPV Shortcuts injected into Shortcuts section.');
  }

  function checkAndInject() {
    if (!isShortcutsPage()) return;
    injectShortcutsGroup();
  }

  window.__stremioCustomShortcutsBridgeEnsure = checkAndInject;

  window.addEventListener('hashchange', checkAndInject);
  document.addEventListener('stremio-custom-bootstrap-ready', checkAndInject);
  document.addEventListener('stremio-custom-route-change', checkAndInject);

  const observer = new MutationObserver(() => {
    if (!isShortcutsPage()) return;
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

  console.info('[StremioCustom] Shortcuts bridge initialized.');
})();
