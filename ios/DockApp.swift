import SwiftUI
import UniformTypeIdentifiers

// Minimal-but-detailed iOS UI for the RuiC-MusicDock Swift core.
// Core files: Sources.swift / Player.swift / Library.swift / Account.swift

@main
struct DockMiniApp: App {
    @StateObject private var player = Player()
    var body: some Scene {
        WindowGroup {
            Root(p: player)
                .preferredColorScheme(.dark)
                .tint(Accent.gold)
        }
    }
}

private enum Accent {
    static let gold = Color(red: 0.95, green: 0.80, blue: 0.60)
    static let bg = Color(red: 0.035, green: 0.038, blue: 0.052)
    static let card = Color.white.opacity(0.06)
    static let line = Color.white.opacity(0.08)
    static let dim = Color.white.opacity(0.48)
}

struct Cover: View {
    let song: Track
    var size: CGFloat = 48
    @State private var image: UIImage?
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
                .fill(Color.white.opacity(0.08))
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: "music.note")
                    .font(.system(size: max(14, size * 0.28)))
                    .foregroundColor(Accent.gold.opacity(0.65))
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
        .task(id: song.id) {
            image = nil
            let found = await Library.cover(song)
            if !Task.isCancelled { image = found }
        }
    }
}

private enum Sheet: Identifiable {
    case lyrics, queue, sources, file(Track), alternatives(Track), settings
    var id: String {
        switch self {
        case .lyrics: return "lyrics"
        case .queue: return "queue"
        case .sources: return "sources"
        case .file(let t): return "file-" + t.id
        case .alternatives(let t): return "alt-" + t.id
        case .settings: return "settings"
        }
    }
}

private struct Pill: View {
    let text: String
    var gold = false
    var tone: Color? = nil
    var body: some View {
        Text(text)
            .font(.caption2.bold())
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 6)
                .fill(gold ? Accent.gold.opacity(0.18) : (tone?.opacity(0.18) ?? Color.white.opacity(0.09))))
            .foregroundColor(gold ? Accent.gold : (tone ?? .white.opacity(0.7)))
    }
}

private func versionPill(_ t: Track) -> Pill {
    Pill(text: t.version.label, gold: t.variant == 0,
         tone: t.variant == 1 ? .cyan : (t.variant == 2 ? .orange : nil))
}

@MainActor private func playIcon(_ p: Player) -> String {
    p.loading ? "stop.fill" : p.playing ? "pause.fill" : "play.fill"
}

@MainActor private func playLabel(_ p: Player) -> String {
    p.loading ? "取消加载" : p.playing ? "暂停" : "播放"
}

private func detail(_ t: Track) -> String {
    [t.label, t.duration > 0 ? clock(t.duration) : "", t.format, t.artist]
        .filter { !$0.isEmpty }.joined(separator: "  ·  ")
}

private func icon(_ name: String, _ label: String, size: CGFloat = 18,
                  _ action: @escaping () -> Void) -> some View {
    Button(action: action) {
        Image(systemName: name)
            .font(.system(size: size, weight: .medium))
            .frame(width: 40, height: 40)
            .contentShape(Rectangle())
    }
    .accessibilityLabel(label)
}

