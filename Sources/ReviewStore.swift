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

struct FilterSettings: Equatable {
    var sort: SortMode = .newest
    var media: MediaFilter = .all
    var year: Int? = nil
    var month: Int? = nil
    var groupSimilar: Bool = false
    /// Distância máxima do hash perceptual (2 = quase idênticas, 16 = bem flexível)
    var sensitivity: Int = 8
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
    @Published private(set) var settings = FilterSettings()
    @Published private(set) var availableYears: [Int] = []

    // Modo normal (uma foto por vez)
    @Published private(set) var queue: [PHAsset] = []
    @Published private(set) var index: Int = 0

    // Modo "fotos parecidas"
    @Published private(set) var groups: [[PHAsset]] = []
    @Published private(set) var groupIndex: Int = 0
    @Published private(set) var isGrouping = false
    @Published private(set) var groupingProgress: Double = 0

    @Published private(set) var pending: [PendingItem] = []
    @Published private(set) var deletedCount: Int = 0
    @Published private(set) var freedBytes: Int64 = 0
    @Published var isLoading = false

    private var kept = Set<String>()
    private var unsavedChanges = 0
    private var undoFloor = 0
    private var undoFloorGroup = 0
    private var groupingToken: CancelToken?

    init() {
        loadState()
    }

    // MARK: - Estado derivado

    var current: PHAsset? {
        index < queue.count ? queue[index] : nil
    }

    var currentGroup: [PHAsset]? {
        groupIndex < groups.count ? groups[groupIndex] : nil
    }

    var remaining: Int {
        max(queue.count - index, 0)
    }

    var groupsRemaining: Int {
        max(groups.count - groupIndex, 0)
    }

    var pendingBytes: Int64 {
        pending.reduce(0) { $0 + $1.size }
    }

    var canUndo: Bool {
        settings.groupSimilar ? groupIndex > undoFloorGroup : index > undoFloor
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

    func apply(_ new: FilterSettings) {
        guard new != settings else { return }
        settings = new
        reload()
    }

    private func dateRange() -> (start: Date, end: Date)? {
        guard let year = settings.year else { return nil }
        let cal = Calendar.current
        var comps = DateComponents()
        comps.year = year
        comps.month = settings.month ?? 1
        comps.day = 1
        guard let start = cal.date(from: comps),
              let end = cal.date(byAdding: settings.month == nil ? .year : .month, value: 1, to: start) else {
            return nil
        }
        return (start, end)
    }

    private func refreshYears() {
        let o = PHFetchOptions()
        o.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        let all = PHAsset.fetchAssets(with: o)
        guard let first = all.firstObject?.creationDate,
              let last = all.lastObject?.creationDate else {
            availableYears = []
            return
        }
        let cal = Calendar.current
        let y1 = cal.component(.year, from: first)
        let y2 = cal.component(.year, from: last)
        availableYears = y1 <= y2 ? Array((y1...y2).reversed()) : []
    }

    func reload() {
        guard authStatus == .authorized || authStatus == .limited else { return }
        groupingToken?.cancel()
        isGrouping = false
        isLoading = true
        ImageLoader.reset()
        refreshYears()

        let opts = PHFetchOptions()
        opts.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: settings.sort == .oldest)]
        if let range = dateRange() {
            opts.predicate = NSPredicate(format: "creationDate >= %@ AND creationDate < %@",
                                         range.start as NSDate, range.end as NSDate)
        }

        let fetch: PHFetchResult<PHAsset>
        switch settings.media {
        case .videos:
            fetch = PHAsset.fetchAssets(with: .video, options: opts)
        case .photos, .screenshots:
            fetch = PHAsset.fetchAssets(with: .image, options: opts)
        case .all:
            fetch = PHAsset.fetchAssets(with: opts)
        }

        let keptIDs = kept
        let pendingIDs = Set(pending.map { $0.id })
        let onlyScreenshots = (settings.media == .screenshots)

        var result: [PHAsset] = []
        result.reserveCapacity(fetch.count)
        fetch.enumerateObjects { asset, _, _ in
            let id = asset.localIdentifier
            if keptIDs.contains(id) || pendingIDs.contains(id) { return }
            if onlyScreenshots && !asset.mediaSubtypes.contains(.photoScreenshot) { return }
            result.append(asset)
        }
        if settings.sort == .random {
            result.shuffle()
        }

        queue = result
        index = 0
        undoFloor = 0
        undoFloorGroup = 0
        groups = []
        groupIndex = 0
        isLoading = false

        if settings.groupSimilar {
            startGrouping()
        } else {
            prefetchUpcoming()
        }
    }

    private func prefetchUpcoming() {
        let start = index
        let end = min(index + 4, queue.count)
        guard start < end else { return }
        ImageLoader.prefetch(Array(queue[start..<end]))
    }

    // MARK: - Agrupamento de fotos parecidas

    private func startGrouping() {
        groupingToken?.cancel()
        let token = CancelToken()
        groupingToken = token
        isGrouping = true
        groupingProgress = 0

        let images = queue.filter { $0.mediaType == .image }
        let threshold = settings.sensitivity
        let sortMode = settings.sort

        DispatchQueue.global(qos: .userInitiated).async {
            let cache = HashCache.load()
            let result = SimilarityEngine.compute(assets: images,
                                                  cache: cache,
                                                  threshold: threshold,
                                                  token: token) { progress in
                Task { @MainActor in
                    if !token.isCancelled { self.groupingProgress = progress }
                }
            }
            if !result.cancelled { HashCache.save(result.cache) }

            Task { @MainActor in
                guard !token.isCancelled else { return }
                var found = result.groups
                if sortMode == .newest {
                    found.reverse()
                } else if sortMode == .random {
                    found.shuffle()
                }
                self.groups = found
                self.groupIndex = 0
                self.isGrouping = false
            }
        }
    }

    func cancelGrouping() {
        groupingToken?.cancel()
        isGrouping = false
        var s = settings
        s.groupSimilar = false
        settings = s
        reload()
    }

    func decideGroup(keeping keepIDs: Set<String>) {
        guard let group = currentGroup else { return }
        for asset in group {
            let id = asset.localIdentifier
            if keepIDs.contains(id) {
                kept.insert(id)
            } else {
                pending.append(PendingItem(id: id, size: Self.fileSize(of: asset)))
            }
        }
        groupIndex += 1
        unsavedChanges += 1
        if unsavedChanges >= 10 { save() }
    }

    func undoGroup() {
        guard groupIndex > undoFloorGroup else { return }
        groupIndex -= 1
        let ids = Set(groups[groupIndex].map { $0.localIdentifier })
        for id in ids { kept.remove(id) }
        pending.removeAll { ids.contains($0.id) }
        unsavedChanges += 1
        if unsavedChanges >= 10 { save() }
    }

    // MARK: - Decisões (modo normal)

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
        guard index > undoFloor else { return }
        index -= 1
        let id = queue[index].localIdentifier
        kept.remove(id)
        pending.removeAll { $0.id == id }
        prefetchUpcoming()

        unsavedChanges += 1
        if unsavedChanges >= 10 { save() }
    }

    /// Depois de adicionar a foto atual a um álbum, conta como "mantida" e passa pra próxima.
    func keepAfterAlbum(_ asset: PHAsset) {
        guard current?.localIdentifier == asset.localIdentifier else { return }
        decide(.keep)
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
        // Não dá mais para desfazer decisões que já foram apagadas de verdade.
        undoFloor = index
        undoFloorGroup = groupIndex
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
