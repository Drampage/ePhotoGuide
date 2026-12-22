import SwiftUI

// Во всём интерфейсе ObservableObject вместо @State: макросы SwiftUI входят только в полный Xcode,
// а проект должен собираться и с одними Command Line Tools.

@MainActor
final class AppModel: ObservableObject {
    enum Mode: String, CaseIterable {
        case library, folders, demo

        var title: String {
            switch self {
            case .library: L("Apple Фото", "Apple Photos")
            case .folders: L("Папки", "Folders")
            case .demo: L("Демо", "Demo")
            }
        }

        var symbol: String {
            switch self {
            case .library: "photo.on.rectangle.angled"
            case .folders: "folder"
            case .demo: "sparkles"
            }
        }
    }

    /// nil при первом запуске: пока источник не выбран, приложение ничего не читает.
    @Published var mode: Mode? {
        didSet { if !isTemporary { UserDefaults.standard.set(mode?.rawValue, forKey: "source") } }
    }
    @Published private(set) var folders: [URL]

    let library: MediaSearch
    let folderSearch: MediaSearch
    let demo: MediaSearch
    /// Вместо медиатеки показаны тестовые данные (запуск с --simulate).
    let isSimulated: Bool
    private let folderSource: FolderSource
    /// Источник задан аргументами запуска, выбор пользователя не меняем.
    private let isTemporary: Bool

    /// Аргументы: `--demo`, `--folder <путь>` и `--simulate denied|cloud`. С ними приложение не открывает «Фото»
    /// и держит индекс только в памяти.
    init(arguments: [String]) {
        let folderIndex = arguments.firstIndex(of: "--folder").map { $0 + 1 }
        let argumentFolder = folderIndex.flatMap { $0 < arguments.count ? URL(filePath: arguments[$0]) : nil }
        isSimulated = arguments.contains("--simulate")
        isTemporary = isSimulated || argumentFolder != nil || arguments.contains("--demo")

        let loader = EncoderLoader()
        let load: @Sendable () async throws -> Encoder = { try await loader.encoder() }
        let folders = isTemporary ? [argumentFolder].compactMap { $0 }
            : (UserDefaults.standard.stringArray(forKey: "folders") ?? []).map { URL(filePath: $0) }
        self.folders = folders
        folderSource = FolderSource(folders: folders)
        folderSearch = MediaSearch(source: folderSource, indexFile: isTemporary ? nil : Self.indexFile("folders"),
                                   loadEncoder: load)
        demo = MediaSearch(source: Self.demoSource, indexFile: nil, loadEncoder: load)
        library = isTemporary
            ? MediaSearch(source: SimulatedSource(demo: Self.demoSource,
                                                  access: arguments.contains("denied") ? .denied : .granted,
                                                  delay: .seconds(2)),
                          indexFile: nil, loadEncoder: load)
            : MediaSearch(source: PhotoLibrarySource(), indexFile: Self.indexFile("photos"), loadEncoder: load)

        mode = isSimulated ? .library : argumentFolder != nil ? .folders : isTemporary ? .demo
            : UserDefaults.standard.string(forKey: "source").flatMap(Mode.init)
    }

    static var demoSource: FolderSource {
        FolderSource(folders: [Bundle.main.resourceURL!.appending(path: "Demo")])
    }

    /// Имя файла включает модель: векторы разных моделей несовместимы.
    private static func indexFile(_ name: String) -> URL {
        URL.applicationSupportDirectory
            .appending(path: Bundle.main.bundleIdentifier ?? "ePhotoGuide")
            .appending(path: "\(name)-siglip2-b16-256.sqlite")
    }

    func search(for mode: Mode) -> MediaSearch {
        switch mode {
        case .library: library
        case .folders: folderSearch
        case .demo: demo
        }
    }

    func chooseFolders() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = L("Добавить", "Add")
        panel.message = L("Выберите папки с фото и видео", "Choose folders with photos and videos")
        guard panel.runModal() == .OK else { return }
        setFolders(folders + panel.urls.filter { !folders.contains($0) }, resume: true)
    }

    func removeFolder(_ folder: URL) { setFolders(folders.filter { $0 != folder }, resume: false) }

    private func setFolders(_ new: [URL], resume: Bool) {
        folders = new
        folderSource.folders = new
        if !isTemporary { UserDefaults.standard.set(new.map(\.path), forKey: "folders") }
        Task { await folderSearch.restart(resume: resume) }
    }
}

/// Одна модель на все источники.
actor EncoderLoader {
    private var task: Task<Encoder, Error>?

    func encoder() async throws -> Encoder {
        if task == nil {
            let directory = Bundle.main.resourceURL!.appending(path: "Model")
            task = Task.detached { try Encoder(modelDirectory: directory) }
        }
        return try await task!.value
    }
}
