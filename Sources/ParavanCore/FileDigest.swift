// SPDX-License-Identifier: GPL-3.0-only
import CryptoKit
import Foundation

/// Yürütülebilir dosyaların SHA-256 özeti (imzasız programların kimliği). Aygıt, düğüm (inode), durum değişikliği
/// zamanı (ctime) ve boyuta göre önbelleklidir; 512 MB'tan büyük ya da okunamayan dosyalar için nil. Değişiklik tarihi
/// (mtime) anahtar olamaz: dosyanın sahibi onu istediği değere geri koyabilir. ctime'ı ise kullanıcı ayarlayamaz; dosyaya
/// her yazışta, adı ya da izinleri değişince çekirdek onu günceller.
public enum FileDigest {
    private struct Key: Hashable {
        let device: Int64
        let inode: UInt64
        let changedSeconds: Int
        let changedNanoseconds: Int
        let size: Int64

        init(_ status: stat) {
            device = Int64(status.st_dev)
            inode = UInt64(status.st_ino)
            changedSeconds = status.st_ctimespec.tv_sec
            changedNanoseconds = status.st_ctimespec.tv_nsec
            size = Int64(status.st_size)
        }
    }

    nonisolated(unsafe) private static var cache: [Key: String] = [:]
    private static let lock = NSLock()

    public static func sha256(path: String, limit: Int = 512 << 20) -> String? {
        guard !path.isEmpty else { return nil }
        // Anahtar ve içerik aynı açık dosyadan okunur: denetimle okuma arasında yola başka bir dosya konamaz. O_NONBLOCK:
        // yolda adlandırılmış bir boru (FIFO) varsa açış yazan birini beklemez (normal dosyada etkisizdir).
        let descriptor = open(path, O_RDONLY | O_CLOEXEC | O_NONBLOCK)
        guard descriptor >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        var before = stat()
        guard fstat(descriptor, &before) == 0, (before.st_mode & S_IFMT) == S_IFREG, before.st_size <= limit else { return nil }
        let key = Key(before)
        lock.lock()
        let cached = cache[key]
        lock.unlock()
        if let cached { return cached }
        var hasher = SHA256()
        while let chunk = try? handle.read(upToCount: 1 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
        let digest = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        // Okurken dosya değiştiyse özet karışık içeriktendir: döndürülür ama önbelleğe yazılmaz.
        var after = stat()
        guard fstat(descriptor, &after) == 0, Key(after) == key else { return digest }
        lock.lock()
        if cache.count > 2_000 { cache.removeAll() }
        cache[key] = digest
        lock.unlock()
        return digest
    }

    /// Dosyanın değişince değişen parmak izi (aygıt, düğüm, ctime, boyut); dosya yoksa ya da okunamıyorsa nil.
    /// Önbelleklenmiş imza ve politika sonuçlarının hâlâ geçerli olup olmadığını ucuzca denetlemek için.
    public static func fingerprint(path: String) -> String? {
        var status = stat()
        guard !path.isEmpty, stat(path, &status) == 0 else { return nil }
        let key = Key(status)
        return "\(key.device):\(key.inode):\(key.changedSeconds).\(key.changedNanoseconds):\(key.size)"
    }
}
