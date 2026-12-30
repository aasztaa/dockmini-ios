import SwiftUI
import UniformTypeIdentifiers

// Minimal iOS UI for MusicDock core (Sources.swift / Player.swift / Library.swift).
// Keeps the four essential flows: search & preview, download & archive, synced lyrics, library & playlists.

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
    case lyrics, queue, sources, file(Track)
    var id: String {
        switch self {
        case .lyrics: return "lyrics"
        case .queue: return "queue"
        case .sources: return "sources"
        case .file(let t): return "file-" + t.id
        }
    }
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
        .alert("音乐坞", isPresented: Binding(get: { p.message != nil }, set: { if !$0 { p.message = nil } })) {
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
        case .file: return "文件"
        }
    }
    @ViewBuilder private func sheetBody(_ page: Sheet) -> some View {
        switch page {
        case .lyrics:
            List(p.verses) { line in
                Button {
                    p.seek(Double(line.id) / 1000.0)
                    sheet = nil
                } label: {
                    HStack {
                        Text(clock(line.id / 1000)).font(.caption.monospacedDigit()).foregroundColor(.secondary)
                        Text(line.text)
                    }
                }
            }.overlay { if p.verses.isEmpty { Text("暂无同步歌词").foregroundColor(.secondary) } }
        case .queue:
            List(p.queue.indices, id: \.self) { i in
                Button {
                    p.play(p.queue, i)
                    p.tab = 0
                    sheet = nil
                } label: {
                    Text(p.queue[i].title + " · " + p.queue[i].artist)
                        .foregroundColor(i == p.index ? Accent.gold : .white)
                }
            }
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
                Button("从曲库删除", role: .destructive) { p.remove(t); sheet = nil }
            }
        }
    }
}

private struct SourcesToggleList: View {
    @AppStorage("sources") private var sources = 255
    var body: some View {
        List(0..<9, id: \.self) { i in
            Toggle(Track.names[i], isOn: Binding(get: { sources & (1 << i) != 0 }, set: { on in
                let next = on ? sources | (1 << i) : sources & ~(1 << i)
                if next != 0 { sources = next }
            }))
        }
    }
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

// MARK: - Now Playing

private struct NowPage: View {
    @ObservedObject var p: Player
    @Binding var sheet: Sheet?
    @State private var dragging: Double?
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
                    Text("正在播放").font(.caption.bold()).tracking(2).foregroundColor(.white.opacity(0.55))
                    Spacer()
                    icon("quote.bubble", "同步歌词", size: 17) { sheet = .lyrics }
                    icon(p.saved(p.current) == nil ? "arrow.down.to.line" : "checkmark.circle",
                         p.saved(p.current) == nil ? "下载" : "文件", size: 17) {
                        if let local = p.saved(p.current) { sheet = .file(local) }
                        else { p.enqueue([p.current]); p.tab = 2 }
                    }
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
                                .font(offset == 0 ? .headline : .subheadline)
                                .foregroundColor(offset == 0 ? .white : .white.opacity(0.42))
                                .lineLimit(1).minimumScaleFactor(0.75)
                                .frame(maxWidth: .infinity, minHeight: 26)
                        }
                    }
                }.padding(.horizontal, 24)
                VStack(spacing: 14) {
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(p.current.title).font(.title3.bold()).lineLimit(1)
                            Text(p.current.artist + " · " + (p.saved(p.current) == nil ? p.current.label : "已下载"))
                                .font(.footnote).foregroundColor(.white.opacity(0.55)).lineLimit(1)
                        }
                        Spacer()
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
                        Button(action: p.toggle) {
                            Image(systemName: playIcon(p)).font(.system(size: 22, weight: .bold))
                                .foregroundColor(.black).frame(width: 62, height: 62)
                                .background(Circle().fill(Color.white))
                        }.accessibilityLabel(playLabel(p))
                        Spacer()
                        icon("forward.end.fill", "下一首", size: 20) { p.step(1) }
                        Spacer()
                        icon("quote.bubble", "全部歌词", size: 16) { sheet = .lyrics }
                    }
                }
                .padding(.horizontal, 20)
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
    @State private var query = ""
    @State private var sourceFilter = -1
    @FocusState private var focused: Bool
    private var shown: [Track] {
        sourceFilter < 0 ? p.results : p.results.filter { $0.source == sourceFilter }
    }
    private func run() {
        sourceFilter = -1
        focused = false
        p.search(query, mask: sources)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("搜索").font(.title2.bold()).padding(.horizontal, 16)
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundColor(.white.opacity(0.45))
                TextField("歌名、歌手或公开歌单链接", text: $query)
                    .focused($focused).onSubmit(run).submitLabel(.search)
                if !query.isEmpty {
                    Button { query = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundColor(.white.opacity(0.35))
                    }
                }
            }
            .padding(.horizontal, 12).frame(height: 46)
            .background(RoundedRectangle(cornerRadius: 14).fill(Color.white.opacity(0.08)))
            .padding(.horizontal, 16)
            HStack(spacing: 8) {
                Button("音源 \(sources.nonzeroBitCount)") { sheet = .sources }
                    .foregroundColor(Accent.gold)
                Button(high ? "无损优先" : "标准音质") { high.toggle() }
                    .foregroundColor(.white.opacity(0.65))
                Spacer()
                if !shown.isEmpty {
                    Button("全部下载") { p.enqueue(shown); p.tab = 2 }
                        .foregroundColor(Accent.gold)
                }
            }
            .font(.subheadline).padding(.horizontal, 16)
            HStack {
                if !p.results.isEmpty && sourceFilter < 0 {
                    Menu {
                        Button("全部") { sourceFilter = -1 }
                        ForEach(Set(p.results.map(\.source)).sorted(), id: \.self) { i in
                            Button(Track.names[i]) { sourceFilter = i }
                        }
                    } label: {
                        Text("按音源筛选 ▾").font(.caption).foregroundColor(Accent.gold)
                    }
                }
                Text(status).font(.caption).foregroundColor(.white.opacity(0.45)).lineLimit(1)
                Spacer()
            }.padding(.horizontal, 16)
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(shown.indices, id: \.self) { i in
                        let t = shown[i]
                        row(t, shown, i)
                        Divider().background(Color.white.opacity(0.08))
                    }
                }
            }.scrollDismissesKeyboard(.interactively)
        }
        .foregroundColor(.white)
        .background(Accent.bg.ignoresSafeArea())
    }
    private var status: String {
        if p.pending > 0 { return "搜索中 · 还有 \(p.pending) 个音源" }
        if shown.isEmpty { return p.results.isEmpty ? "输入关键词或粘贴歌单链接" : "该音源暂无结果" }
        return "\(shown.count) 首" + (p.errors > 0 ? " · \(p.errors) 个音源未响应" : "")
    }
    private func row(_ t: Track, _ list: [Track], _ i: Int) -> some View {
        let job = p.jobs.first { $0.id == t.id }
        let saved = p.saved(t)
        let busy = job?.finished == false
        return HStack(spacing: 10) {
            Button {
                p.play(list, i)
                p.tab = 0
            } label: {
                HStack(spacing: 12) {
                    Cover(song: t)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(t.title).font(.subheadline.bold())
                            .foregroundColor(p.current.id == t.id ? Accent.gold : .white)
                        Text(busy ? (job?.message ?? "下载中") : (saved != nil ? "已下载 · " + detail(t) : detail(t)))
                            .font(.caption).foregroundColor(.white.opacity(0.45))
                    }.lineLimit(1)
                    Spacer()
                }.contentShape(Rectangle())
            }
            if busy {
                icon("stop.fill", "取消下载", size: 15) { p.cancel(t.id) }.foregroundColor(.white.opacity(0.6))
            } else if let local = saved {
                icon("checkmark.circle", "文件", size: 16) { sheet = .file(local) }.foregroundColor(Accent.gold)
            } else {
                icon("arrow.down.to.line", "下载", size: 17) { p.enqueue([t]) }.foregroundColor(Accent.gold)
            }
        }.padding(.horizontal, 16).padding(.vertical, 10)
    }
}

