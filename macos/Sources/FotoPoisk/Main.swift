import CoreML
import SwiftUI

@main
enum Main {
    static func main() async throws {
        FolderSource.forbidCloudDownloads()
        let args = CommandLine.arguments
        switch args.dropFirst().first {
        case "--compile-model" where args.count == 4: // вызывает build.sh
            let compiled = try await MLModel.compileModel(at: URL(filePath: args[2]))
            try FileManager.default.moveItem(at: compiled, to: URL(filePath: args[3]))
        case "--search" where args.count > 3: // --search <папка> <запрос>…: поиск без окна
            let loader = EncoderLoader()
            let model = MediaSearch(source: FolderSource(folders: [URL(filePath: args[2])]), indexFile: nil) {
                try await loader.encoder()
            }
            model.start()
            await model.waitUntilDone()
            if case .failed(let message) = model.phase { throw AppError(message) }
            for query in args.dropFirst(3) {
                let results = await model.results(for: query)
                print("\(query): " + results.prefix(5).map { result in
                    let time = result.time.map { " @\(durationText($0))" } ?? ""
                    return "\(result.item.title)\(time) \(String(format: "%.3f", result.score))"
                }.joined(separator: ", "))
            }
        default:
            FotoPoiskApp.main()
        }
    }
}

struct FotoPoiskApp: App {
    @StateObject private var app = AppModel(arguments: CommandLine.arguments)

    var body: some Scene {
        Window(L("ФотоПоиск", "FotoPoisk"), id: "main") { ContentView(app: app) }
            .defaultSize(width: 900, height: 700)
    }
}