struct Root: View {
    @ObservedObject var p: Player
    @State private var sheet: Sheet?
    @State private var picking = false
    var body: some View {
        TabView(selection: $p.tab) {
            NowPage(p: p, sheet: $sheet).tabItem {
                Label("播放", systemImage: "waveform")
            }.tag(0)
            SearchPage(p: p, sheet: $sheet).tabItem {
                Label("搜索", systemImage: "magnifyingglass")
            }.tag(1)
            LibraryPage(p: p, sheet: $sheet, picking: $picking).tabItem {
                Label("曲库", systemImage: "music.note.list")
            }.tag(2)
        }
        .background(Accent.bg.ignoresSafeArea())
        .sheet(item: $sheet) { page in
            NavigationStack {
                sheetBody(page)
                    .navigationTitle(title(page))
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("完成") { sheet = nil }
                        }
                    }
            }
            .presentationDetents([.medium, .large])
            .preferredColorScheme(.dark)
        }
        .alert("简听", isPresented: Binding(get: { p.message != nil }, set: { if !$0 { p.message = nil } })) {
            Button("知道了", role: .cancel) {}
        } message: { Text(p.message ?? "") }
        .fileImporter(isPresented: $picking,
                      allowedContentTypes: [.audio, UTType(filenameExtension: "lrc") ?? .plainText],
                      allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls): p.importFiles(urls); p.tab = 2
            case .failure: p.message = "无法打开文件"
            }
        }
    }
    private func title(_ page: Sheet) -> String {
        switch page {
        case .lyrics: return "同步歌词"
        case .queue: return "播放列表"
        case .sources: return "搜索音源"
        case .file: return "文件操作"
        case .alternatives: return "可用音源"
        case .settings: return "设置"
        }
    }
    @ViewBuilder private func sheetBody(_ page: Sheet) -> some View {
        switch page {
        case .lyrics:
            LyricsSheet(p: p)
        case .queue:
            QueueSheet(p: p)
        case .sources:
            SourcesToggleList()
        case .file(let t):
            Form {
                Section(t.title) {
                    ShareLink(item: Library.file(t)) { Label("导出音频", systemImage: "square.and.arrow.up") }
                    if Library.fm.fileExists(atPath: Library.file(t, "lrc").path) {
                        ShareLink("导出歌词", item: Library.file(t, "lrc"))
                    }
                    if Library.fm.fileExists(atPath: Library.file(t, "jpg").path) {
                        ShareLink("导出封面", item: Library.file(t, "jpg"))
                    }
                }
                Section {
                    Button(p.isFavorite(t) ? "取消收藏" : "收藏这首歌") { p.toggleFavorite(t) }
                    Button("加入播放列表下一首") { p.addNext(t); sheet = nil }
                    if let options = p.alternates[t.key], options.count > 1 {
                        Button("切换其他音源（\(options.count) 个）") { sheet = .alternatives(t) }
                    }
                }
                Section {
                    Button("从曲库删除", role: .destructive) { p.remove(t); sheet = nil }
                }
            }
        case .alternatives(let t):
            List(p.alternates[t.key] ?? [t]) { alt in
                Button { p.switchSource(alt); sheet = nil } label: {
                    HStack(spacing: 10) {
                        Cover(song: alt, size: 40)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(alt.label).bold()
                            Text([alt.format, alt.duration > 0 ? clock(alt.duration) : ""]
                                .filter { !$0.isEmpty }.joined(separator: " · "))
                                .font(.caption).foregroundColor(Accent.dim)
                        }
                        Spacer()
                        Pill(text: alt.id == p.current.id ? "当前" : "切换", gold: alt.id == p.current.id)
                    }
                }
                .listRowBackground(Color.clear)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
        case .settings:
            SettingsSheet(p: p)
        }
    }
}

// MARK: - Now Playing

