// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// IP adresi → ülke kodu veritabanı. Veri, beş bölgesel internet kayıt kuruluşunun (RIR) herkese açık
/// "delegated-extended" istatistiklerinden sıkıştırılır (`Scripts/update-geoip.sh` ya da uygulama içi güncelleme):
/// yalnızca ülke düzeyinde, çevrimdışı ve ücretsizdir; şehir ya da koordinat içermez.
public struct GeoIPDatabase: Sendable {
    public struct IPv4Range: Sendable, Equatable {
        public let start: UInt32
        public let count: UInt32
        public let country: String
        public init(start: UInt32, count: UInt32, country: String) {
            self.start = start
            self.count = count
            self.country = country
        }
        var end: UInt64 { UInt64(start) + UInt64(count) }
    }

    public struct IPv6Range: Sendable, Equatable {
        /// Adresin ilk 64 biti; RIR tahsisleri /64'ten geniştir, alt 64 bit karşılaştırmaya girmez.
        public let start: UInt64
        public let prefix: Int
        public let country: String
        public init(start: UInt64, prefix: Int, country: String) {
            self.start = start
            self.prefix = prefix
            self.country = country
        }
        func contains(_ value: UInt64) -> Bool {
            // Ön eki olmayan (0 ya da eksi) satır bozuktur; her adrese uymaz.
            guard prefix > 0 else { return false }
            let shift = 64 - min(prefix, 64)
            return shift == 64 ? true : (value >> shift) == (start >> shift)
        }
    }

    public let ipv4: [IPv4Range]
    public let ipv6: [IPv6Range]
    /// Verinin indirilme tarihi (`SOURCE.txt`), biliniyorsa.
    public let downloadedAt: Date?

    public static let empty = GeoIPDatabase(ipv4: [], ipv6: [], downloadedAt: nil)

    /// Sıkıştırılmış dosyaların kaynağı: RIR istatistikleri (HTTPS).
    public static let sources: [URL] = [
        "https://ftp.apnic.net/stats/apnic/delegated-apnic-extended-latest",
        "https://ftp.ripe.net/pub/stats/ripencc/delegated-ripencc-extended-latest",
        "https://ftp.arin.net/pub/stats/arin/delegated-arin-extended-latest",
        "https://ftp.lacnic.net/pub/stats/lacnic/delegated-lacnic-extended-latest",
        "https://ftp.afrinic.net/pub/stats/afrinic/delegated-afrinic-extended-latest",
    ].compactMap(URL.init(string:))

    public init(ipv4: [IPv4Range], ipv6: [IPv6Range], downloadedAt: Date? = nil) {
        self.ipv4 = ipv4.sorted { $0.start < $1.start }
        self.ipv6 = ipv6.sorted { $0.start < $1.start }
        self.downloadedAt = downloadedAt
    }

    public var isEmpty: Bool { ipv4.isEmpty && ipv6.isEmpty }

    // MARK: - Yükleme

    /// `ipv4.csv`, `ipv6.csv` ve `SOURCE.txt` içeren klasörden okur; dosyalar yoksa boş veritabanı.
    public static func load(directory: URL) -> GeoIPDatabase {
        let v4 = (try? String(contentsOf: directory.appendingPathComponent("ipv4.csv"), encoding: .utf8)).map(parseIPv4CSV) ?? []
        let v6 = (try? String(contentsOf: directory.appendingPathComponent("ipv6.csv"), encoding: .utf8)).map(parseIPv6CSV) ?? []
        let source = (try? String(contentsOf: directory.appendingPathComponent("SOURCE.txt"), encoding: .utf8)) ?? ""
        return GeoIPDatabase(ipv4: v4, ipv6: v6, downloadedAt: downloadDate(in: source))
    }

    /// `SOURCE.txt` içindeki "Downloaded: <ISO 8601>" satırı.
    public static func downloadDate(in source: String) -> Date? {
        for line in source.split(whereSeparator: \.isNewline) where line.hasPrefix("Downloaded:") {
            let text = line.dropFirst("Downloaded:".count).trimmingCharacters(in: .whitespaces)
            return ISO8601DateFormatter().date(from: text)
        }
        return nil
    }

