import Foundation
import Photos
import Testing
@testable import ePhotoGuide

// The tests use the models inside the built app: run ./build.sh first, then swift test.
// They never open the real photo library.
private let root = URL(filePath: #filePath).appending(path: "../../../..").standardizedFileURL
private let demoFolder = root.appending(path: "demo-media")
private let appPath = ProcessInfo.processInfo.environment["EPHOTOGUIDE_APP"] ?? root.appending(path: "dist/ePhotoGuide.app").path
private let sharedEncoder = Task {
    try Encoder(modelDirectory: URL(filePath: appPath).appending(path: "Contents/Resources/Model"))
}

private struct SearchCases: Decodable {
    struct Case: Decodable { let query, expected: String; let from, to: Double?; let within: Int? }
    let photos, videos: [Case]

    static func load() throws -> SearchCases {
        try JSONDecoder().decode(Self.self, from: Data(contentsOf: root.appending(path: "shared/search-cases.json")))
    }
}

@MainActor
private func makeSearch(_ source: MediaSource, file: URL? = nil) -> MediaSearch {
    MediaSearch(source: source, indexFile: file) { try await sharedEncoder.value }
}

private func withTemporaryFolder(_ body: (URL) async throws -> Void) async throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "ePhotoGuideTests-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    try await body(folder)
}

private func vector(_ hot: Int) -> [Float] { (0..<VectorIndex.dimension).map { $0 == hot ? 1 : 0 } }
private func photo(_ id: String, modified: Double = 1) -> MediaItem {
    MediaItem(id: id, title: id, isVideo: false, modified: modified)
}

@MainActor @Test func findsPhotosAmongSimilarOnesAndTheRightMomentInVideo() async throws {
    let cases = try SearchCases.load()
    let model = makeSearch(FolderSource(folders: [demoFolder]))
    model.start()
    await model.waitUntilDone()
    #expect(model.indexedCount == 12 && model.failedCount == 0)
    model.filter = .photos
    for test in cases.photos {
        // `within: 2` marks queries that fit two similar photos: a leather jacket and a leather coat.
        let best = await model.results(for: test.query).prefix(test.within ?? 1)
        #expect(best.contains { $0.item.title == test.expected }, "\(test.query)")
        #expect(best.allSatisfy { $0.time == nil })
    }
    model.filter = .videos
    for test in cases.videos {
        let first = try #require(await model.results(for: test.query).first)
        #expect(first.item.title == test.expected)
        #expect(try (#require(test.from)..<#require(test.to)).contains(#require(first.time)), "\(test.query): \(first.time ?? -1)")
    }
}

@MainActor @Test func deniedAccessShowsNoMedia() async {
    let model = makeSearch(SimulatedSource(demo: FolderSource(folders: [demoFolder]), access: .denied))
    model.start()
    await model.waitUntilDone()
    #expect(model.phase == .denied)
    #expect(model.items.isEmpty)
}

@MainActor @Test func cloudOnlyFilesAreMarkedAndNotSearchable() async {
    let source = SimulatedSource(demo: FolderSource(folders: [demoFolder]), cloudOnly: ["pizza.jpg", "demo_video.mp4"])
    let model = makeSearch(source)
    model.start()
    await model.waitUntilDone()
    #expect(model.cloudOnly.count == 2)
    #expect(model.indexedCount == 10)
    let titles = await model.results(for: "пицца").map(\.item.title)
    #expect(titles.count == 10 && !titles.contains("pizza.jpg") && !titles.contains("demo_video.mp4"))
}

@MainActor @Test func stopKeepsPartialResultsAndResumeFinishes() async throws {
    try await withTemporaryFolder { folder in
        let file = folder.appending(path: "index.sqlite")
        let slow = SimulatedSource(demo: FolderSource(folders: [demoFolder]), delay: .milliseconds(400), cloudOnly: [])
        let model = makeSearch(slow, file: file)
        model.query = "куртка"
        model.start()
        for _ in 0..<600 where (model.results ?? []).isEmpty { try await Task.sleep(for: .milliseconds(50)) }
        #expect(model.progress != nil) // results are visible while indexing goes on
        await model.stop()
        let partial = model.indexedCount
        #expect(model.isPaused && model.progress == nil)
        #expect(partial > 0 && partial < 12)

        // After a restart the stop is remembered and finished work is not repeated.
        let reopened = makeSearch(FolderSource(folders: [demoFolder]), file: file)
        reopened.start()
        await reopened.waitUntilDone()
        #expect(reopened.isPaused && reopened.indexedCount >= partial && reopened.indexedCount < 12)
        reopened.start(resume: true)
        await reopened.waitUntilDone()
        #expect(!reopened.isPaused && reopened.indexedCount == 12)
        let index = try VectorIndex(file: file)
        #expect(try await index.sync(with: reopened.items).isEmpty)
    }
}