private struct NowPage: View {
    @ObservedObject var p: Player
    @Binding var sheet: Sheet?
    @State private var dragging: Double?
    @AppStorage("lyricsSize") private var lyricsSize = 16.0
    private var currentLine: Int {
        var low = 0, high = p.verses.count
        let pos = Int(p.elapsed * 1000) + 45
        while low < high {
            let mid = (low + high) / 2
            if p.verses[mid].id <= pos { low = mid + 1 } else { high = mid }
        }
        return max(0, low - 1)
    }
    var body: some View {
        ZStack {
            if let art = p.image {
                Image(uiImage: art).resizable().scaledToFill()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .blur(radius: 52)
                    .opacity(0.26)
                    .ignoresSafeArea()
            }
            Accent.bg.opacity(0.25).ignoresSafeArea()
            VStack(spacing: 0) {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("正在播放").font(.caption.bold()).tracking(2).foregroundColor(.white.opacity(0.55))
                        HStack(spacing: 5) {
                            versionPill(p.current)
                            Pill(text: p.activeSource.isEmpty ? p.current.label : p.activeSource, gold: true)
                            if !p.activeFormat.isEmpty { Pill(text: p.activeFormat) }
                            if p.sleepMinutes > 0 { Pill(text: "定时 \(p.sleepMinutes) 分") }
                            if p.playbackFailed { Pill(text: "重试", tone: .orange) }
                        }
                    }
                    Spacer()
                    Menu {
                        Button("关闭定时") { p.setSleep(0) }
                        ForEach([15, 30, 60], id: \.self) { m in
                            Button("\(m) 分钟后暂停") { p.setSleep(m) }
                        }
                    } label: {
                        Image(systemName: "timer").font(.system(size: 16))
                            .frame(width: 36, height: 36).contentShape(Rectangle())
                    }
                    icon("gearshape", "设置", size: 17) { sheet = .settings }
                    icon("quote.bubble", "同步歌词", size: 17) { sheet = .lyrics }
                }
                .padding(.horizontal, 16)
                GeometryReader { geo in
                    let side = min(geo.size.width - 56, 320)
                    VStack {
                        Spacer(minLength: 0)
                        Button { sheet = .lyrics } label: {
                            Cover(song: p.current, size: side)
                                .shadow(color: .black.opacity(0.5), radius: 26, y: 12)
                        }
                        Spacer(minLength: 0)
                    }.frame(maxWidth: .infinity)
                }
                VStack(spacing: 6) {
                    ForEach(-1...1, id: \.self) { offset in
                        let idx = currentLine + offset
                        let line = p.verses.indices.contains(idx) ? p.verses[idx] : nil
                        Button {
                            if let line { p.seek(Double(line.id) / 1000.0) }
                            else { sheet = .lyrics }
                        } label: {
                            Text(line?.text ?? (offset == 0 ? "点击封面查看歌词" : " "))
                                .font(offset == 0 ? .system(size: lyricsSize, weight: .semibold) : .subheadline)
                                .foregroundColor(offset == 0 ? .white : .white.opacity(0.42))
                                .lineLimit(1).minimumScaleFactor(0.75)
                                .frame(maxWidth: .infinity, minHeight: 26)
                        }
                    }
                }.padding(.horizontal, 24)
                VStack(spacing: 14) {
                    HStack(alignment: .center, spacing: 6) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(p.current.title).font(.title3.bold()).lineLimit(1)
                            Text(p.current.artist + " · " + (p.saved(p.current) == nil ? p.current.label : "已下载"))
                                .font(.footnote).foregroundColor(.white.opacity(0.55)).lineLimit(1)
                        }
                        Spacer()
                        icon(p.isFavorite(p.current) ? "heart.fill" : "heart", "收藏", size: 17) {
                            p.toggleFavorite(p.current)
                        }.foregroundColor(p.isFavorite(p.current) ? Accent.gold : .white.opacity(0.6))
                        icon(p.saved(p.current) == nil ? "arrow.down.to.line" : "checkmark.circle",
                             p.saved(p.current) == nil ? "下载" : "文件", size: 17) {
                            if let local = p.saved(p.current) { sheet = .file(local) }
                            else { p.enqueue([p.current]); p.tab = 2 }
                        }.foregroundColor(Accent.gold)
                        icon("list.bullet", "播放列表", size: 17) { sheet = .queue }
                    }
                    HStack(spacing: 10) {
                        Text(clock(Int(dragging ?? p.elapsed)))
                        Slider(value: Binding(
                            get: { min(dragging ?? p.elapsed, max(1, p.duration)) },
                            set: { dragging = $0 }
                        ), in: 0...max(1, p.duration), onEditingChanged: { active in
                            if !active, let value = dragging { p.seek(value); dragging = nil }
                        }).disabled(p.duration <= 0 || p.loading)
                        Text(clock(Int(p.duration)))
                    }
                    .font(.caption.monospacedDigit()).foregroundColor(.white.opacity(0.55))
                    HStack {
                        icon(["repeat", "repeat.1", "shuffle"][p.mode], "播放模式", size: 15) { p.mode = (p.mode + 1) % 3 }
                            .foregroundColor(Accent.gold)
                        Spacer()
                        icon("backward.end.fill", "上一首", size: 20) { p.step(-1) }
                        Spacer()
                        Button(action: { if p.playbackFailed { p.retryCurrent() } else { p.toggle() } }) {
                            Image(systemName: p.playbackFailed ? "arrow.clockwise" : playIcon(p))
                                .font(.system(size: 22, weight: .bold))
                                .foregroundColor(.black).frame(width: 62, height: 62)
                                .background(Circle().fill(Color.white))
                        }.accessibilityLabel(p.playbackFailed ? "重试" : playLabel(p))
                        Spacer()
                        icon("forward.end.fill", "下一首", size: 20) { p.step(1) }
                        Spacer()
                        if let options = p.alternates[p.current.key], options.count > 1 {
                            icon("arrow.triangle.swap", "切换音源", size: 16) { sheet = .alternatives(p.current) }
                        } else {
                            icon("quote.bubble", "全部歌词", size: 16) { sheet = .lyrics }
                        }
                    }
                    HStack(spacing: 8) {
                        Image(systemName: "speaker.fill").font(.caption2).foregroundColor(.white.opacity(0.4))
                        Slider(value: Binding(get: { p.volume }, set: { p.setVolume($0) }), in: 0...1)
                        Image(systemName: "speaker.wave.3.fill").font(.caption2).foregroundColor(.white.opacity(0.4))
                    }.padding(.top, 2)
                }
                .padding(.horizontal, 18)
                .padding(.top, 14)
                .padding(.bottom, 8)
            }
            .foregroundColor(.white)
        }
    }
}

