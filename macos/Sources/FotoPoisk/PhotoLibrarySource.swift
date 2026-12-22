import AppKit
import AVFoundation
import os
import Photos

/// Системная медиатека «Фото». Только чтение и только то, что уже есть на этом Mac.
actor PhotoLibrarySource: MediaSource {
    /// Миниатюра меньшего размера слишком груба для поиска.
    static let minimumPixels = 256

    private var assets: [String: PHAsset] = [:]

    func currentAccess() -> MediaAccess? { Self.access(PHPhotoLibrary.authorizationStatus(for: .readWrite)) }

    func requestAccess() async -> MediaAccess {
        // Отдельного права «только чтение» в PhotoKit нет: .readWrite это минимум для чтения.
        Self.access(await PHPhotoLibrary.requestAuthorization(for: .readWrite)) ?? .denied
    }

    private static func access(_ status: PHAuthorizationStatus) -> MediaAccess? {
        switch status {
        case .authorized, .limited: .granted
        case .notDetermined: nil
        case .restricted: .restricted
        default: .denied
        }
    }

    func items() -> [MediaItem] {
        var assets: [String: PHAsset] = [:]
        var items: [MediaItem] = []
        PHAsset.fetchAssets(with: Self.fetchOptions()).enumerateObjects { asset, _, _ in
            assets[asset.localIdentifier] = asset
            items.append(MediaItem(
                id: asset.localIdentifier,
                title: asset.creationDate?.formatted(date: .abbreviated, time: .shortened) ?? L("Без даты", "No date"),
                isVideo: asset.mediaType == .video,
                duration: asset.mediaType == .video ? asset.duration : nil,
                modified: asset.modificationDate?.timeIntervalSinceReferenceDate ?? 0
            ))
        }
        self.assets = assets
        return items
    }

    func image(for id: String, maxPixel: Int) async -> LocalImage {
        guard let asset = assets[id] else { return .failed }
        let best = await Self.request(asset, maxPixel: maxPixel, mode: .highQualityFormat)
        if let image = best.image { return .image(image) }
        guard best.isInCloud else { return .failed }

        // Оригинал в iCloud, но на Mac может лежать готовая миниатюра.
        let preview = await Self.request(asset, maxPixel: maxPixel, mode: .fastFormat).image
        if let preview, max(preview.width, preview.height) >= Self.minimumPixels { return .image(preview) }
        return .onlyInCloud(preview: preview)
    }

    func video(for id: String) async -> LocalVideo {
        guard let asset = assets[id] else { return .failed }
        return await withCheckedContinuation { continuation in
            let isAnswered = OSAllocatedUnfairLock(initialState: false)
            PHImageManager.default().requestAVAsset(forVideo: asset, options: Self.videoOptions()) { video, _, info in
                guard isAnswered.withLock({ answered in defer { answered = true }; return !answered }) else { return }
                continuation.resume(returning: video.map { .asset($0) }
                    ?? (Self.isInCloud(info) ? .onlyInCloud : .failed))
            }
        }
    }

    static func videoOptions() -> PHVideoRequestOptions {
        let options = PHVideoRequestOptions()
        options.isNetworkAccessAllowed = false // ничего не скачивать из iCloud
        return options
    }

    private static func isInCloud(_ info: [AnyHashable: Any]?) -> Bool {
        let error = info?[PHImageErrorKey] as? NSError
        return info?[PHImageResultIsInCloudKey] as? Bool == true
            || error?.domain == PHPhotosErrorDomain
            && error?.code == PHPhotosError.Code.networkAccessRequired.rawValue
    }

    static func fetchOptions() -> PHFetchOptions {
        let options = PHFetchOptions()
        options.includeAssetSourceTypes = .typeUserLibrary // без общих альбомов других людей
        options.predicate = NSPredicate(format: "mediaType == %d OR mediaType == %d",
                                        PHAssetMediaType.image.rawValue, PHAssetMediaType.video.rawValue)
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        return options
    }

    static func imageOptions(_ mode: PHImageRequestOptionsDeliveryMode) -> PHImageRequestOptions {
        let options = PHImageRequestOptions()
        options.isNetworkAccessAllowed = false // ничего не скачивать из iCloud
        options.deliveryMode = mode // оба используемых режима отвечают ровно один раз
        options.resizeMode = .fast
        return options
    }

    private static func request(
        _ asset: PHAsset, maxPixel: Int, mode: PHImageRequestOptionsDeliveryMode
    ) async -> (image: CGImage?, isInCloud: Bool) {
        await withCheckedContinuation { continuation in
            // PhotoKit обещает один ответ, но повторный вызов continuation уронил бы приложение.
            let isAnswered = OSAllocatedUnfairLock(initialState: false)
            PHImageManager.default().requestImage(
                for: asset, targetSize: CGSize(width: maxPixel, height: maxPixel),
                contentMode: .aspectFit, options: imageOptions(mode)
            ) { image, info in
                guard isAnswered.withLock({ answered in defer { answered = true }; return !answered }) else { return }
                continuation.resume(returning: (
                    image?.cgImage(forProposedRect: nil, context: nil, hints: nil),
                    isInCloud(info)
                ))
            }
        }
    }
}
