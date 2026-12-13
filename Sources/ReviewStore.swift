import Photos
import SwiftUI

enum Decision: Equatable {
    case keep
    case delete
}

enum SortMode: String, CaseIterable, Identifiable {
    case newest = "Mais recentes"
    case oldest = "Mais antigas"
    case random = "Aleatória"
    var id: String { rawValue }
}

enum MediaFilter: String, CaseIterable, Identifiable {
    case all = "Tudo"
    case photos = "Só fotos"
    case videos = "Só vídeos"
    case screenshots = "Capturas de tela"
    var id: String { rawValue }
}

struct PendingItem: Codable, Hashable {
    let id: String
    let size: Int64
}

private struct SavedState: Codable {
    var kept: [String] = []
    var pending: [PendingItem] = []
    var deletedCount: Int = 0
    var freedBytes: Int64 = 0
}

@MainActor
final class ReviewStore: ObservableObject {
    @Published var authStatus: PHAuthorizationStatus = .notDetermined
    @Published private(set) var queue: [PHAsset] = []
    @Published private(set) var index: Int = 0
    @Published private(set) var pending: [PendingItem] = []
    @Published private(set) var deletedCount: Int = 0
    @Published private(set) var freedBytes: Int64 = 0
    @Published var isLoading = false

    @Published var sortMode: SortMode = .newest {
        didSet { if oldValue != sortMode { reload() } }
    }
    @Published var filter: MediaFilter = .all {
        didSet { if oldValue != filter { reload() } }
    }

    private var kept = Set<String>()
    private var unsavedChanges = 0

    init() {
        loadState()
    }

    // MARK: - Estado derivado

    var current: PHAsset? {
        index < queue.count ? queue[index] : nil
    }

    var remaining: Int {
        max(queue.count - index, 0)
    }

    var pendingBytes: Int64 {
        pending.reduce(0) { $0 + $1.size }
    }

    // MARK: - Permissão e carregamento

    func requestAccess() {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if status == .notDetermined {
            PHPhotoLibrary.requestAuthorization(for: .readWrite) { newStatus in
                Task { @MainActor in
                    self.authStatus = newStatus
                    self.reload()
                }
            }
        } else {
            authStatus = status
            reload()
        }
    }

    func reload() {
        guard authStatus == .authorized || authStatus == .limited else { return }
        isLoading = true
        ImageLoader.reset()

        let opts = PHFetchOptions()
        opts.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: sortMode == .oldest)]

        let fetch: PHFetchResult<PHAsset>
        switch filter {
        case .videos:
            fetch = PHAsset.fetchAssets(with: .video, options: opts)
        case .photos, .screenshots:
            fetch = PHAsset.fetchAssets(with: .image, options: opts)
        case .all:
            fetch = PHAsset.fetchAssets(with: opts)
        }

        let keptIDs = kept
        let pendingIDs = Set(pending.map { $0.id })
        let onlyScreenshots = (filter == .screenshots)

        var result: [PHAsset] = []
        result.reserveCapacity(fetch.count)
        fetch.enumerateObjects { asset, _, _ in
            let id = asset.localIdentifier
            if keptIDs.contains(id) || pendingIDs.contains(id) { return }
            if onlyScreenshots && !asset.mediaSubtypes.contains(.photoScreenshot) { return }
            result.append(asset)
        }
        if sortMode == .random {
            result.shuffle()
        }

        queue = result
        index = 0
        prefetchUpcoming()
        isLoading = false
    }

    private func prefetchUpcoming() {
        let start = index
        let end = min(index + 4, queue.count)
        guard start < end else { return }
        ImageLoader.prefetch(Array(queue[start..<end]))
    }

    // MARK: - Decisões

    func decide(_ decision: Decision) {
        guard let asset = current else { return }
        let id = asset.localIdentifier
        switch decision {
        case .keep:
            kept.insert(id)
        case .delete:
            pending.append(PendingItem(id: id, size: Self.fileSize(of: asset)))
        }
        ImageLoader.stopPrefetch([asset])
        index += 1
        prefetchUpcoming()

        unsavedChanges += 1
        if unsavedChanges >= 10 { save() }
    }

    func undo() {
        guard index > 0 else { return }
        index -= 1
        let id = queue[index].localIdentifier
        kept.remove(id)
        pending.removeAll { $0.id == id }
        prefetchUpcoming()

        unsavedChanges += 1
        if unsavedChanges >= 10 { save() }
    }

    /// Tira um item da lista "para apagar" e marca como mantido.
    func restore(_ id: String) {
        pending.removeAll { $0.id == id }
        kept.insert(id)
        save()
    }

    func pendingAssets() -> [PHAsset] {
        let ids = pending.map { $0.id }
        guard !ids.isEmpty else { return [] }
        let fetch = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil)
        var assets: [PHAsset] = []
        fetch.enumerateObjects { asset, _, _ in assets.append(asset) }
        return assets
    }

    /// Apaga de verdade tudo que está marcado. O iOS mostra UMA confirmação do sistema.
    /// Os itens vão para "Apagados recentemente" (30 dias).
    func commitDeletion() async -> Bool {
        let items = pending
        guard !items.isEmpty else { return true }

        let fetch = PHAsset.fetchAssets(withLocalIdentifiers: items.map { $0.id }, options: nil)
        var assets: [PHAsset] = []
        fetch.enumerateObjects { asset, _, _ in assets.append(asset) }

        if !assets.isEmpty {
            let toDelete = assets
            do {
                try await PHPhotoLibrary.shared().performChanges {
                    PHAssetChangeRequest.deleteAssets(toDelete as NSArray)
                }
            } catch {
                return false   // cancelou na confirmação do sistema, ou erro
            }
        }

        deletedCount += items.count
        freedBytes += items.reduce(0) { $0 + $1.size }
        pending.removeAll()
        save()
        return true
    }

    func resetProgress() {
        kept.removeAll()
        pending.removeAll()
        save()
        reload()
    }

    // MARK: - Tamanho de arquivo

    private static func fileSize(of asset: PHAsset) -> Int64 {
        let resources = PHAssetResource.assetResources(for: asset)
        var total: Int64 = 0
        for r in resources {
            if let n = r.value(forKey: "fileSize") as? NSNumber {
                total += n.int64Value
            }
        }
        return total
    }

    // MARK: - Persistência

    private static var fileURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("swipeclean-state.json")
    }

    func save() {
        let state = SavedState(kept: Array(kept),
                               pending: pending,
                               deletedCount: deletedCount,
                               freedBytes: freedBytes)
        if let data = try? JSONEncoder().encode(state) {
            try? data.write(to: Self.fileURL, options: .atomic)
        }
        unsavedChanges = 0
    }

    private func loadState() {
        guard let data = try? Data(contentsOf: Self.fileURL),
              let state = try? JSONDecoder().decode(SavedState.self, from: data) else { return }
        kept = Set(state.kept)
        pending = state.pending
        deletedCount = state.deletedCount
        freedBytes = state.freedBytes
    }
}