// MARK: - Search

private struct SearchPage: View {
    @ObservedObject var p: Player
    @Binding var sheet: Sheet?
    @AppStorage("sources") private var sources = 255
    @AppStorage("lossless") private var high = true
    @AppStorage("autobest") private var auto = true
    @AppStorage("vocalFilter") private var vocalFilter = 0
    @State private var query = ""
    @State private var sourceFilter = -1
    @State private var onlyLossless = false
    @FocusState private var focused: Bool
    private var shown: [Track] {
        p.results.filter { t in
            (vocalFilter == 3 || t.variant == vocalFilter) &&
            (sourceFilter < 0 || t.source == sourceFilter) &&
            (!onlyLossless || t.format.uppercased().contains("FLAC") || t.format.uppercased().contains("WAV"))
        }
    }
    private var counts: [Int] {
        [0, 1, 2].map { v in p.results.filter { $0.variant == v }.count }
    }
    private func run(_ word: String? = nil) {
        let text = word ?? query
        if let word { query = word }
        sourceFilter = -1
        vocalFilter = 0
        focused = false
        p.search(text, mask: sources)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("搜索").font(.title2.bold())
                Spacer()
                icon("gearshape", "设置", size: 17) { sheet = .settings }
            }.padding(.horizontal, 16)
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundColor(.white.opacity(0.45))
                TextField("歌名、歌手或公开歌单链接", text: $query)
                    .focused($focused).onSubmit { run() }.submitLabel(.search)
                if !query.isEmpty {
                    Button { query = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundColor(.white.opacity(0.35))
                    }
                }
            }
            .padding(.horizontal, 12).frame(height: 46)
            .background(RoundedRectangle(cornerRadius: 14).fill(Color.white.opacity(0.08)))
            .padding(.horizontal, 16)
            Picker("版本", selection: $vocalFilter) {
                Text("原唱 \(counts[0])").tag(0)
                Text("伴奏 \(counts[1])").tag(1)
                Text("非原唱 \(counts[2])").tag(2)
                Text("全部 \(p.results.count)").tag(3)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            if p.results.isEmpty && !p.history.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        Text("最近").font(.caption2).foregroundColor(Accent.dim)
                        ForEach(p.history, id: \.self) { word in
                            Button { run(word) } label: {
                                HStack(spacing: 4) {
                                    Text(word).font(.caption).lineLimit(1)
                                    Image(systemName: "xmark").font(.caption2)
                                }.padding(.horizontal, 10).padding(.vertical, 6)
                                .background(RoundedRectangle(cornerRadius: 12).fill(Accent.card))
                                .foregroundColor(.white.opacity(0.8))
                            }
                        }
                        Button("清空") { p.clearHistory() }.font(.caption2).foregroundColor(Accent.gold)
                    }.padding(.horizontal, 16)
                }
            }
            HStack(spacing: 8) {
                Button("音源 \(sources.nonzeroBitCount)") { sheet = .sources }
                    .foregroundColor(Accent.gold)
                Button(high ? "无损优先" : "标准音质") { high.toggle() }
                    .foregroundColor(high ? Accent.gold : .white.opacity(0.6))
                Button(auto ? "自动择优 ✓" : "自动择优") { auto.toggle() }
                    .foregroundColor(auto ? Accent.gold : .white.opacity(0.6))
                Spacer()
                if p.pending > 0 {
                    Button("取消") { p.cancelSearch() }.foregroundColor(Accent.dim)
                }
                if !shown.isEmpty {
                    Menu {
                        Button("播放全部") { p.play(shown, 0); p.tab = 0 }
                        Button("下载全部") { p.enqueue(shown); p.tab = 2 }
                    } label: {
                        Text("批量 ▾").font(.subheadline.bold()).foregroundColor(Accent.gold)
                    }
                }
            }
            .font(.subheadline).padding(.horizontal, 16)
            HStack(spacing: 8) {
                if !p.results.isEmpty {
                    Button("全部") { sourceFilter = -1 }
                        .foregroundColor(sourceFilter < 0 ? Accent.gold : Accent.dim)
                    Button("仅无损") { onlyLossless.toggle() }
                        .foregroundColor(onlyLossless ? Accent.gold : Accent.dim)
                    Menu {
                        Button("全部音源") { sourceFilter = -1 }
                        ForEach(Set(p.results.map(\.source)).sorted(), id: \.self) { i in
                            Button(Track.names[i]) { sourceFilter = i }
                        }
                    } label: {
                        Pill(text: sourceFilter < 0 ? "按来源 ▾" : Track.names[sourceFilter] + " ▾", gold: sourceFilter >= 0)
                    }
                }
                Text(status).font(.caption).foregroundColor(Accent.dim).lineLimit(1)
                Spacer()
            }.padding(.horizontal, 16)
            ScrollView {
                if shown.isEmpty && !p.results.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "line.3.horizontal.decrease.circle")
                            .font(.system(size: 32)).foregroundColor(.white.opacity(0.25))
                        Text("当前筛选下没有结果").font(.subheadline).foregroundColor(Accent.dim)
                        Button("查看全部版本") {
                            vocalFilter = 3; sourceFilter = -1; onlyLossless = false
                        }.font(.subheadline.bold()).foregroundColor(Accent.gold)
                    }.frame(maxWidth: .infinity, minHeight: 180)
                } else {
                    LazyVStack(spacing: 0) {
                        ForEach(shown.indices, id: \.self) { i in
                            let t = shown[i]
                            row(t, shown, i)
                            Divider().background(Accent.line)
                        }
                        if p.canLoadMore {
                            Button { p.loadMore() } label: {
                                HStack(spacing: 6) {
                                    if p.loadingMore { ProgressView().controlSize(.small) }
                                    Text(p.loadingMore ? "加载中…" : "加载更多结果")
                                }.frame(maxWidth: .infinity).padding(.vertical, 14)
                            }.foregroundColor(Accent.gold)
                            Divider().background(Accent.line)
                        }
                    }
                }
            }.scrollDismissesKeyboard(.interactively)
        }
        .foregroundColor(.white)
        .background(Accent.bg.ignoresSafeArea())
    }
    private var status: String {
        if p.pending > 0 { return "搜索中 · 还有 \(p.pending) 个音源" }
        if shown.isEmpty { return p.results.isEmpty ? "输入关键词或粘贴歌单链接" : "当前筛选无结果" }
        return "\(shown.count) 首" + (p.errors > 0 ? " · \(p.errors) 个音源未响应" : "")
    }
    private func row(_ t: Track, _ list: [Track], _ i: Int) -> some View {
        let job = p.jobs.first { $0.id == t.id }
        let saved = p.saved(t)
        let busy = job?.finished == false
        let options = p.alternates[t.key] ?? []
        return HStack(spacing: 6) {
            Button {
                p.play(list, i)
                p.tab = 0
            } label: {
                HStack(spacing: 12) {
                    Cover(song: t)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(t.title).font(.subheadline.bold())
                            .foregroundColor(p.current.id == t.id ? Accent.gold : .white)
                        HStack(spacing: 4) {
                            versionPill(t)
                            Pill(text: t.label, gold: options.count > 1)
                            if !t.format.isEmpty { Pill(text: t.format) }
                            if options.count > 1 { Pill(text: "\(options.count) 源") }
                        }
                        Text(busy ? (job?.message ?? "下载中") : (saved != nil ? "已下载 · " + detail(t) : detail(t)))
                            .font(.caption2).foregroundColor(Accent.dim)
                    }.lineLimit(1)
                    Spacer()
                }.contentShape(Rectangle())
                .contextMenu {
                    Button("立即播放") { p.play(list, i); p.tab = 0 }
                    Button("添加到下一首") { p.addNext(t) }
                    Button(p.isFavorite(t) ? "取消收藏" : "收藏") { p.toggleFavorite(t) }
                    if options.count > 1 { Button("查看可用音源") { sheet = .alternatives(t) } }
                }
            }
            icon(p.isFavorite(t) ? "heart.fill" : "heart", "收藏", size: 14) {
                p.toggleFavorite(t)
            }.foregroundColor(p.isFavorite(t) ? Accent.gold : .white.opacity(0.35))
            if options.count > 1 {
                icon("arrow.triangle.swap", "切换音源", size: 14) { sheet = .alternatives(t) }
                    .foregroundColor(Accent.gold)
            }
            if busy {
                icon("stop.fill", "取消下载", size: 14) { p.cancel(t.id) }.foregroundColor(.white.opacity(0.6))
            } else if let local = saved {
                icon("checkmark.circle", "文件", size: 15) { sheet = .file(local) }.foregroundColor(Accent.gold)
            } else {
                icon("arrow.down.to.line", "下载", size: 16) { p.enqueue([t]) }.foregroundColor(Accent.gold)
            }
        }.padding(.horizontal, 16).padding(.vertical, 10)
    }
}

