// Checks for the MyStremio plugin API. Run with ./test.sh (add "online" to call the real services).
import Foundation

var passed = 0, failed = 0
func check(_ ok: Bool, _ what: String) {
    if ok { passed += 1 } else { failed += 1; print("FAIL: \(what)") }
}

let fm = FileManager.default
let temp = fm.temporaryDirectory.appendingPathComponent("mystremio-tests-\(getpid())").resolvingSymlinksInPath()
defer { try? fm.removeItem(at: temp) }
let root = temp.appendingPathComponent("data"), bundled = temp.appendingPathComponent("bundle"), shaders = temp.appendingPathComponent("shaders")

func write(_ path: String, _ text: String) {
    let url = temp.appendingPathComponent(path)
    try! fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try! text.write(to: url, atomically: true, encoding: .utf8)
}
write("bundle/plugins/meta/demo.plugin.js", "/**\n * @name Demo\n * @description A plugin\n * @version 1.2.0\n * @author Someone\n */\n1;")
write("bundle/plugins/meta/demo.plugin.schema.json", #"\#u{FEFF}[{"key":"tmdbApiKey","label":"Key"},{"key":"size"}]"#)
write("bundle/plugins/player/other.plugin.js", "2;")
write("bundle/themes/demo.theme.css", "a{}")
write("bundle/languageNames.json", #"{"eng":"English"}"#)
write("shaders/x.glsl", "")
write("secret.txt", "secret")
write("secret.css", "secret")
write("data-other/x.css", "secret")

var api = CustomAPI(root: root, bundled: bundled, shaders: shaders)

/// Sends a request like the page does and waits for the reply.
func call(_ method: String, _ params: [String: Any] = [:]) -> [String: Any] {
    var out: [String: Any]?
    api.handle(["stremioCustom": true, "id": 7, "method": method, "params": params]) { r in DispatchQueue.main.async { out = r } }
    let end = Date().addingTimeInterval(40)
    while out == nil && Date() < end { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01)) }
    check(out?["id"] as? Int == 7 && out?["stremioCustom"] as? Bool == true, "\(method) replies with its id")
    check(out.map { JSONSerialization.isValidJSONObject($0) } ?? false, "\(method) reply is valid JSON")
    return out ?? [:]
}
func object(_ method: String, _ params: [String: Any] = [:]) -> [String: Any] { call(method, params)["result"] as? [String: Any] ?? [:] }
func text(_ method: String, _ params: [String: Any] = [:]) -> String? { call(method, params)["result"] as? String }
func isNull(_ method: String, _ params: [String: Any] = [:]) -> Bool { call(method, params)["result"] is NSNull }
func fails(_ method: String, _ params: [String: Any] = [:]) -> Bool { call(method, params)["error"] is String }
func mode(_ url: URL) -> Int { (try? fm.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int) ?? 0 }

// MARK: Plugins and themes
check(object("get-paths")["pluginsPath"] as? String == root.appendingPathComponent("plugins").path, "paths")
check(call("list-plugins")["result"] as? [String] == ["meta/demo.plugin.js", "player/other.plugin.js"], "bundled plugins installed")
check(call("list-themes")["result"] as? [String] == ["demo.theme.css"], "themes listed")
check(text("read-theme", ["fileName": "demo.theme.css"]) == "a{}", "theme read")
check(text("read-plugin", ["fileRef": "meta/demo.plugin.js"])?.contains("@name Demo") == true, "plugin read")
check(text("read-plugin", ["fileRef": "demo.plugin.js"]) != nil, "plugin found by file name")
let meta = object("get-metadata", ["path": "meta/demo.plugin.js"])
check(meta["name"] as? String == "Demo" && meta["version"] as? String == "1.2.0" && meta["author"] as? String == "Someone", "metadata")
check((object("read-language-names"))["eng"] as? String == "English", "language names")