// MARK: - Library

private struct LibraryPage: View {
    @ObservedObject var p: Player
    @Binding var sheet: Sheet?
    @Binding var picking: Bool
    @State private var filter = ""
    @State private var showJobs = false
    @FocusState private var focused: Bool
    private var shown: [Track] {
        p.library.filter { filter.isEmpty || ($0.title + " " + $0.artist).localizedCaseInsensitiveContains(filter) }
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
            }.padding(.horizontal, 16)
            if !p.jobs.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Button { showJobs.toggle() } label: {
                        HStack {
                            Image(systemName: "arrow.down.circle").foregroundColor(Accent.gold)
                            Text("下载队列 · \(p.jobs.count)").font(.subheadline.bold())
                            Spacer()
                            Text(showJobs ? "收起" : "展开").font(.caption).foregroundColor(.white.opacity(0.5))
                        }
                    }
                    if showJobs {
                        ForEach(p.jobs) { job in
                            HStack(spacing: 8) {
                                Text(job.item.title).font(.caption).lineLimit(1)
                                Spacer()
                                Text(job.message).font(.caption.monospacedDigit()).foregroundColor(.white.opacity(0.5))
                                if !job.finished {
                                    Button { p.cancel(job.item.id) } label: {
                                        Image(systemName: "xmark.circle")
                                    }
                                }
                            }
                        }
                        Button("清除已结束") { p.clearJobs() }.font(.caption).foregroundColor(Accent.gold)
                    }
                }
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 14).fill(Color.white.opacity(0.06)))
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
            }
            if shown.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "music.note.list").font(.system(size: 36)).foregroundColor(.white.opacity(0.22))
                    Text(filter.isEmpty ? "还没有下载的歌曲" : "没有匹配的歌曲")
                        .font(.subheadline).foregroundColor(.white.opacity(0.45))
                    if filter.isEmpty {
                        Button("去搜索") { p.tab = 1 }.font(.subheadline.bold()).foregroundColor(Accent.gold)
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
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
                                            Text(detail(t)).font(.caption).foregroundColor(.white.opacity(0.45))
                                        }.lineLimit(1)
                                        Spacer()
                                    }.contentShape(Rectangle())
                                }
                                icon("ellipsis", "文件操作", size: 17) { sheet = .file(t) }
                                    .foregroundColor(.white.opacity(0.55))
                            }.padding(.horizontal, 16).padding(.vertical, 10)
                            Divider().background(Color.white.opacity(0.08))
                        }
                    }
                }.scrollDismissesKeyboard(.interactively)
            }
        }
        .foregroundColor(.white)
        .background(Accent.bg.ignoresSafeArea())
    }
}
