import Foundation

/// Имитация медиатеки на демо-файлах: отказ, медленная индексация и элементы из iCloud.
/// Настоящая медиатека при этом не открывается.
struct SimulatedSource: MediaSource {
    let demo: FolderSource
    var access: MediaAccess = .granted
    var delay: Duration = .zero
    /// Имена файлов, которых как будто нет на Mac.
    var cloudOnly: Set<String> = ["pizza.jpg"]

    func currentAccess() async -> MediaAccess? { access }
    func requestAccess() async -> MediaAccess { access }
    func items() async throws -> [MediaItem] { try await demo.items() }

    func image(for id: String, maxPixel: Int) async -> LocalImage {
        if maxPixel == MediaSearch.indexingPixels { try? await Task.sleep(for: delay) }
        return isCloudOnly(id) ? .onlyInCloud(preview: nil) : await demo.image(for: id, maxPixel: maxPixel)
    }

    func video(for id: String) async -> LocalVideo {
        isCloudOnly(id) ? .onlyInCloud : await demo.video(for: id)
    }

    private func isCloudOnly(_ id: String) -> Bool { cloudOnly.contains(URL(filePath: id).lastPathComponent) }
}
