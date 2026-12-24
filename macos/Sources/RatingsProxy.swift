import Foundation

/// Ratings for a title or episode, merged from several services.
/// Port of the Windows shell's `ratings_proxy.rs`.
///
/// Series are numbered differently by Cinemeta and TMDB (seasons against one long
/// run), so episodes are mapped through their absolute number first.
final class RatingsProxy {
    typealias Object = [String: Any]
    typealias Scores = [String: [String: String]]

    private static let agent = "MyStremio Ratings Proxy"
    private static let requestTimeout: TimeInterval = 2.5
    private static let extrasBudget: TimeInterval = 6
    private static let tmdbBase = "https://api.themoviedb.org/3"
    private static let traktBase = "https://api.trakt.tv"
    private static let jikanBase = "https://api.jikan.moe/v4"
    private static let tvmazeBase = "https://api.tvmaze.com"

    /// Title-level scores; `fsk` (age rating) is not one of them.
    static let scoreKeys: Set<String> = [
        "imdb", "tmdb", "rt", "metacritic", "trakt", "mcusers", "letterboxd", "mal", "tvmaze", "tvdb",
    ]
    private static let order = [
        "fsk", "imdb", "mal", "rt", "tmdb", "metacritic", "trakt", "mcusers", "tvmaze", "tvdb", "letterboxd",
    ]

    private let store: CustomStore
    private let lock = NSLock()
    private var cache = [String: (at: Date, ttl: TimeInterval, payload: Object)]()
    private var tmdbSeasons = [String: [Int]]()

    init(store: CustomStore) { self.store = store }

    func clearCache() { lock.withLock { cache.removeAll() } }

    // MARK: Requests

    struct IDs {
        var imdb = "", title = "", episodeName = ""
        var episodeImdb: String?, tmdb: Int?, tmdbIsTV: Bool?
        var traktSlug: String?, traktId: Int?, mal: Int?

        var trakt: String? { traktSlug ?? traktId.map(String.init) }

        /// Fills in what is still missing.
        mutating func merge(_ o: IDs) {
            if title.isEmpty { title = o.title }
            if episodeName.isEmpty { episodeName = o.episodeName }
            episodeImdb = episodeImdb ?? o.episodeImdb
            if tmdb == nil { tmdb = o.tmdb; tmdbIsTV = o.tmdbIsTV } else { tmdbIsTV = tmdbIsTV ?? o.tmdbIsTV }
            traktSlug = traktSlug ?? o.traktSlug
            traktId = traktId ?? o.traktId
            mal = mal ?? o.mal
        }
    }

    /// One lookup. Counts failures of the main sources, which make the answer incomplete
    /// so that it is only cached briefly.
    private final class Lookup {
        private let lock = NSLock()
        private var failed = 0
        var complete: Bool { lock.withLock { failed == 0 } }

        func json(_ url: String, headers: [String: String] = [:], optional: Bool = false) -> Any? {
            let r = try? HTTP.request(url, agent: agent, headers: headers, timeout: requestTimeout)
            if let r, r.ok, let v = r.json { return v }
            // Other statuses, such as 404, are a real answer: nothing there.
            if r == nil || r!.ok || r!.status >= 500 || r!.status == 429, !optional { lock.withLock { failed += 1 } }
            return nil
        }
    }

    /// Runs the closures at the same time, each on its own thread, and waits for all.
    private static func parallel(_ work: [() -> Void]) {
        let group = DispatchGroup()
        for w in work {
            group.enter()
            Thread.detachNewThread { w(); group.leave() }
        }
        group.wait()
    }

    // MARK: Score helpers

    static func insert(_ s: inout Scores, _ key: String, _ label: String, _ value: String, percent: Bool = false) {
        guard s[key] == nil, !value.isEmpty else { return }
        s[key] = ["key": key, "label": label, "kind": key == "fsk" ? "age" : percent ? "percent" : "score", "value": value]
    }

    private static func link(_ s: inout Scores, _ key: String, _ url: String) { s[key]?["url"] = url }
    private static func merge(_ s: inout Scores, _ o: Scores) { s.merge(o) { mine, _ in mine } }
    private static func one(_ v: Double) -> String { String(format: "%.1f", v) }
    private static func whole(_ v: Double) -> String { String(format: "%.0f", v.rounded()) }
    private static func positive(_ v: Any?) -> Double? { JSON.double(v).flatMap { $0 > 0 ? $0 : nil } }
    private static func outOf10(_ v: Any?) -> Double? { JSON.double(v, strings: true).flatMap { $0 > 0 && $0 <= 10 ? $0 : nil } }

    private static func text(_ v: Any?) -> String? {
        guard let s = (v as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return nil }
        return s
    }

