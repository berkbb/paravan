// SPDX-License-Identifier: GPL-3.0-only
import Darwin
import Foundation

/// Bir sürecin çekirdekteki örnek bilgisi (`proc_pidinfo`, `PROC_PIDUNIQIDENTIFIERINFO`). Başka kullanıcıların
/// süreçleri için de, yetki gerekmeden okunur. Pid yeniden kullanılır ve aynı pid `exec` ile başka bir programa
/// dönüşebilir; bu üç alan ikisini de ayırt eder.
public struct ProcessInstance: Equatable, Sendable {
    /// Açılıştan beri başka hiçbir sürece verilmeyen kimlik: yeniden kullanılan pid'i ayırt eder (`exec` değiştirmez).
    public var uniqueID: UInt64
    /// Sürecin kimlik sürümü: süreç her `exec` ettiğinde yeni bir değer alır, eskisine dönmez.
    public var version: Int32
    /// Süreç çatallandığı anda üst sürecinin kimlik sürümü (sürecin kendi `exec`i ya da üst sürecin ölmesi değiştirmez).
    public var parentVersion: Int32

    public init(uniqueID: UInt64, version: Int32, parentVersion: Int32) {
        self.uniqueID = uniqueID
        self.version = version
        self.parentVersion = parentVersion
    }

    /// Süreç yoksa (ya da çekirdek başka boyutta bir yapı döndürürse) nil.
    public static func read(pid: pid_t) -> ProcessInstance? {
        guard pid > 0 else { return nil }
        var info = UniqueInfo()
        let size = Int32(MemoryLayout<UniqueInfo>.size)
        guard proc_pidinfo(pid, flavor, 0, &info, size) == size else { return nil }
        return ProcessInstance(uniqueID: info.uniqueID, version: info.version, parentVersion: info.parentVersion)
    }

    /// `PROC_PIDUNIQIDENTIFIERINFO`; sabit ve yapı SDK başlıklarında yer almaz.
    private static let flavor: Int32 = 17

    /// Çekirdeğin döndürdüğü 56 baytlık yapı: yürütülebilir dosyanın UUID'si, benzersiz kimlik, üst sürecin benzersiz
    /// kimliği, kimlik sürümü, çatallanma anındaki üst sürecin kimlik sürümü ve ayrılmış alanlar.
    private struct UniqueInfo {
        var uuid: (UInt64, UInt64) = (0, 0)
        var uniqueID: UInt64 = 0
        var parentUniqueID: UInt64 = 0
        var version: Int32 = 0
        var parentVersion: Int32 = 0
        var reserved: (UInt64, UInt64) = (0, 0)
    }
}

/// Pid'e bağlı değerlerin (kimlik, süreç adı) önbelleği. Girdi sürecin benzersiz kimliğiyle saklanır: pid başka bir
/// sürece verildiğinde eski değer kullanılmaz, yeniden hesaplanır. Bitmiş sürecin (kimliği okunamıyor) değeri
/// önbelleklenmez.
public struct ProcessKeyedCache<Value: Sendable>: Sendable {
    /// En çok girdi; aşılınca önbellek boşaltılır (değerler yeniden hesaplanabilir).
    public static var capacity: Int { 4_000 }

    private var entries: [Int32: Entry] = [:]
    private let instanceOf: @Sendable (Int32) -> UInt64?

    private struct Entry: Sendable {
        var instance: UInt64
        var value: Value
    }

    /// `instanceOf` testlerde sahte süreçlerle değiştirilir.
    public init(instanceOf: @escaping @Sendable (Int32) -> UInt64? = { ProcessInstance.read(pid: $0)?.uniqueID }) {
        self.instanceOf = instanceOf
    }

    public var count: Int { entries.count }

    /// Sürecin değeri: aynı süreç için önbellekten, yoksa (ya da pid el değiştirdiyse) `make` ile.
    public mutating func value(for pid: Int32, make: () -> Value) -> Value {
        guard let instance = instanceOf(pid) else {
            entries[pid] = nil
            return make()
        }
        if let entry = entries[pid], entry.instance == instance { return entry.value }
        let value = make()
        if entries.count >= Self.capacity { entries.removeAll(keepingCapacity: true) }
        entries[pid] = Entry(instance: instance, value: value)
        return value
    }

    /// Önbellekteki değer, pid hâlâ aynı süreçteyse.
    public func current(_ pid: Int32) -> Value? {
        guard let entry = entries[pid], instanceOf(pid) == entry.instance else { return nil }
        return entry.value
    }

