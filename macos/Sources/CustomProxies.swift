import Foundation

/// Small blocking HTTP client for the plugin API; call it from worker queues only.
enum HTTP {
    struct Response {
        let status: Int
        let body: Data
        var ok: Bool { (200..<300).contains(status) }
        var json: Any? { JSON.parse(body) }
    }

    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.httpShouldSetCookies = false
        c.httpCookieAcceptPolicy = .never
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.httpMaximumConnectionsPerHost = 6
        return URLSession(configuration: c)
    }()

    static func request(_ url: String, agent: String, headers: [String: String] = [:],
                        timeout: TimeInterval, post: Any? = nil) throws -> Response {
        guard let u = URL(string: url) else { throw APIError("Invalid address.") }
        var req = URLRequest(url: u, timeoutInterval: timeout)
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue(agent, forHTTPHeaderField: "User-Agent")
        if let post {
            req.httpMethod = "POST"
            req.httpBody = try JSONSerialization.data(withJSONObject: post)
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }

        let done = DispatchSemaphore(value: 0)
        var out: Result<Response, Error> = .failure(APIError("timed out"))
        let task = session.dataTask(with: req) { data, resp, err in
            if let http = resp as? HTTPURLResponse, err == nil {
                out = .success(Response(status: http.statusCode, body: data ?? Data()))
            } else if let err {
                // The address can contain an API key, so only the reason is passed on.
                out = .failure(APIError((err as NSError).code == NSURLErrorTimedOut ? "timed out" : "could not connect"))
            }
            done.signal()
        }
        task.resume()
        if done.wait(timeout: .now() + timeout + 1) == .timedOut {
            task.cancel()
            throw APIError("timed out")
        }
        return try out.get()
    }

    /// Form-style escaping: space becomes `+`.
    static func escape(_ s: String) -> String {
        s.utf8.map { b in
            switch b {
            case 0x41...0x5A, 0x61...0x7A, 0x30...0x39, 0x2D, 0x5F, 0x2E, 0x7E: return String(UnicodeScalar(b))
            case 0x20: return "+"
            default: return String(format: "%%%02X", b)
            }
        }.joined()
    }
}

/// IMDb search suggestions and skip-time services. These block cross-origin calls
/// from the page, so the app makes them. Port of the Windows shell's proxies.
enum IntroProxies {
    typealias Object = [String: Any]
    private static let agent = "MyStremio Intro Skip Plugin"
    private static let kitsu = "https://kitsu.io/api/edge"
    private static let kitsuHeaders = ["Accept": "application/vnd.api+json"]

    private static func json(_ name: String, _ url: String, headers: [String: String] = [:], agent: String = agent) throws -> Any {
        let r: HTTP.Response
        do { r = try HTTP.request(url, agent: agent, headers: headers, timeout: 4) } catch let e as APIError {
            throw APIError("\(name) request failed: \(e.message)")
        }
        guard r.ok else { throw APIError("\(name) request failed with status \(r.status)") }
        guard let v = r.json else { throw APIError("\(name) response was not valid JSON") }
        return v
    }

    static func imdbSuggest(_ query: String) throws -> Any {
        let slug = String(query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().unicodeScalars.map {
            $0.isASCII && ($0.properties.isAlphabetic || ("0"..."9").contains($0)) ? Character($0) : "_"
        })
        guard let first = slug.first, slug.contains(where: { $0 != "_" }) else { return ["d": [Any]()] }
        return try json("IMDb suggest", "https://v3.sg.media-imdb.com/suggestion/titles/\(first)/\(slug).json",
                        agent: "MyStremio Search Suggestions")
    }

    static func introDBSegments(imdbId: String, season: Int, episode: Int) throws -> Any? {
        guard let id = RatingsProxy.normalizeImdb(imdbId), season > 0, episode > 0 else {
            throw APIError("IntroDB segment lookup requires imdbId, season and episode.")
        }
        let r: HTTP.Response
        do {
            r = try HTTP.request("https://api.introdb.app/segments?imdb_id=\(id)&season=\(season)&episode=\(episode)",
                                 agent: agent, timeout: 4)
        } catch let e as APIError { throw APIError("IntroDB segment request failed: \(e.message)") }
        if r.status == 404 { return nil }
        guard r.ok else { throw APIError("IntroDB segment request failed with status \(r.status)") }
        guard let v = r.json else { throw APIError("IntroDB segment response was not valid JSON") }
        return v
    }

    enum Service { case introDB, theIntroDB }

