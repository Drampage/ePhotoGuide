import AVFoundation
import ImageIO
import UniformTypeIdentifiers

/// Фото и видео в папках, которые выбрал пользователь, включая вложенные.
/// Идентификатор элемента это путь к файлу.
final class FolderSource: MediaSource, @unchecked Sendable {
    private let lock = NSLock()
    private var _folders: [URL]
    private var cloudOnly: Set<String> = []

    init(folders: [URL]) { _folders = folders }

    var folders: [URL] {
        get { lock.withLock { _folders } }
        set { lock.withLock { _folders = newValue } }
    }

    /// Запрещает системе скачивать из iCloud файлы, к которым обратился этот процесс:
    /// чтение облачной заглушки завершится ошибкой. Вызывается один раз при запуске.
    static func forbidCloudDownloads() {
        setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_PROCESS,
                       IOPOL_MATERIALIZE_DATALESS_FILES_OFF)
    }

    func items() async throws -> [MediaItem] {
        var items: [String: MediaItem] = [:] // выбранные папки могут быть вложены друг в друга
        var cloud: Set<String> = []
        let keys: [URLResourceKey] = [.isRegularFileKey, .contentTypeKey, .contentModificationDateKey]
        for folder in folders {
            // Отключённый диск не должен выглядеть как пустая папка: иначе её индекс был бы удалён.
            guard (try? folder.checkResourceIsReachable()) == true,
                  let files = FileManager.default.enumerator(
                    at: folder, includingPropertiesForKeys: keys,
                    options: [.skipsHiddenFiles, .skipsPackageDescendants]) // пакет «Фото» читается только через PhotoKit
            else {
                throw AppError(L("Папка «\(folder.lastPathComponent)» недоступна. Подключите диск или уберите её из списка.",
                                 "The folder “\(folder.lastPathComponent)” is unavailable. Connect the disk or remove it from the list."))
            }
            while let url = files.nextObject() as? URL {
                try Task.checkCancellation()
                guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true,
                      let type = values.contentType,
                      type.conforms(to: .image) || type.conforms(to: .movie) else { continue }
                let id = url.path
                if Self.isCloudPlaceholder(id) { cloud.insert(id) }
                items[id] = MediaItem(id: id, title: url.lastPathComponent, isVideo: type.conforms(to: .movie),
                                      modified: values.contentModificationDate?.timeIntervalSinceReferenceDate ?? 0)
            }
        }
        lock.withLock { cloudOnly = cloud }
        return items.values.sorted { ($1.modified, $0.id) < ($0.modified, $1.id) }
    }

    func image(for id: String, maxPixel: Int) async -> LocalImage {
        if isCloudOnly(id) { return .onlyInCloud(preview: nil) }
        let url = URL(filePath: id)
        if UTType(filenameExtension: url.pathExtension)?.conforms(to: .movie) == true {
            let frame = await VideoFrames.frame(of: AVURLAsset(url: url), at: 0, maxPixel: maxPixel)
            return frame.map { .image($0) } ?? .failed
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true, // учесть поворот из EXIF
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { return .failed }
        return .image(image)
    }

    func video(for id: String) async -> LocalVideo {
        isCloudOnly(id) ? .onlyInCloud : .asset(AVURLAsset(url: URL(filePath: id)))
    }

    func fileURL(for id: String) async -> URL? { URL(filePath: id) }

    private func isCloudOnly(_ id: String) -> Bool { lock.withLock { cloudOnly.contains(id) } }

    /// Файл виден в папке, но его содержимое ещё в iCloud или другом облаке.
    private static func isCloudPlaceholder(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 && info.st_flags & UInt32(SF_DATALESS) != 0
    }
}
