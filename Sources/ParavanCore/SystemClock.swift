// SPDX-License-Identifier: GPL-3.0-only
import Darwin
import Foundation

/// Sistemin açılış anı ve çalışan süreçler (oturum kurallarının ömrü için).
public enum SystemClock {
    /// Mac'in son açılış anı (`kern.boottime`).
    public static func bootTime() -> Date? {
        var time = timeval()
        var size = MemoryLayout<timeval>.stride
        var mib: [Int32] = [CTL_KERN, KERN_BOOTTIME]
        guard sysctl(&mib, 2, &time, &size, nil, 0) == 0, time.tv_sec > 0 else { return nil }
        return Date(timeIntervalSince1970: Double(time.tv_sec) + Double(time.tv_usec) / 1_000_000)
    }

    /// Çalışan süreçlerin yürütülebilir dosya yolları (`proc_listallpids` + `proc_pidpath`); okunamayanlar atlanır.
    public static func runningExecutablePaths() -> Set<String> {
        let capacity = Int(proc_listallpids(nil, 0)) + 64
        guard capacity > 64 else { return [] }
        var pids = [pid_t](repeating: 0, count: capacity)
        let count = Int(proc_listallpids(&pids, Int32(capacity * MemoryLayout<pid_t>.stride)))
        var paths: Set<String> = []
        for pid in pids.prefix(max(0, count)) where pid > 0 {
            if let path = CodeSignature.executablePath(pid: pid) { paths.insert(path) }
        }
        return paths
    }
}