    static func submit(service: Service, apiKey: String, body: Any?) throws -> Object {
        let name = service == .introDB ? "IntroDB" : "TheIntroDB"
        guard !apiKey.isEmpty else { throw APIError("\(name) API key is required.") }
        guard !apiKey.contains(where: { $0.isNewline }) else { throw APIError("\(name) API key contains invalid characters.") }
        guard let body = body as? Object else { throw APIError("\(name) submit body must be a JSON object.") }
        let url = service == .introDB ? "https://api.introdb.app/submit" : "https://api.theintrodb.org/v3/submit"
        let auth = service == .introDB ? ["X-API-Key": apiKey] : ["Authorization": "Bearer \(apiKey)"]
        do {
            let r = try HTTP.request(url, agent: agent, headers: auth, timeout: 25, post: body)
            return ["status": r.status, "body": r.json ?? ["error": String(decoding: r.body, as: UTF8.self)]]
        } catch let e as APIError { throw APIError("\(name) submit failed: \(e.message)") }
    }

    /// AniSkip v1 needs no episode length; v2 is tried when v1 has nothing and the length is known.
    static func skipTimes(malId: Int, episode: Int, length: Double?) throws -> Any {
        guard malId > 0, episode > 0 else { throw APIError("AniSkip lookup requires malId and episode.") }
        let none: Object = ["found": false, "results": [Any]()]
        let query = "\(malId)/\(episode)?types=op&types=ed&types=recap"
        func get(_ url: String) throws -> HTTP.Response {
            do { return try HTTP.request(url, agent: agent, timeout: 4) } catch let e as APIError {
                throw APIError("AniSkip request failed: \(e.message)")
            }
        }
        let v1 = try get("https://api.aniskip.com/v1/skip-times/\(query)")
        if v1.status == 404 { return none }
        if v1.ok {
            guard let o = v1.json as? Object else { throw APIError("AniSkip response was not valid JSON") }
            if JSON.bool(o["found"]) == true || length == nil { return o }
        }
        guard let length else { throw APIError("AniSkip request failed with status \(v1.status)") }
        let v2 = try get("https://api.aniskip.com/v2/skip-times/\(query)&episodeLength=\(length)")
        if v2.status == 404 { return none }
        guard v2.ok, let o = v2.json else { throw APIError("AniSkip request failed with status \(v2.status)") }
        return o
    }

    static func malFromKitsu(_ id: Int) throws -> Int? {
        guard id > 0 else { return nil }
        let o = try json("Kitsu mappings", "\(kitsu)/anime/\(id)/mappings", headers: kitsuHeaders) as? Object
        for entry in o?["data"] as? [Object] ?? [] {
            guard let a = entry["attributes"] as? Object,
                  let site = (a["externalSite"] ?? a["external_site"]) as? String,
                  ["myanimelist/anime", "myanimelist"].contains(site.lowercased()),
                  let mal = JSON.uint(a["externalId"] ?? a["external_id"]), mal > 0 else { continue }
            return mal
        }
        return nil
    }

    /// Best title match: exact title and year, then exact title, then year, then the first hit.
    static func malFromJikan(_ title: String, year: Int?) throws -> Int? {
        let want = title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !want.isEmpty else { return nil }
        let o = try json("Jikan", "https://api.jikan.moe/v4/anime?q=\(HTTP.escape(want))&limit=8") as? Object
        var best: (score: Int, id: Int)?
        for e in o?["data"] as? [Object] ?? [] {
            guard let id = JSON.uint(e["mal_id"]), id > 0 else { continue }
            let titles = ["title", "title_english", "title_japanese"].compactMap { e[$0] as? String }
                + (e["titles"] as? [Object] ?? []).compactMap { $0["title"] as? String }
            let aired = JSON.uint(e["year"]) ?? ((e["aired"] as? Object)?["from"] as? String).flatMap { Int($0.prefix(4)) }
            let score = (titles.contains { $0.lowercased() == want } ? 2 : 0) + (year != nil && aired == year ? 1 : 0)
            if best == nil || score > best!.score { best = (score, id) }
        }
        return best?.id
    }

    static func malFromKitsuTitle(_ title: String) throws -> Int? {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        let o = try json("Kitsu search", "\(kitsu)/anime?filter%5Btext%5D=\(HTTP.escape(t))&page%5Blimit%5D=5",
                         headers: kitsuHeaders) as? Object
        for e in o?["data"] as? [Object] ?? [] {
            if let id = JSON.uint(e["id"]), let mal = try malFromKitsu(id) { return mal }
        }
        return nil
    }
}
