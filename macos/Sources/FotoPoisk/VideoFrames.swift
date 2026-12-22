import AVFoundation

/// Кадры видео для индекса и превью.
enum VideoFrames {
    /// Кадр каждые две секунды, но не больше 300 на видео: у роликов длиннее 10 минут шаг растёт.
    static func sampleTimes(duration: Double) -> [Double] {
        guard duration.isFinite, duration > 0 else { return [0] }
        let step = max(2, duration / 300)
        return Array(stride(from: 0, to: duration, by: step))
    }

    /// Вызывает `body` для каждого прочитанного кадра и передаёт его настоящее время.
    static func forEachSample(
        of asset: AVAsset, maxPixel: Int, _ body: (CGImage, Double) throws -> Void
    ) async throws {
        let duration = try await asset.load(.duration).seconds
        let times = sampleTimes(duration: duration)
        let generator = generator(asset, maxPixel: maxPixel)
        let tolerance = CMTime(seconds: times.count > 1 ? (times[1] - times[0]) / 2 : 0.5, preferredTimescale: 600)
        generator.requestedTimeToleranceBefore = tolerance
        generator.requestedTimeToleranceAfter = tolerance
        for await result in generator.images(for: times.map { CMTime(seconds: $0, preferredTimescale: 600) }) {
            try Task.checkCancellation()
            if case .success(_, let image, let actual) = result { try body(image, max(0, actual.seconds)) }
        }
    }

    static func frame(of asset: AVAsset, at time: Double, maxPixel: Int) async -> CGImage? {
        try? await generator(asset, maxPixel: maxPixel).image(at: CMTime(seconds: time, preferredTimescale: 600)).image
    }

    private static func generator(_ asset: AVAsset, maxPixel: Int) -> AVAssetImageGenerator {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: maxPixel, height: maxPixel)
        return generator
    }
}