    /// `start,count,CC` satırları.
    public static func parseIPv4CSV(_ text: String) -> [IPv4Range] {
        var result: [IPv4Range] = []
        result.reserveCapacity(text.utf8.count / 20)
        for line in text.split(whereSeparator: \.isNewline) {
            let fields = line.split(separator: ",")
            guard fields.count == 3, let start = UInt32(fields[0]), let count = UInt32(fields[1]), fields[2].count == 2 else { continue }
            result.append(IPv4Range(start: start, count: count, country: String(fields[2])))
        }
        return result
    }

    /// `start(32 hex),prefix,CC` satırları.
    public static func parseIPv6CSV(_ text: String) -> [IPv6Range] {
        var result: [IPv6Range] = []
        result.reserveCapacity(text.utf8.count / 40)
        for line in text.split(whereSeparator: \.isNewline) {
            let fields = line.split(separator: ",")
            guard fields.count == 3, fields[0].count >= 16, let prefix = Int(fields[1]), fields[2].count == 2,
                  let high = UInt64(fields[0].prefix(16), radix: 16) else { continue }
            result.append(IPv6Range(start: high, prefix: prefix, country: String(fields[2])))
        }
        return result
    }

    // MARK: - Sıkıştırma (uygulama içi güncelleme)

    /// RIR "delegated-extended" metnini (`registry|cc|type|start|value|date|status`) sıkıştırılmış CSV'lere çevirir.
    public static func compact(delegated text: String) -> (ipv4: String, ipv6: String, ipv4Count: Int, ipv6Count: Int) {
        var v4: [IPv4Range] = []
        var v6: [(UInt64, Int, String)] = []
        for line in text.split(whereSeparator: \.isNewline) {
            let fields = line.split(separator: "|", omittingEmptySubsequences: false)
            guard fields.count >= 7, fields[1].count == 2, fields[6] == "allocated" || fields[6] == "assigned" else { continue }
            let country = fields[1].uppercased()
            if fields[2] == "ipv4" {
                guard let value = IPAddress.parse(String(fields[3])), value.isIPv4, let count = UInt32(fields[4]) else { continue }
                let start = value.bytes.reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
                v4.append(IPv4Range(start: start, count: count, country: country))
            } else if fields[2] == "ipv6" {
                guard let value = IPAddress.parse(String(fields[3])), value.isIPv6, let prefix = Int(fields[4]) else { continue }
                let high = value.bytes.prefix(8).reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
                let hex = value.bytes.map { String(format: "%02x", $0) }.joined()
                v6.append((high, prefix, hex + "," + String(prefix) + "," + country))
            }
        }
        v4.sort { $0.start < $1.start }
        v6.sort { $0.0 < $1.0 }
        let v4Text = v4.map { "\($0.start),\($0.count),\($0.country)" }.joined(separator: "\n") + "\n"
        let v6Text = v6.map(\.2).joined(separator: "\n") + "\n"
        return (v4Text, v6Text, v4.count, v6.count)
    }

    /// `SOURCE.txt` içeriği.
    public static func sourceText(downloadedAt: Date = Date()) -> String {
        var lines = ["Paravan GeoIP data (IP address → country), compacted from the public RIR delegated-extended statistics."]
        lines.append("Downloaded: " + ISO8601DateFormatter().string(from: downloadedAt))
        lines.append("Sources:")
        lines += sources.map { "  " + $0.absoluteString }
        lines.append("Format: ipv4.csv = start(UInt32),count,CC ; ipv6.csv = start(32 hex),prefix,CC ; sorted by start.")
        return lines.joined(separator: "\n") + "\n"
    }

    // MARK: - Arama

