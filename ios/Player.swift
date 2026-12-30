import SwiftUI
import AVFoundation
import MediaPlayer

@MainActor
final class Player: ObservableObject {
    @Published var tab = 0
    @Published var results = [Track]()
    @Published var library = Library.load()
    @Published var jobs = [Job]()
    @Published var pending = 0
    @Published var errors = 0
    @Published var canLoadMore = false
    @Published var loadingMore = false
    @Published var message: String?
    @Published var current = Track.tide
    @Published var queue = [Track.tide]
    @Published var index = 0
    @Published var playing = false
    @Published var loading = false
    @Published var elapsed = 0.0
    @Published var duration = 60.0
    @Published var verses = [Verse]()
    @Published var lyricsSource = ""
    @Published var image: UIImage?
    @Published var volume: Float = 1.0
    @Published var playbackFailed = false
    @Published var mode = 0
    @Published var activeSource = ""
    @Published var activeFormat = ""
    @Published var alternates = [String:[Track]]()
    @Published var favorites: [Track] = []
    @Published var history: [String] = []
    @Published var sleepEnd: Date?
    private var ticker: Timer?
    private let audio = AVPlayer()
    private var requests = [String:Task<Void,Never>]()
    private var searches: Task<Void,Never>?
    private var lastWord = ""
    private var lastMask = 255
    private var offset = 0
    private var resolving: Task<Void,Never>?
    private var visuals: Task<Void,Never>?
    private var observer: Any?
    private var end, failure, interruption, route: NSObjectProtocol?
    private var status: NSKeyValueObservation?
    private var generation = 0
    private var active = 0
    private var imports = [String:(URL,URL?)]()
    private var high: Bool { UserDefaults.standard.object(forKey:"lossless") as? Bool ?? true }
    private var autoBest: Bool { UserDefaults.standard.object(forKey:"autobest") as? Bool ?? true }
    private struct Prefs: Codable { var favorites: [Track] = []; var history: [String] = [] }
    private static let prefsURL = Library.root.appendingPathComponent("prefs.json")
    private func loadPrefs() {
        guard let data = try? Data(contentsOf: Self.prefsURL),
              let p = try? JSONDecoder().decode(Prefs.self, from: data) else { return }
        favorites = p.favorites; history = p.history
    }
    private func savePrefs() {
        try? Library.fm.createDirectory(at: Library.root, withIntermediateDirectories: true)
        let p = Prefs(favorites: favorites, history: history)
        if let data = try? JSONEncoder().encode(p) { try? data.write(to: Self.prefsURL) }
    }
    func toggleFavorite(_ t: Track) {
        if let i = favorites.firstIndex(where: { $0.key == t.key }) { favorites.remove(at:i) }
        else { favorites.insert(t, at:0) }
        savePrefs()
    }
    func isFavorite(_ t: Track) -> Bool { favorites.contains { $0.key == t.key } }
    func addHistory(_ word: String) {
        guard !word.hasPrefix("http") else { return }
        history.removeAll { $0 == word }
        history.insert(word, at:0)
        if history.count > 12 { history = Array(history.prefix(12)) }
        savePrefs()
    }
    func clearHistory() { history = []; savePrefs() }
    func setSleep(_ minutes: Int) {
        sleepEnd = minutes > 0 ? Date().addingTimeInterval(Double(minutes)*60) : nil
    }
    var sleepMinutes: Int {
        guard let end = sleepEnd else { return 0 }
        return max(0, Int(ceil(end.timeIntervalSinceNow / 60)))
    }

