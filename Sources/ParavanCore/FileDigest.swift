// SPDX-License-Identifier: GPL-3.0-only
import CryptoKit
import Foundation

/// Yürütülebilir dosyaların SHA-256 özeti (imzasız programların kimliği). Yol, boyut ve değişiklik tarihine göre
/// önbelleklidir; 512 MB'tan büyük ya da okunamayan dosyalar için nil.
public enum FileDigest {
    private struct Key: Hashable {
        let path: String
        let size: Int
        let modified: Date
    }

    nonisolated(unsafe) private static var cache: [Key: String] = [:]
    private static let lock = NSLock()

    public static func sha256(path: String, limit: Int = 512 << 20) -> String? {
        guard !path.isEmpty, let attributes = try? FileManager.default.attributesOfItem(atPath: path),
              let size = (attributes[.size] as? NSNumber)?.intValue, size <= limit,
              let modified = attributes[.modificationDate] as? Date else { return nil }
        let key = Key(path: path, size: size, modified: modified)
        lock.lock()
        let cached = cache[key]
        lock.unlock()
        if let cached { return cached }
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try? handle.read(upToCount: 1 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
        let digest = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        lock.lock()
        if cache.count > 2_000 { cache.removeAll() }
        cache[key] = digest
        lock.unlock()
        return digest
    }
}