// MARK: Path traversal
try! fm.createSymbolicLink(at: root.appendingPathComponent("themes/link.css"), withDestinationURL: temp.appendingPathComponent("secret.css"))
for bad in ["../../secret.txt", "../../secret.css", "../themes/../../secret.css", "/etc/passwd", temp.path + "/secret.css", "link.css",
            "..", ".", "", "a\0b", "..\\..\\secret.css", "meta/../../../secret.css", "%2e%2e/%2e%2e/secret.css", "../../data-other/x.css"] {
    check(isNull("read-theme", ["fileName": bad]), "read-theme refuses \(bad.debugDescription)")
    check(isNull("read-plugin", ["fileRef": bad]), "read-plugin refuses \(bad.debugDescription)")
    check(isNull("get-metadata", ["path": bad]), "get-metadata refuses \(bad.debugDescription)")
}
check(isNull("read-plugin", ["fileRef": "meta/demo.plugin.schema.json"]), "only scripts and styles are readable")
for bad in ["../x", "a/b", "", ".hidden", "a\\b", "x\0", "ä"] {
    check(fails("save-plugin-setting", ["pluginBaseName": bad, "key": "k", "value": 1]), "setting refused for \(bad.debugDescription)")
    check(call("register-plugin-settings", ["pluginBaseName": bad, "schema": [Any]()])["result"] as? Bool == false, "schema refused for \(bad.debugDescription)")
}
check(api.store.allowedFolder("/etc") == nil && api.store.allowedFolder(root.path + "/../..") == nil, "open-folder stays inside")
check(api.store.allowedFolder(root.path + "-other") == nil, "open-folder checks whole names")
check(api.store.allowedFolder(root.path + "/themes") != nil && api.store.allowedFolder(shaders.path) != nil, "open-folder allows its own")
check(call("open-external-url", ["url": "file:///etc/passwd"])["result"] as? Bool == false, "external file URL refused")
check(call("open-external-url", ["url": "javascript:alert(1)"])["result"] as? Bool == false, "external javascript URL refused")

// MARK: Settings and keys
let saved = call("save-plugin-setting", ["pluginBaseName": "demo", "key": "size", "value": 3])
check(saved["event"] as? String == "on-settings-saved" && (saved["payload"] as? [String: Any])?["size"] as? Int == 3, "setting saved event")
check(call("get-plugin-setting", ["pluginBaseName": "demo", "key": "size"])["result"] as? Int == 3, "setting read back")
check(fm.fileExists(atPath: root.path + "/plugins/meta/demo.plugin.json"), "setting stored beside its plugin")
check(isNull("get-plugin-setting", ["pluginBaseName": "demo", "key": "tmdbApiKey"]), "unset key is null")
let key = call("set-api-key", ["serviceId": "tmdb", "value": " abc "])
check(key["result"] as? String == "abc" && key["pluginBaseNames"] as? [String] == ["demo"], "key saved for its plugins")
check(object("get-plugin-config", ["pluginBaseName": "demo"])["tmdbApiKey"] as? String == "abc", "key shown in config")
check((try? String(contentsOf: root.appendingPathComponent("plugins/meta/demo.plugin.json"), encoding: .utf8))?.contains("abc") == false, "key not in the plugin's file")
check(fails("set-api-key", ["value": "x"]), "key needs a service")
let services = call("list-api-key-services")["result"] as? [[String: Any]] ?? []
check(services.count == 1 && services[0]["label"] as? String == "TMDB API Key" && services[0]["usedBy"] as? [String] == ["Demo"], "key services")
check((call("get-plugin-api-key-status", ["pluginBaseName": "demo"])["result"] as? [[String: Any]])?.first?["isSet"] as? Bool == true, "key status")
check(call("register-plugin-settings", ["pluginBaseName": "other", "schema": [["key": "a"]]])["result"] as? Bool == true, "schema registered")
check((call("get-registered-settings", ["pluginBaseName": "other"])["result"] as? [Any])?.count == 1, "schema read")
check(call("clear-registered-settings", ["pluginBaseName": "other"])["result"] as? Bool == true, "schema cleared")

