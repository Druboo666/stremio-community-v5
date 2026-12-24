import AppKit

/// Native side of the MyStremio plugin API (`window.StremioEnhancedAPI`).
///
/// Swift port of the Windows shell's `custom_api` module. Requests look like
/// `{stremioCustom: true, id, method, params}` and replies like
/// `{stremioCustom: true, id, result | error}`, so the JavaScript is unchanged.
final class CustomAPI {
    typealias Object = [String: Any]
    typealias Reply = (Object) -> Void

    let store: CustomStore
    private let ratings: RatingsProxy
    private let serial = DispatchQueue(label: "customapi")
    private let interactive = CustomAPI.workers("customapi.interactive", 6)
    private let background = CustomAPI.workers("customapi.background", 3)

    /// Native features the API can trigger; always called on the main thread.
    var onUIScale: ((Int) -> Void)?
    var onTogglePiP: (() -> Bool)?
    var onPowerAction: ((String) -> Bool)?
    var onRecoverServer: (() -> Void)?
    var onDiscordUpdate: ((Object) -> String?)?
    var onDiscordClear: (() -> Void)?
    var onNuvioStatus: (() -> Object)?
    var onNuvioEnable: ((Bool) -> Void)?

    init(root: URL, bundled: URL, shaders: URL) {
        store = CustomStore(root: root, bundled: bundled, shaders: shaders)
        ratings = RatingsProxy(store: store)
    }

    private static func workers(_ name: String, _ count: Int) -> OperationQueue {
        let q = OperationQueue()
        q.name = name
        q.maxConcurrentOperationCount = count
        return q
    }

    /// Methods that wait on the network and must not hold up the others.
    private static let slowMethods: Set<String> = [
        "get-title-ratings", "map-tv-episode-layout", "introdb-get-segments", "introdb-submit",
        "theintrodb-submit", "aniskip-get-skip-times", "aniskip-resolve-mal-kitsu",
        "aniskip-resolve-mal-jikan", "aniskip-resolve-mal-kitsu-title", "imdb-suggest",
    ]

    func handle(_ message: Object, reply: @escaping Reply) {
        let id = message["id"] ?? NSNull()
        guard let method = message["method"] as? String else { return }
        let params = message["params"] as? Object ?? [:]
        let work = { [self] in
            var out: Object = ["stremioCustom": true, "id": id]
            do {
                for (k, v) in try dispatch(method, params) { out[k] = v }
            } catch let e as APIError {
                out["error"] = e.message
            } catch {
                out["error"] = error.localizedDescription
            }
            reply(out)
        }
        if Self.slowMethods.contains(method) {
            (JSON.bool(params["background"]) == true ? background : interactive).addOperation(work)
        } else {
            serial.async(execute: work)
        }
    }

    private func onMain<T>(_ body: () -> T) -> T {
        Thread.isMainThread ? body() : DispatchQueue.main.sync(execute: body)
    }

