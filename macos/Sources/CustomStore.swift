import Foundation

/// Files behind the plugin API: plugins, themes, their settings, and the user's
/// preferences. Port of `custom_api/{paths,storage,api_keys}.rs`.
///
/// Preferences can hold API keys and the Stremio session, so the folder is only
/// readable by the user (0700) and so are the files written here (0600).
final class CustomStore {
    typealias Object = [String: Any]

    let root: URL, plugins: URL, themes: URL, shaders: URL
    let bundledPlugins: URL, bundledThemes: URL
    private let bundled: URL
    private let fm = FileManager.default
    private let lock = NSRecursiveLock()
    private var schemas = [String: Any]()

    private static let js = ".plugin.js", config = ".plugin.json", schema = ".plugin.schema.json"
    static let uiScales = [75, 100, 125, 150, 175, 200]

    init(root: URL, bundled: URL, shaders: URL) {
        self.root = root
        self.bundled = bundled
        self.shaders = shaders
        plugins = root.appendingPathComponent("plugins", isDirectory: true)
        themes = root.appendingPathComponent("themes", isDirectory: true)
        bundledPlugins = bundled.appendingPathComponent("plugins", isDirectory: true)
        bundledThemes = bundled.appendingPathComponent("themes", isDirectory: true)
        for dir in [root, plugins, themes] {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
        syncBundled()
        schemas = diskSchemas()
    }

    private func locked<T>(_ body: () throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try body()
    }

    // MARK: Files

    private func write(_ object: Any, to url: URL) {
        guard let data = try? JSONSerialization.data(
            withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .fragmentsAllowed]) else { return }
        try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Private from the first byte, then moved into place in one step.
        let tmp = url.appendingPathExtension("tmp")
        try? fm.removeItem(at: tmp)
        guard fm.createFile(atPath: tmp.path, contents: data, attributes: [.posixPermissions: 0o600]),
              rename(tmp.path, url.path) == 0 else {
            Log.error("[MYSTREMIO]: Could not save \(url.lastPathComponent)")
            try? fm.removeItem(at: tmp)
            return
        }
    }

    private func readObject(_ url: URL) -> Object {
        (try? Data(contentsOf: url)).flatMap(JSON.parse) as? Object ?? [:]
    }

    /// Relative paths of files with this suffix, sorted.
    private func walk(_ dir: URL, _ suffix: String) -> [String] {
        guard let e = fm.enumerator(atPath: dir.path) else { return [] }
        return e.compactMap { $0 as? String }.filter { $0.hasSuffix(suffix) }.sorted()
    }

    /// Copies new and changed bundled plugins and themes. A plugin the user deleted stays deleted.
    private func syncBundled() {
        let stateFile = root.appendingPathComponent("plugin-sync.json")
        let state = readObject(stateFile)
        var seen = Set(state["seen"] as? [String] ?? walk(plugins, Self.js).map(Self.stem))
        var removed = Set(state["removed"] as? [String] ?? []).intersection(seen)

        // Decide per plugin first, so a plugin's schema follows its script.
        var skip = Set<String>()
        for rel in walk(bundledPlugins, Self.js) {
            let stem = Self.stem(rel)
            if fm.fileExists(atPath: plugins.appendingPathComponent(rel).path) {
                removed.remove(stem)
            } else if seen.contains(stem) {
                removed.insert(stem)
                skip.insert(stem)
            }
            seen.insert(stem)
        }
        for rel in walk(bundledPlugins, Self.js) + walk(bundledPlugins, Self.schema) where !skip.contains(Self.stem(rel)) {
            copyIfChanged(bundledPlugins.appendingPathComponent(rel), plugins.appendingPathComponent(rel))
        }
        for rel in walk(bundledThemes, ".css") {
            copyIfChanged(bundledThemes.appendingPathComponent(rel), themes.appendingPathComponent(rel))
        }
        write(["seen": seen.sorted(), "removed": removed.sorted()], to: stateFile)
    }

