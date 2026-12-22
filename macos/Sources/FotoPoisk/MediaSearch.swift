import Foundation

struct SearchResult: Identifiable, Sendable {
    let item: MediaItem
    let score: Float
    /// Секунда самого похожего кадра; nil у фото.
    let time: Double?
    var id: String { item.id }
}

/// Состояние одного источника: доступ, фоновая индексация и поиск.
@MainActor
final class MediaSearch: ObservableObject {
    enum Phase: Equatable { case idle, requestingAccess, denied, restricted, loading, ready, failed(String) }

    struct Progress: Equatable { var done = 0, total = 0 }

    nonisolated static let indexingPixels = 512
    private static let resultLimit = 200

    @Published var query = ""
    @Published var filter = MediaFilter.all
    @Published private(set) var phase = Phase.idle
    @Published private(set) var items: [MediaItem] = []
    /// nil, пока запрос пуст или модель ещё загружается.
    @Published private(set) var results: [SearchResult]?
    /// Загружается модель или индекс, искать ещё нельзя.
    @Published private(set) var isPreparing = false
    /// nil, когда индексация не идёт.
    @Published private(set) var progress: Progress?
    /// Индексацию остановил пользователь; продолжит её только он.
    @Published private(set) var isPaused = false
    @Published private(set) var indexedCount = 0
    @Published private(set) var cloudOnly: Set<String> = []
    @Published private(set) var failedCount = 0

    let source: MediaSource
    private let indexFile: URL?
    private let loadEncoder: @Sendable () async throws -> Encoder
    private var encoder: Encoder?
    private var index: VectorIndex?
    private var itemsByID: [String: MediaItem] = [:]
    private var queryVector: (text: String, vector: [Float])?
    private var job: Task<Void, Never>?

    init(source: MediaSource, indexFile: URL?, loadEncoder: @escaping @Sendable () async throws -> Encoder) {
        self.source = source
        self.indexFile = indexFile
        self.loadEncoder = loadEncoder
    }

    var isBusy: Bool { isPreparing || progress != nil }

    /// Спрашивает доступ, если нужно, и индексирует новое. Во время работы повторный вызов ничего не делает.
    /// - Parameter resume: продолжить, даже если пользователь раньше остановил индексацию.
    func start(resume: Bool = false) {
        guard job == nil else { return }
        // Задача не привязана к окну: индексация продолжается при переключении источника.
        job = Task(priority: .utility) {
            do {
                try await run(resume: resume)
            } catch is CancellationError {
                if phase == .loading { phase = .idle }
            } catch {
                phase = .failed(error.localizedDescription)
            }
            progress = nil
            isPreparing = false
            job = nil
        }
    }

    /// Ждёт окончания текущей индексации.
    func waitUntilDone() async { await job?.value }

    /// Останавливает индексацию. Уже обработанное сохраняется.
    func stop() async {
        await cancelJob()
        await pause()
    }

    /// Перечитывает источник, например после смены папок.
    func restart(resume: Bool = false) async {
        await cancelJob()
        start(resume: resume)
    }

    /// Удаляет индекс с диска. Новая индексация начнётся только по команде пользователя.
    func clearIndex() async {
        await cancelJob()
        do {
            try await openIndex().clear()
        } catch {
            phase = .failed(error.localizedDescription)
        }
        await pause()
        indexedCount = 0
        cloudOnly = []
        failedCount = 0
        await search()
    }

    /// После возврата в приложение: доступ могли изменить в Системных настройках.
    func recheckAccess() async {
        guard phase != .idle, phase != .requestingAccess, let access = await source.currentAccess() else { return }
        let wasBlocked = phase == .denied || phase == .restricted
        if access != .granted {
            await cancelJob()
            block(access)
        } else if wasBlocked {
            start()
        }
    }

