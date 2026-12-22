import AVFoundation

struct MediaItem: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let isVideo: Bool
    /// Длительность видео в секундах, если источник знает её сразу.
    var duration: Double?
    var modified: Double = 0
}

enum MediaFilter: CaseIterable, Sendable {
    case all, photos, videos

    func includes(isVideo: Bool) -> Bool {
        switch self {
        case .all: true
        case .photos: !isVideo
        case .videos: isVideo
        }
    }
}

enum MediaAccess: Sendable { case granted, denied, restricted }

enum LocalImage {
    case image(CGImage)
    /// На Mac нет изображения, пригодного для поиска; маленькая миниатюра может быть.
    case onlyInCloud(preview: CGImage?)
    case failed
}

enum LocalVideo {
    case asset(AVAsset)
    case onlyInCloud
    case failed
}

/// Откуда берутся фото и видео. Реализации не должны ничего скачивать.
protocol MediaSource: Sendable {
    /// Текущий доступ без запроса к пользователю; nil, если его ещё не спрашивали.
    func currentAccess() async -> MediaAccess?
    func requestAccess() async -> MediaAccess
    /// Все элементы, новые первыми.
    func items() async throws -> [MediaItem]
    /// Фото или заставка видео.
    func image(for id: String, maxPixel: Int) async -> LocalImage
    func video(for id: String) async -> LocalVideo
    /// Файл, который можно показать в Finder.
    func fileURL(for id: String) async -> URL?
}

extension MediaSource {
    func currentAccess() async -> MediaAccess? { .granted }
    func requestAccess() async -> MediaAccess { .granted }
    func fileURL(for id: String) async -> URL? { nil }
}
