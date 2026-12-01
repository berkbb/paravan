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
/// Komut sabit parçalardan kurulur; adres ve bağlantı noktası doğrulanır. Root, kullanıcının değiştirebileceği ya da
/// önceden oluşturabileceği hiçbir yola yazmaz: yakalama, root'un `mktemp -d` ile kendi oluşturduğu (0700, adı tahmin
/// edilemeyen) klasöre yapılır; klasör sonra kullanıcıya devredilir ve dosyayı İndirilenler'e uygulama kendisi taşır.
public enum PacketCapture {
    public static let tcpdump = "/usr/sbin/tcpdump"
    /// Yakalama klasörlerinin ön eki (`mktemp` sonuna rastgele harfler ekler) ve içindeki dosyanın adı.
    public static let folderPrefix = "/private/var/tmp/paravan-capture."
    public static let fileName = "capture.pcap"

    /// Süzgeç ifadesi: adres (ve varsa bağlantı noktası); geçersiz adres için nil.
    public static func filter(address: String, port: UInt16?) -> String? {
        guard let value = IPAddress.parse(address) else { return nil }
        let host = (value.isIPv4 ? "host " : "ip6 host ") + address
        return port.map { host + " and port " + String($0) } ?? host
    }

    /// `seconds` saniye yakalayıp çıkan komut. Dosya root'un yeni oluşturduğu klasöre yazılır; dosya ve klasör
    /// (`chown -h`: simgesel bağ izlenmez) kullanıcıya devredilir ve klasörün yolu yazdırılır.
    public static func command(filter: String, seconds: Int, owner: uid_t) -> String? {
        guard filter.allSatisfy({ $0.isLetter || $0.isNumber || " .:".contains($0) }) else {
            return nil
        }
        let chown = "/usr/sbin/chown -h " + String(owner) + " "
        return "D=$(/usr/bin/mktemp -d " + folderPrefix + "XXXXXXXXXXXX) || exit 1; "
            + tcpdump + " -i any -n -G " + String(max(1, seconds)) + " -W 1 -w $D/" + fileName + " " + filter + " 2>/dev/null ; "
            + chown + "$D/" + fileName + " ; " + chown + "$D && /bin/echo $D"
    }

    /// Komutun yazdırdığı klasör yolu; yalnızca beklenen ön ek ve `mktemp`in eklediği harf ve rakamlar kabul edilir.
    public static func capturedFolder(output: String) -> URL? {
        let path = output.trimmingCharacters(in: .whitespacesAndNewlines)
        let suffix = path.dropFirst(folderPrefix.count)
        guard path.hasPrefix(folderPrefix), !suffix.isEmpty, suffix.utf8.allSatisfy({ byte in
            (48...57).contains(byte) || (65...90).contains(byte) || (97...122).contains(byte)
        }) else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
    }
}
