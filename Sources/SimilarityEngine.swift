import Photos
import UIKit

/// Flag de cancelamento que pode ser lida de qualquer thread.
final class CancelToken {
    private let lock = NSLock()
    private var cancelled = false

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }
}

/// Hash perceptual "dHash" de 64 bits: compara o brilho de pixels vizinhos numa miniatura 9x8.
/// Fotos quase iguais têm hashes com poucos bits diferentes.
enum PerceptualHash {
    static func dHash(of image: CGImage) -> UInt64? {
        let w = 9
        let h = 8
        var pixels = [UInt8](repeating: 0, count: w * h)
        let space = CGColorSpaceCreateDeviceGray()

        let drawn: Bool = pixels.withUnsafeMutableBytes { buffer in
            guard let ctx = CGContext(data: buffer.baseAddress,
                                      width: w,
                                      height: h,
                                      bitsPerComponent: 8,
                                      bytesPerRow: w,
                                      space: space,
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { return nil }

        var hash: UInt64 = 0
        var bit: UInt64 = 0
        for y in 0..<h {
            for x in 0..<(w - 1) {
                if pixels[y * w + x] > pixels[y * w + x + 1] {
                    hash |= (UInt64(1) << bit)
                }
                bit += 1
            }
        }
        return hash
    }

    static func distance(_ a: UInt64, _ b: UInt64) -> Int {
        (a ^ b).nonzeroBitCount
    }
}

/// Guarda os hashes já calculados para não recalcular toda vez.
enum HashCache {
    private static var url: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("swipeclean-hashes.json")
    }

    static func load() -> [String: UInt64] {
        guard let data = try? Data(contentsOf: url),
              let raw = try? JSONDecoder().decode([String: String].self, from: data) else { return [:] }
        var out: [String: UInt64] = [:]
        out.reserveCapacity(raw.count)
        for (key, value) in raw {
            if let h = UInt64(value, radix: 16) { out[key] = h }
        }
        return out
    }

    static func save(_ cache: [String: UInt64]) {
        var raw: [String: String] = [:]
        raw.reserveCapacity(cache.count)
        for (key, value) in cache {
            raw[key] = String(value, radix: 16)
        }
        if let data = try? JSONEncoder().encode(raw) {
            try? data.write(to: url, options: .atomic)
        }
    }
}

enum SimilarityEngine {
    /// Quantas fotos vizinhas (em ordem de data) cada foto é comparada.
    private static let window = 8
    /// Só compara fotos tiradas com no máximo esse intervalo entre si.
    private static let maxGap: TimeInterval = 30 * 60

    private static func thumbnailHash(of asset: PHAsset) -> UInt64? {
        let opts = PHImageRequestOptions()
        opts.isSynchronous = true
        opts.deliveryMode = .fastFormat
        opts.resizeMode = .fast
        opts.isNetworkAccessAllowed = false

        var result: UInt64?
        PHImageManager.default().requestImage(
            for: asset,
            targetSize: CGSize(width: 96, height: 96),
            contentMode: .aspectFill,
            options: opts
        ) { image, _ in
            if let cg = image?.cgImage {
                result = PerceptualHash.dHash(of: cg)
            }
        }
        return result
    }

    static func compute(
        assets: [PHAsset],
        cache: [String: UInt64],
        threshold: Int,
        token: CancelToken,
        progress: @escaping (Double) -> Void
    ) -> (groups: [[PHAsset]], cache: [String: UInt64], cancelled: Bool) {
        let sorted = assets.sorted {
            ($0.creationDate ?? Date.distantPast) < ($1.creationDate ?? Date.distantPast)
        }
        let n = sorted.count
        var cache = cache
        var hashes: [UInt64?] = []
        hashes.reserveCapacity(n)

        for (i, asset) in sorted.enumerated() {
            if token.isCancelled { return ([], cache, true) }
            let id = asset.localIdentifier
            if let cached = cache[id] {
                hashes.append(cached)
            } else {
                let computed = autoreleasepool { thumbnailHash(of: asset) }
                if let h = computed { cache[id] = h }
                hashes.append(computed)
            }
            if i % 25 == 0 { progress(Double(i) / Double(max(n, 1))) }
        }
        progress(1.0)

        let dates = sorted.map { $0.creationDate ?? Date.distantPast }
        var parent = Array(0..<n)

        func find(_ x: Int) -> Int {
            var x = x
            while parent[x] != x {
                parent[x] = parent[parent[x]]
                x = parent[x]
            }
            return x
        }

        for i in 0..<n {
            guard let hi = hashes[i] else { continue }
            var j = i - 1
            var checked = 0
            while j >= 0 && checked < window {
                if dates[i].timeIntervalSince(dates[j]) > maxGap { break }
                if let hj = hashes[j], PerceptualHash.distance(hi, hj) <= threshold {
                    let a = find(i)
                    let b = find(j)
                    if a != b { parent[a] = b }
                }
                j -= 1
                checked += 1
            }
        }

        var buckets: [Int: [Int]] = [:]
        for i in 0..<n {
            buckets[find(i), default: []].append(i)
        }

        var groups: [[PHAsset]] = []
        for members in buckets.values where members.count >= 2 {
            groups.append(members.sorted().map { sorted[$0] })
        }
        groups.sort {
            ($0[0].creationDate ?? Date.distantPast) < ($1[0].creationDate ?? Date.distantPast)
        }
        return (groups, cache, false)
    }
}