    private func copyIfChanged(_ from: URL, _ to: URL) {
        if fm.contentsEqual(atPath: from.path, andPath: to.path) { return }
        guard let data = try? Data(contentsOf: from) else { return }
        try? fm.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: to, options: .atomic)
    }

    private static func stem(_ rel: String) -> String {
        for s in [schema, config, js] where rel.hasSuffix(s) { return String(rel.dropLast(s.count)) }
        return rel
    }

    /// Resolves a path under `base`, refusing anything that would leave it (`..`, links).
    private func inside(_ base: URL, _ relative: String) -> URL? {
        let parts = relative.split(separator: "/", omittingEmptySubsequences: false)
        guard !relative.isEmpty, !relative.contains("\0"), !relative.contains("\\"),
              !parts.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) else { return nil }
        let url = base.appendingPathComponent(relative).resolvingSymlinksInPath()
        let top = base.resolvingSymlinksInPath().path
        guard url.path.hasPrefix(top + "/"), fm.fileExists(atPath: url.path) else { return nil }
        return url
    }

    private func isDirectory(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
    }

    /// Only the app's own folders may be opened in Finder.
    func allowedFolder(_ path: String) -> URL? {
        guard path.hasPrefix("/") else { return nil }
        let url = URL(fileURLWithPath: path).resolvingSymlinksInPath()
        guard isDirectory(url) else { return nil }
        let ok = [root, bundled, shaders].map { $0.resolvingSymlinksInPath().path }
            .contains { url.path == $0 || url.path.hasPrefix($0 + "/") }
        return ok ? url : nil
    }

    // MARK: Plugins and themes

    func listPlugins() -> [String] { walk(plugins, Self.js) }

    /// Loose .css files, and folders that contain one.
    func listThemes() -> [String] {
        ((try? fm.contentsOfDirectory(at: themes, includingPropertiesForKeys: [.isDirectoryKey])) ?? [])
            .filter { isDirectory($0) ? !cssFiles($0).isEmpty : $0.pathExtension == "css" }
            .map(\.lastPathComponent).sorted()
    }

    private func cssFiles(_ dir: URL) -> [URL] {
        func rank(_ n: String) -> Int {
            n == "theme.css" ? 0 : n.hasSuffix(".theme.css") ? 1 : (n == "main.css" || n == "style.css") ? 2 : 3
        }
        return ((try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "css" }
            .sorted {
                let a = $0.lastPathComponent.lowercased(), b = $1.lastPathComponent.lowercased()
                return (rank(a), a) < (rank(b), b)
            }
    }

    func readTheme(_ name: String) -> String? {
        guard let url = inside(themes, name) else { return nil }
        guard isDirectory(url) else {
            return url.pathExtension == "css" ? try? String(contentsOf: url, encoding: .utf8) : nil
        }
        let css = cssFiles(url).compactMap { f in
            (try? String(contentsOf: f, encoding: .utf8)).map { "\n/* --- Asset: \(f.lastPathComponent) --- */\n\($0)\n" }
        }.joined()
        return css.isEmpty ? nil : css
    }

    private func asset(_ ref: String) -> URL? {
        if let url = inside(plugins, ref) ?? inside(themes, ref) { return isDirectory(url) ? nil : url }
        guard let file = ref.split(separator: "/").last.map(String.init), !ref.contains("..") else { return nil }
        for (base, suffix) in [(plugins, Self.js), (themes, ".theme.css")] {
            if let hit = walk(base, suffix).first(where: { ($0 as NSString).lastPathComponent == file }) {
                return inside(base, hit)
            }
        }
        return nil
    }

    func readAsset(_ ref: String) -> String? {
        guard let url = asset(ref), url.path.hasSuffix(Self.js) || url.pathExtension == "css" else { return nil }
        return try? String(contentsOf: url, encoding: .utf8)
    }

    func metadata(_ ref: String) -> Object? {
        guard let url = asset(ref), let text = readAsset(ref) else { return nil }
        let lines = text.components(separatedBy: .newlines).prefix(40).map {
            $0.trimmingCharacters(in: CharacterSet(charactersIn: " \t*/"))
        }
        func tag(_ name: String) -> String? {
            lines.first { $0.hasPrefix("@\(name) ") }
                .map { String($0.dropFirst(name.count + 2)).trimmingCharacters(in: .whitespaces) }
        }
        return ["name": tag("name") ?? url.lastPathComponent, "description": tag("description") ?? "",
                "version": tag("version") ?? "0.0.0", "author": tag("author") ?? "Unknown",
                "category": tag("category") ?? ""]
    }

    // MARK: Plugin settings

    /// Plugin names become file names, so nothing that could form a path is accepted.
    private static func validName(_ name: String) -> Bool {
        !name.isEmpty && name.count <= 80 && !name.hasPrefix(".")
            && name.unicodeScalars.allSatisfy { $0.isASCII && ($0.properties.isAlphabetic || ("0"..."9").contains($0) || "-_.".unicodeScalars.contains($0)) }
    }

    /// The file sits next to the plugin's script, whichever category folder that is in.
    private func file(_ plugin: String, _ suffix: String) -> URL? {
        guard Self.validName(plugin) else { return nil }
        for s in [suffix, Self.js] {
            if let hit = walk(plugins, s).first(where: { ($0 as NSString).lastPathComponent == plugin + s }) {
                return plugins.appendingPathComponent(hit).deletingLastPathComponent().appendingPathComponent(plugin + suffix)
            }
        }
        return plugins.appendingPathComponent("player/\(plugin)\(suffix)")
    }

    func pluginConfig(_ plugin: String) -> Object {
        locked { file(plugin, Self.config).map(readObject) ?? [:] }
    }

    func savePluginSetting(_ plugin: String, _ key: String, _ value: Any) throws -> Object {
        try locked {
            guard let url = file(plugin, Self.config), !key.isEmpty else { throw APIError("Invalid plugin name or key.") }
            var config = readObject(url)
            config[key] = value
            write(config, to: url)
            return config
        }
    }

    /// Plugin settings with the shared API keys filled in.
    func pluginConfigWithKeys(_ plugin: String) -> Object {
        var config = pluginConfig(plugin)
        for field in fields(plugin) {
            guard let key = field["key"] as? String, APIKeys.isKeyField(key) else { continue }
            let v = apiKey(APIKeys.service(for: key))
            config[key] = v.isEmpty ? NSNull() : v
        }
        return config
    }

    private func diskSchemas() -> [String: Any] {
        var out = [String: Any]()
        for rel in walk(plugins, Self.schema) {
            guard var data = try? Data(contentsOf: plugins.appendingPathComponent(rel)) else { continue }
            if data.starts(with: [0xEF, 0xBB, 0xBF]) { data = data.dropFirst(3) }
            if let v = JSON.parse(Data(data)) { out[(Self.stem(rel) as NSString).lastPathComponent] = v }
        }
        return out
    }

    private func fields(_ plugin: String) -> [Object] {
        locked { (schemas[plugin] ?? diskSchemas()[plugin]) as? [Object] ?? [] }
    }

    func registerSchema(_ plugin: String, _ schema: Any?) -> Bool {
        locked {
            guard let schema = schema as? [Any], let url = file(plugin, Self.schema) else { return false }
            schemas[plugin] = schema
            write(schema, to: url)
            return true
        }
    }

    func registeredSchema(_ plugin: String) -> Any? { locked { schemas[plugin] } }
    func clearSchema(_ plugin: String) -> Bool { locked { schemas.removeValue(forKey: plugin) != nil } }

    // MARK: Preferences

    private var preferencesFile: URL { root.appendingPathComponent("settings.json") }

    func preferences() -> Object {
        locked {
            guard let data = try? Data(contentsOf: preferencesFile) else { return Self.normalize([:], fresh: true) }
            if let o = JSON.parse(data) as? Object { return Self.normalize(o) }
            let backup = root.appendingPathComponent("settings.json.corrupt-\(Int(Date().timeIntervalSince1970))")
            try? fm.moveItem(at: preferencesFile, to: backup)
            Log.error("[MYSTREMIO]: settings.json was damaged; kept as \(backup.lastPathComponent) and reset")
            return Self.normalize([:], fresh: true)
        }
    }

    /// What page scripts may see: everything except the stored Stremio session.
    func publicPreferences() -> Object {
        var p = preferences()
        p["authProfile"] = nil
        return p
    }

    /// Callers often leave these fields out; that means "unchanged", not "clear".
    func savePreferences(_ incoming: Object) {
        locked {
            var merged = incoming
            let current = preferences()
            if (merged["apiKeys"] as? Object)?.isEmpty ?? true { merged["apiKeys"] = current["apiKeys"] }
            for key in ["uiScaleByMonitor", "uiScaleAdaptedMonitors"] where merged[key] == nil { merged[key] = current[key] }
            write(Self.normalize(merged), to: preferencesFile)
        }
    }

    private func update(_ key: String, _ value: Any) {
        locked {
            var p = preferences()
            p[key] = value
            write(Self.normalize(p), to: preferencesFile)
        }
    }

    static func normalize(_ v: Object, fresh: Bool = false) -> Object {
        func obj(_ k: String) -> Object { v[k] as? Object ?? [:] }
        func text(_ o: Object, _ k: String, _ d: String = "") -> String { o[k] as? String ?? d }
        func flag(_ o: Object, _ k: String, _ d: Bool) -> Bool { JSON.bool(o[k]) ?? d }
        let discord = obj("discordPresence"), library = obj("library"), language = obj("language"), onboarding = obj("onboarding")
        let preload = text(v, "preload").trimmingCharacters(in: .whitespaces)
        let disabled = Set((v["disabledAddonUrls"] as? [Any] ?? []).compactMap { $0 as? String }.map(addonBase).filter { !$0.isEmpty })
        return [
            "enabledPlugins": v["enabledPlugins"] as? [Any] ?? [],
            "currentTheme": text(v, "currentTheme", fresh ? "liquid-glass.theme.css" : ""),
            "autoskip": normalizeAutoskip(obj("autoskip")),
            "metadataAddon": text(v, "metadataAddon"),
            "disabledAddonUrls": disabled.sorted(),
            "preload": preload.isEmpty ? "120" : preload,
            "volume": normalizeVolume(obj("volume")),
            "discordPresence": ["enabled": flag(discord, "enabled", false), "showPaused": flag(discord, "showPaused", true),
                                "showMenu": flag(discord, "showMenu", true)],
            "library": ["foldersRaw": text(library, "foldersRaw", "[]"), "activeFolderId": text(library, "activeFolderId")],
            "language": ["favAudio": language["favAudio"] as? [Any] ?? [], "activeAudio": text(language, "activeAudio"),
                         "favSubs": language["favSubs"] as? [Any] ?? [], "activeSubs": text(language, "activeSubs")],
            "onboarding": ["tmdbNoticeShown": flag(onboarding, "tmdbNoticeShown", false),
                           "defaultsApplied": flag(onboarding, "defaultsApplied", false)],
            "authProfile": text(v, "authProfile").trimmingCharacters(in: .whitespacesAndNewlines),
            "uiScale": normalizeScale(JSON.double(v["uiScale"], strings: true) ?? 100),
            "uiScaleByMonitor": obj("uiScaleByMonitor"),
            "uiScaleAdaptedMonitors": v["uiScaleAdaptedMonitors"] as? [Any] ?? [],
            "apiKeys": obj("apiKeys").mapValues { ($0 as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines) },
        ]
    }

    /// Disabled add-ons are stored without `/manifest.json` or a query.
    private static func addonBase(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespaces)
        if let q = s.firstIndex(of: "?") { s = String(s[..<q]) }
        while s.hasSuffix("/") { s.removeLast() }
        if s.lowercased().hasSuffix("/manifest.json") { s.removeLast("/manifest.json".count) }
        while s.hasSuffix("/") { s.removeLast() }
        return s
    }

    private static func normalizeAutoskip(_ o: Object) -> Object {
        Dictionary(uniqueKeysWithValues: ["intro", "credits", "recap", "preview"].map { ($0, JSON.bool(o[$0]) ?? false) })
    }

    private static func normalizeVolume(_ o: Object) -> Object {
        ["level": JSON.double(o["level"]).map { min(200, max(0, $0)).rounded() } ?? NSNull(),
         "muted": JSON.bool(o["muted"]) ?? NSNull()]
    }

    static func normalizeScale(_ percent: Double) -> Int {
        uiScales.min { abs(Double($0) - percent) < abs(Double($1) - percent) } ?? 100
    }

    func uiScale() -> Int { preferences()["uiScale"] as? Int ?? 100 }

    func saveUIScale(_ percent: Double) -> Int {
        let v = Self.normalizeScale(percent)
        update("uiScale", v)
        return v
    }

    func autoskip() -> Object { locked { Self.normalizeAutoskip(readObject(root.appendingPathComponent("autoskip.json"))) } }
    func saveAutoskip(_ o: Object) { locked { write(Self.normalizeAutoskip(o), to: root.appendingPathComponent("autoskip.json")) } }
    func playerVolume() -> Object { locked { Self.normalizeVolume(readObject(root.appendingPathComponent("player-volume.json"))) } }
    func savePlayerVolume(_ o: Object) { locked { write(Self.normalizeVolume(o), to: root.appendingPathComponent("player-volume.json")) } }
    func languageNames() -> Object { readObject(bundled.appendingPathComponent("languageNames.json")) }

    // MARK: API keys (one shared key per service)

    func apiKey(_ service: String) -> String { (preferences()["apiKeys"] as? [String: String])?[service] ?? "" }

    func setAPIKey(_ service: String, _ value: String) -> String {
        locked {
            let v = value.trimmingCharacters(in: .whitespacesAndNewlines)
            var keys = preferences()["apiKeys"] as? [String: String] ?? [:]
            keys[service] = v
            update("apiKeys", keys)
            return v
        }
    }

    func plugins(using service: String) -> [String] {
        let all = locked { Array(schemas.keys) }
        return all.filter { p in
            fields(p).contains { ($0["key"] as? String).map { APIKeys.isKeyField($0) && APIKeys.service(for: $0) == service } ?? false }
        }.sorted()
    }

    func apiKeyServices() -> [Object] {
        let all: [String: Any] = locked { schemas = diskSchemas().merging(schemas) { disk, _ in disk }; return schemas }
        var out = [String: (label: String, docs: String, keys: [String], usedBy: [String])]()
        for plugin in all.keys.sorted() {
            let ref = listPlugins().first { ($0 as NSString).lastPathComponent == plugin + Self.js }
            let display = ref.flatMap { metadata($0)?["name"] as? String } ?? plugin
            for field in fields(plugin) {
                guard let key = field["key"] as? String, APIKeys.isKeyField(key) else { continue }
                let id = APIKeys.service(for: key)
                var s = out[id] ?? (APIKeys.label(id, field["label"] as? String), APIKeys.docs[id] ?? "", [], [])
                if !s.keys.contains(key) { s.keys.append(key) }
                if !s.usedBy.contains(display) { s.usedBy.append(display) }
                out[id] = s
            }
        }
        return out.keys.sorted().map { id in
            let s = out[id]!, value = apiKey(id)
            return ["id": id, "label": s.label, "docsUrl": s.docs, "fieldKeys": s.keys, "usedBy": s.usedBy,
                    "value": value, "isSet": !value.isEmpty]
        }
    }

    func apiKeyStatus(_ plugin: String) -> [Object] {
        var seen = Set<String>()
        return fields(plugin).compactMap { field in
            guard let key = field["key"] as? String, APIKeys.isKeyField(key) else { return nil }
            let id = APIKeys.service(for: key)
            guard seen.insert(id).inserted else { return nil }
            return ["serviceId": id, "fieldKey": key, "label": APIKeys.label(id, field["label"] as? String),
                    "isSet": !apiKey(id).isEmpty]
        }
    }

    // MARK: Page start-up

    /// Runs before the web UI: puts saved settings back into localStorage when they are missing.
    func restoreScript() -> String {
        let p = preferences()
        func obj(_ k: String) -> Object { p[k] as? Object ?? [:] }
        var put = [String: String]()
        func text(_ key: String, _ v: Any?) { if let s = v as? String, !s.isEmpty { put[key] = s } }
        func list(_ key: String, _ v: Any?) { if let a = v as? [Any], !a.isEmpty { put[key] = JSON.string(a) } }

        put["enabledPlugins"] = JSON.string(p["enabledPlugins"] ?? [])
        put["stremio-custom-disabled-addon-urls"] = JSON.string(p["disabledAddonUrls"] ?? [])
        put["stremio-custom-ui-scale-percent"] = String(uiScale())
        text("currentTheme", p["currentTheme"])
        text("stremio-custom-metadata-addon", p["metadataAddon"])
        text("stremio-custom-preload-secs", p["preload"])
        if let level = JSON.double(obj("volume")["level"]) { put["stremio-custom-player-volume"] = String(Int(level)) }
        if let muted = JSON.bool(obj("volume")["muted"]) { put["stremio-custom-player-muted"] = String(muted) }
        for (k, v) in obj("autoskip") { put["stremio-custom-autoskip-\(k)"] = String(JSON.bool(v) ?? false) }
        for (k, name) in [("enabled", "enabled"), ("showPaused", "show-paused"), ("showMenu", "show-menu")] {
            put["stremio-custom-discord-rp-\(name)"] = String(JSON.bool(obj("discordPresence")[k]) ?? false)
        }
        if let folders = obj("library")["foldersRaw"] as? String, folders != "[]" { text("stremio-custom-library-folders", folders) }
        text("stremio-custom-library-active-folder", obj("library")["activeFolderId"])
        list("stremio-custom-fav-audio", obj("language")["favAudio"])
        list("stremio-custom-fav-subs", obj("language")["favSubs"])
        text("stremio-custom-active-audio", obj("language")["activeAudio"])
        text("stremio-custom-active-subs", obj("language")["activeSubs"])
        if JSON.bool(obj("onboarding")["tmdbNoticeShown"]) == true { put["stremio-custom-tmdb-notice-shown-v211d"] = "true" }
        if JSON.bool(obj("onboarding")["defaultsApplied"]) == true { put["stremio-custom-defaults-applied-v211a"] = "true" }
        if let keys = p["apiKeys"] as? [String: String], !keys.isEmpty { put["stremio-custom-api-keys"] = JSON.string(keys) }

        return """
        (function(){try{
          if(window.top!==window||window.__stremioEarlyStorageRestore)return;
          window.__stremioEarlyStorageRestore=true;
          var auth=\(JSON.string(p["authProfile"] ?? "")),restore=\(JSON.string(put));
          var signedIn=false;
          try{var cur=JSON.parse(localStorage.getItem('profile')||'null');signedIn=!!(cur&&cur.auth&&cur.auth.key);}catch(_){}
          if(auth&&!signedIn)localStorage.setItem('profile',auth);
          var force={'stremio-custom-ui-scale-percent':1,'stremio-custom-api-keys':1};
          Object.keys(restore).forEach(function(k){
            if(force[k]||localStorage.getItem(k)===null)localStorage.setItem(k,restore[k]);
          });
          var disk=JSON.parse(restore.enabledPlugins);
          if(disk.length)localStorage.setItem('enabledPlugins',restore.enabledPlugins);
        }catch(e){console.warn('[StremioCustom] storage restore failed',e);}})();
        """
    }
}