// MARK: Preferences
_ = call("save-user-preferences", ["enabledPlugins": ["meta/demo.plugin.js"], "authProfile": "{\"auth\":1}", "uiScaleByMonitor": ["a": 125],
                                   "disabledAddonUrls": ["https://x.y/manifest.json?a=1", "https://x.y/"], "preload": "", "volume": ["level": 900.4, "muted": true]])
let prefs = object("get-user-preferences")
check(prefs["authProfile"] == nil, "session is not shown to scripts")
check(api.store.preferences()["authProfile"] as? String == "{\"auth\":1}", "session kept on disk")
check((prefs["apiKeys"] as? [String: String])?["tmdb"] == "abc", "keys survive a save without them")
check(prefs["disabledAddonUrls"] as? [String] == ["https://x.y"], "add-on addresses normalized")
check(prefs["preload"] as? String == "120" && (prefs["volume"] as? [String: Any])?["level"] as? Double == 200, "values limited")
_ = call("save-user-preferences", ["enabledPlugins": [Any]()])
check((object("get-user-preferences")["uiScaleByMonitor"] as? [String: Any])?["a"] as? Int == 125, "scale map survives")
check(mode(root) == 0o700 && mode(root.appendingPathComponent("settings.json")) == 0o600, "private file modes")
check(mode(root.appendingPathComponent("plugins/meta/demo.plugin.json")) == 0o600, "private plugin settings")
_ = call("save-autoskip-settings", ["intro": true, "recap": "yes"])
check(object("get-autoskip-settings")["intro"] as? Bool == true && object("get-autoskip-settings")["recap"] as? Bool == false, "autoskip")
_ = call("save-player-volume", ["level": 64.6, "muted": false])
check(object("get-player-volume")["level"] as? Double == 65, "player volume")
var zoom = 0
api.onUIScale = { zoom = $0 }
check(call("set-ui-scale", ["percent": 130])["result"] as? Int == 125 && zoom == 125, "scale snapped and applied")
check(call("get-ui-scale")["result"] as? Int == 125 && call("apply-ui-scale")["result"] as? Int == 125, "scale read back")
let script = api.store.restoreScript()
check(script.contains("stremio-custom-api-keys") && script.contains("profile"), "restore script")

// MARK: Native features
var actions = [String]()
api.onPowerAction = { actions.append($0); return true }
api.onTogglePiP = { true }
api.onRecoverServer = { actions.append("recover") }
api.onDiscordUpdate = { actions.append($0["state"] as? String ?? ""); return nil }
api.onDiscordClear = { actions.append("clear") }
check(call("power-action", ["action": "sleep"])["result"] as? Bool == true, "power action")
check(call("toggle-player-pip")["result"] as? Bool == true, "picture in picture")
_ = call("recover-streaming-server"); _ = call("update-discord-presence", ["state": "idle"]); _ = call("clear-discord-presence")
check(actions == ["sleep", "recover", "idle", "clear"], "native calls arrive")
check(DiscordRPC.clock("1:02:03") == 3723 && DiscordRPC.clock("62:03") == 3723 && DiscordRPC.clock("x") == nil, "clock")
check(PowerAction.run("format-disk", window: nil) == false, "unknown power action refused")
check(fails("no-such-method"), "unknown method")