@MainActor @Test func clearingRemovesEverythingFromDisk() async throws {
    try await withTemporaryFolder { folder in
        let file = folder.appending(path: "index.sqlite")
        let model = makeSearch(FolderSource(folders: [demoFolder]), file: file)
        model.start()
        await model.waitUntilDone()
        await model.clearIndex()
        #expect(model.indexedCount == 0 && model.isPaused)
        #expect(await model.results(for: "куртка").isEmpty)
        #expect(await VectorIndexCount.at(file) == 0)
        for name in try FileManager.default.contentsOfDirectory(atPath: folder.path) {
            #expect(try Data(contentsOf: folder.appending(path: name)).range(of: Data("leather_jacket".utf8)) == nil, "\(name)")
        }
    }
}

private enum VectorIndexCount {
    static func at(_ file: URL) async -> Int? { try? await VectorIndex(file: file).count }
}

@Test func indexDropsDeletedFilesAndReturnsChangedOnes() async throws {
    try await withTemporaryFolder { folder in
        let file = folder.appending(path: "index.sqlite")
        let index = try VectorIndex(file: file)
        for (i, id) in ["a", "b", "c"].enumerated() {
            try await index.insert(photo(id), entries: [IndexEntry(time: nil, vector: vector(i))])
        }
        let changed = photo("c", modified: 2)
        #expect(try await index.sync(with: [photo("b"), changed]) == [changed])
        #expect(await index.search(vector(2), limit: 5).map(\.id) == ["c", "b"])
        #expect(try await VectorIndex(file: file).count == 2)
    }
}

@Test func videoAppearsOnceWithItsBestMoment() async throws {
    let index = try VectorIndex(file: nil)
    let video = MediaItem(id: "v", title: "v", isVideo: true)
    try await index.insert(video, entries: [0, 2, 4].map { IndexEntry(time: Double($0), vector: vector($0)) })
    try await index.insert(photo("p"), entries: [IndexEntry(time: nil, vector: vector(7))])
    #expect(await index.search(vector(4), limit: 5).first == IndexHit(id: "v", score: 1, time: 4))
    #expect(await index.search(vector(4), limit: 5).count == 2)
    #expect(await index.search(vector(4), filter: .photos, limit: 5).map(\.id) == ["p"])
    // Reprocessing replaces the old frames.
    try await index.insert(video, entries: [IndexEntry(time: 1, vector: vector(1))])
    #expect(await index.search(vector(1), filter: .videos, limit: 5) == [IndexHit(id: "v", score: 1, time: 1)])
}

@Test func videoStartsAtTheBeginningOfTheMatchingScene() async throws {
    let index = try VectorIndex(file: nil)
    let scores: [Float] = [0.1, 0.9, 0.95, 1, 0.1]
    let entries = scores.enumerated().map { i, score in IndexEntry(time: Double(i * 2), vector: vector(0).map { $0 * score }) }
    try await index.insert(MediaItem(id: "v", title: "v", isVideo: true), entries: entries)
    #expect(await index.search(vector(0), limit: 1) == [IndexHit(id: "v", score: 1, time: 2)])
}

@Test func readsNestedFoldersAndSkipsOtherFiles() async throws {
    try await withTemporaryFolder { folder in
        let nested = folder.appending(path: "Отпуск 2024/день 1")
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: folder.appending(path: "My.photoslibrary"), withIntermediateDirectories: true)
        let sample = demoFolder.appending(path: "pizza.jpg")
        for path in ["a.jpg", "Отпуск 2024/день 1/b.JPG", ".hidden.jpg", "My.photoslibrary/c.jpg"] {
            try FileManager.default.copyItem(at: sample, to: folder.appending(path: path))
        }
        try Data("text".utf8).write(to: folder.appending(path: "notes.txt"))
        let source = FolderSource(folders: [folder, nested]) // overlapping folders give no duplicates
        #expect(try await Set(source.items().map(\.title)) == ["a.jpg", "b.JPG"])

        source.folders = [folder.appending(path: "missing disk")]
        await #expect(throws: AppError.self) { try await source.items() }
    }
}

@Test func photoKitNeverUsesNetworkOrSharedAlbums() {
    #expect(!PhotoLibrarySource.imageOptions(.highQualityFormat).isNetworkAccessAllowed)
    #expect(!PhotoLibrarySource.imageOptions(.fastFormat).isNetworkAccessAllowed)
    #expect(!PhotoLibrarySource.videoOptions().isNetworkAccessAllowed)
    #expect(PhotoLibrarySource.fetchOptions().includeAssetSourceTypes == .typeUserLibrary)
}

@Test func samplesLongVideosWithinLimit() {
    #expect(VideoFrames.sampleTimes(duration: 5) == [0, 2, 4])
    #expect(VideoFrames.sampleTimes(duration: 7200).count == 300)
    #expect(VideoFrames.sampleTimes(duration: .nan) == [0])
    #expect(durationText(75.9) == "1:15" && durationText(3725) == "1:02:05")
}
