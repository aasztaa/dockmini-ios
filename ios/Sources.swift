import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(CryptoKit)
import CryptoKit
#endif

typealias Object = [String:Any]

extension Dictionary where Key == String, Value == Any {
    func str(_ keys: String...) -> String {
        for k in keys {
            if let s = self[k] as? String, !s.isEmpty { return s }
            if let n = self[k] as? NSNumber { return n.stringValue }
        }
        return ""
    }
    func obj(_ key: String) -> Object { self[key] as? Object ?? [:] }
    func rows(_ key: String) -> [Object] { self[key] as? [Object] ?? [] }
    func names(_ key: String) -> String { rows(key).map { $0.str("name") }.joined(separator: " / ") }
}

func clean(_ s: String) -> String {
    s.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        .replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(of: "&#039;", with: "'")
        .replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "\\u0026", with: "&")
        .trimmingCharacters(in: .whitespacesAndNewlines)
}

func clock(_ sec: Int) -> String { String(format: "%d:%02d", max(0,sec)/60,max(0,sec)%60) }
func seconds(_ s: String) -> Int {
    let v = s.split(separator: ":").reduce(0.0) { $0 * 60 + (Double($1) ?? 0) }
    return v.isFinite && v > 0 && v < 10_000_000 ? Int(v) : 0
}
func encoded(_ text: String) -> String {
    text.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-_.~"))) ?? ""
}

enum TrackVariant: Int {
    case original = 0
    case instrumental = 1
    case cover = 2
    var label: String {
        switch self {
        case .original: return "原唱"
        case .instrumental: return "伴奏"
        case .cover: return "非原唱"
        }
    }
}

struct Track: Identifiable, Codable, Hashable {
    static let names = ["网易云","酷我","5sing","Audius","ccMixter","维基共享","Jamendo","FMA","互联网档案馆","QQ 音乐","本地","示例"]
    let source: Int
    let sid: String
    var title: String
    var artist: String
    var duration = 0
    var cover = ""
    var link = ""
    var format = ""
    var file = ""
    var variant = 0
    var id: String { "\(source)-\(sid)" }
    var label: String { Self.names[source] }
    var version: TrackVariant { TrackVariant(rawValue: variant) ?? .original }
    enum CodingKeys: String, CodingKey {
        case source, sid, title, artist, duration, cover, link, format, file, variant
    }
    init(source: Int, sid: String, title: String, artist: String, duration: Int = 0,
         cover: String = "", link: String = "", format: String = "", file: String = "", variant: Int = 0) {
        self.source = source; self.sid = sid; self.title = title; self.artist = artist
        self.duration = duration; self.cover = cover; self.link = link; self.format = format
        self.file = file; self.variant = variant
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        source = try c.decode(Int.self, forKey: .source)
        sid = try c.decode(String.self, forKey: .sid)
        title = try c.decode(String.self, forKey: .title)
        artist = try c.decode(String.self, forKey: .artist)
        duration = try c.decodeIfPresent(Int.self, forKey: .duration) ?? 0
        cover = try c.decodeIfPresent(String.self, forKey: .cover) ?? ""
        link = try c.decodeIfPresent(String.self, forKey: .link) ?? ""
        format = try c.decodeIfPresent(String.self, forKey: .format) ?? ""
        file = try c.decodeIfPresent(String.self, forKey: .file) ?? ""
        variant = try c.decodeIfPresent(Int.self, forKey: .variant) ?? 0
    }
    var key: String {
        let clean: (String) -> String = { s in
            let t = s.lowercased().components(separatedBy:.whitespacesAndNewlines).joined()
            return String(String.UnicodeScalarView(t.unicodeScalars.filter {
                !CharacterSet.punctuationCharacters.contains($0) && !CharacterSet.symbols.contains($0)
            }))
        }
        return clean(title) + "|" + clean(artist)
    }
    var quality: Int {
        let base = [0:9, 1:8, 9:7, 2:6, 3:5, 6:5, 7:5, 4:4, 5:3, 8:3][source] ?? 2
        return base + (format.uppercased().contains("FLAC") || format.uppercased().contains("WAV") ? 2 : 0)
    }
    static let tide = Track(source: 11, sid: "tide", title: "潮汐来信", artist: "MusicDock", duration: 60,
        link: "https://raw.githubusercontent.com/HRuiCcc/RuiC-MusicDock/8d96ec794bc572bf80e8efccb98e344bb28c8be0/web/tide.mp3", format: "MP3")
}