    static func normalizeImdb(_ raw: String) -> String? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return s.utf8.count >= 9 && s.hasPrefix("tt") && s.utf8.dropFirst(2).allSatisfy { (48...57).contains($0) } ? s : nil
    }

    static func slug(_ s: String, _ sep: String) -> String {
        s.lowercased().split { !($0.isASCII && ($0.isLetter || $0.isNumber)) }.joined(separator: sep)
    }

    // MARK: Episode numbering

    struct Episode: Equatable { var season: Int, number: Int }
    struct Mapped { var cinemeta: Episode, tmdb: Episode, absolute: Int }
    enum Layout: String { case auto, tmdb, cinemeta, absolute }

    static func parseLayout(_ raw: String?, exactCinemeta: Bool?) -> Layout {
        if let l = raw.flatMap({ Layout(rawValue: $0.trimmingCharacters(in: .whitespaces).lowercased()) }), l != .auto { return l }
        return exactCinemeta.map { $0 ? .cinemeta : .absolute } ?? .auto
    }

    static func number(of video: Object) -> Episode? {
        if let s = JSON.uint(video["season"]), let e = JSON.uint(video["episode"]), s > 0, e > 0 { return Episode(season: s, number: e) }
        // Otherwise from an id such as tt1234567:1:3.
        guard let id = (video["id"] as? String)?.trimmingCharacters(in: .whitespaces).lowercased(), id.hasPrefix("tt") else { return nil }
        let parts = id.dropFirst(2).split(separator: ":", omittingEmptySubsequences: false).map { JSON.uint(String($0)) }
        guard parts.count >= 3, parts[0] != nil, let s = parts[1], let e = parts[2], s > 0, e > 0 else { return nil }
        return Episode(season: s, number: e)
    }

    /// Episodes per season, season 1 first. Absurd season numbers are ignored.
    private static func lengths(_ counts: [Int: Int]) -> [Int] {
        guard let last = counts.keys.filter({ (1...5000).contains($0) }).max() else { return [] }
        return (1...last).map { counts[$0] ?? 0 }
    }

    static func seasonLengths(_ videos: [Object]) -> [Int] {
        lengths(videos.compactMap(number).reduce(into: [:]) { $0[$1.season, default: 0] += 1 })
    }

    static func length(_ lengths: [Int], _ season: Int) -> Int {
        season >= 1 && season <= lengths.count ? lengths[season - 1] : 0
    }

    static func absolute(_ lengths: [Int], _ e: Episode) -> Int? {
        guard e.number >= 1, length(lengths, e.season) >= e.number else { return nil }
        return lengths.prefix(e.season - 1).reduce(e.number, +)
    }

    static func episode(_ lengths: [Int], absolute: Int) -> Episode? {
        var left = absolute
        guard left >= 1 else { return nil }
        for (i, count) in lengths.enumerated() {
            if left <= count { return Episode(season: i + 1, number: left) }
            left -= count
        }
        return nil
    }

    static func map(_ e: Episode, cinemeta: [Int], tmdb: [Int], _ layout: Layout) -> Mapped {
        let a: Int
        if layout == .absolute && e.season <= 1 {
            a = e.number
        } else {
            let c = absolute(cinemeta, e), t = absolute(tmdb, e)
            a = (layout == .tmdb ? t ?? c : c ?? t) ?? e.number
        }
        let cin = a > 0 && length(cinemeta, 1) >= a ? Episode(season: 1, number: a) : episode(cinemeta, absolute: a) ?? e
        return Mapped(cinemeta: cin, tmdb: episode(tmdb, absolute: a) ?? Episode(season: 0, number: 0), absolute: a)
    }

    static func candidates(_ e: Episode, cinemeta: [Int], tmdb: [Int], _ layout: Layout) -> [Mapped] {
        var layouts: [Layout] = [layout, .absolute, .tmdb, .auto, .cinemeta]
        if e.season > 1 && layout != .absolute { layouts.removeAll { $0 == .absolute } }
        var out = [Mapped]()
        for l in layouts {
            let m = map(e, cinemeta: cinemeta, tmdb: tmdb, l)
            if !out.contains(where: { $0.cinemeta == m.cinemeta && $0.tmdb == m.tmdb }) { out.append(m) }
        }
        return out
    }

    static func video(_ videos: [Object], _ e: Episode, absolute: Int?) -> Object? {
        if let v = videos.first(where: { number(of: $0) == e }) { return v }
        guard let absolute, absolute > 0 else { return nil }
        if let m = episode(seasonLengths(videos), absolute: absolute),
           let v = videos.first(where: { number(of: $0) == m }) { return v }
        // Only lists without any numbering are read by position.
        if videos.contains(where: { number(of: $0) != nil }) { return nil }
        return absolute <= videos.count ? videos[absolute - 1] : nil
    }

    static func mappedAbsolute(_ m: Mapped, cinemeta: [Int], tmdb: [Int]) -> Int? {
        m.absolute > 0 ? m.absolute : absolute(cinemeta, m.cinemeta) ?? absolute(tmdb, m.tmdb)
    }

    /// The first numbering that really exists in Cinemeta's episode list.
    static func resolve(_ e: Episode, videos: [Object], cinemeta: [Int], tmdb: [Int], _ layout: Layout) -> Mapped {
        let all = candidates(e, cinemeta: cinemeta, tmdb: tmdb, layout)
        return all.first {
            video(videos, $0.cinemeta, absolute: mappedAbsolute($0, cinemeta: cinemeta, tmdb: tmdb)) != nil
        } ?? all[0]
    }

    /// Joining by absolute number is only safe when both sides list the same number of episodes.
    static func joinAllowed(_ requested: Episode, _ mapped: Episode, cinemeta: [Int], total: Int) -> Bool {
        let mine = cinemeta.reduce(0, +)
        return mapped == requested || mine == 0 || total == 0 || mine == total
    }

    struct TMDBReference {
        var requested: Episode, mapped: Episode
        var seasonLength: Int, allowJoin: Bool
    }

    /// TMDB episode numbers need not start at 1 in a season, so look at the season's real list.
    static func tmdbNumber(_ r: TMDBReference, _ numbers: (Int) -> [Int]?) -> Episode? {
        var checked = false
        if r.requested.season >= 1, r.requested.number >= 1, let list = numbers(r.requested.season) {
            if list.contains(r.requested.number) { return r.requested }
            checked = true
        }
        guard r.allowJoin, r.mapped.season >= 1, r.mapped.number >= 1, !(checked && r.mapped == r.requested),
              let list = numbers(r.mapped.season),
              r.seasonLength == 0 || list.count == r.seasonLength, r.mapped.number <= list.count else { return nil }
        return Episode(season: r.mapped.season, number: list[r.mapped.number - 1])
    }

    static func tvmazeIndex(listed: Int, total: Int, absolute: Int) -> Int? {
        absolute >= 1 && total > 0 && listed == total && absolute <= listed ? absolute - 1 : nil
    }

    func mapLayout(imdbId: String, season: Int, episode: Int, tmdbLengths: [Int]?) throws -> Object {
        guard let id = Self.normalizeImdb(imdbId) else { throw APIError("Episode layout mapping requires a valid IMDb id (tt…).") }
        guard season > 0, episode > 0 else { throw APIError("Episode layout mapping requires season and episode.") }
        let lookup = Lookup()
        var ids = IDs(imdb: id), unused = Scores()
        let videos = cinemeta(lookup, "series", &ids, &unused)
        let cin = Self.seasonLengths(videos)
        var tmdb = tmdbLengths ?? []
        if tmdb.isEmpty {
            resolveTMDB(lookup, "series", &ids)
            tmdb = tmdbSeasonLengths(lookup, ids)
        }
        let m = Self.resolve(Episode(season: season, number: episode), videos: videos, cinemeta: cin, tmdb: tmdb, .auto)
        return ["cinemetaSeason": m.cinemeta.season, "cinemetaEpisode": m.cinemeta.number,
                "tmdbSeason": m.tmdb.season, "tmdbEpisode": m.tmdb.number,
                "absolute": Self.mappedAbsolute(m, cinemeta: cin, tmdb: tmdb) ?? episode]
    }

    // MARK: Aggregator and IMDb

    private static let badges = Set("⭐🎥Ⓜ👤🍅👶👪📺🔞✅🎯\u{FE0F} \t".unicodeScalars)

    private static func cleanLine(_ raw: Substring) -> String {
        let scalars = String.UnicodeScalarView(raw.unicodeScalars.drop { badges.contains($0) })
        return String(scalars).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// "IMDb: 8.1/10" gives "8.1" for the label "imdb".
    private static func number(after label: String, _ line: String) -> String? {
        guard line.lowercased().hasPrefix(label) else { return nil }
        var rest = line.dropFirst(label.count).drop { $0 == " " }
        if rest.first == ":" { rest = rest.dropFirst().drop { $0 == " " } }
        let n = rest.prefix { $0 == "." || ("0"..."9").contains($0) }
        return n.isEmpty ? nil : String(n)
    }

    static func parseDescription(_ text: String, _ out: inout Scores) {
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = cleanLine(raw)
            let digits = line.filter { ("0"..."9").contains($0) }.count
            if (1...2).contains(digits), line.allSatisfy({ $0 == "+" || ("0"..."9").contains($0) }) {
                insert(&out, "fsk", "FSK", line.hasSuffix("+") ? line : line + "+")
            } else if let n = number(after: "imdb", line) {
                if let v = Double(n) { insert(&out, "imdb", "IMDb", one(v)) }
            } else if let n = number(after: "tmdb", line) {
                if let v = Double(n) { insert(&out, "tmdb", "TMDB", whole(v * 10) + "%", percent: true) }
            } else if let n = number(after: "mc users", line) ?? number(after: "mcusers", line) {
                if let v = Double(n) { insert(&out, "mcusers", "MC Users", one(v)) }
            } else if let n = number(after: "mc", line) {
                insert(&out, "metacritic", "Metacritic", n)
            } else if let n = number(after: "rt", line) {
                insert(&out, "rt", "Rotten Tomatoes", n + "%", percent: true)
            }
        }
    }

    private func aggregator(_ l: Lookup, _ kind: String, _ imdb: String) -> Scores {
        var out = Scores()
        let o = l.json("https://rating-aggregator.elfhosted.com/stream/\(kind)/\(imdb).json") as? Object
        for s in o?["streams"] as? [Object] ?? [] {
            for key in ["description", "name"] { if let t = s[key] as? String { Self.parseDescription(t, &out) } }
        }
        return out
    }

    private func episodeIMDb(_ l: Lookup, _ id: String, _ out: inout Scores) -> Bool {
        let o = l.json("https://imdbratings.kgenovz.com/stream/movie/\(id).json") as? Object
        for s in o?["streams"] as? [Object] ?? [] {
            let text = "\(s["description"] as? String ?? "")\n\(s["name"] as? String ?? "")"
            guard let v = text.split(whereSeparator: \.isNewline).lazy
                .compactMap({ Self.outOf10(Self.number(after: "imdb", Self.cleanLine($0))) }).first else { continue }
            out["imdb"] = nil
            Self.insert(&out, "imdb", "IMDb", Self.one(v))
            Self.link(&out, "imdb", Self.text(s["externalUrl"]) ?? "https://www.imdb.com/title/\(id)/")
            return true
        }
        return false
    }

    // MARK: Cinemeta

    /// Title, IMDb and TVDB scores; returns the episode list.
    private func cinemeta(_ l: Lookup, _ kind: String, _ ids: inout IDs, _ out: inout Scores) -> [Object] {
        guard let o = l.json("https://v3-cinemeta.strem.io/meta/\(kind)/\(ids.imdb).json") as? Object else { return [] }
        let meta = o["meta"] as? Object ?? o
        if let name = Self.text(meta["name"]) { ids.title = name }
        if let v = JSON.double(meta["imdbRating"], strings: true), v > 0 { Self.insert(&out, "imdb", "IMDb", Self.one(v)) }
        if kind == "series" { tvdb(meta, "series", &out) }
        return meta["videos"] as? [Object] ?? []
    }

    private func tvdb(_ o: Object, _ what: String, _ out: inout Scores) {
        guard let v = Self.outOf10(o["rating"]) else { return }
        Self.insert(&out, "tvdb", "TVDB", Self.one(v))
        if let id = JSON.uint(o["tvdb_id"]) { Self.link(&out, "tvdb", "https://thetvdb.com/dereferrer/\(what)/\(id)") }
    }

    private func applyEpisode(_ videos: [Object], _ e: Episode, _ absolute: Int, _ ids: inout IDs, _ out: inout Scores) {
        guard let v = Self.video(videos, e, absolute: absolute) else { return }
        if ids.episodeName.isEmpty, let name = Self.text(v["title"] ?? v["name"]) { ids.episodeName = name }
        tvdb(v, "episode", &out)
    }

    // MARK: Trakt

    private func traktHeaders() -> [String: String]? {
        let key = store.apiKey("trakt")
        return key.isEmpty ? nil : ["trakt-api-key": key, "trakt-api-version": "2"]
    }

    private func resolveTrakt(_ l: Lookup, _ kind: String, _ ids: inout IDs) {
        let media = kind == "series" ? "show" : "movie"
        guard let headers = traktHeaders(),
              let list = l.json("\(Self.traktBase)/search/imdb/\(ids.imdb)?type=\(media)", headers: headers, optional: true) as? [Object],
              let item = list.first?[media] as? Object else { return }
        let found = item["ids"] as? Object
        ids.merge(IDs(title: item["title"] as? String ?? "", tmdb: JSON.uint(found?["tmdb"]),
                      traktSlug: Self.text(found?["slug"]), traktId: JSON.uint(found?["trakt"])))
    }

    private func trakt(_ l: Lookup, _ path: String, _ out: inout Scores) -> Object? {
        guard let headers = traktHeaders(),
              let o = l.json("\(Self.traktBase)/\(path)", headers: headers, optional: true) as? Object else { return nil }
        if let v = Self.positive(o["rating"]) { Self.insert(&out, "trakt", "Trakt", Self.whole(v * 10) + "%", percent: true) }
        return o
    }

    private func traktEpisode(_ l: Lookup, _ e: Episode, _ ids: inout IDs, _ out: inout Scores) -> Bool {
        guard e.season >= 1, e.number >= 1, let id = ids.trakt.map(HTTP.escape),
              let o = trakt(l, "shows/\(id)/seasons/\(e.season)/episodes/\(e.number)?extended=full", &out) else { return false }
        ids.merge(IDs(episodeName: o["title"] as? String ?? "",
                      episodeImdb: ((o["ids"] as? Object)?["imdb"] as? String).flatMap(Self.normalizeImdb)))
        return true
    }

    // MARK: MyAnimeList (Jikan)

    private func malTitle(_ l: Lookup, _ title: String, _ ids: inout IDs, _ out: inout Scores) {
        guard !title.isEmpty,
              let o = l.json("\(Self.jikanBase)/anime?q=\(HTTP.escape(title))&limit=5", optional: true) as? Object else { return }
        let want = title.lowercased()
        let hit = (o["data"] as? [Object] ?? []).first { item in
            ["title", "title_english"].compactMap { Self.text(item[$0])?.lowercased() }
                .contains { $0.contains(want) || want.contains($0) }
        }
        guard let hit else { return }
        ids.mal = JSON.uint(hit["mal_id"])
        if let v = JSON.double(hit["score"]) { Self.insert(&out, "mal", "MyAnimeList", Self.whole(v)) }
    }

    private func malEpisode(_ l: Lookup, _ mal: Int, _ episode: Int, _ out: inout Scores) {
        guard mal > 0, episode > 0,
              let o = l.json("\(Self.jikanBase)/anime/\(mal)/episodes/\(episode)", optional: true) as? Object,
              let v = Self.positive((o["data"] as? Object)?["score"]) else { return }
        Self.insert(&out, "mal", "MyAnimeList", Self.one(v))
    }

    private func resolveMAL(_ kitsu: Int?, _ ids: inout IDs) {
        guard ids.mal == nil else { return }
        if let kitsu, kitsu > 0, let id = try? IntroProxies.malFromKitsu(kitsu) { ids.mal = id; return }
        ids.mal = (try? IntroProxies.malFromJikan(ids.title, year: nil)) ?? nil
    }

    // MARK: TMDB

    private func tmdb(_ l: Lookup, _ path: String, _ query: String = "") -> Object? {
        let key = store.apiKey("tmdb")
        return key.isEmpty ? nil : l.json("\(Self.tmdbBase)/\(path)?api_key=\(HTTP.escape(key))\(query)") as? Object
    }

    private func resolveTMDB(_ l: Lookup, _ kind: String, _ ids: inout IDs) {
        guard ids.tmdb == nil, let o = tmdb(l, "find/\(ids.imdb)", "&external_source=imdb_id") else { return }
        for field in kind == "series" ? ["tv_results", "movie_results"] : ["movie_results", "tv_results"] {
            guard let item = (o[field] as? [Object])?.first else { continue }
            ids.tmdb = JSON.uint(item["id"])
            ids.tmdbIsTV = field == "tv_results"
            if ids.title.isEmpty { ids.title = (item["name"] ?? item["title"]) as? String ?? "" }
            return
        }
    }

    private func tmdbVote(_ o: Object?, _ out: inout Scores) {
        if let v = Self.positive(o?["vote_average"]) { Self.insert(&out, "tmdb", "TMDB", Self.whole(v * 10) + "%", percent: true) }
    }

    private func tmdbSeasonLengths(_ l: Lookup, _ ids: IDs) -> [Int] {
        guard let id = ids.tmdb, ids.tmdbIsTV != false else { return [] }
        return Self.lengths((tmdb(l, "tv/\(id)")?["seasons"] as? [Object] ?? []).reduce(into: [:]) {
            if let n = JSON.uint($1["season_number"]), n > 0 { $0[n] = JSON.uint($1["episode_count"]) ?? 0 }
        })
    }

    private func tmdbSeasonNumbers(_ l: Lookup, _ id: Int, _ season: Int) -> [Int]? {
        let key = "\(id):\(season)"
        if let hit = lock.withLock({ tmdbSeasons[key] }) { return hit }
        guard season >= 1, let list = tmdb(l, "tv/\(id)/season/\(season)")?["episodes"] as? [Object] else { return nil }
        let numbers = list.compactMap { JSON.uint($0["episode_number"]) }
        guard numbers.count == list.count else { return nil }
        lock.withLock {
            if tmdbSeasons.count > 128 { tmdbSeasons.removeAll() }
            tmdbSeasons[key] = numbers
        }
        return numbers
    }

    private func tmdbEpisode(_ l: Lookup, _ r: TMDBReference, _ ids: inout IDs, _ out: inout Scores) {
        guard let id = ids.tmdb, ids.tmdbIsTV != false,
              let e = Self.tmdbNumber(r, { tmdbSeasonNumbers(l, id, $0) }),
              let o = tmdb(l, "tv/\(id)/season/\(e.season)/episode/\(e.number)", "&append_to_response=external_ids") else { return }
        ids.merge(IDs(episodeName: o["name"] as? String ?? "",
                      episodeImdb: ((o["external_ids"] as? Object)?["imdb_id"] as? String).flatMap(Self.normalizeImdb)))
        tmdbVote(o, &out)
    }

    // MARK: MDBList and TVmaze

    private func mdblist(_ l: Lookup, _ kind: String, _ ids: inout IDs, _ out: inout Scores) {
        let key = store.apiKey("mdblist"), media = kind == "series" ? "show" : "movie"
        guard !key.isEmpty,
              let o = l.json("https://api.mdblist.com/imdb/\(media)/\(ids.imdb)?apikey=\(HTTP.escape(key))") as? Object else { return }
        let found = (o["ids"] ?? o["id"]) as? Object
        ids.merge(IDs(title: o["title"] as? String ?? "", tmdb: JSON.uint(found?["tmdb"]),
                      traktId: JSON.uint(found?["trakt"]), mal: JSON.uint(found?["mal"])))
        for r in o["ratings"] as? [Object] ?? [] { Self.applyMDBList(r, &out) }
    }

    /// `value` uses the service's own scale and `score` is always out of 100.
    static func applyMDBList(_ r: Object, _ out: inout Scores) {
        let value = positive(r["value"]), score = positive(r["score"])
        let outOf100 = (score ?? value.map { $0 <= 10 ? $0 * 10 : $0 }).map(whole)
        switch (r["source"] as? String ?? "").lowercased() {
        case "imdb": if let value { insert(&out, "imdb", "IMDb", one(value)) }
        case "metacriticuser": if let value { insert(&out, "mcusers", "MC Users", one(value)) }
        case "metacritic": if let outOf100 { insert(&out, "metacritic", "Metacritic", outOf100) }
        case "tmdb":
            if let v = score ?? value.map({ $0 * 10 }) { insert(&out, "tmdb", "TMDB", whole(v) + "%", percent: true) }
        case "tomatoes", "rottentomatoes", "rt":
            if let outOf100 { insert(&out, "rt", "Rotten Tomatoes", outOf100 + "%", percent: true) }
        case "trakt": if let outOf100 { insert(&out, "trakt", "Trakt", outOf100 + "%", percent: true) }
        case "mal", "myanimelist": if let v = value ?? score { insert(&out, "mal", "MyAnimeList", whole(v)) }
        case "letterboxd", "letterbox":
            if let v = value.flatMap({ $0 <= 5 ? $0 : nil }) ?? score.map({ $0 > 5 ? $0 / 20 : $0 }) {
                insert(&out, "letterboxd", "Letterboxd", one(v))
            }
        default: break
        }
    }

    private func tvmazeShow(_ l: Lookup, _ ids: inout IDs) -> Object? {
        let o = l.json("\(Self.tvmazeBase)/lookup/shows?imdb=\(ids.imdb)", optional: true) as? Object
        if ids.title.isEmpty { ids.title = o?["name"] as? String ?? "" }
        return o
    }

    private func tvmazeScore(_ o: Object, _ out: inout Scores) {
        guard let v = Self.outOf10((o["rating"] as? Object)?["average"]) else { return }
        Self.insert(&out, "tvmaze", "TVmaze", Self.one(v))
        if let url = Self.text(o["url"]), url.hasPrefix("https://") { Self.link(&out, "tvmaze", url) }
    }

    private func tvmazeEpisode(_ l: Lookup, _ e: Episode, absolute: Int, total: Int, _ ids: inout IDs, _ out: inout Scores) {
        guard e.season >= 1, e.number >= 1, let id = JSON.uint(tvmazeShow(l, &ids)?["id"]),
              let list = l.json("\(Self.tvmazeBase)/shows/\(id)/episodes", optional: true) as? [Object] else { return }
        let hit = list.first { JSON.uint($0["season"]) == e.season && JSON.uint($0["number"]) == e.number }
            ?? Self.tvmazeIndex(listed: list.count, total: total, absolute: absolute).map { list[$0] }
        guard let hit else { return }
        if ids.episodeName.isEmpty { ids.episodeName = hit["name"] as? String ?? "" }
        tvmazeScore(hit, &out)
    }

    // MARK: Links

    static func addLinks(_ s: inout Scores, _ kind: String, _ ids: IDs, _ e: Episode?) {
        let series = kind == "series"
        let ep = series ? e : nil
        let title = "https://www.imdb.com/title/"
        if e == nil {
            link(&s, "imdb", "\(title)\(ids.imdb)/")
            link(&s, "fsk", "\(title)\(ids.imdb)/parentalguide")
        } else if let id = ids.episodeImdb {
            link(&s, "imdb", "\(title)\(id)/")
            link(&s, "fsk", "\(title)\(id)/parentalguide")
        } else {
            link(&s, "imdb", "\(title)\(ids.imdb)/episodes/?season=\(e!.season)")
        }
        if let id = ids.tmdb {
            link(&s, "tmdb", "https://www.themoviedb.org/\(series ? "tv" : "movie")/\(id)"
                + (ep.map { "/season/\($0.season)/episode/\($0.number)" } ?? ""))
        }
        if let id = ids.trakt {
            link(&s, "trakt", "https://trakt.tv/\(series ? "shows" : "movies")/\(id)"
                + (ep.map { "/seasons/\($0.season)/episodes/\($0.number)" } ?? ""))
        }
        let rt = slug(ids.title, "_"), mc = slug(ids.title, "-"), name = slug(ids.episodeName, "-")
        if !rt.isEmpty {
            link(&s, "rt", "https://www.rottentomatoes.com/\(series ? "tv" : "m")/\(rt)"
                + (ep.map { String(format: "/s%02d/e%02d", $0.season, $0.number) } ?? ""))
            let url = "https://www.metacritic.com/\(series ? "tv" : "movie")/\(mc)/"
                + (ep.map { "season-\($0.season)/" + (name.isEmpty ? "" : "episode-\($0.number)-\(name)/") } ?? "")
            link(&s, "metacritic", url)
            link(&s, "mcusers", url)
        }
        if let id = ids.mal { link(&s, "mal", "https://myanimelist.net/anime/\(id)") }
        link(&s, "letterboxd", "https://letterboxd.com/imdb/\(ids.imdb)/")
    }

    // MARK: Cache

    private static func scoreCount(_ p: Object) -> Int {
        (p["ratings"] as? [[String: String]] ?? []).filter { scoreKeys.contains($0["key"] ?? "") }.count
    }

    /// Keeps a good answer over a later, poorer one while it is still fresh.
    func cacheStore(_ key: String, _ payload: Object, episode: Bool) {
        let count = Self.scoreCount(payload), complete = payload["complete"] as? Bool ?? true
        let ttl: TimeInterval = count == 0 ? (episode ? 2 : 15) : complete ? 600 : 5
        lock.withLock {
            if let old = cache[key], Date().timeIntervalSince(old.at) < old.ttl {
                let oldComplete = old.payload["complete"] as? Bool ?? true
                if oldComplete && !complete || oldComplete == complete && Self.scoreCount(old.payload) > count { return }
            }
            cache[key] = (Date(), ttl, payload)
            if cache.count > 256 { cache = cache.filter { Date().timeIntervalSince($0.value.at) < $0.value.ttl } }
        }
    }

    func cached(_ key: String) -> Object? {
        lock.withLock { cache[key].flatMap { Date().timeIntervalSince($0.at) < $0.ttl ? $0.payload : nil } }
    }

    // MARK: Lookup

    func titleRatings(imdbId: String, mediaType: String, season: Int?, episode: Int?, mode: String,
                      exactCinemeta: Bool?, layout rawLayout: String?, kitsuId: Int?) throws -> Object {
        guard let id = Self.normalizeImdb(imdbId) else { throw APIError("Ratings lookup requires a valid IMDb id (tt…).") }
        let kind: String
        switch mediaType.trimmingCharacters(in: .whitespaces).lowercased() {
        case "movie", "film": kind = "movie"
        case "series", "tv", "show", "anime": kind = "series"
        default: throw APIError("Ratings lookup requires media type movie or series.")
        }
        let fast = mode.lowercased() == "fast"
        let layout = Self.parseLayout(rawLayout, exactCinemeta: exactCinemeta)
        var wanted: Episode?
        if kind == "series", let s = season, let e = episode, s > 0, e > 0 { wanted = Episode(season: s, number: e) }

        let keys = ["tmdb", "mdblist", "trakt"].map(store.apiKey).joined(separator: "\n").hashValue
        let cacheKey = "\(id):\(kind):\(season ?? 0):\(episode ?? 0):\(fast):\(layout.rawValue):\(kitsuId ?? 0):\(keys)"
        if let hit = cached(cacheKey) { return hit }

        let l = Lookup()
        var run = Run(ids: IDs(imdb: id), kind: kind)
        first(l, &run, fast: fast, episode: wanted != nil)
        var linked = wanted
        if !fast {
            if let wanted {
                linked = episodeScores(l, &run, wanted, layout, kitsuId)
            } else {
                titleScores(l, &run)
            }
        }
        Self.addLinks(&run.scores, run.kind, run.ids, linked)
        let payload: Object = [
            "ratings": Self.order.compactMap { run.scores[$0] }, "complete": l.complete,
            "type": run.kind, "typeVerified": !fast && run.ids.tmdbIsTV != nil,
        ]
        cacheStore(cacheKey, payload, episode: wanted != nil)
        return payload
    }

    private struct Run {
        var ids: IDs
        var kind: String
        var scores = Scores()
        var videos = [Object]()

        mutating func merge(_ ids: IDs, _ scores: Scores = [:]) {
            self.ids.merge(ids)
            RatingsProxy.merge(&self.scores, scores)
        }
    }

    /// Cinemeta and the aggregator, plus the ids the other services need.
    private func first(_ l: Lookup, _ run: inout Run, fast: Bool, episode: Bool) {
        let kind = run.kind, imdb = run.ids.imdb
        var cinIds = run.ids, tmdbIds = run.ids, traktIds = run.ids
        var cin = Scores(), agg = Scores(), videos = [Object]()
        var work: [() -> Void] = [{ videos = self.cinemeta(l, kind, &cinIds, &cin) }]
        if fast || !episode { work.append { agg = self.aggregator(l, kind, imdb) } }
        if !fast {
            work.append { self.resolveTMDB(l, kind, &tmdbIds) }
            work.append { self.resolveTrakt(l, kind, &traktIds) }
        }
        Self.parallel(work)
        run.videos = videos
        run.merge(cinIds, cin)
        run.merge(tmdbIds, agg)
        run.merge(traktIds)
        // Scores for the whole show would be wrong on an episode.
        if episode { run.scores = run.scores.filter { ["fsk", "tvdb"].contains($0.key) } }
    }

    private func titleScores(_ l: Lookup, _ run: inout Run) {
        // TMDB knows this id as the other type: start over with the right one.
        let retype = run.ids.tmdbIsTV.map { $0 ? "series" : "movie" }.flatMap { $0 == run.kind ? nil : $0 }
        if let retype {
            run.kind = retype
            run.scores = run.scores.filter { $0.key == "fsk" }
        }
        let kind = run.kind, ids = run.ids
        var cinIds = IDs(imdb: ids.imdb), mdbIds = cinIds, malIds = IDs(), tvIds = ids
        var cin = Scores(), agg = Scores(), mdb = Scores(), tm = Scores(), tr = Scores(), mal = Scores(), tv = Scores()
        var work: [() -> Void] = [
            { self.mdblist(l, kind, &mdbIds, &mdb) },
            { if let id = ids.tmdb { self.tmdbVote(self.tmdb(l, "\(kind == "series" ? "tv" : "movie")/\(id)"), &tm) } },
            { if let id = ids.trakt { _ = self.trakt(l, "\(kind == "series" ? "shows" : "movies")/\(HTTP.escape(id))/ratings", &tr) } },
            { self.malTitle(l, ids.title, &malIds, &mal) },
        ]
        if kind == "series" { work.append { if let o = self.tvmazeShow(l, &tvIds) { self.tvmazeScore(o, &tv) } } }
        if retype != nil {
            work.append { _ = self.cinemeta(l, kind, &cinIds, &cin) }
            work.append { agg = self.aggregator(l, kind, ids.imdb) }
        }
        Self.parallel(work)
        if !cinIds.title.isEmpty { run.ids.title = cinIds.title }
        run.merge(cinIds, cin)
        run.merge(mdbIds, agg)
        run.merge(malIds, mdb)
        run.merge(tvIds, tm)
        for s in [tr, mal, tv] { Self.merge(&run.scores, s) }
    }

    /// Returns the numbering that was used, for the links.
    private func episodeScores(_ l: Lookup, _ run: inout Run, _ e: Episode, _ layout: Layout, _ kitsu: Int?) -> Episode {
        let started = Date(), kind = run.kind, imdb = run.ids.imdb, videos = run.videos
        func budgetLeft() -> Bool { Date().timeIntervalSince(started) < Self.extrasBudget }

        let known = run.ids
        var tmdbLen = [Int](), mdbIds = IDs(imdb: imdb), titleOnly = Scores()
        Self.parallel([{ tmdbLen = self.tmdbSeasonLengths(l, known) }, { self.mdblist(l, kind, &mdbIds, &titleOnly) }])
        run.merge(mdbIds)
        if known.tmdb == nil { tmdbLen = tmdbSeasonLengths(l, run.ids) }

        let cinLen = Self.seasonLengths(videos)
        let cinTotal = cinLen.reduce(0, +), tmdbTotal = tmdbLen.reduce(0, +)
        let m = Self.resolve(e, videos: videos, cinemeta: cinLen, tmdb: tmdbLen, layout)
        let absolute = Self.mappedAbsolute(m, cinemeta: cinLen, tmdb: tmdbLen) ?? e.number
        // The show's own TVDB score was only a stand-in.
        run.scores["tvdb"] = nil
        applyEpisode(videos, m.cinemeta, absolute, &run.ids, &run.scores)

        func joinable(_ t: Episode) -> Bool {
            Self.absolute(tmdbLen, t) != nil && Self.joinAllowed(e, t, cinemeta: cinLen, total: tmdbTotal)
        }
        let ref = TMDBReference(requested: e, mapped: m.tmdb, seasonLength: Self.length(tmdbLen, m.tmdb.season), allowJoin: joinable(m.tmdb))
        let malNumber = (kitsu ?? 0) > 0 || layout == .absolute ? e.number : max(1, absolute)
        resolveMAL(kitsu, &run.ids)

        let ids = run.ids
        var tmIds = ids, trIds = ids, tvIds = ids
        var tm = Scores(), tr = Scores(), tv = Scores(), mal = Scores(), agg = Scores()
        Self.parallel([
            { self.tmdbEpisode(l, ref, &tmIds, &tm) },
            {
                if !self.traktEpisode(l, m.cinemeta, &trIds, &tr), m.tmdb != m.cinemeta {
                    _ = self.traktEpisode(l, m.tmdb, &trIds, &tr)
                }
            },
            { self.tvmazeEpisode(l, m.cinemeta, absolute: absolute, total: cinTotal, &tvIds, &tv) },
            { if let id = ids.mal { self.malEpisode(l, id, malNumber, &mal) } },
            { agg = self.aggregator(l, kind, imdb) },
        ])
        run.merge(tmIds, tm)
        run.merge(trIds, tr)
        run.merge(tvIds, tv)
        run.merge(IDs(), mal)
        run.merge(IDs(), agg.filter { $0.key == "fsk" })

        var haveIMDb = run.ids.episodeImdb.map { episodeIMDb(l, $0, &run.scores) } ?? false
        var linked = m.cinemeta
        if run.scores["imdb"] == nil, run.scores["tmdb"] == nil {
            for next in Self.candidates(e, cinemeta: cinLen, tmdb: tmdbLen, layout) where budgetLeft() {
                if next.cinemeta == m.cinemeta && next.tmdb == m.tmdb { continue }
                applyEpisode(videos, next.cinemeta, next.absolute, &run.ids, &run.scores)
                if joinable(next.tmdb) {
                    var more = run.ids, scores = Scores()
                    // This id belongs to the numbering that found nothing.
                    let before = more.episodeImdb
                    more.episodeImdb = nil
                    tmdbEpisode(l, TMDBReference(requested: Episode(season: 0, number: 0), mapped: next.tmdb,
                                                 seasonLength: Self.length(tmdbLen, next.tmdb.season), allowJoin: true), &more, &scores)
                    if let fresh = more.episodeImdb, fresh != before {
                        run.ids.episodeImdb = fresh
                        if !haveIMDb { haveIMDb = episodeIMDb(l, fresh, &run.scores) }
                    }
                    run.merge(more, scores)
                }
                if run.scores["imdb"] != nil || run.scores["tmdb"] != nil {
                    linked = next.cinemeta
                    break
                }
            }
        }
        if run.scores["mal"] == nil, run.ids.mal == nil, budgetLeft() {
            resolveMAL(kitsu, &run.ids)
            if let id = run.ids.mal { malEpisode(l, id, malNumber, &run.scores) }
        }
        return linked
    }
}