// MARK: - Library

private struct LibraryPage: View {
    @ObservedObject var p: Player
    @Binding var sheet: Sheet?
    @Binding var picking: Bool
    @Environment(\.editMode) private var editMode
    @State private var filter = ""
    @State private var segment = 0
    @State private var showJobs = false
    @State private var sort = 0
    @FocusState private var focused: Bool
    private var shown: [Track] {
        let base: [Track]
        switch segment {
        case 1: base = p.favorites
        case 2: base = p.jobs.filter { !$0.finished }.map(\.item)
        default: base = p.library
        }
        let matched = base.filter { filter.isEmpty || ($0.title + " " + $0.artist).localizedCaseInsensitiveContains(filter) }
        switch sort {
        case 1: return matched.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case 2: return matched.sorted { $0.artist.localizedStandardCompare($1.artist) == .orderedAscending }
        default: return matched
        }
    }
    private var totalSize: String {
        let bytes = p.library.reduce(0) { sum, t in
            let u = Library.file(t)
            return sum + ((try? u.resourceValues(forKeys:[.fileSizeKey]).fileSize) ?? 0)
        }
        return bytes >= 1_048_576 ? String(format: "%.1f MB", Double(bytes)/1_048_576) : "\(bytes/1024) KB"
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("曲库").font(.title2.bold())
                Spacer()
                Button { picking = true } label: {
                    Image(systemName: "plus").font(.system(size: 18, weight: .medium))
                        .frame(width: 36, height: 36).contentShape(Rectangle())
                }.accessibilityLabel("导入本地音频")
                icon("gearshape", "设置", size: 17) { sheet = .settings }
            }.padding(.horizontal, 16)
            Picker("", selection: $segment) {
                Text("全部 \(p.library.count)").tag(0)
                Text("收藏 \(p.favorites.count)").tag(1)
                Text("下载中 \(p.jobs.filter { !$0.finished }.count)").tag(2)
            }.pickerStyle(.segmented).padding(.horizontal, 16)
            if !p.jobs.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Button { showJobs.toggle() } label: {
                        HStack {
                            Image(systemName: "arrow.down.circle").foregroundColor(Accent.gold)
                            Text("下载队列 · \(p.jobs.count)").font(.subheadline.bold())
                            Spacer()
                            Text(showJobs ? "收起" : "展开").font(.caption).foregroundColor(Accent.dim)
                        }
                    }
                    if showJobs {
                        ForEach(p.jobs) { job in
                            HStack(spacing: 8) {
                                Text(job.item.title).font(.caption).lineLimit(1)
                                Spacer()
                                Text(job.message).font(.caption.monospacedDigit()).foregroundColor(Accent.dim)
                                if job.finished {
                                    Button("重试") { p.retry(job.item) }.font(.caption).foregroundColor(Accent.gold)
                                } else {
                                    Button { p.cancel(job.item.id) } label: {
                                        Image(systemName: "xmark.circle").foregroundColor(Accent.dim)
                                    }
                                }
                            }
                        }
                        Button("清除已结束") { p.clearJobs() }.font(.caption).foregroundColor(Accent.gold)
                    }
                }
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 14).fill(Accent.card))
                .padding(.horizontal, 16)
            }
            if !p.library.isEmpty {
                HStack {
                    Image(systemName: "magnifyingglass").foregroundColor(.white.opacity(0.4))
                    TextField("筛选曲库", text: $filter).focused($focused)
                    if !filter.isEmpty {
                        Button { filter = "" } label: {
                            Image(systemName: "xmark.circle.fill").foregroundColor(.white.opacity(0.35))
                        }
                    }
                }
                .padding(.horizontal, 12).frame(height: 40)
                .background(RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(0.07)))
                .padding(.horizontal, 16)
                HStack {
                    Text("\(shown.count) 首 · \(totalSize)").font(.caption2).foregroundColor(Accent.dim)
                    Spacer()
                    if !shown.isEmpty {
                        Button("全部播放") { p.play(shown, 0); p.tab = 0 }.font(.caption).foregroundColor(Accent.gold)
                    }
                    Menu {
                        Button("默认顺序") { sort = 0 }
                        Button("按歌名") { sort = 1 }
                        Button("按歌手") { sort = 2 }
                    } label: { Pill(text: ["排序 ▾","歌名 ▾","歌手 ▾"][sort]) }
                    if segment != 2 {
                        Button(editMode?.wrappedValue.isEditing == true ? "完成" : "管理") {
                            withAnimation { editMode?.wrappedValue = editMode?.wrappedValue.isEditing == true ? .inactive : .active }
                        }.font(.caption).foregroundColor(Accent.gold)
                    }
                }.padding(.horizontal, 16)
            }
            if shown.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: segment == 1 ? "heart" : "music.note.list")
                        .font(.system(size: 36)).foregroundColor(.white.opacity(0.22))
                    Text(segment == 1 ? "还没有收藏的歌曲" :
                         segment == 2 ? "当前没有下载任务" :
                         (filter.isEmpty ? "还没有下载的歌曲" : "没有匹配的歌曲"))
                        .font(.subheadline).foregroundColor(Accent.dim)
                    if segment == 0 && filter.isEmpty {
                        Button("去搜索") { p.tab = 1 }.font(.subheadline.bold()).foregroundColor(Accent.gold)
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(shown.indices, id: \.self) { i in
                        let t = shown[i]
                        HStack(spacing: 10) {
                            Button {
                                p.play(shown, i)
                                p.tab = 0
                            } label: {
                                HStack(spacing: 12) {
                                    Cover(song: t)
                                    VStack(alignment: .leading, spacing: 5) {
                                        Text(t.title).font(.subheadline.bold())
                                            .foregroundColor(p.current.id == t.id ? Accent.gold : .white)
                                        Text(detail(t)).font(.caption).foregroundColor(Accent.dim)
                                    }.lineLimit(1)
                                    Spacer()
                                }.contentShape(Rectangle())
                            }
                            icon(p.isFavorite(t) ? "heart.fill" : "heart", "收藏", size: 15) {
                                p.toggleFavorite(t)
                            }.foregroundColor(p.isFavorite(t) ? Accent.gold : .white.opacity(0.35))
                            icon("ellipsis", "文件操作", size: 17) { sheet = .file(t) }
                                .foregroundColor(.white.opacity(0.55))
                        }
                        .padding(.vertical, 4)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                    }
                    .onDelete { idx in
                        if segment == 0 { for i in idx.reversed() { p.remove(shown[i]) } }
                        else if segment == 1 { for i in idx.reversed() { p.toggleFavorite(shown[i]) } }
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .scrollDismissesKeyboard(.interactively)
            }
        }
        .foregroundColor(.white)
        .background(Accent.bg.ignoresSafeArea())
    }
}