// MARK: Bundle updates
try! fm.removeItem(at: root.appendingPathComponent("plugins/player/other.plugin.js"))
write("bundle/plugins/meta/demo.plugin.js", "// new")
write("bundle/plugins/meta/added.plugin.js", "// added")
api = CustomAPI(root: root, bundled: bundled, shaders: shaders)
check(call("list-plugins")["result"] as? [String] == ["meta/added.plugin.js", "meta/demo.plugin.js"], "deleted plugin stays deleted, new one arrives")
check(text("read-plugin", ["fileRef": "meta/demo.plugin.js"]) == "// new", "plugin updated")
check(call("get-plugin-setting", ["pluginBaseName": "demo", "key": "size"])["result"] as? Int == 3, "settings survive an update")
write("data/settings.json", "{broken")
check(object("get-user-preferences")["currentTheme"] as? String == "liquid-glass.theme.css", "damaged settings are reset")
check((try! fm.contentsOfDirectory(atPath: root.path)).contains { $0.contains("corrupt") }, "damaged settings are kept aside")

// MARK: Local web server
write("site/index.html", "home"); write("site/a b/x.js", "1")
let site = temp.appendingPathComponent("site")
check(WebUIServer.localFile(site, "/")?.lastPathComponent == "index.html" && WebUIServer.localFile(site, "/?x=1#y") != nil, "index served")
check(WebUIServer.localFile(site, "/a%20b/x.js?v=2") != nil, "escaped path served")
for bad in ["/../secret.txt", "/%2e%2e/secret.txt", "/..%2fsecret.txt", "/a%20b", "/missing", "x", "/%00", "/a%20b/../../secret.txt"] {
    check(WebUIServer.localFile(site, bad) == nil, "web server refuses \(bad)")
}

// MARK: Episode numbering (cases from the Windows shell's tests)
typealias R = RatingsProxy
typealias E = RatingsProxy.Episode
func e(_ s: Int, _ n: Int) -> E { E(season: s, number: n) }
func videos(_ l: [Int]) -> [[String: Any]] {
    l.enumerated().flatMap { i, n in (1...n).map { ["id": "tt0409591:\(i + 1):\($0)", "season": i + 1, "episode": $0] } }
}
let split = [35, 48, 48, 48, 41], tmdb = [52, 52, 52, 52]
func map(_ s: Int, _ n: Int, _ c: [Int], _ t: [Int], _ l: R.Layout) -> R.Mapped { R.map(e(s, n), cinemeta: c, tmdb: t, l) }
func resolve(_ s: Int, _ n: Int, _ c: [Int], _ t: [Int], _ l: R.Layout) -> R.Mapped { R.resolve(e(s, n), videos: videos(c), cinemeta: c, tmdb: t, l) }
for (m, c, t, what) in [
    (map(2, 87, split, tmdb, .auto), e(3, 4), e(2, 35), "absolute 87"),
    (map(2, 86, split, tmdb, .auto), e(3, 3), e(2, 34), "absolute 86"),
    (map(4, 62, split, [52, 52, 52, 64], .auto), e(5, 39), e(4, 62), "TMDB beyond Cinemeta"),
    (map(2, 86, split, tmdb, .tmdb), e(3, 3), e(2, 34), "TMDB layout"),
    (resolve(1, 86, split, tmdb, .absolute), e(3, 3), e(2, 34), "Kitsu absolute"),
    (resolve(3, 3, [220], tmdb, .cinemeta), e(1, 107), e(3, 3), "single Cinemeta season"),
    (resolve(3, 3, split, tmdb, .tmdb), e(3, 24), e(3, 3), "split seasons"),
    (map(1, 86, [220], split, .absolute), e(1, 86), e(3, 3), "single season keeps 1x86"),
    (map(1, 86, [220], [], .absolute), e(1, 86), e(0, 0), "no TMDB seasons"),
    (map(1, 87, split, [52, 52, 54, 62], .absolute), e(3, 4), e(2, 35), "equal totals"),
] { check(m.cinemeta == c && m.tmdb == t, "\(what): \(m)") }
check(map(3, 3, split, tmdb, .absolute).cinemeta != e(1, 3), "season is not dropped")
check(R.joinAllowed(e(1, 87), e(2, 35), cinemeta: split, total: 220), "join with equal totals")
check(!R.joinAllowed(e(1, 87), e(2, 35), cinemeta: split, total: 224), "no join with different totals")
check(R.joinAllowed(e(2, 35), e(2, 35), cinemeta: split, total: 224) && R.joinAllowed(e(1, 87), e(2, 35), cinemeta: [], total: 224), "join exceptions")
check(R.tvmazeIndex(listed: 220, total: 220, absolute: 87) == 86 && R.tvmazeIndex(listed: 224, total: 220, absolute: 87) == nil
      && R.tvmazeIndex(listed: 220, total: 0, absolute: 87) == nil && R.tvmazeIndex(listed: 220, total: 220, absolute: 0) == nil, "TVmaze index")
