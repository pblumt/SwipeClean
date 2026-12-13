import Photos
import UIKit

enum ImageLoader {
    static let manager = PHCachingImageManager()

    // Caixa fixa; o contentMode aspectFit ajusta a proporção de cada foto.
    static let fullSize = CGSize(width: 1200, height: 1600)

    static let options: PHImageRequestOptions = {
        let o = PHImageRequestOptions()
        o.deliveryMode = .opportunistic
        o.isNetworkAccessAllowed = true   // baixa do iCloud se precisar
        o.resizeMode = .fast
        return o
    }()

    static func prefetch(_ assets: [PHAsset]) {
        guard !assets.isEmpty else { return }
        manager.startCachingImages(for: assets, targetSize: fullSize, contentMode: .aspectFit, options: options)
    }

    static func stopPrefetch(_ assets: [PHAsset]) {
        guard !assets.isEmpty else { return }
        manager.stopCachingImages(for: assets, targetSize: fullSize, contentMode: .aspectFit, options: options)
    }

    static func reset() {
        manager.stopCachingImagesForAllAssets()
    }
}

func formatBytes(_ bytes: Int64) -> String {
    ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
}

func formatDuration(_ seconds: TimeInterval) -> String {
    let t = Int(seconds.rounded())
    return String(format: "%d:%02d", t / 60, t % 60)
}
