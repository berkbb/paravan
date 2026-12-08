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
        let name = CodeSignature.enclosingBundle(ofExecutable: path)?.name ?? CodeSignature.displayName(nil, fallback: URL(fileURLWithPath: path).lastPathComponent)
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

    /// En uzun yakalama süresi (saniye); yönetici komutunun 180 saniyelik zaman aşımının altında kalır.
    public static let maxSeconds = 120

    /// `seconds` saniye yakalayıp çıkan komut. Dosya root'un yeni oluşturduğu klasöre yazılır; dosya ve klasör
    /// (`chown -h`: simgesel bağ izlenmez) kullanıcıya devredilir ve klasörün yolu yazdırılır.
    ///
    /// Süreyi kabuk sınırlar: `tcpdump` arka planda başlar ve her saniye hâlâ çalışıp çalışmadığına bakılır. Süre
    /// dolunca SIGTERM ile durdurulur (arka plan işinde SIGINT kabukça yok sayılabilir; SIGTERM sayılmaz), bir saniye
    /// içinde çıkmazsa SIGKILL gönderilir; `-U` her paketi hemen dosyaya yazdığından zorla durdurmada da yakalanan
    /// kaybolmaz. `tcpdump` süre dolmadan hata ile çıkarsa (ör. geçersiz süzgeç) beklenmez: klasör silinir ve komut
    /// hata ile biter. `tcpdump`un kendi süre seçeneği (`-G`) yalnızca paket geldiğinde değerlendirilir; hiç paket
    /// gelmeyen bir yakalama root olarak sonsuza dek açık kalırdı. Canlılık `kill -0` ile değil `ps` ile sınanır
    /// (toplanmamış bir çocuk "Z" görünür ve `kill -0`a yanıt verir). Çocuk süreç `wait` ile toplanana dek kimliği
    /// yeniden kullanılamaz, bu yüzden sinyal başka bir sürece gidemez.
    public static func command(filter: String, seconds: Int, owner: uid_t) -> String? {
        command(filter: filter, seconds: seconds, owner: owner, tcpdumpPath: tcpdump, prefix: folderPrefix)
    }

    /// Testler sahte bir `tcpdump` ve geçici bir klasör önekiyle çalıştırır (root olmadan).
    static func command(filter: String, seconds: Int, owner: uid_t, tcpdumpPath: String, prefix: String) -> String? {
        guard filter.allSatisfy({ $0.isLetter || $0.isNumber || " .:".contains($0) }) else {
            return nil
        }
        let chown = "/usr/sbin/chown -h " + String(owner) + " "
        let duration = String(min(maxSeconds, max(1, seconds)))
        // A: tcpdump hâlâ çalışıyor mu (yoksa ya da toplanmayı bekliyorsa, "Z", hayır). Komut AppleScript dizgisine
        // girdiği için tırnak ve ters bölü kullanılmaz.
        let alive = "A() { /bin/ps -o stat= -p $P 2>/dev/null | /usr/bin/grep -qv Z; }; "
        // Süre saatle ölçülür (`ps` her denemede biraz zaman alır; sayaç süreyi uzatırdı). E=1: tcpdump kendisi bitti.
        return "D=$(/usr/bin/mktemp -d " + prefix + "XXXXXXXXXXXX) || exit 1; "
            + tcpdumpPath + " -i any -n -U -w $D/" + fileName + " " + filter + " >/dev/null 2>&1 & P=$!; " + alive
            + "T=$(($(/bin/date +%s) + " + duration + ")); E=1; "
            + "while A; do if [ $(/bin/date +%s) -ge $T ]; then E=0; break; fi; /bin/sleep 1; done; "
            + "if [ $E -eq 0 ]; then /bin/kill -TERM $P 2>/dev/null; J=0; while [ $J -lt 10 ] && A; do /bin/sleep 0.1; J=$((J+1)); done; "
            + "/bin/kill -KILL $P 2>/dev/null; fi; wait $P; S=$?; "
            + "if [ $E -eq 1 ] && [ $S -ne 0 ]; then /bin/rm -rf $D; exit 1; fi; "
            + chown + "$D/" + fileName + " ; " + chown + "$D && /bin/echo $D"
    }

    /// Önceki yakalamalardan kalmış klasörler (ör. yakalama sürerken uygulama kapandıysa): ön eki ve adı beklenen
    /// biçimde olan, simgesel bağ olmayan klasörler. Çağıran yalnızca kendi kullanıcısına ait olanları silebilir.
    public static func leftoverFolders() -> [URL] {
        let parent = URL(fileURLWithPath: folderPrefix).deletingLastPathComponent()
        let names = (try? FileManager.default.contentsOfDirectory(atPath: parent.path)) ?? []
        return names.compactMap { name in
            guard let folder = capturedFolder(output: parent.appendingPathComponent(name).path) else { return nil }
            let values = try? folder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            return values?.isDirectory == true && values?.isSymbolicLink != true ? folder : nil
        }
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