    func search() async {
        let (text, filter) = (trimmedQuery, filter)
        guard !text.isEmpty else { results = nil; return }
        guard let encoder, let index else { return }
        do {
            let vector: [Float]
            if let queryVector, queryVector.text == text {
                vector = queryVector.vector
            } else {
                vector = try await Task.detached { try encoder.embed(text: text) }.value
            }
            let hits = await index.search(vector, filter: filter, limit: Self.resultLimit)
            // За это время могли изменить запрос: устаревший ответ не показываем.
            guard text == trimmedQuery, filter == self.filter else { return }
            queryVector = (text, vector)
            results = hits.compactMap { hit in
                itemsByID[hit.id].map { SearchResult(item: $0, score: hit.score, time: hit.time) }
            }
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    func results(for text: String) async -> [SearchResult] {
        query = text
        await search()
        return results ?? []
    }

    private var trimmedQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func cancelJob() async {
        job?.cancel()
        await job?.value
    }

    private func pause() async {
        isPaused = true
        try? await openIndex().setPaused(true)
    }

    private func openIndex() async throws -> VectorIndex {
        if let index { return index }
        let file = indexFile
        let opened = try await Task.detached { try VectorIndex(file: file) }.value
        index = opened
        return opened
    }

    private func run(resume: Bool) async throws {
        var access = await source.currentAccess()
        if access == nil {
            phase = .requestingAccess
            access = await source.requestAccess()
        }
        guard access == .granted else { return block(access ?? .denied) }

        if phase != .ready { phase = .loading }
        items = try await source.items()
        itemsByID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        phase = .ready // миниатюры видны сразу, модель догружается

        isPreparing = true
        if encoder == nil { encoder = try await loadEncoder() }
        let index = try await openIndex()
        let pending = try await index.sync(with: items)
        indexedCount = await index.count
        if resume { try await index.setPaused(false) }
        isPaused = await index.isPaused
        isPreparing = false
        await search()
        if !isPaused { try await indexItems(pending, encoder: encoder!, index: index) }
    }

    private func indexItems(_ pending: [MediaItem], encoder: Encoder, index: VectorIndex) async throws {
        cloudOnly = []
        failedCount = 0
        guard !pending.isEmpty else { return }
        progress = Progress(total: pending.count)
        // Не даём системе усыпить свёрнутое приложение посреди индексации.
        let activity = ProcessInfo.processInfo.beginActivity(
            options: .userInitiatedAllowingIdleSystemSleep, reason: "Indexing media")
        defer { ProcessInfo.processInfo.endActivity(activity) }

        var cloud: Set<String> = []
        var failed = 0
        var lastUpdate = ContinuousClock.now
        for (offset, item) in pending.enumerated() {
            try Task.checkCancellation()
            switch try await Self.process(item, source: source, encoder: encoder, index: index) {
            case .indexed: break
            case .onlyInCloud: cloud.insert(item.id)
            case .failed: failed += 1
            }

            // Обновляем экран не чаще двух раз в секунду, иначе большая медиатека тормозит интерфейс.
            let isLast = offset == pending.count - 1
            if isLast || offset == 0 || lastUpdate.duration(to: .now) > .milliseconds(500) {
                lastUpdate = .now
                progress = Progress(done: offset + 1, total: pending.count)
                cloudOnly = cloud
                failedCount = failed
                indexedCount = await index.count
                await search()
            }
        }
    }

    private enum Outcome { case indexed, onlyInCloud, failed }

    /// Работает вне главного потока и прерывается вместе с задачей индексации.
    private nonisolated static func process(
        _ item: MediaItem, source: MediaSource, encoder: Encoder, index: VectorIndex
    ) async throws -> Outcome {
        var entries: [IndexEntry] = []
        do {
            if item.isVideo {
                switch await source.video(for: item.id) {
                case .asset(let asset):
                    try await VideoFrames.forEachSample(of: asset, maxPixel: indexingPixels) { frame, time in
                        entries.append(IndexEntry(time: time, vector: try encoder.embed(image: frame)))
                    }
                case .onlyInCloud: return .onlyInCloud
                case .failed: return .failed
                }
            } else {
                switch await source.image(for: item.id, maxPixel: indexingPixels) {
                case .image(let image): entries = [IndexEntry(time: nil, vector: try encoder.embed(image: image))]
                case .onlyInCloud: return .onlyInCloud
                case .failed: return .failed
                }
            }
        } catch let error as CancellationError {
            throw error
        } catch {
            return .failed // один повреждённый файл не останавливает индексацию
        }
        try Task.checkCancellation()
        guard !entries.isEmpty else { return .failed }
        try await index.insert(item, entries: entries)
        return .indexed
    }

    private func block(_ access: MediaAccess) {
        phase = access == .restricted ? .restricted : .denied
        items = []
        itemsByID = [:]
        results = nil
    }
}