func bridge(_ r: E, _ lists: [Int: [Int]]) -> E? {
    R.tmdbNumber(.init(requested: r, mapped: e(2, 35), seasonLength: 52, allowJoin: true)) { lists[$0] }
}
check(bridge(e(3, 4), [2: Array(53...104), 3: Array(105...158)]) == e(2, 87), "TMDB numbering continues across seasons")
check(bridge(e(1, 87), [1: Array(1...52), 2: Array(53...104)]) == e(2, 87), "Kitsu numbering")
check(bridge(e(3, 4), [2: Array(53...100), 3: Array(105...158)]) == nil, "season length mismatch")
check(R.normalizeImdb(" TT0903747 ") == "tt0903747" && R.normalizeImdb("tt12") == nil && R.normalizeImdb("tt0903747/../x") == nil, "IMDb ids")
var scores = R.Scores()
R.parseDescription("⭐️ IMDb: 8.1/10\n🎥 TMDB 7.86\nⓂ️ MC: 74\n👤 MC Users: 8.3\n🍅 RT: 91%\n🔞 16\n────", &scores)
check(["imdb": "8.1", "tmdb": "79%", "metacritic": "74", "mcusers": "8.3", "rt": "91%", "fsk": "16+"].allSatisfy { scores[$0]?["value"] == $1 }, "description \(scores)")
scores = [:]
for r in [["source": "letterboxd", "score": 82.0], ["source": "tomatoes", "value": 9.1], ["source": "trakt", "score": 0, "value": 77.0]] as [[String: Any]] { R.applyMDBList(r, &scores) }
check(scores["letterboxd"]?["value"] == "4.1" && scores["rt"]?["value"] == "91%" && scores["trakt"]?["value"] == "77%", "MDBList scales")
let proxy = R(store: api.store)
func payload(_ n: Int, _ done: Bool) -> [String: Any] { ["ratings": ["imdb", "rt", "trakt"].prefix(n).map { ["key": $0] }, "complete": done] }
proxy.cacheStore("a", payload(3, true), episode: false); proxy.cacheStore("a", payload(2, true), episode: false)
check((proxy.cached("a")?["ratings"] as? [Any])?.count == 3, "richer answer kept")
proxy.cacheStore("b", payload(1, false), episode: false); proxy.cacheStore("b", payload(1, true), episode: false)
check(proxy.cached("b")?["complete"] as? Bool == true, "complete answer replaces")

// MARK: Nuvio switch
var nuvioOn: Bool?
api.onNuvioStatus = { ["enabled": nuvioOn ?? false, "url": NSNull()] }
api.onNuvioEnable = { nuvioOn = $0 }
check(object("nuvio-status")["enabled"] as? Bool == false, "nuvio starts off")
check(fails("nuvio-set-enabled") && fails("nuvio-set-enabled", ["enabled": 1]) && nuvioOn == nil, "nuvio needs a clear yes or no")
_ = call("nuvio-set-enabled", ["enabled": true])
check(object("nuvio-status")["enabled"] as? Bool == true, "nuvio turned on")