// MARK: - Sheets

private struct LyricsSheet: View {
    @ObservedObject var p: Player
    @AppStorage("lyricsSize") private var lyricsSize = 16.0
    private var current: Int {
        var low = 0, high = p.verses.count
        let pos = Int(p.elapsed * 1000) + 45
        while low < high {
            let mid = (low + high) / 2
            if p.verses[mid].id <= pos { low = mid + 1 } else { high = mid }
        }
        return max(0, low - 1)
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(p.lyricsSource.isEmpty ? "自动匹配歌词" : "歌词来源：\(p.lyricsSource)")
                    .font(.caption).foregroundColor(Accent.dim)
                Spacer()
                Button { p.refreshLyrics() } label: {
                    Label("重新搜索", systemImage: "arrow.clockwise")
                }.font(.caption).foregroundColor(Accent.gold)
            }.padding(.horizontal, 16).padding(.vertical, 8)
            ScrollViewReader { proxy in
                List(p.verses.indices, id: \.self) { i in
                    let line = p.verses[i]
                    Button { p.seek(Double(line.id) / 1000.0) } label: {
                        HStack(alignment: .top, spacing: 12) {
                            Text(clock(line.id / 1000)).font(.caption.monospacedDigit())
                                .foregroundColor(i == current ? Accent.gold : Accent.dim)
                                .frame(width: 44, alignment: .leading)
                            Text(line.text).font(.system(size: lyricsSize, weight: i == current ? .semibold : .regular))
                                .foregroundColor(i == current ? Accent.gold : .white.opacity(0.7))
                        }
                        .padding(.vertical, 4)
                    }
                    .id(i)
                    .listRowBackground(i == current ? Accent.gold.opacity(0.08) : Color.clear)
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .overlay {
                    if p.verses.isEmpty {
                        VStack(spacing: 10) {
                            Text("暂无同步歌词").foregroundColor(Accent.dim)
                            Button("自动搜索歌词") { p.refreshLyrics() }
                                .font(.subheadline.bold()).foregroundColor(Accent.gold)
                        }
                    }
                }
                .onAppear { withAnimation { proxy.scrollTo(current, anchor: .center) } }
                .onChange(of: current) { _ in withAnimation { proxy.scrollTo(current, anchor: .center) } }
            }
        }
    }
}