    /// Aynı örnekleme turunda `value(for:)` ile okunmuş değer; süreç yeniden doğrulanmaz.
    public func stored(_ pid: Int32) -> Value? { entries[pid]?.value }
}

/// Bir sürecin atalarının (onu başlatan programlar zinciri) kod imzası kimlikleri: "program ve alt süreçleri" kuralları
/// için. Zincir üst süreç kimlikleriyle yürünür; launchd (pid 1) ve çekirdek dahil edilmez.
///
/// Bir üst süreç yalnızca çocuğu çatalladığından beri `exec` etmediyse ata sayılır: kötü niyetli bir program çocuğunu
/// çatallayıp kendini güvenilen bir programa `exec` ederek o programın "alt süreçleri" iznini çocuğuna devralamaz.
/// Sonuç pid ve sürecin benzersiz kimliğine göre önbelleklenir (yeniden kullanılan pid eski ataları almaz). Bitmiş bir
/// sürecin kim olduğu kanıtlanamaz: ataları boştur; yalnızca gözlem kipi (`observation`) son bilinen zinciri korur ki
/// gözlemlenmiş eski bağlantıların gölge kararı değişmesin.
public final class ProcessAncestry: @unchecked Sendable {
    public static let shared = ProcessAncestry()
    /// Gözlem kipi için: bitmiş sürecin son bilinen ataları korunur. Bağlantıları süzen uzantıda kullanılmaz.
    public static let observation = ProcessAncestry(keepsEndedChains: true)

    /// Zincirin en çok derinliği ve önbelleğin en çok girdisi.
    static let maxDepth = 16
    static let capacity = 2_000

    private let lock = NSLock()
    private var cache: [pid_t: (instance: UInt64, ancestors: [ProcessIdentity])] = [:]
    private let parentOf: @Sendable (pid_t) -> pid_t?
    private let instanceOf: @Sendable (pid_t) -> ProcessInstance?
    private let identityOf: @Sendable (pid_t) -> ProcessIdentity?
    private let keepsEndedChains: Bool

    /// `parentOf`, `instanceOf` ve `identityOf` testlerde sahte bir süreç ağacıyla değiştirilir.
    public init(
        parentOf: @escaping @Sendable (pid_t) -> pid_t? = { ProcessTree.parentPID(of: $0) },
        instanceOf: @escaping @Sendable (pid_t) -> ProcessInstance? = { ProcessInstance.read(pid: $0) },
        identityOf: @escaping @Sendable (pid_t) -> ProcessIdentity? = { pid in
            CodeSignature.info(pid: pid).map { CodeSignature.identity(from: $0, fallbackPath: $0.path) }
        },
        keepsEndedChains: Bool = false
    ) {
        self.parentOf = parentOf
        self.instanceOf = instanceOf
        self.identityOf = identityOf
        self.keepsEndedChains = keepsEndedChains
    }

    /// Kural motoruna verilecek çözücü.
    public var resolver: @Sendable (Int32) -> [ProcessIdentity] {
        { [self] pid in ancestors(of: pid) }
    }

    /// Sürecin ataları, yakından uzağa; süreç bilinmiyorsa boş.
    public func ancestors(of pid: pid_t) -> [ProcessIdentity] {
        guard pid > 1 else { return [] }
        let instance = instanceOf(pid)
        lock.lock()
        let cached = cache[pid]
        lock.unlock()
        guard let instance else {
            // Süreç bitti: bu pid'in önbellekteki süreçle aynı olduğu kanıtlanamaz.
            return keepsEndedChains ? cached?.ancestors ?? [] : []
        }
        if let cached, cached.instance == instance.uniqueID { return cached.ancestors }
        var result: [ProcessIdentity] = []
        var child = (pid: pid, instance: instance)
        for _ in 0..<Self.maxDepth {
            guard let parent = parentOf(child.pid), parent > 1, parent != child.pid, let before = instanceOf(parent) else { break }
            // Üst süreç, çocuğu çatalladığı andaki programı hâlâ çalıştırıyorsa atadır. Kimliği okunurken `exec` ederse
            // ya da pid'i el değiştirirse (ikinci okuma tutmaz) da sayılmaz. Zincir yine de yukarı doğru sürer: üst
            // sürecin kendi ataları bu sürecin de atalarıdır.
            if before.version == child.instance.parentVersion, let identity = identityOf(parent), instanceOf(parent) == before {
                result.append(identity)
            }
            child = (parent, before)
        }
        lock.lock()
        if cache.count >= Self.capacity { cache.removeAll(keepingCapacity: true) }
        cache[pid] = (instance.uniqueID, result)
        lock.unlock()
        return result
    }
}
