(function () {
  'use strict';

  // Applies the interface scale. The setting itself is on the MyStremio settings page.
  if (window.StremioCustomUiScale) return;

  const STORAGE_KEY = 'stremio-custom-ui-scale-percent';
  const SCALE_OPTIONS = [75, 100, 125, 150, 175, 200];
  const DEFAULT_PERCENT = 100;

  let applyPromise = null;

  function api() {
    return window.StremioCustomAPI || window.StremioEnhancedAPI;
  }

  function helpers() {
    return window.StremioCustom?.helpers || {};
  }

  /**
   * Snaps a value to the nearest supported 25% UI scale step.
   * @param {unknown} value Raw stored or user input.
   * @returns {number}
   */
  function normalizePercent(value) {
    const num = Number(value);
    if (!Number.isFinite(num)) return DEFAULT_PERCENT;
    let closest = DEFAULT_PERCENT;
    let bestDelta = Infinity;
    for (const option of SCALE_OPTIONS) {
      const delta = Math.abs(option - num);
      if (delta < bestDelta) {
        bestDelta = delta;
        closest = option;
      }
    }
    return closest;
  }

  /**
   * Writes the UI scale percentage to localStorage.
   * @param {number} percent
   */
  function writeStoredPercent(percent) {
    try {
      localStorage.setItem(STORAGE_KEY, String(normalizePercent(percent)));
    } catch (_) {}
  }

  /**
   * Applies the UI scale via the shell (WebView2 zoom factor).
   * @param {number} percent
   * @returns {Promise<number>}
   */
  function applyUiScale(percent) {
    const normalized = normalizePercent(percent);
    writeStoredPercent(normalized);

    const client = api();
    if (!client?.invoke) return Promise.resolve(normalized);
    if (applyPromise) return applyPromise;

    applyPromise = client
      .invoke('set-ui-scale', { percent: normalized })
      .then((result) => {
        const applied = normalizePercent(result);
        writeStoredPercent(applied);
        helpers().persistUserPreferences?.();
        return applied;
      })
      .catch(() => normalized)
      .finally(() => {
        applyPromise = null;
      });
    return applyPromise;
  }

  window.StremioCustomUiScale = { applyUiScale };

  // The shell adapted the scale for another display.
  document.addEventListener('stremio-custom-ui-scale-changed', (event) => {
    writeStoredPercent(event?.detail?.percent);
    helpers().persistUserPreferences?.();
  });
})();