private struct QueueSheet: View {
    @ObservedObject var p: Player
    @Environment(\.editMode) private var editMode
    var body: some View {
        List {
            ForEach(p.queue.indices, id: \.self) { i in
                let t = p.queue[i]
                Button { p.play(p.queue, i); p.tab = 0 } label: {
                    HStack(spacing: 10) {
                        Cover(song: t, size: 38)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(t.title).font(.subheadline.bold())
                                .foregroundColor(i == p.index ? Accent.gold : .white)
                            Text(t.artist + " · " + t.label).font(.caption2).foregroundColor(Accent.dim)
                        }
                        Spacer()
                        if i == p.index { Pill(text: "正在播放", gold: true) }
                    }
                }
                .listRowBackground(Color.clear)
            }
            .onMove { from, to in if let i = from.first { p.moveQueue(i, to) } }
            .onDelete { idx in for i in idx.reversed() { p.removeQueue(i) } }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(editMode?.wrappedValue.isEditing == true ? "完成" : "编辑") {
                    withAnimation { editMode?.wrappedValue = editMode?.wrappedValue.isEditing == true ? .inactive : .active }
                }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("清空") { p.clearQueue() }.foregroundColor(Accent.gold)
            }
        }
    }
}

private struct SourcesToggleList: View {
    @AppStorage("sources") private var sources = 255
    private let notes = ["无损/版权受限较多","高码率与 FLAC 较全","翻唱与原创作品","海外授权流","CC 授权音乐","公共领域音频","独立音乐 CC 授权","独立电台与现场","公共领域录音","QQ 音乐公开源"]
    var body: some View {
        List(0..<9, id: \.self) { i in
            Toggle(isOn: Binding(get: { sources & (1 << i) != 0 }, set: { on in
                let next = on ? sources | (1 << i) : sources & ~(1 << i)
                if next != 0 { sources = next }
            })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(Track.names[i]).font(.subheadline.bold())
                    Text(notes[i]).font(.caption2).foregroundColor(Accent.dim)
                }
            }
            .tint(Accent.gold)
            .listRowBackground(Color.clear)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
    }
}