// MARK: Bad input for the online methods
check(fails("get-title-ratings", ["imdbId": "x", "type": "movie"]) && fails("get-title-ratings", ["imdbId": "tt0903747", "type": "book"]), "ratings input")
check(fails("map-tv-episode-layout", ["imdbId": "tt0903747"]) && fails("introdb-get-segments", ["imdbId": "tt0903747"]), "episode input")
check(fails("aniskip-get-skip-times") && fails("introdb-submit", ["body": [String: Any]()]) && fails("theintrodb-submit", ["apiKey": "k\r\nX: y", "body": [String: Any]()]), "submit input")
check((object("imdb-suggest", ["query": " ? "])["d"] as? [Any])?.isEmpty == true, "empty search")
check(object("aniskip-resolve-mal-kitsu")["malId"] is NSNull && object("aniskip-resolve-mal-jikan")["malId"] is NSNull && object("aniskip-resolve-mal-kitsu-title")["malId"] is NSNull, "empty lookups")
check(JSON.uint("99999999999999999999") == nil && JSON.uint(-1) == nil && JSON.uint(true) == nil && JSON.uint(1e300) == nil, "huge numbers")

// MARK: Default config files
do {
    let fm = FileManager.default, base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let src = base.appendingPathComponent("src"), dst = base.appendingPathComponent("dst")
    defer { try? fm.removeItem(at: base) }
    func put(_ root: URL, _ name: String, _ text: String) {
        let url = root.appendingPathComponent(name)
        try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data(text.utf8).write(to: url)
    }
    func get(_ name: String) -> String? { try? String(contentsOf: dst.appendingPathComponent(name), encoding: .utf8) }
    put(dst, "old.conf", "from an earlier version")
    for f in ["scripts/a.lua", "scripts/b.lua", "old.conf"] { put(src, f, "1") }
    Paths.installDefaults(from: src, to: dst)
    check(get("scripts/a.lua") == "1" && get("old.conf") == "from an earlier version", "missing files added, unknown ones kept")
    put(dst, "scripts/b.lua", "mine")
    for f in ["scripts/a.lua", "scripts/b.lua", "old.conf", "new.lua"] { put(src, f, "2") }
    Paths.installDefaults(from: src, to: dst)
    check(get("scripts/a.lua") == "2" && get("new.lua") == "2", "unchanged files are updated")
    check(get("scripts/b.lua") == "mine" && get("old.conf") == "from an earlier version", "edited files are kept")
    put(src, "scripts/b.lua", "3")
    Paths.installDefaults(from: src, to: dst)
    check(get("scripts/b.lua") == "mine", "edited files are kept later too")
}

if CommandLine.arguments.contains("online") {
    let film = object("get-title-ratings", ["imdbId": "tt0111161", "type": "movie"])
    print("film:", JSON.string(film))
    check((film["ratings"] as? [[String: Any]])?.contains { $0["key"] as? String == "imdb" } == true, "film ratings")
    let episode = object("get-title-ratings", ["imdbId": "tt0903747", "type": "series", "season": 5, "episode": 14])
    print("episode:", JSON.string(episode))
    check((episode["ratings"] as? [Any])?.isEmpty == false, "episode ratings")
    print("layout:", JSON.string(object("map-tv-episode-layout", ["imdbId": "tt0409591", "season": 2, "episode": 1])))
    check((object("imdb-suggest", ["query": "breaking bad"])["d"] as? [Any])?.isEmpty == false, "search suggestions")
    print("introdb:", JSON.string(call("introdb-get-segments", ["imdbId": "tt0903747", "season": 1, "episode": 2])))
    let mal = object("aniskip-resolve-mal-kitsu", ["kitsuId": 7442])["malId"]
    check(mal as? Int == 16498, "Kitsu id to MyAnimeList: \(mal ?? "-")")
    check(object("aniskip-resolve-mal-jikan", ["title": "Attack on Titan"])["malId"] is Int, "title to MyAnimeList")
    check((object("aniskip-get-skip-times", ["malId": 16498, "episode": 2])["results"] as? [Any])?.isEmpty == false, "AniSkip times")
}

print("\(passed) passed, \(failed) failed")
exit(failed == 0 ? 0 : 1)