struct Verse: Identifiable {
    var id: Int
    var text: String
    static func parse(_ lrc: String) -> [Verse] {
        let pattern = try! NSRegularExpression(pattern: #"\[(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?\]"#)
        let offset = lrc.range(of: #"(?i)\[offset:\s*[+-]?\d+\]"#, options: .regularExpression)
            .flatMap { Int(lrc[$0].dropFirst(8).dropLast().trimmingCharacters(in: .whitespaces)) } ?? 0
        var entries: [Int:String] = [:]
        for raw in lrc.components(separatedBy: .newlines) {
            let span = NSRange(raw.startIndex..., in: raw)
            let words = pattern.stringByReplacingMatches(in: raw, range: span, withTemplate: "")
                .trimmingCharacters(in: .whitespaces)
            if words.isEmpty { continue }
            for match in pattern.matches(in: raw, range: span) {
                func part(_ i: Int) -> String { Range(match.range(at: i), in: raw).map { String(raw[$0]) } ?? "0" }
                let ms = (Int(part(1)) ?? 0)*60000 + (Int(part(2)) ?? 0)*1000
                let key = max(0, ms + (Int((part(3)+"000").prefix(3)) ?? 0) - max(-86400000,min(86400000,offset)))
                if let prev = entries[key], prev != words { entries[key] = prev + " / " + words }
                else { entries[key] = words }
            }
        }
        return entries.keys.sorted().map { Verse(id: $0, text: entries[$0]!) }
    }
}

enum API {
    static let net = "https://music.163.com/api/"
    static let five = "http://mobileapi.5sing.kugou.com/song/"
    static let jam = "https://www.jamendo.com/api/"
    static let archive = "https://archive.org/"
    nonisolated(unsafe) static var onFallback: ((String) -> Void)?
    static let referers = ["music.163.com":"https://music.163.com/","search.kuwo.cn":"https://www.kuwo.cn/",
                           "search.5sing.kugou.com":"http://5sing.kugou.com/","c.y.qq.com":"https://y.qq.com/",
                           "u.y.qq.com":"https://y.qq.com/","ccmixter.org":"https://ccmixter.org/",
                           "freemusicarchive.org":"https://freemusicarchive.org/",
                           "krcs.kugou.com":"https://www.kugou.com/","lyrics.kugou.com":"https://www.kugou.com/"]
    static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 12
        c.timeoutIntervalForResource = 24
        c.httpMaximumConnectionsPerHost = 3
        c.urlCache = nil
        return URLSession(configuration: c)
    }()
    static func url(_ s: String) throws -> URL {
        let https = s.hasPrefix("http://") ? "https://" + String(s.dropFirst(7)) : s
        guard let u = URL(string: https), u.scheme == "https", u.host != nil, u.user == nil else { throw URLError(.badURL) }
        return u
    }
    static func bytes(_ s: String, _ form: String? = nil) async throws -> Data {
        let address: URL
        if s.hasPrefix(five) || s.hasPrefix("http://search.5sing.kugou.com/") {
            guard let u = URL(string: s) else { throw URLError(.badURL) }
            address = u
        } else { address = try url(s) }
        var r = URLRequest(url: address)
        if address.host == "ccmixter.org" { r.timeoutInterval = 24 }
        r.setValue("MusicDock/2.1 (https://github.com/HRuiCcc/RuiC-MusicDock)", forHTTPHeaderField: "User-Agent")
        if let body = form {
            r.httpMethod = "POST"
            r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            r.httpBody = Data(body.utf8)
        }
        if let ref = referers[address.host ?? ""] { r.setValue(ref, forHTTPHeaderField: "Referer") }
        if address.host == "mobi.kuwo.cn" { r.setValue("okhttp/3.10.0", forHTTPHeaderField: "User-Agent") }
        if ["krcs.kugou.com","lyrics.kugou.com"].contains(address.host ?? "") {
            r.setValue("Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/120 Safari/537.36",
                       forHTTPHeaderField: "User-Agent")
        }
        #if canImport(CryptoKit)
        if s.hasPrefix(jam) {
            let nonce = "0.\(UInt64.random(in: 1...UInt64.max))"
            let hash = Insecure.SHA1.hash(data: Data((address.path+nonce).utf8)).map { String(format: "%02x",$0) }.joined()
            r.setValue("$\(hash)*\(nonce)~", forHTTPHeaderField: "x-jam-call")
            r.setValue("4rkl5f", forHTTPHeaderField: "x-jam-version")
            r.setValue("XMLHttpRequest", forHTTPHeaderField: "x-requested-with")
            r.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
            r.setValue("https://www.jamendo.com/search", forHTTPHeaderField: "Referer")
        }
        #endif
        let (data,response) = try await session.data(for: r)
        guard (response as? HTTPURLResponse)?.statusCode == 200, data.count <= 4*1024*1024 else { throw URLError(.badServerResponse) }
        return data
    }
    static func json(_ data: Data) throws -> Any {
        if let value = try? JSONSerialization.jsonObject(with: data) { return value }
        // Kuwo also sends single-quoted JSON with escaped apostrophes.
        var out = "", inside = false, escaped = false
        for ch in String(decoding: data, as: UTF8.self) {
            if escaped {
                if ch != "'" && ch != "&" { out.append("\\") }
                out.append(ch); escaped = false
            } else if ch == "\\" && inside { escaped = true }
            else if ch == "'" { out.append("\""); inside.toggle() }
            else if ch == "\"" && inside { out += "\\\"" }
            else { out.append(ch) }
        }
        return try JSONSerialization.jsonObject(with: Data(out.utf8))
    }
    static func get(_ s: String, _ form: String? = nil) async throws -> Object {
        try await json(bytes(s,form)) as? Object ?? [:]
    }
    static func array(_ s: String) async throws -> [Object] {
        try await json(bytes(s)) as? [Object] ?? []
    }
    static func fma(_ data: Data) -> [Object] {
        String(decoding: data, as: UTF8.self).components(separatedBy: "data-track-info='").dropFirst().compactMap { part in
            guard let end = part.firstIndex(of: "'") else { return nil }
            let text = part[..<end].replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&#039;", with: "'").replacingOccurrences(of: "&amp;", with: "&")
            return try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? Object
        }
    }
    static func parse(_ source: Int, _ rows: [Object], _ high: Bool) -> [Track] {
        var seen = Set<String>()
        return rows.prefix(300).compactMap { r -> Track? in
            var id = r.str("id"), name = r.str("name","title"), artist = "", cover = "", link = "", format = ""
            var sec = seconds(r.str("duration"))
            switch source {
            case 0:
                artist = r.names(r["ar"] != nil ? "ar" : "artists")
                sec = seconds(r.str("dt","duration")) / 1000
                cover = r.obj(r["al"] != nil ? "al" : "album").str("picUrl")
                if !cover.isEmpty && !cover.contains("?") { cover += "?param=240y240" }
            case 1:
                id = r.str("DC_TARGETID","MUSICRID","rid","musicrid").replacingOccurrences(of: "MUSIC_", with: "")
                name = r.str("SONGNAME","NAME","name"); artist = r.str("ARTIST","artist")
                sec = seconds(r.str("DURATION","duration")); cover = r.str("web_albumpic_short","PICPATH","pic","albumpic")
                if !cover.isEmpty && !cover.hasPrefix("http") { cover = "https://img1.kuwo.cn/star/albumcover/" + cover }
            case 2:
                guard !r.str("songId").isEmpty else { return nil }
                id = r.str("songId")+":"+(r.str("typeEname").isEmpty ? "yc" : r.str("typeEname"))
                name = r.str("songName"); artist = r.str("singer")
            case 3:
                guard r["is_streamable"] as? Bool != false else { return nil }
                artist = r.obj("user").str("name"); cover = r.obj("artwork").str("150x150","480x480")
                link = "https://api.audius.co/v1/tracks/\(encoded(id))/stream?app_name=MusicDock"
            case 4:
                id = r.str("upload_id"); name = r.str("upload_name"); artist = r.str("user_name")
                for f in r.rows("files") {
                    let info = f.obj("file_format_info")
                    let ext = info.str("default-ext").isEmpty ? (f.str("file_name") as NSString).pathExtension : info.str("default-ext")
                    guard ["mp3","flac","m4a","wav"].contains(ext), f.str("download_url").hasPrefix("http") else { continue }
                    format = ext.uppercased(); link = f.str("download_url"); sec = seconds(info.str("ps"))
                    if ext == (high ? "flac" : "mp3") { break }
                }
                if link.isEmpty { return nil }
            case 5:
                guard let info = r.rows("imageinfo").first, info.str("mime").hasPrefix("audio/") else { return nil }
                link = info.str("url"); id = r.str("pageid")
                artist = info.obj("extmetadata").obj("Artist").str("value")
                format = (link as NSString).pathExtension.uppercased()
                guard ["MP3","WAV","FLAC","M4A","AIFF","AAC"].contains(format) else { return nil }
                name = (name as NSString).deletingPathExtension.replacingOccurrences(of: "File:", with: "").replacingOccurrences(of: "_", with: " ")
            case 6:
                artist = r.obj("artist").str("name"); cover = r.obj("cover").obj("small").str("size150","size200")
            case 7:
                artist = r.str("artistName"); link = r.str("url")
                guard link.hasPrefix("https://freemusicarchive.org/") else { return nil }
            case 9:
                id = r.str("songmid"); name = r.str("songname","name"); artist = r.names("singer"); sec = seconds(r.str("interval"))
                if !r.str("albummid").isEmpty { cover = "https://y.gtimg.cn/music/photo_new/T002R300x300M000\(r.str("albummid")).jpg" }
            default: return nil
            }
            guard !id.isEmpty, seen.insert(id).inserted else { return nil }
            return Track(source: source, sid: id, title: clean(name.isEmpty ? "未知曲目" : name),
                         artist: clean(artist.isEmpty ? Track.names[source] : artist), duration: sec, cover: cover, link: link, format: format)
        }
    }

    /// Classify search results into 原唱 / 伴奏 / 非原唱 using explicit version tags
    /// plus cross-source artist consensus for the canonical (original) singer.
    static func classify(_ rows: [Track], keyword: String = "") -> [Track] {
        guard !rows.isEmpty else { return rows }
        let instr = try! NSRegularExpression(pattern: "(?i)(伴奏|纯音乐|无人声|去人声|抠人声|伴唱|卡拉OK|backing\\s*track|instrumental|karaoke|minus\\s*one|music\\s*only|no\\s*vocals?)")
        let cover = try! NSRegularExpression(pattern: "(?i)(翻唱|翻自|翻录|重新演绎|致敬|现场版|演唱会|不插电|弹唱|改编|男声版|女声版|童声版|方言版|钢琴版|吉他版|加速版|减速版|慢版|升调版|降调版|DJ版|remix|cover\\s*by|\\(cover|\\[cover|\\(live|\\[live|live版|unplugged|acoustic|demo)")
        func hit(_ re: NSRegularExpression, _ text: String) -> Bool {
            re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
        }
        let generic: Set<String> = ["群星","various artists","various","未知歌手","未知","unknown","musicdock","本地音乐"]
        func names(_ s: String) -> [String] {
            let cleaned = s.replacingOccurrences(of: " feat. ", with: "/", options: .caseInsensitive)
                .replacingOccurrences(of: " ft. ", with: "/", options: .caseInsensitive)
            return cleaned.components(separatedBy: CharacterSet(charactersIn: "/&、,，;；+·|"))
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
                .filter { $0.count >= 2 && !generic.contains($0) }
        }
        func same(_ a: String, _ b: String) -> Bool {
            a == b || (min(a.count, b.count) >= 2 && (a.contains(b) || b.contains(a)))
        }
        func tag(_ t: Track) -> Int {
            let tail = t.sid.components(separatedBy: ":").last?.lowercased() ?? ""
            if tail == "bz" || hit(instr, t.title + " " + t.artist + " " + t.format) { return 1 }
            if tail == "fc" || hit(cover, t.title + " " + t.artist) { return 2 }
            return 0
        }
        var weights: [String: Double] = [:]
        let authority: [Int: Double] = [0:2.2, 1:1.5, 9:1.5, 2:0.9, 3:0.6, 6:0.6, 7:0.5, 4:0.5, 5:0.4, 8:0.4]
        for (i, t) in rows.enumerated() where tag(t) != 1 {
            let w = max(0.3, 1.7 - Double(i) / 40.0) * (authority[t.source] ?? 0.5)
            for n in names(t.artist) { weights[n, default: 0] += w }
        }
        let kwNames = names(keyword)
        for n in Array(weights.keys) where kwNames.contains(where: { same($0, n) }) {
            weights[n] = (weights[n] ?? 0) * 3
        }
        let top = weights.max { $0.value < $1.value }
        let canonical: String? = (top?.value ?? 0) >= 2.2 ? top?.key : nil
        var out = rows
        for i in out.indices {
            let mark = tag(out[i])
            if mark != 0 { out[i].variant = mark; continue }
            if let canon = canonical, !names(out[i].artist).contains(where: { same($0, canon) }) {
                out[i].variant = 2
            } else {
                out[i].variant = 0
            }
        }
        if !out.contains(where: { $0.variant == 0 }) {
            let candidates = out.indices.filter { out[$0].variant != 1 }
            if let best = candidates.max(by: { a, b in
                (weights[names(out[a].artist).first ?? ""] ?? 0) < (weights[names(out[b].artist).first ?? ""] ?? 0)
            }) { out[best].variant = 0 }
        }
        return out
    }

    static func search(_ src: Int, _ keyword: String, _ high: Bool, offset: Int = 0) async throws -> [Track] {
        let q = encoded(keyword)
        let page = offset / 20 + 1
        let rows: [Object]
        switch src {
        case 0: rows = try await get(net+"cloudsearch/pc","s=\(q)&type=1&limit=20&offset=\(offset)").obj("result").rows("songs")
        case 1: rows = try await get("https://search.kuwo.cn/r.s?all=\(q)&ft=music&itemset=web_2013&client=kt&pn=\(offset)&rn=20&rformat=json&encoding=utf8").rows("abslist")
        case 2: rows = try await get("http://search.5sing.kugou.com/home/json?keyword=\(q)&sort=1&page=\(page)&filter=0&type=0").rows("list")
        case 3: rows = try await get("https://api.audius.co/v1/tracks/search?query=\(q)&limit=20&offset=\(offset)&app_name=MusicDock").rows("data")
        case 4: rows = try await array("https://ccmixter.org/api/query?f=json&search=\(q)&limit=20&offset=\(offset)")
        case 5:
            let res = try await get("https://commons.wikimedia.org/w/api.php?action=query&format=json&generator=search&gsrsearch=filetype%3Aaudio%20\(q)&gsrnamespace=6&gsrlimit=20&gsroffset=\(offset)&prop=imageinfo&iiprop=url%7Cmime%7Cextmetadata&iiextmetadatafilter=Artist")
            if res["error"] != nil { throw URLError(.badServerResponse) }
            rows = res.obj("query").obj("pages").values.compactMap { $0 as? Object }
        case 6: rows = try await array(jam+"search?query=\(q)&type=track&limit=20&identities=www&offset=\(offset)")
        case 7: rows = try await fma(bytes("https://freemusicarchive.org/search?quicksearch=\(q)&pageSize=20&page=\(page)"))
        case 8:
            if offset > 0 { return [] }
            let word = keyword.filter { $0.isLetter || $0.isNumber || $0 == " " }
            let query = encoded("title:(\(word)) AND mediatype:audio AND collection:(netlabels OR audio_music OR etree OR opensource_audio)")
            let docs = try await get(archive+"advancedsearch.php?q=\(query)&fl%5B%5D=identifier&rows=3&output=json&sort%5B%5D=downloads%20desc").obj("response").rows("docs")
            var items: [Track] = []
            for doc in docs.prefix(3) {
                let key = encoded(doc.str("identifier"))
                let data = try await get(archive+"metadata/"+key)
                var best: [String:Track] = [:]
                for file in data.rows("files") {
                    let name = file.str("name")
                    let ext = (name as NSString).pathExtension.lowercased()
                    let stem = (name as NSString).deletingPathExtension
                    guard ["mp3","flac","wav"].contains(ext), !stem.hasSuffix("_sample"), !stem.hasSuffix("_preview"),
                          best[stem] == nil || ext == (high ? "flac" : "mp3") else { continue }
                    let path = key+"/"+encoded(name).replacingOccurrences(of: "%2F", with: "/")
                    best[stem] = Track(source: 8, sid: path, title: file.str("title").isEmpty ? stem : file.str("title"),
                        artist: data.obj("metadata").str("creator"), duration: seconds(file.str("length")),
                        cover: archive+"services/img/"+key, link: archive+"download/"+path, format: ext.uppercased())
                }
                items += best.keys.sorted().compactMap { best[$0] }
                if items.count >= 20 { break }
            }
            return Array(items.prefix(20))
        default: return try await playlist(keyword)
        }
        return parse(src,rows,high)
    }

    static func detect(_ link: String) throws -> (Int,String) {
        guard let u = URLComponents(string: link), ["http","https"].contains(u.scheme ?? ""),
              u.user == nil, u.port == nil, let host = u.host?.lowercased() else { throw URLError(.badURL) }
        let src: Int, arg: String, path: String
        switch host {
        case "music.163.com","y.music.163.com": (src,arg,path) = (0,"id","playlist")
        case "www.kuwo.cn","kuwo.cn","m.kuwo.cn": (src,arg,path) = (1,"pid","playlist_detail")
        case "y.qq.com": (src,arg,path) = (9,"disstid","playlist")
        default: throw URLError(.badURL)
        }
        let route = u.fragment.flatMap { URLComponents(string: $0) } ?? u
        let parts = route.path.split(separator: "/").map(String.init)
        let index = parts.firstIndex(of: path)
        if src == 0 && index == nil { throw URLError(.badURL) }
        var id = route.queryItems?.first(where: { $0.name == arg })?.value ?? ""
        if id.isEmpty, let i = index, parts.indices.contains(i+1) { id = parts[i+1] }
        guard !id.isEmpty, id.allSatisfy({ $0.isASCII && $0.isNumber }) else { throw URLError(.badURL) }
        return (src,id)
    }
    static func playlist(_ link: String) async throws -> [Track] {
        let (src,id) = try detect(link)
        if src == 0 {
            let p = try await get(net+"v6/playlist/detail?id=\(id)&n=300&s=0").obj("playlist")
            var rows = p.rows("tracks")
            let ids = p.rows("trackIds").prefix(300).map { $0.str("id") }
            if ids.count > rows.count, let more = try? await get(net+"song/detail","ids="+encoded("["+ids.joined(separator: ",")+"]")).rows("songs"), more.count > rows.count { rows = more }
            return parse(0,rows,false)
        }
        if src == 1 {
            let p = try await get("https://m.kuwo.cn/newh5app/wapi/api/www/playlist/playListInfo?pid=\(id)&pn=1&rn=300").obj("data")
            return parse(1,p.rows(p["musicList"] == nil ? "list" : "musicList"),false)
        }
        let p = try await get("https://c.y.qq.com/qzone/fcg-bin/fcg_ucc_getcdinfo_byids_cp.fcg?type=1&json=1&utf8=1&onlysong=0&format=json&disstid=\(id)").rows("cdlist")
        return parse(9,p.first?.rows("songlist") ?? [],false)
    }
    static func fiveQuery(_ t: Track) -> String {
        let parts = t.sid.components(separatedBy: ":")
        return "?songid="+encoded(parts[0])+"&songtype="+encoded(parts.last ?? "yc")
    }
    static func resolve(_ t: Track, _ high: Bool, _ allowFallback: Bool = true) async throws -> URL {
        let id = encoded(t.sid)
        switch t.source {
        case 0:
            for level in high ? ["lossless","exhigh"] : ["exhigh"] {
                let body = "ids=%5B\(id)%5D&level=\(level)&encodeType="+(level == "lossless" ? "flac" : "mp3")
                if let row = try? await get(net+"song/enhance/player/url/v1?"+body,body).rows("data").first,
                   row["freeTrialInfo"] == nil || row["freeTrialInfo"] is NSNull, let target = try? url(row.str("url")) { return target }
                try Task.checkCancellation()
            }
            if let outer = try? url("https://music.163.com/song/media/outer/url?id=\(id).mp3"),
               await usable(outer, "music.163.com") { return outer }
            if allowFallback, let alt = try? await alternative(t, high) { return alt.0 }
            throw URLError(.resourceUnavailable)
        case 1:
            for br in high ? ["2000kflac","320kmp3","128kmp3"] : ["320kmp3","128kmp3"] {
                let d = try await get("https://mobi.kuwo.cn/mobi.s?f=web&source=kwplayer_ar_5.1.0.0_B_jiakong_vh.apk&type=convert_url_with_sign&br=\(br)&rid=\(id)").obj("data")
                if (d.str("rid").isEmpty || d.str("rid") == t.sid), let target = try? url(d.str("url")) { return target }
            }
        case 2: return try await url(get(five+"getSongUrl"+fiveQuery(t)).obj("data").str("squrl","squrl_backup","hqurl","hqurl_backup","lqurl"))
        case 6:
            let d = try await array(jam+"tracks?id%5B%5D="+id).first ?? [:]
            if let mp3 = try? url(d.obj("download").str("mp3")) { return mp3 }
            return try url(d.obj("stream").str("mp32","mp3"))
        case 7:
            let rows = try await fma(bytes(t.link))
            if let row = rows.first(where: { $0.str("id") == t.sid }) { return try url(row.str("fileUrl")) }
        case 9:
            for prefix in ["M800","M500"] {
                let param: Object = ["guid":"10000","songmid":[t.sid],"songtype":[0],"uin":"0","loginflag":1,"platform":"20","filename":[prefix+t.sid+t.sid+".mp3"]]
                let req: Object = ["req_0":["module":"vkey.GetVkeyServer","method":"CgiGetVkey","param":param] as Object]
                let payload = String(decoding: try JSONSerialization.data(withJSONObject:req), as: UTF8.self)
                let obj = try await get("https://u.y.qq.com/cgi-bin/musicu.fcg?format=json&data="+encoded(payload)).obj("req_0").obj("data")
                let path = obj.rows("midurlinfo").first?.str("purl") ?? ""
                let root = (obj["sip"] as? [String])?.first ?? ""
                if !path.isEmpty { return try url(path.hasPrefix("http") ? path : root+path) }
            }
        default: return try url(t.link)
        }
        throw URLError(.resourceUnavailable)
    }

    /// Verify that a resolved URL serves real audio rather than a 404, JSON error or short preview.
    static func usable(_ u: URL, _ host: String? = nil) async -> Bool {
        var r = URLRequest(url: u)
        r.httpMethod = "HEAD"
        r.timeoutInterval = 8
        if let ref = referers[u.host ?? ""] ?? host.flatMap({ referers[$0] }) {
            r.setValue(ref, forHTTPHeaderField: "Referer")
        }
        if let (_, res) = try? await URLSession.shared.data(for: r),
           let h = res as? HTTPURLResponse, (200..<300).contains(h.statusCode),
           let mime = h.value(forHTTPHeaderField: "Content-Type")?.lowercased(),
           !mime.contains("json") && !mime.contains("html") && !mime.contains("text") {
            if let len = Int(h.value(forHTTPHeaderField: "Content-Length") ?? ""), len > 0, len < 400_000 {
                return false
            }
            return true
        }
        return false
    }

    /// Preferred playable source across public catalogs for the same song.
    static func alternative(_ t: Track, _ high: Bool, _ auto: Bool = true) async throws -> (URL, Track)? {
        let word = t.artist.isEmpty ? t.title : (t.title + " " + t.artist)
        let order: [Int] = t.source == 0 ? [1, 9, 2, 3, 6, 7] : [1, 9, 0, 2, 3, 6, 7].filter { $0 != t.source }
        let found: [Track] = await withTaskGroup(of: [Track]?.self) { group in
            for src in order { group.addTask { try? await search(src, word, high) } }
            var all = [Track]()
            for await rows in group { if let rows { all += rows } }
            return classify(all, keyword: word)
        }
        let wantTitle = t.key.components(separatedBy: "|").first ?? ""
        let wantArtist = t.key.components(separatedBy: "|").last ?? ""
        let ranked: [(Track, Int)] = found.compactMap { c in
            if c.variant == 1 { return nil }
            let parts = c.key.components(separatedBy: "|")
            let ct = parts.first ?? "", ca = parts.last ?? ""
            var score = 0
            if c.variant == 2 && t.variant == 0 { score -= 6 }
            if !wantTitle.isEmpty {
                if ct == wantTitle { score += 7 }
                else if ct.contains(wantTitle) || wantTitle.contains(ct) { score += 4 }
                else { return nil }
            }
            if !wantArtist.isEmpty && (ca.contains(wantArtist) || wantArtist.contains(ca)) { score += 5 }
            if t.duration > 0 && c.duration > 0 && abs(c.duration - t.duration) <= 12 { score += 3 }
            if auto { score += min(4, c.quality / 2) }
            return (c, score)
        }.sorted { $0.1 > $1.1 }
        for (candidate, score) in ranked.prefix(10) where score >= 7 {
            if let target = try? await resolve(candidate, high, false), await usable(target) {
                onFallback?("「\(t.label)」该曲受限，已自动切换至\(candidate.label)")
                return (target, candidate)
            }
            try Task.checkCancellation()
        }
        return nil
    }

    /// Resolve the best playable stream for any track, falling back to matched public sources.
    static func smartResolve(_ t: Track, _ high: Bool, _ auto: Bool) async throws -> (URL, Track) {
        let direct = try await resolve(t, high, false)
        if !auto { return (direct, t) }
        if await usable(direct, t.link.isEmpty ? nil : URL(string: t.link)?.host) { return (direct, t) }
        if let alt = try await alternative(t, high, auto) { return alt }
        return (direct, t)
    }

    static func lyrics(_ t: Track) async throws -> String {
        let id = encoded(t.sid)
        switch t.source {
        case 0:
            let res = try await get(net+"song/lyric?id=\(id)&lv=1&kv=1&tv=-1")
            let orig = res.obj("lrc").str("lyric")
            let trans = res.obj("tlyric").str("lyric")
            return trans.isEmpty ? orig : orig + "\n" + trans
        case 1:
            let lines = try await get("https://m.kuwo.cn/newh5/singles/songinfoandlrc?musicId="+id).obj("data").rows("lrclist")
            return lines.compactMap { row -> String? in
                guard let sec = Double(row.str("time")), sec >= 0,sec < 60000 else { return nil }
                return String(format:"[%02d:%05.2f]",locale:Locale(identifier:"en_US_POSIX"),Int(sec)/60,sec.truncatingRemainder(dividingBy:60))+row.str("line")
            }.joined(separator:"\n")
        case 2: return try await get(five+"newget"+fiveQuery(t)).obj("data").str("dynamicWords")
        case 9: return try await get("https://c.y.qq.com/lyric/fcgi-bin/fcg_query_lyric_new.fcg?songmid=\(id)&format=json&nobase64=1&g_tk=5381").str("lyric")
        case 11:
            if let u = Bundle.main.url(forResource:"tide",withExtension:"lrc") { return try String(contentsOf:u,encoding:.utf8) }
            return ""
        default: return ""
        }
    }

    /// Public Kugou lyric catalog, used as a fallback when catalog lyrics are missing.
    static func kugouLyrics(_ keyword: String) async -> String {
        let q = encoded(keyword)
        guard let res = try? await get("https://krcs.kugou.com/search?ver=1&man=yes&client=pc&keyword=\(q)"),
              let cand = res.rows("candidates").first else { return "" }
        let id = cand.str("id"), access = cand.str("accesskey")
        guard !id.isEmpty, !access.isEmpty,
              let d = try? await get("https://lyrics.kugou.com/download?ver=1&client=pc&id=\(encoded(id))&accesskey=\(encoded(access))&fmt=lrc&charset=utf8"),
              let data = Data(base64Encoded: d.str("content")) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    /// Automatically find matching lyrics across catalogs when the current source has none.
    static func searchLyrics(_ t: Track) async -> (text: String, source: String) {
        if let direct = try? await lyrics(t), !direct.isEmpty { return (direct, t.label) }
        let word = t.title + (t.artist.isEmpty ? "" : " " + t.artist)
        let order = [0, 1, 9].filter { $0 != t.source }
        let matches: [Track] = await withTaskGroup(of: [Track]?.self) { group in
            for src in order { group.addTask { try? await search(src, word, false) } }
            var all = [Track]()
            for await rows in group { if let rows { all += rows } }
            return all
        }
        let parts = t.key.components(separatedBy: "|")
        let wantTitle = parts.first ?? "", wantArtist = parts.last ?? ""
        func score(_ c: Track) -> Int {
            if c.variant == 1 { return -100 }
            let cp = c.key.components(separatedBy: "|")
            let ct = cp.first ?? "", ca = cp.last ?? ""
            var s = 0
            if ct == wantTitle { s += 8 }
            else if !wantTitle.isEmpty && (ct.contains(wantTitle) || wantTitle.contains(ct)) { s += 4 }
            else { return -50 }
            if !wantArtist.isEmpty && (ca.contains(wantArtist) || wantArtist.contains(ca)) { s += 6 }
            if t.duration > 0 && c.duration > 0 && abs(c.duration - t.duration) <= 12 { s += 4 }
            if c.variant == 2 { s -= 5 }
            return s
        }
        for c in matches.sorted(by: { score($0) > score($1) }).prefix(6) where score(c) >= 8 {
            if let text = try? await lyrics(c), !text.isEmpty { return (text, c.label) }
            if Task.isCancelled { break }
        }
        let fallback = await kugouLyrics(word)
        if !fallback.isEmpty { return (fallback, "酷狗歌词") }
        return ("", "")
    }
}
