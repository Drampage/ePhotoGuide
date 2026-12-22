import SwiftUI

@MainActor
private final class BrowseState: ObservableObject {
    static let page = 300
    @Published var limit = page
    @Published var opened: SearchResult?
    @Published var confirmsClearing = false
}

struct SearchView: View {
    @ObservedObject var model: MediaSearch
    @StateObject private var browse = BrowseState()

    var body: some View {
        Group {
            switch model.phase {
            case .idle, .loading:
                ProgressView(L("Читаю список фото и видео…", "Reading the list of photos and videos…"))
            case .requestingAccess:
                ProgressView(L("Жду разрешения на доступ к «Фото»…", "Waiting for permission to access Photos…"))
            case .denied:
                AccessDeniedView()
            case .restricted:
                ContentUnavailableView(L("Доступ к «Фото» ограничен", "Access to Photos is restricted"), systemImage: "lock",
                                       description: Text(L("Его запрещают настройки этого Mac. Папки и демо работают без этого доступа.",
                                                           "The settings of this Mac forbid it. Folders and the demo work without it.")))
            case .failed(let message):
                ContentUnavailableView {
                    Label(L("Не получилось", "Something went wrong"), systemImage: "exclamationmark.triangle")
                } description: { Text(message) } actions: {
                    Button(L("Повторить", "Try again")) { model.start() }
                }
            case .ready:
                ready
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: model.phase) { if model.phase == .idle { model.start() } }
        .task(id: model.query) {
            try? await Task.sleep(for: .milliseconds(250)) // ждём паузы в наборе
            if !Task.isCancelled { await model.search() }
        }
        .onChange(of: model.filter) { Task { await model.search() } }
        .sheet(item: $browse.opened) { ViewerView(result: $0, source: model.source) }
        .confirmationDialog(L("Очистить индекс?", "Clear the index?"), isPresented: $browse.confirmsClearing) {
            Button(L("Очистить", "Clear"), role: .destructive) { Task { await model.clearIndex() } }
        } message: {
            Text(L("Фото и видео останутся на месте. Чтобы снова искать, их придётся обработать заново.",
                   "Your photos and videos stay untouched. They will have to be processed again before you can search."))
        }
    }

    private var ready: some View {
        VStack(spacing: 0) {
            HStack {
                TextField(L("Например: кожаная куртка", "For example: leather jacket"), text: $model.query)
                    .textFieldStyle(.roundedBorder).font(.title3)
                Picker(L("Тип", "Type"), selection: $model.filter) {
                    Text(L("Всё", "All")).tag(MediaFilter.all)
                    Text(L("Фото", "Photos")).tag(MediaFilter.photos)
                    Text(L("Видео", "Videos")).tag(MediaFilter.videos)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            .padding([.horizontal, .top]).padding(.bottom, 8)
            StatusBar(model: model) { browse.confirmsClearing = true }
            Divider()
            grid
        }
    }

    @ViewBuilder private var grid: some View {
        if let results = model.results {
            if results.isEmpty {
                ContentUnavailableView(L("Пока ничего не готово", "Nothing is ready yet"), systemImage: "photo.stack",
                                       description: Text(L("Результаты появятся, когда обработаются первые файлы.",
                                                           "Results appear once the first files are processed.")))
            } else {
                cards(results) { position, result in "\(position + 1). \(result.item.title)" }
            }
        } else {
            let items = model.items.filter { model.filter.includes(isVideo: $0.isVideo) }
            if items.isEmpty {
                ContentUnavailableView(L("Здесь нет фото и видео", "No photos or videos here"), systemImage: "photo")
            } else {
                cards(items.prefix(browse.limit).map { SearchResult(item: $0, score: .nan, time: nil) },
                      hiddenCount: max(0, items.count - browse.limit)) { _, result in result.item.title }
            }
        }
    }

    private func cards(
        _ results: [SearchResult], hiddenCount: Int = 0, title: @escaping (Int, SearchResult) -> String
    ) -> some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 16)], spacing: 16) {
                ForEach(Array(results.enumerated()), id: \.element.id) { position, result in
                    Button { browse.opened = result } label: {
                        MediaCard(result: result, source: model.source, title: title(position, result),
                                  isCloudOnly: model.cloudOnly.contains(result.id))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding()
            if hiddenCount > 0 {
                Button(L("Показать ещё (осталось \(hiddenCount))", "Show more (\(hiddenCount) left)")) {
                    browse.limit += BrowseState.page
                }
                .padding(.bottom)
            }
        }
    }
}

private struct AccessDeniedView: View {
    var body: some View {
        ContentUnavailableView {
            Label(L("Нет доступа к «Фото»", "No access to Photos"), systemImage: "photo.badge.exclamationmark")
        } description: {
            Text(L("Включите «ePhotoGuide» в разделе «Конфиденциальность и безопасность» → «Фото» и вернитесь сюда. Папки и демо работают без этого доступа.",
                   "Turn on ePhotoGuide in Privacy & Security → Photos, then come back. Folders and the demo work without it."))
        } actions: {
            Link(L("Открыть Системные настройки", "Open System Settings"),
                 destination: URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Photos")!)
        }
    }
}

private struct StatusBar: View {
    @ObservedObject var model: MediaSearch
    let onClear: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            if model.isPreparing {
                ProgressView().controlSize(.small)
                Text(L("Загружаю модель…", "Loading the model…"))
            } else if let progress = model.progress {
                ProgressView(value: Double(progress.done), total: Double(progress.total)).frame(width: 140)
                Text(L("Обработано \(progress.done) из \(progress.total)", "Processed \(progress.done) of \(progress.total)"))
                Button(L("Остановить", "Stop")) { Task { await model.stop() } }
            } else if model.isPaused {
                Text(L("Индексация остановлена", "Indexing is stopped"))
                Button(L("Продолжить", "Resume")) { model.start(resume: true) }
            }
            Text(L("Доступно для поиска: \(model.indexedCount) из \(model.items.count)",
                   "Searchable: \(model.indexedCount) of \(model.items.count)"))
            if !model.cloudOnly.isEmpty {
                Label(L("Только в облаке: \(model.cloudOnly.count)", "Only in the cloud: \(model.cloudOnly.count)"),
                      systemImage: "icloud")
                    .help(L("Эти файлы не скачаны на Mac, поэтому не участвуют в поиске. Приложение их не скачивает.",
                            "These files are not on this Mac, so they are not searched. The app does not download them."))
            }
            if model.failedCount > 0 {
                Text(L("Не прочитано: \(model.failedCount)", "Unreadable: \(model.failedCount)"))
            }
            Spacer()
            Button(L("Обновить", "Refresh"), systemImage: "arrow.clockwise") { model.start() }
                .labelStyle(.iconOnly).disabled(model.isBusy)
                .help(L("Найти новые файлы", "Look for new files"))
            Button(L("Очистить индекс…", "Clear index…"), systemImage: "trash", action: onClear)
                .labelStyle(.iconOnly).help(L("Очистить индекс…", "Clear index…"))
        }
        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
        .padding(.horizontal).padding(.bottom, 8)
    }
}

