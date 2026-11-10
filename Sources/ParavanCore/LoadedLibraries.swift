// SPDX-License-Identifier: GPL-3.0-only
import Darwin
import Foundation
import Security

/// Çalışan bir sürecin yüklediği kütüphaneler: kütüphane yüzünden geçersizleşen imzalarda hangi dosyanın sorumlu
/// olduğunu göstermek için. Bellek bölgelerinin dosya yolları `proc_pidinfo(PROC_PIDREGIONPATHINFO)` ile okunur
/// (yalnızca aynı kullanıcının süreçleri; yönetici izni istenmez).
public enum LoadedLibraries {
    /// Sürecin eşlediği dosya yolları (sırasıyla, yinelenmeden). Okunamazsa boş.
    public static func mappedPaths(pid: Int32, limit: Int = 4_096) -> [String] {
        guard pid > 0 else { return [] }
        var address: UInt64 = 0
        var seen: Set<String> = []
        var paths: [String] = []
        var info = proc_regionwithpathinfo()
        let size = Int32(MemoryLayout<proc_regionwithpathinfo>.stride)
        for _ in 0..<limit {
            let read = proc_pidinfo(pid, PROC_PIDREGIONPATHINFO, address, &info, size)
            guard read == size else { break }
            let path = withUnsafeBytes(of: info.prp_vip.vip_path) { raw in
                String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
            }
            if !path.isEmpty, seen.insert(path).inserted { paths.append(path) }
            let next = info.prp_prinfo.pri_address + info.prp_prinfo.pri_size
            guard next > address else { break }
            address = next
        }
        return paths
    }

    /// İncelemeye değer kütüphane mi: dylib, framework ya da paket içi ikili; sistem birimi ve paylaşılan önbellek değil.
    public static func isCandidate(_ path: String, executable: String) -> Bool {
        guard path != executable, !path.hasPrefix("/System/"), !path.hasPrefix("/usr/lib/"), !path.hasPrefix("/private/var/db/dyld/") else {
            return false
        }
        return path.hasSuffix(".dylib") || path.contains(".framework/") || path.contains(".bundle/") || path.hasSuffix(".so")
    }

    /// İmzası olmayan ya da geçersiz olan kütüphaneler (en çok `limit`).
    public static func unsignedLibraries(pid: Int32, executable: String, limit: Int = 5) -> [String] {
        var found: [String] = []
        for path in mappedPaths(pid: pid) where isCandidate(path, executable: executable) {
            if !isValidlySigned(path) { found.append(path) }
            if found.count >= limit { break }
        }
        return found
    }

    static func isValidlySigned(_ path: String) -> Bool {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(URL(fileURLWithPath: path) as CFURL, [], &code) == errSecSuccess, let code else { return false }
        return SecStaticCodeCheckValidity(code, [], nil) == errSecSuccess
    }
}
