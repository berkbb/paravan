// SPDX-License-Identifier: GPL-3.0-only
import Darwin
import Foundation

/// Süreç ağacı: bir sürecin üst süreci (onu başlatan program). Gözlem kipinde de çalışır; root gerekmez.
public enum ProcessTree {
    /// Üst sürecin kimliği; süreç bittiyse ya da okunamazsa nil.
    public static func parentPID(of pid: pid_t) -> pid_t? {
        guard pid > 0 else { return nil }
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        let parent = pid_t(info.pbi_ppid)
        return parent > 0 ? parent : nil
    }

    /// Üst süreç: pid, yol ve görünen ad.
    public static func parent(of pid: pid_t) -> (pid: pid_t, path: String, name: String)? {
        guard let parent = parentPID(of: pid), let path = CodeSignature.executablePath(pid: parent) else { return nil }
        let name = CodeSignature.enclosingBundle(ofExecutable: path)?.name ?? URL(fileURLWithPath: path).lastPathComponent
        return (parent, path, name)
    }
}

/// Trafik yakalama (`tcpdump`, yönetici yetkisiyle): bir bağlantının paketleri belirli bir süre `.pcap` dosyasına yazılır.
/// Komut sabit parçalardan kurulur; adres ve bağlantı noktası doğrulanır, dosya yolu tırnaklanır.
public enum PacketCapture {
    public static let tcpdump = "/usr/sbin/tcpdump"

    /// Süzgeç ifadesi: adres (ve varsa bağlantı noktası); geçersiz adres için nil.
    public static func filter(address: String, port: UInt16?) -> String? {
        guard let value = IPAddress.parse(address) else { return nil }
        let host = (value.isIPv4 ? "host " : "ip6 host ") + address
        return port.map { host + " and port " + String($0) } ?? host
    }

    /// `seconds` saniye yakalayıp çıkan ve dosyayı kullanıcıya veren komut.
    public static func command(filter: String, file: String, seconds: Int, owner: uid_t) -> String? {
        guard !file.contains("'"), !file.contains("\""), !file.contains("\\"), filter.allSatisfy({ $0.isLetter || $0.isNumber || " .:".contains($0) }) else {
            return nil
        }
        let quoted = "'" + file + "'"
        return tcpdump + " -i any -n -G " + String(max(1, seconds)) + " -W 1 -w " + quoted + " " + filter + " 2>/dev/null ; /usr/sbin/chown " + String(owner) + " " + quoted
    }
}