@MainActor
private final class Thumbnail: ObservableObject {
    @Published private(set) var image: CGImage?
    @Published private(set) var isCloudOnly = false
    @Published private(set) var duration: Double?

    func load(_ result: SearchResult, from source: MediaSource) async {
        let item = result.item
        duration = item.duration
        // У найденного видео показываем совпавший кадр, а не заставку.
        if item.isVideo, result.time != nil || duration == nil, case .asset(let asset) = await source.video(for: item.id) {
            if duration == nil { duration = try? await asset.load(.duration).seconds }
            if let time = result.time { image = await VideoFrames.frame(of: asset, at: time, maxPixel: 400) }
        }
        guard image == nil else { return }
        switch await source.image(for: item.id, maxPixel: 400) {
        case .image(let image): self.image = image
        case .onlyInCloud(let preview): image = preview; isCloudOnly = true
        case .failed: break
        }
    }
}

private struct MediaCard: View {
    let result: SearchResult
    let source: MediaSource
    let title: String
    let isCloudOnly: Bool
    @StateObject private var thumbnail = Thumbnail()

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Color.secondary.opacity(0.1)
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    if let image = thumbnail.image {
                        Image(decorative: image, scale: 1).resizable().scaledToFill()
                    } else {
                        Image(systemName: result.item.isVideo ? "video" : "photo").foregroundStyle(.secondary)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(alignment: .bottomTrailing) {
                    if let duration = thumbnail.duration { badge { Text(durationText(duration)).monospacedDigit() } }
                }
                .overlay(alignment: .topLeading) {
                    if isCloudOnly || thumbnail.isCloudOnly {
                        badge { Label(L("Только в облаке", "Only in the cloud"), systemImage: "icloud") }
                    } else if let time = result.time {
                        badge { Label(durationText(time), systemImage: "play.fill").monospacedDigit() }
                    }
                }
            Text(title).font(.headline).lineLimit(1)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .task(id: result.time) { await thumbnail.load(result, from: source) }
    }

    private func badge(@ViewBuilder _ content: () -> some View) -> some View {
        content().font(.caption).padding(.horizontal, 6).padding(.vertical, 3)
            .background(.black.opacity(0.65), in: Capsule()).foregroundStyle(.white).padding(6)
    }
}

func durationText(_ seconds: Double) -> String {
    let total = Int(seconds.isFinite ? seconds.rounded(.down) : 0)
    let (hours, minutes, rest) = (total / 3600, total / 60 % 60, total % 60)
    return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, rest) : String(format: "%d:%02d", minutes, rest)
}