/// Which plugin settings are API keys, and which service each belongs to.
enum APIKeys {
    static func isKeyField(_ key: String) -> Bool {
        let k = key.lowercased()
        return k.contains("apikey") || k.contains("api_key") || k.hasSuffix("token")
    }

    static func service(for key: String) -> String {
        let k = key.lowercased()
        for s in ["tmdb", "rpdb", "trakt", "mdblist"] where k.contains(s) { return s }
        if k.contains("theintrodb") || (k.contains("tidb") && k.contains("api")) { return "theintrodb" }
        if k.contains("introdb") { return "introdb" }
        let id = ["api_key", "apikey", "_", "-"].reduce(k) { $0.replacingOccurrences(of: $1, with: "") }
        return id.isEmpty ? k : id
    }

    private static let labels = [
        "tmdb": "TMDB API Key", "rpdb": "RPDB API Key", "trakt": "Trakt Client ID",
        "mdblist": "MDBList API Key (Ratings)", "theintrodb": "TheIntroDB API Key", "introdb": "IntroDB API Key",
    ]
    static let docs = [
        "tmdb": "https://www.themoviedb.org/settings/api", "rpdb": "https://ratingposterdb.com/",
        "trakt": "https://trakt.tv/oauth/applications", "mdblist": "https://mdblist.com/preferences/",
        "theintrodb": "https://theintrodb.org/docs", "introdb": "https://introdb.app/account",
    ]

    static func label(_ id: String, _ schemaLabel: String?) -> String {
        if let l = labels[id] { return l }
        if let l = schemaLabel?.trimmingCharacters(in: .whitespaces), !l.isEmpty, l.lowercased() != "api key" { return l }
        return id.prefix(1).uppercased() + id.dropFirst() + " API Key"
    }
}