    /// Adresin ülke kodu (ISO 3166-1 alpha-2); yerel, çoğa gönderim ve bilinmeyen adresler nil.
    public func countryCode(for address: String) -> String? {
        guard let value = IPAddress.parse(address) else { return nil }
        if IPAddress.isLocal(address) || IPAddress.isBroadcastOrMulticast(address) { return nil }
        if let mapped = IPAddress.ipv4(fromMapped: value) { return lookup4(mapped) }
        return value.isIPv4 ? lookup4(value) : lookup6(value)
    }

    private func lookup4(_ value: IPAddress.Value) -> String? {
        let number = value.bytes.reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        // En büyük başlangıcı ≤ adres olan aralık (ikili arama).
        var low = 0, high = ipv4.count - 1, candidate = -1
        while low <= high {
            let mid = (low + high) / 2
            if ipv4[mid].start <= number {
                candidate = mid
                low = mid + 1
            } else {
                high = mid - 1
            }
        }
        guard candidate >= 0, UInt64(number) < ipv4[candidate].end else { return nil }
        return ipv4[candidate].country
    }

    private func lookup6(_ value: IPAddress.Value) -> String? {
        let number = value.bytes.prefix(8).reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
        var low = 0, high = ipv6.count - 1, candidate = -1
        while low <= high {
            let mid = (low + high) / 2
            if ipv6[mid].start <= number {
                candidate = mid
                low = mid + 1
            } else {
                high = mid - 1
            }
        }
        // Aynı başlangıçlı iç içe tahsisler olabilir; geriye doğru birkaç aralık denenir.
        var index = candidate
        while index >= 0, candidate - index < 8 {
            if ipv6[index].contains(number) { return ipv6[index].country }
            index -= 1
        }
        return nil
    }
}

/// Ülke kodları: yerelleştirilmiş ad, bayrak ve harita için yaklaşık merkez koordinatı.
public enum Countries {
    public static func name(for code: String, locale: Locale) -> String {
        locale.localizedString(forRegionCode: code.uppercased()) ?? code.uppercased()
    }

    /// Bölgesel gösterge sembollerinden bayrak.
    public static func flag(_ code: String) -> String {
        String(code.uppercased().unicodeScalars.compactMap { UnicodeScalar(127_397 + $0.value) }.map(Character.init))
    }

    public struct Coordinate: Sendable, Equatable {
        public let latitude: Double
        public let longitude: Double
        public init(latitude: Double, longitude: Double) {
            self.latitude = latitude
            self.longitude = longitude
        }
    }

    /// Ülke merkezinin yaklaşık enlem/boylamı (harita düğümleri için; sınır hassasiyeti aranmaz).
    public static func coordinate(for code: String) -> Coordinate? {
        guard let pair = centroids[code.uppercased()] else { return nil }
        return Coordinate(latitude: pair.0, longitude: pair.1)
    }