private struct SettingsSheet: View {
    @ObservedObject var p: Player
    @AppStorage("lossless") private var high = true
    @AppStorage("autobest") private var auto = true
    @AppStorage("lyricsSize") private var lyricsSize = 16.0
    var body: some View {
        Form {
            Section("播放与音源") {
                Toggle("无损优先", isOn: $high)
                Toggle("每首歌自动择优音源", isOn: $auto)
                Text("自动择优：当前音源不可用或受限时，按歌名与歌手在公开音源中寻找同一首歌的最佳可播版本。")
                    .font(.caption).foregroundColor(Accent.dim)
            }
            Section("歌词") {
                HStack {
                    Text("歌词字号 \(Int(lyricsSize))")
                    Slider(value: $lyricsSize, in: 12...24, step: 1)
                }
                Text("播放时自动跨公开音源匹配同步歌词（含翻译），可在「同步歌词」页手动重新搜索。")
                    .font(.caption).foregroundColor(Accent.dim)
            }
            Section("版本筛选") {
                Text("搜索默认显示原唱（原歌手），可切换伴奏、非原唱或全部；版本由标题标记与多来源歌手共识识别，跨源自动择优不会将原唱替换为伴奏。")
                    .font(.caption).foregroundColor(Accent.dim)
            }
            Section("定时关闭") {
                ForEach([0, 15, 30, 60], id: \.self) { m in
                    Button(m == 0 ? "不开启" : "\(m) 分钟后暂停") { p.setSleep(m) }
                        .foregroundColor(p.sleepMinutes == m ? Accent.gold : .white)
                }
            }
            Section("数据") {
                Button("清空搜索历史") { p.clearHistory() }
                Button("清理已结束的下载任务") { p.clearJobs() }
            }
            Section("关于") {
                Text("简听 · 基于 RuiC-MusicDock iOS 核心的极简界面。仅使用公开音源，不含账号 Cookie、不破解 DRM；VIP 与独家版权歌曲受平台限制，自动择优会尝试其他公开来源，无法保证全部可播。")
                    .font(.caption).foregroundColor(Accent.dim)
            }
        }
        .tint(Accent.gold)
    }
}
