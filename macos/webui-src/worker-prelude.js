/* mystremio-metadata-meta-gate-worker */
(function () {
  if (self.__mystremioMetadataMetaGateWorker) return;
  self.__mystremioMetadataMetaGateWorker = true;
  var CHANNEL = "mystremio-metadata-meta-gate";
  var explicit = false;
  var allowCinemeta = true;
  var transports = [];
  var synced = false;

  function normalizeBase(url) {
    var raw = String(url || "").trim();
    if (!raw) return "";
    try {
      var u = new URL(raw, self.location && self.location.href);
      u.hash = "";
      u.search = "";
      var path = u.pathname.replace(/\/manifest\.json$/i, "");
      if (!path) path = "/";
      u.pathname = path.replace(/\/+$/, "") || "/";
      var href = u.href;
      if (href.endsWith("/") && u.pathname !== "/") href = href.replace(/\/+$/, "");
      return href;
    } catch (_) {
      return raw.replace(/\/manifest\.json(?:\?.*)?$/i, "").replace(/\/+$/, "");
    }
  }

  function isManifest(url) {
    return /\/manifest\.json(?:\?|$|#)/i.test(String(url || ""));
  }

  function isMeta(url) {
    return /\/metas?\//i.test(String(url || "")) && !isManifest(url);
  }

  function isCinemeta(url) {
    return /cinemeta\.strem\.io/i.test(String(url || ""));
  }

  function isKitsu(url) {
    return /kitsu/i.test(String(url || ""));
  }

  function matchesAllowed(url) {
    var target = String(url || "");
    for (var i = 0; i < transports.length; i++) {
      var base = transports[i];
      if (!base) continue;
      if (target === base) return true;
      if (target.indexOf(base + "/") === 0) return true;
    }
    return false;
  }

  function shouldBlock(url) {
    if (!isMeta(url)) return false;
    if (isKitsu(url)) return false;
    if (!synced) return isCinemeta(url);
    if (!explicit) return false;
    if (isCinemeta(url)) {
      if (allowCinemeta) return false;
      if (transports.length === 0) return false;
      return true;
    }
    if (matchesAllowed(url)) return false;
    return true;
  }

  if (typeof self.fetch === "function") {
    var originalFetch = self.fetch.bind(self);
    self.fetch = function (input, init) {
      var url =
        typeof input === "string"
          ? input
          : input && typeof input === "object" && "url" in input
            ? String(input.url)
            : String(input || "");
      if (shouldBlock(url)) {
        return Promise.resolve(new Response('{"error":"mystremio-meta-gated"}', {
          status: 404,
          headers: { "Content-Type": "application/json" }
        }));
      }
      return originalFetch(input, init);
    };
  }

  try {
    var ch = new BroadcastChannel(CHANNEL);
    var syncAttempts = 0;
    ch.onmessage = function (ev) {
      var data = (ev && ev.data) || {};
      if (data.type === "sync") {
        explicit = Boolean(data.explicit);
        transports = [];
        var list = Array.isArray(data.transports) ? data.transports : [];
        for (var i = 0; i < list.length; i++) {
          var b = normalizeBase(list[i]);
          if (b) transports.push(b);
        }
        allowCinemeta = data.allowCinemeta !== false;
        if (explicit && transports.length === 0) allowCinemeta = true;
        synced = true;
      }
    };
    function requestSync() {
      try {
        ch.postMessage({ type: "request-sync" });
      } catch (_) {}
    }
    requestSync();
    var syncTimer = setInterval(function () {
      syncAttempts += 1;
      if (synced) {
        clearInterval(syncTimer);
        return;
      }
      if (syncAttempts > 20) {
        clearInterval(syncTimer);
        synced = true;
        explicit = false;
        return;
      }
      requestSync();
    }, 250);
  } catch (_) {}
})();

/* mystremio-addon-soft-disable-worker */
(function () {
  if (self.__mystremioAddonSoftDisableWorker) return;
  self.__mystremioAddonSoftDisableWorker = true;
  var CHANNEL = "mystremio-disabled-addons";
  var bases = [];

  function normalizeBase(url) {
    var raw = String(url || "").trim();
    if (!raw) return "";
    try {
      var u = new URL(raw, self.location && self.location.href);
      u.hash = "";
      u.search = "";
      var path = u.pathname.replace(/\/manifest\.json$/i, "");
      if (!path) path = "/";
      u.pathname = path.replace(/\/+$/, "") || "/";
      var href = u.href;
      if (href.endsWith("/") && u.pathname !== "/") href = href.replace(/\/+$/, "");
      return href;
    } catch (_) {
      return raw.replace(/\/manifest\.json(?:\?.*)?$/i, "").replace(/\/+$/, "");
    }
  }

  function matchesDisabled(href) {
    var target = String(href || "");
    if (!target) return false;
    for (var i = 0; i < bases.length; i++) {
      var base = bases[i];
      if (!base) continue;
      if (target === base) return true;
      if (target.indexOf(base + "/") === 0) return true;
    }
    return false;
  }

  function shouldBlock(url) {
    try {
      var u = new URL(String(url || ""), self.location && self.location.href);
      return matchesDisabled(u.href);
    } catch (_) {
      return matchesDisabled(String(url || ""));
    }
  }

  function isManifest(url) {
    return /\/manifest\.json(?:\?|$|#)/i.test(String(url || ""));
  }

  function isResource(url) {
    return /\/(?:stream|catalog|meta|subtitle)s?\//i.test(String(url || ""));
  }

  function emptyBody(url) {
    var target = String(url || "");
    if (/\/(?:stream)s?\//i.test(target)) return '{"streams":[]}';
    if (/\/(?:catalog)s?\//i.test(target)) return '{"metas":[]}';
    if (/\/(?:meta)s?\//i.test(target)) return '{"meta":null}';
    if (/\/(?:subtitle)s?\//i.test(target)) return '{"subtitles":[]}';
    return "{}";
  }

  if (typeof self.fetch === "function") {
    var originalFetch = self.fetch.bind(self);
    self.fetch = function (input, init) {
      var url =
        typeof input === "string"
          ? input
          : input && typeof input === "object" && "url" in input
            ? String(input.url)
            : String(input || "");
      if (shouldBlock(url)) {
        if (isResource(url) && !isManifest(url)) {
          return Promise.resolve(new Response(emptyBody(url), {
            status: 200,
            headers: { "Content-Type": "application/json" }
          }));
        }
        return Promise.reject(new TypeError("Failed to fetch"));
      }
      return originalFetch(input, init);
    };
  }

  try {
    var ch = new BroadcastChannel(CHANNEL);
    var synced = false;
    var syncAttempts = 0;
    ch.onmessage = function (ev) {
      var data = (ev && ev.data) || {};
      if (data.type === "sync" && Array.isArray(data.urls)) {
        bases = [];
        for (var i = 0; i < data.urls.length; i++) {
          var b = normalizeBase(data.urls[i]);
          if (b) bases.push(b);
        }
        synced = true;
      }
    };
    function requestSync() {
      try {
        ch.postMessage({ type: "request-sync" });
      } catch (_) {}
    }
    requestSync();
    // Retry briefly so early core fetches see the disabled list after main hydrates.
    var syncTimer = setInterval(function () {
      syncAttempts += 1;
      if (synced || syncAttempts > 20) {
        clearInterval(syncTimer);
        return;
      }
      requestSync();
    }, 250);
  } catch (_) {}
})();