    static let centroids: [String: (Double, Double)] = [
        "AD": (42.5, 1.5), "AE": (24.0, 54.0), "AF": (33.0, 65.0), "AG": (17.05, -61.8), "AI": (18.25, -63.17), "AL": (41.0, 20.0),
        "AM": (40.0, 45.0), "AO": (-12.5, 18.5), "AQ": (-80.0, 0.0), "AR": (-34.0, -64.0), "AS": (-14.3, -170.7), "AT": (47.33, 13.33),
        "AU": (-25.0, 135.0), "AW": (12.5, -69.97), "AX": (60.1, 19.9), "AZ": (40.5, 47.5), "BA": (44.0, 18.0), "BB": (13.17, -59.53),
        "BD": (24.0, 90.0), "BE": (50.83, 4.0), "BF": (13.0, -2.0), "BG": (43.0, 25.0), "BH": (26.0, 50.55), "BI": (-3.5, 30.0),
        "BJ": (9.5, 2.25), "BL": (17.9, -62.83), "BM": (32.33, -64.75), "BN": (4.5, 114.67), "BO": (-17.0, -65.0), "BQ": (12.18, -68.25),
        "BR": (-10.0, -55.0), "BS": (24.25, -76.0), "BT": (27.5, 90.5), "BW": (-22.0, 24.0), "BY": (53.0, 28.0), "BZ": (17.25, -88.75),
        "CA": (60.0, -95.0), "CC": (-12.5, 96.83), "CD": (0.0, 25.0), "CF": (7.0, 21.0), "CG": (-1.0, 15.0), "CH": (47.0, 8.0),
        "CI": (8.0, -5.0), "CK": (-21.23, -159.77), "CL": (-30.0, -71.0), "CM": (6.0, 12.0), "CN": (35.0, 105.0), "CO": (4.0, -72.0),
        "CR": (10.0, -84.0), "CU": (21.5, -80.0), "CV": (16.0, -24.0), "CW": (12.17, -69.0), "CX": (-10.5, 105.67), "CY": (35.0, 33.0),
        "CZ": (49.75, 15.5), "DE": (51.0, 9.0), "DJ": (11.5, 43.0), "DK": (56.0, 10.0), "DM": (15.42, -61.33), "DO": (19.0, -70.67),
        "DZ": (28.0, 3.0), "EC": (-2.0, -77.5), "EE": (59.0, 26.0), "EG": (27.0, 30.0), "EH": (24.5, -13.0), "ER": (15.0, 39.0),
        "ES": (40.0, -4.0), "ET": (8.0, 38.0), "EU": (50.0, 10.0), "FI": (64.0, 26.0), "FJ": (-18.0, 175.0), "FK": (-51.75, -59.0),
        "FM": (6.92, 158.25), "FO": (62.0, -7.0), "FR": (46.0, 2.0), "GA": (-1.0, 11.75), "GB": (54.0, -2.0), "GD": (12.12, -61.67),
        "GE": (42.0, 43.5), "GF": (4.0, -53.0), "GG": (49.47, -2.58), "GH": (8.0, -2.0), "GI": (36.13, -5.35), "GL": (72.0, -40.0),
        "GM": (13.47, -16.57), "GN": (11.0, -10.0), "GP": (16.25, -61.58), "GQ": (2.0, 10.0), "GR": (39.0, 22.0), "GT": (15.5, -90.25),
        "GU": (13.47, 144.78), "GW": (12.0, -15.0), "GY": (5.0, -59.0), "HK": (22.25, 114.17), "HN": (15.0, -86.5), "HR": (45.17, 15.5),
        "HT": (19.0, -72.42), "HU": (47.0, 20.0), "ID": (-5.0, 120.0), "IE": (53.0, -8.0), "IL": (31.5, 34.75), "IM": (54.23, -4.55),
        "IN": (20.0, 77.0), "IO": (-6.0, 71.5), "IQ": (33.0, 44.0), "IR": (32.0, 53.0), "IS": (65.0, -18.0), "IT": (42.83, 12.83),
        "JE": (49.21, -2.13), "JM": (18.25, -77.5), "JO": (31.0, 36.0), "JP": (36.0, 138.0), "KE": (1.0, 38.0), "KG": (41.0, 75.0),
        "KH": (13.0, 105.0), "KI": (1.42, 173.0), "KM": (-12.17, 44.25), "KN": (17.33, -62.75), "KP": (40.0, 127.0), "KR": (37.0, 127.5),
        "KW": (29.34, 47.66), "KY": (19.5, -80.5), "KZ": (48.0, 68.0), "LA": (18.0, 105.0), "LB": (33.83, 35.83), "LC": (13.88, -60.97),
        "LI": (47.17, 9.53), "LK": (7.0, 81.0), "LR": (6.5, -9.5), "LS": (-29.5, 28.5), "LT": (56.0, 24.0), "LU": (49.75, 6.17),
        "LV": (57.0, 25.0), "LY": (25.0, 17.0), "MA": (32.0, -5.0), "MC": (43.73, 7.4), "MD": (47.0, 29.0), "ME": (42.5, 19.3),
        "MF": (18.08, -63.05), "MG": (-20.0, 47.0), "MH": (9.0, 168.0), "MK": (41.83, 22.0), "ML": (17.0, -4.0), "MM": (22.0, 98.0),
        "MN": (46.0, 105.0), "MO": (22.17, 113.55), "MP": (15.2, 145.75), "MQ": (14.67, -61.0), "MR": (20.0, -12.0), "MS": (16.75, -62.2),
        "MT": (35.83, 14.58), "MU": (-20.28, 57.55), "MV": (3.25, 73.0), "MW": (-13.5, 34.0), "MX": (23.0, -102.0), "MY": (2.5, 112.5),
        "MZ": (-18.25, 35.0), "NA": (-22.0, 17.0), "NC": (-21.5, 165.5), "NE": (16.0, 8.0), "NF": (-29.03, 167.95), "NG": (10.0, 8.0),
        "NI": (13.0, -85.0), "NL": (52.5, 5.75), "NO": (62.0, 10.0), "NP": (28.0, 84.0), "NR": (-0.53, 166.92), "NU": (-19.03, -169.87),
        "NZ": (-41.0, 174.0), "OM": (21.0, 57.0), "PA": (9.0, -80.0), "PE": (-10.0, -76.0), "PF": (-15.0, -140.0), "PG": (-6.0, 147.0),
        "PH": (13.0, 122.0), "PK": (30.0, 70.0), "PL": (52.0, 20.0), "PM": (46.83, -56.33), "PN": (-25.07, -130.1), "PR": (18.25, -66.5),
        "PS": (32.0, 35.25), "PT": (39.5, -8.0), "PW": (7.5, 134.5), "PY": (-23.0, -58.0), "QA": (25.5, 51.25), "RE": (-21.1, 55.6),
        "RO": (46.0, 25.0), "RS": (44.0, 21.0), "RU": (60.0, 100.0), "RW": (-2.0, 30.0), "SA": (25.0, 45.0), "SB": (-8.0, 159.0),
        "SC": (-4.58, 55.67), "SD": (15.0, 30.0), "SE": (62.0, 15.0), "SG": (1.37, 103.8), "SH": (-15.95, -5.7), "SI": (46.0, 15.0),
        "SJ": (78.0, 20.0), "SK": (48.67, 19.5), "SL": (8.5, -11.5), "SM": (43.77, 12.42), "SN": (14.0, -14.0), "SO": (10.0, 49.0),
        "SR": (4.0, -56.0), "SS": (7.0, 30.0), "ST": (1.0, 7.0), "SV": (13.83, -88.92), "SX": (18.04, -63.07), "SY": (35.0, 38.0),
        "SZ": (-26.5, 31.5), "TC": (21.75, -71.58), "TD": (15.0, 19.0), "TF": (-49.25, 69.17), "TG": (8.0, 1.17), "TH": (15.0, 100.0),
        "TJ": (39.0, 71.0), "TK": (-9.0, -172.0), "TL": (-8.83, 125.92), "TM": (40.0, 60.0), "TN": (34.0, 9.0), "TO": (-20.0, -175.0),
        "TR": (39.0, 35.0), "TT": (11.0, -61.0), "TV": (-8.0, 178.0), "TW": (23.5, 121.0), "TZ": (-6.0, 35.0), "UA": (49.0, 32.0),
        "UG": (1.0, 32.0), "UM": (19.28, 166.6), "US": (38.0, -97.0), "UY": (-33.0, -56.0), "UZ": (41.0, 64.0), "VA": (41.9, 12.45),
        "VC": (13.25, -61.2), "VE": (8.0, -66.0), "VG": (18.5, -64.5), "VI": (18.33, -64.83), "VN": (16.17, 107.83), "VU": (-16.0, 167.0),
        "WF": (-13.3, -176.2), "WS": (-13.58, -172.33), "YE": (15.0, 48.0), "YT": (-12.83, 45.17), "ZA": (-29.0, 24.0), "ZM": (-15.0, 30.0),
        "ZW": (-20.0, 30.0),
    ]
}