    init() {
        API.onFallback = { [weak self] text in
            Task { @MainActor in self?.message = text }
        }
        loadPrefs()
        ticker = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, let end = self.sleepEnd else { return }
                if Date() >= end {
                    self.sleepEnd = nil; self.pause(); self.message = "定时已到，播放已暂停"
                }
            }
        }
        updateArt(current)
        observer = audio.addPeriodicTimeObserver(forInterval:CMTime(seconds:0.4,preferredTimescale:600),queue:.main) { [weak self] time in
            Task { @MainActor in
                guard let self, self.playing, time.seconds.isFinite else { return }
                self.elapsed = max(0,time.seconds)
                if let d = self.audio.currentItem?.duration.seconds, d.isFinite && d > 0 { self.duration = d }
            }
        }
        let center = MPRemoteCommandCenter.shared()
        for (command,action) in [(center.playCommand,0),(center.pauseCommand,1),(center.nextTrackCommand,2),(center.previousTrackCommand,3),(center.togglePlayPauseCommand,4)] {
            command.isEnabled = true
            command.addTarget { [weak self] _ in
                Task { @MainActor in
                    guard let self else { return }
                    switch action {
                    case 0: if !self.playing && !self.loading { self.toggle() }
                    case 1: self.pause()
                    case 2: self.step(1)
                    case 3: self.step(-1)
                    default: self.toggle()
                    }
                }
                return .success
            }
        }
        center.changePlaybackPositionCommand.isEnabled = true
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let e = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let seconds = e.positionTime
            Task { @MainActor in self?.seek(seconds) }
            return .success
        }
        let nc = NotificationCenter.default
        interruption = nc.addObserver(forName:AVAudioSession.interruptionNotification,object:nil,queue:.main) { [weak self] note in
            if (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt) == AVAudioSession.InterruptionType.began.rawValue {
                Task { @MainActor in self?.pause() }
            }
        }
        route = nc.addObserver(forName:AVAudioSession.routeChangeNotification,object:nil,queue:.main) { [weak self] note in
            if (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt) == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue {
                Task { @MainActor in self?.pause() }
            }
        }
    }
    func saved(_ t: Track) -> Track? { library.first { $0.id == t.id } }

    func search(_ text: String, mask: Int) {
        let word = text.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !word.isEmpty else { message = "请输入歌曲、歌手或公开歌单链接"; return }
        let ids = (word.lowercased().hasPrefix("https://") || word.lowercased().hasPrefix("http://")) ? [9] : (0..<9).filter { mask & (1 << $0) != 0 }
        guard !ids.isEmpty else { message = "至少选择一个音源"; return }
        searches?.cancel()
        lastWord = word; lastMask = mask; offset = 0
        results = []; alternates = [:]; pending = ids.count; errors = 0
        canLoadMore = false; loadingMore = false; tab = 1
        addHistory(word)
        let lossless = high
        let isLink = word.lowercased().hasPrefix("https://") || word.lowercased().hasPrefix("http://")
        searches = Task {
            await withTaskGroup(of: [Track]?.self) { group in
                var remaining = ids.makeIterator()

                for _ in 0..<min(4,ids.count) {
                    if let id = remaining.next() { group.addTask { try? await API.search(id,word,lossless) } }
                }
                for await tracks in group {
                    if Task.isCancelled { group.cancelAll(); return }
                    if let tracks { results += tracks } else { errors += 1 }
                    pending -= 1
                    if let id = remaining.next() { group.addTask { try? await API.search(id,word,lossless) } }
                }
            }
            if Task.isCancelled { return }
            finalize(self.results, keyword: word)
            self.offset = 20
            self.canLoadMore = !isLink && ids.count > 0
        }
    }
    private func finalize(_ rows: [Track], keyword: String) {
        let classified = API.classify(rows, keyword: keyword)
        let prefer: (Track, Track) -> Bool = { a, b in
            if a.variant != b.variant { return a.variant < b.variant }
            return a.quality > b.quality
        }
        if autoBest {
            var groups = [String:[Track]]()
            for t in classified { groups[t.key, default: []].append(t) }
            alternates = groups.filter { $0.value.count > 1 }.mapValues { $0.sorted(by: prefer) }
            results = groups.values.compactMap { $0.sorted(by: prefer).first }.sorted(by: prefer)
        } else {
            results = classified.sorted(by: prefer)
        }
    }
    func cancelSearch() {
        searches?.cancel(); searches = nil
        pending = 0; loadingMore = false
    }
    func loadMore() {
        guard canLoadMore, !loadingMore, !lastWord.isEmpty, pending == 0 else { return }
        let ids = (0..<9).filter { lastMask & (1 << $0) != 0 }
        guard !ids.isEmpty else { return }
        loadingMore = true; pending = ids.count
        let word = lastWord, off = offset, lossless = high
        Task {
            let more = await withTaskGroup(of: [Track]?.self) { group in
                for id in ids { group.addTask { try? await API.search(id, word, lossless, offset: off) } }
                var all = [Track]()
                for await rows in group { if let rows { all += rows } }
                return all
            }
            if Task.isCancelled { loadingMore = false; pending = 0; return }
            finalize(results + more, keyword: word)
            offset = off + 20
            canLoadMore = !more.isEmpty
            loadingMore = false; pending = 0
        }
    }
    func enqueue(_ tracks: [Track]) {
        for item in tracks where saved(item) == nil {
            if let i = jobs.firstIndex(where: { $0.id == item.id }) {
                if !jobs[i].finished { continue }
                jobs.remove(at:i)
            }
            jobs.append(Job(item:item))
        }
        pump()
    }
    func importFiles(_ urls: [URL]) {
        var tracks = [Track]()
        for u in urls where u.pathExtension.lowercased() != "lrc" {
            let name = u.deletingPathExtension().lastPathComponent
            let sibling = urls.first { $0.pathExtension.lowercased() == "lrc" && $0.deletingPathExtension().lastPathComponent == name }
            let item = Track(source:10,sid:UUID().uuidString,title:name,artist:"本地音乐")
            imports[item.id] = (u,sibling)
            tracks.append(item)
        }
        if tracks.isEmpty { message = "请选择音频文件，可同时选同名 LRC"; return }
        enqueue(tracks)
    }
    func cancel(_ id: String) {
        if let task = requests[id] { task.cancel() }
        else if let i = jobs.firstIndex(where: { $0.id == id }) {
            jobs[i].finished = true; jobs[i].message = "已取消"
        }
    }
    func clearJobs() {
        for job in jobs where job.finished { imports[job.id] = nil }
        jobs.removeAll { $0.finished }
    }
    private func pump() {
        for job in jobs where !job.finished && requests[job.id] == nil {
            if active >= 2 { break }
            let id = job.id, local = imports[id], lossless = high
            active += 1
            requests[id] = Task {
                var note = "已存入曲库"
                do {
                    let track = try await Library.store(job.item,high:lossless,source:local?.0,lrc:local?.1) { [weak self] text in
                        Task { @MainActor in
                            guard let self, let i = self.jobs.firstIndex(where: { $0.id == id && !$0.finished }) else { return }
                            self.jobs[i].message = text
                        }
                    }
                    library.insert(track,at:0)
                    imports[id] = nil
                } catch {
                    note = Task.isCancelled ? "已取消" : (error as? URLError)?.code == .dataLengthExceedsMaximum ? "仅试听片段，已丢弃" : "该曲受限或音源不可用，可换其他音源搜索后下载"
                }
                if let i = jobs.firstIndex(where: { $0.id == id }) {
                    jobs[i].message = note
                    jobs[i].finished = true
                }
                active -= 1
                requests[id] = nil
                pump()
            }
        }
    }
    func remove(_ t: Track) {
        guard let local = saved(t) else { return }
        if local.id == current.id {
            pause(); reset()
            current = .tide; index = 0; queue = [.tide]; elapsed = 0; duration = 60
            updateArt(current)
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        } else {
            queue.removeAll { $0.id == local.id }
            index = queue.firstIndex(where: { $0.id == current.id }) ?? 0
        }
        library.removeAll { $0.id == local.id }
        jobs.removeAll { $0.id == local.id }
        Library.remove(local)
    }
    private func reset() {
        generation += 1
        resolving?.cancel()
        status = nil
        if let end { NotificationCenter.default.removeObserver(end) }
        if let failure { NotificationCenter.default.removeObserver(failure) }
        audio.pause(); audio.replaceCurrentItem(with:nil)
        playing = false; loading = false
    }
    private func updateArt(_ t: Track) {
        visuals?.cancel()
        image = nil; verses = []; lyricsSource = ""
        visuals = Task {
            let cover = await Library.cover(t)
            guard !Task.isCancelled else { return }
            image = cover
            publish()
            if !t.file.isEmpty,
               let local = (try? String(contentsOf:Library.file(t,"lrc"),encoding:.utf8)), !local.isEmpty {
                verses = Verse.parse(local)
                lyricsSource = "本地歌词"
                return
            }
            let result = await API.searchLyrics(t)
            if !Task.isCancelled {
                verses = Verse.parse(result.text)
                lyricsSource = result.source
            }
        }
    }
    func refreshLyrics() { updateArt(current) }
    func setVolume(_ v: Float) { audio.volume = v; volume = v }
    func clearQueue() {
        guard queue.count > 1 else { return }
        queue = [current]; index = 0
    }
    func retryCurrent() { play(queue, index) }
    func play(_ list: [Track], _ i: Int) {
        guard list.indices.contains(i) else { return }
        reset()
        playbackFailed = false
        queue = list; index = i; elapsed = 0; loading = true
        let ticket = generation, item = saved(list[i]) ?? list[i], lossless = high
        current = item; duration = Double(item.duration); updateArt(item)
        resolving = Task {
            do {
                let location: URL
                var served = item
                if item.file.isEmpty {
                    do { (location, served) = try await API.smartResolve(item, lossless, autoBest) }
                    catch {
                        guard autoBest, let alt = try await API.alternative(item, lossless, true) else { throw error }
                        (location, served) = alt
                    }
                } else { location = Library.file(item) }
                guard !Task.isCancelled, ticket == generation else { return }
                activeSource = served.file.isEmpty ? served.label : "本地文件"
                activeFormat = served.format
                let media = AVPlayerItem(url:location)
                let nc = NotificationCenter.default
                end = nc.addObserver(forName:.AVPlayerItemDidPlayToEndTime,object:media,queue:.main) { [weak self] _ in
                    Task { @MainActor in
                        guard let self, self.generation == ticket else { return }
                        if self.mode == 1 { self.seek(0); self.start() }
                        else { self.step(1) }
                    }
                }
                failure = nc.addObserver(forName:.AVPlayerItemFailedToPlayToEndTime,object:media,queue:.main) { [weak self] _ in
                    Task { @MainActor in self?.failed(ticket) }
                }
                status = media.observe(\.status,options:[.new,.initial]) { [weak self] item,_ in
                    let value = item.status
                    Task { @MainActor in
                        guard let self, ticket == self.generation else { return }
                        if value == .readyToPlay && self.loading { self.start() }
                        if value == .failed { self.failed(ticket) }
                    }
                }
                audio.replaceCurrentItem(with:media)
            } catch { failed(ticket) }
        }
    }
    private func failed(_ ticket: Int) {
        guard generation == ticket else { return }
        reset(); playbackFailed = true
        message = "该曲可能受版权/VIP 限制，已尝试其他公开音源；可点重试、切换音源或搜索其他版本"
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }
    func switchSource(_ candidate: Track) {
        guard let key = alternates[current.key], key.contains(candidate) else { return }
        var list = queue
        if queue.indices.contains(index) { list[index] = candidate }
        play(list, index)
        tab = 0
        message = "已切换至\(candidate.label)"
    }
    func addNext(_ t: Track) {
        if queue.isEmpty { queue = [t] }
        else { queue.insert(t, at: min(index + 1, queue.count)) }
        message = "已添加到下一首"
    }
    func removeQueue(_ i: Int) {
        guard queue.indices.contains(i), queue.count > 1 else { return }
        let wasCurrent = i == index
        queue.remove(at: i)
        if wasCurrent {
            index = min(index, queue.count - 1)
            play(queue, index)
        } else if i < index { index -= 1 }
    }
    func moveQueue(_ from: Int, _ to: Int) {
        guard queue.indices.contains(from), queue.indices.contains(to), from != to else { return }
        let item = queue.remove(at: from)
        queue.insert(item, at: to)
        if from == index { index = to }
        else if from < index && to >= index { index -= 1 }
        else if from > index && to <= index { index += 1 }
    }
    func retry(_ item: Track) {
        jobs.removeAll { $0.id == item.id }
        enqueue([item])
    }
    func step(_ delta: Int) {
        guard !queue.isEmpty else { return }
        let offset = mode == 2 && queue.count > 1 ? Int.random(in:1..<queue.count) : delta
        play(queue,(index+offset+queue.count)%queue.count)
    }
    func pause() {
        if loading { reset() }
        else { audio.pause(); playing = false }
        publish()
    }
    private func start() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback,mode:.default)
            try session.setActive(true)
            if let d = audio.currentItem?.duration.seconds, d.isFinite && d>0 { duration = d }
            audio.play(); playing = true; loading = false
            publish()
        } catch { failed(generation) }
    }
    func toggle() {
        if loading || playing { pause() }
        else if audio.currentItem != nil { start() }
        else { play(queue,index) }
    }
    func seek(_ seconds: Double) {
        guard audio.currentItem != nil else { message = "请先播放歌曲"; return }
        elapsed = min(max(0,seconds),max(duration,0))
        audio.seek(to:CMTime(seconds:elapsed,preferredTimescale:600))
        publish()
    }
    private func publish() {
        var info: [String:Any] = [
            MPMediaItemPropertyTitle:current.title,MPMediaItemPropertyArtist:current.artist,
            MPMediaItemPropertyPlaybackDuration:duration,MPNowPlayingInfoPropertyElapsedPlaybackTime:elapsed,
            MPNowPlayingInfoPropertyPlaybackRate:playing ? 1.0 : 0.0
        ]
        if let art = image {
            info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: art.size) { _ in art }
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }
}