    private func dispatch(_ method: String, _ p: Object) throws -> Object {
        func str(_ key: String) -> String { p[key] as? String ?? "" }
        func result(_ v: Any?) -> Object { ["result": v ?? NSNull()] }
        let plugin = str("pluginBaseName")

        switch method {
        case "get-paths":
            return result([
                "pluginsPath": store.plugins.path, "themesPath": store.themes.path,
                "bundledPluginsPath": store.bundledPlugins.path, "bundledThemesPath": store.bundledThemes.path,
                "shadersPath": store.shaders.path,
            ])
        case "open-folder":
            if let url = store.allowedFolder(str("path")) { onMain { _ = NSWorkspace.shared.open(url) } }
            return result(true)
        case "list-plugins": return result(store.listPlugins())
        case "list-themes": return result(store.listThemes())
        case "read-theme": return result(store.readTheme(str("fileName")))
        case "read-plugin": return result(store.readAsset(str("fileRef")))
        case "get-metadata": return result(store.metadata(str("path")))

        case "get-user-preferences": return result(store.publicPreferences())
        case "save-user-preferences": store.savePreferences(p); return result(true)
        case "get-autoskip-settings": return result(store.autoskip())
        case "save-autoskip-settings": store.saveAutoskip(p); return result(true)
        case "get-player-volume": return result(store.playerVolume())
        case "save-player-volume": store.savePlayerVolume(p); return result(true)
        case "read-language-names": return result(store.languageNames())

        case "get-plugin-setting":
            let key = str("key")
            if APIKeys.isKeyField(key) {
                let v = store.apiKey(APIKeys.service(for: key))
                return result(v.isEmpty ? nil : v)
            }
            return result(store.pluginConfig(plugin)[key])
        case "get-plugin-config": return result(store.pluginConfigWithKeys(plugin))
        case "save-plugin-setting":
            let key = str("key")
            var config: Object
            if APIKeys.isKeyField(key) {
                let saved = store.setAPIKey(APIKeys.service(for: key), p["value"] as? String ?? "")
                ratings.clearCache()
                config = store.pluginConfig(plugin)
                config[key] = saved
            } else {
                config = try store.savePluginSetting(plugin, key, p["value"] ?? NSNull())
            }
            return ["result": true, "event": "on-settings-saved", "pluginBaseName": plugin, "payload": config]
        case "register-plugin-settings": return result(store.registerSchema(plugin, p["schema"]))
        case "get-registered-settings": return result(store.registeredSchema(plugin))
        case "clear-registered-settings": return result(store.clearSchema(plugin))

        case "list-api-key-services": return result(store.apiKeyServices())
        case "get-api-key": return result(store.apiKey(str("serviceId")))
        case "set-api-key":
            let service = str("serviceId")
            guard !service.isEmpty else { throw APIError("serviceId is required.") }
            let saved = store.setAPIKey(service, str("value"))
            ratings.clearCache()
            return ["result": saved, "event": "on-api-key-saved", "serviceId": service,
                    "pluginBaseNames": store.plugins(using: service), "payload": saved]
        case "get-plugin-api-key-status": return result(store.apiKeyStatus(plugin))

        case "open-external-url":
            guard let url = URL(string: str("url")), ["http", "https"].contains(url.scheme?.lowercased() ?? "") else {
                return result(false)
            }
            return result(onMain { NSWorkspace.shared.open(url) })

        case "update-discord-presence":
            if let problem = onMain({ onDiscordUpdate?(p) }) { throw APIError(problem) }
            return result(true)
        case "clear-discord-presence": onMain { onDiscordClear?() }; return result(true)

        case "get-ui-scale": return result(store.uiScale())
        case "apply-ui-scale":
            let scale = store.uiScale()
            onMain { onUIScale?(scale) }
            return result(scale)
        case "set-ui-scale":
            let scale = store.saveUIScale(JSON.double(p["percent"]) ?? 100)
            onMain { onUIScale?(scale) }
            return result(scale)

        case "toggle-player-pip": return result(onMain { onTogglePiP?() ?? false })
        case "power-action":
            let action = str("action")
            return result(onMain { onPowerAction?(action) ?? false })
        case "recover-streaming-server": onMain { onRecoverServer?() }; return result(true)

        case "nuvio-status": return result(onMain { onNuvioStatus?() })
        case "nuvio-set-enabled":
            guard let on = JSON.bool(p["enabled"]) else { throw APIError("enabled must be true or false.") }
            onMain { onNuvioEnable?(on) }
            return result(true)

        case "imdb-suggest": return result(try IntroProxies.imdbSuggest(str("query")))
        case "introdb-get-segments":
            return result(try IntroProxies.introDBSegments(
                imdbId: str("imdbId"), season: JSON.uint(p["season"]) ?? 0, episode: JSON.uint(p["episode"]) ?? 0))
        case "introdb-submit":
            return result(try IntroProxies.submit(service: .introDB, apiKey: str("apiKey"), body: p["body"]))
        case "theintrodb-submit":
            return result(try IntroProxies.submit(service: .theIntroDB, apiKey: str("apiKey"), body: p["body"]))
        case "aniskip-get-skip-times":
            return result(try IntroProxies.skipTimes(
                malId: JSON.uint(p["malId"]) ?? 0, episode: JSON.uint(p["episode"]) ?? 0,
                length: JSON.double(p["episodeLength"]).flatMap { $0 > 0 ? $0 : nil }))
        case "aniskip-resolve-mal-kitsu":
            return result(["malId": try (IntroProxies.malFromKitsu(JSON.uint(p["kitsuId"]) ?? 0)) as Any? ?? NSNull()])
        case "aniskip-resolve-mal-jikan":
            return result(["malId": try (IntroProxies.malFromJikan(str("title"), year: JSON.uint(p["year"]))) as Any? ?? NSNull()])
        case "aniskip-resolve-mal-kitsu-title":
            return result(["malId": try (IntroProxies.malFromKitsuTitle(str("title"))) as Any? ?? NSNull()])

        case "get-title-ratings":
            return result(try ratings.titleRatings(
                imdbId: str("imdbId"), mediaType: p["type"] as? String ?? "movie",
                season: JSON.uint(p["season"]), episode: JSON.uint(p["episode"]),
                mode: p["mode"] as? String ?? "full", exactCinemeta: JSON.bool(p["exactCinemeta"]),
                layout: p["episodeLayout"] as? String, kitsuId: JSON.uint(p["kitsuId"])))
        case "map-tv-episode-layout":
            return result(try ratings.mapLayout(
                imdbId: str("imdbId"), season: JSON.uint(p["season"]) ?? 0, episode: JSON.uint(p["episode"]) ?? 0,
                tmdbLengths: (p["tmdbLengths"] as? [Any])?.compactMap(JSON.uint)))

        default: throw APIError("Unknown method: \(method)")
        }
    }
}

struct APIError: Error {
    let message: String
    init(_ message: String) { self.message = message }
}

/// Typed access to JSONSerialization values (NSNumber hides the bool/number split).
enum JSON {
    static func bool(_ v: Any?) -> Bool? {
        guard let n = v as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() else { return nil }
        return n.boolValue
    }

    /// Numbers, and numeric strings when `strings` is set. Never booleans.
    static func double(_ v: Any?, strings: Bool = false) -> Double? {
        if let n = v as? NSNumber { return CFGetTypeID(n) == CFBooleanGetTypeID() ? nil : n.doubleValue }
        if strings, let s = v as? String {
            return Double(s.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: "."))
        }
        return nil
    }

    /// Integers from 0 to 2^32-1, also from strings ("3"). The limit keeps sums from overflowing.
    static func uint(_ v: Any?) -> Int? {
        if let s = v as? String { return UInt32(s).map(Int.init) }
        guard let d = double(v), d >= 0, d <= Double(UInt32.max), d.rounded() == d else { return nil }
        return Int(d)
    }

    static func parse(_ data: Data) -> Any? {
        try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
    }

    static func string(_ v: Any) -> String {
        (try? JSONSerialization.data(withJSONObject: v, options: [.fragmentsAllowed]))
            .map { String(decoding: $0, as: UTF8.self) } ?? "null"
    }
}
