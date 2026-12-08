// SPDX-License-Identifier: GPL-3.0-only
import Darwin
import Foundation

/// Bir sürecin atalarının (onu başlatan programlar zinciri) kod imzası kimlikleri: "program ve alt süreçleri" kuralları
/// için. Zincir üst süreç kimlikleriyle yürünür; launchd (pid 1) ve çekirdek dahil edilmez. Sonuç pid ve sürecin
/// başlama anına göre önbelleklenir (yeniden kullanılan bir pid eski ataları almaz); biten sürecin son bilinen ataları
/// korunur ki gözlemlenen eski bağlantıların gölge kararı değişmesin.
public final class ProcessAncestry: @unchecked Sendable {
    public static let shared = ProcessAncestry()

    /// Zincirin en çok derinliği ve önbelleğin en çok girdisi.
    static let maxDepth = 16
    static let capacity = 2_000

    private let lock = NSLock()
    private var cache: [pid_t: (start: UInt64, ancestors: [ProcessIdentity])] = [:]
    private let parentOf: @Sendable (pid_t) -> pid_t?
    private let startOf: @Sendable (pid_t) -> UInt64?
    private let identityOf: @Sendable (pid_t) -> ProcessIdentity?

    /// `parentOf`, `startOf` ve `identityOf` testlerde sahte bir süreç ağacıyla değiştirilir.
    public init(
        parentOf: @escaping @Sendable (pid_t) -> pid_t? = { ProcessTree.parentPID(of: $0) },
        startOf: @escaping @Sendable (pid_t) -> UInt64? = { ProcessAncestry.startTime(of: $0) },
        identityOf: @escaping @Sendable (pid_t) -> ProcessIdentity? = { pid in
            CodeSignature.info(pid: pid).map { CodeSignature.identity(from: $0, fallbackPath: $0.path) }
        }
    ) {
        self.parentOf = parentOf
        self.startOf = startOf
        self.identityOf = identityOf
    }

    /// Kural motoruna verilecek çözücü.
    public var resolver: @Sendable (Int32) -> [ProcessIdentity] {
        { [self] pid in ancestors(of: pid) }
    }

    /// Sürecin ataları, yakından uzağa; süreç bilinmiyorsa boş.
    public func ancestors(of pid: pid_t) -> [ProcessIdentity] {
        guard pid > 1 else { return [] }
        let start = startOf(pid)
        lock.lock()
        let cached = cache[pid]
        lock.unlock()
        // Süreç bittiyse (başlama anı okunamıyor) son bilinen atalar; yaşıyorsa yalnızca aynı süreç için.
        if let cached, start == nil || cached.start == start { return cached.ancestors }
        guard let start else { return [] }
        var result: [ProcessIdentity] = []
        var current = pid
        for _ in 0..<Self.maxDepth {
            guard let parent = parentOf(current), parent > 1, parent != current else { break }
            if let identity = identityOf(parent) { result.append(identity) }
            current = parent
        }
        lock.lock()
        if cache.count >= Self.capacity { cache.removeAll(keepingCapacity: true) }
        cache[pid] = (start, result)
        lock.unlock()
        return result
    }

    /// Sürecin başlama anı (mikrosaniye); süreç yoksa nil.
    public static func startTime(of pid: pid_t) -> UInt64? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        return info.pbi_start_tvsec * 1_000_000 + info.pbi_start_tvusec
    }
}
