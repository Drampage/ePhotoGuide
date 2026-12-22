import AVKit
import SwiftUI

@MainActor
private final class ViewerState: ObservableObject {
    enum Content { case loading, photo(CGImage), video(AVPlayer), unavailable(String) }

    @Published private(set) var content = Content.loading
    @Published private(set) var file: URL?

    func load(_ result: SearchResult, from source: MediaSource) async {
        file = await source.fileURL(for: result.id)
        let cloudMessage = L("Файл хранится только в облаке. Скачайте его в «Фото» или Finder, и он откроется здесь.",
                             "This file is only in the cloud. Download it in Photos or Finder to open it here.")
        let failure = L("Не удалось открыть файл.", "The file could not be opened.")
        if result.item.isVideo {
            switch await source.video(for: result.id) {
            case .asset(let asset):
                guard (try? await asset.load(.isPlayable)) == true else { content = .unavailable(failure); return }
                let player = AVPlayer(playerItem: AVPlayerItem(asset: asset))
                if let time = result.time {
                    await player.seek(to: CMTime(seconds: time, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
                }
                guard !Task.isCancelled else { return }
                content = .video(player)
                player.play()
            case .onlyInCloud: content = .unavailable(cloudMessage)
            case .failed: content = .unavailable(failure)
            }
        } else {
            switch await source.image(for: result.id, maxPixel: 2400) {
            case .image(let image): content = .photo(image)
            case .onlyInCloud: content = .unavailable(cloudMessage)
            case .failed: content = .unavailable(failure)
            }
        }
    }

    func stop() { if case .video(let player) = content { player.pause() } }
}

/// Просмотр фото или видео; видео начинается с найденного момента.
struct ViewerView: View {
    let result: SearchResult
    let source: MediaSource
    @StateObject private var state = ViewerState()
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            Group {
                switch state.content {
                case .loading: ProgressView()
                case .photo(let image): Image(decorative: image, scale: 1).resizable().scaledToFit()
                case .video(let player): PlayerView(player: player)
                case .unavailable(let message):
                    ContentUnavailableView(result.item.title, systemImage: "icloud.slash", description: Text(message))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack {
                Text(result.item.title).font(.headline).lineLimit(1)
                if let time = result.time {
                    Text(L("Совпадение на \(durationText(time))", "Match at \(durationText(time))")).foregroundStyle(.secondary)
                }
                Spacer()
                if let file = state.file {
                    Button(L("Показать в Finder", "Show in Finder")) {
                        NSWorkspace.shared.activateFileViewerSelecting([file])
                    }
                }
                Button(L("Закрыть", "Close")) { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .padding()
        }
        .frame(minWidth: 760, minHeight: 560)
        .task { await state.load(result, from: source) }
        .onDisappear { state.stop() }
    }
}

private struct PlayerView: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.player = player
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {}
}
