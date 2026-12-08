// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Joker karakterli karşı uç deseni: `*` herhangi bir karakter dizisine (boş dahil, noktalar dahil) uyar.
/// Ör. "api-*.example.com", "*.cdn-*.example.net", "85.140.*.*". Düzenli ifade değildir; eşleştirme doğrusal bellekle,
/// en kötü durumda desen × metin uzunluğunda çalışır (ikisi de en çok 253 karakter).
///
/// Desen ya ad ya da adres desenidir, ikisi birden değil: adres biçimli desen ("85.140.*.*", "2001:db8:*") yalnızca
/// karşı ucun adresiyle, ad biçimli desen yalnızca ana makine adıyla karşılaştırılır. Böylece "192.168.*.*" gibi bir
/// desen, saldırganın seçtiği "192.168.1.kotu.example" adına uymaz.
public enum HostPattern {
    /// Adres biçimli desen: `:` içeren (IPv6) ya da yalnızca rakam, nokta ve `*` içeren (IPv4) desen. Onaltılık harfler
    /// tek başına adres saymaz ("ad*.cafe.de" bir addır); alan adlarının son etiketi ise hiçbir zaman salt rakam değildir.
    public static func isAddressShaped(_ pattern: String) -> Bool {
        pattern.contains(":") || pattern.utf8.allSatisfy { (48...57).contains($0) || $0 == 46 || $0 == 42 }
    }

    /// Geçerli desen: en az bir `*` ve jokersiz en az bir tam parça (ad ve IPv4'te noktalar, IPv6'da iki noktalar
    /// arasındaki bölüm); yalnızca ad ya da adres karakterleri. "*e*", "*.*m", "*.c*" gibi her şeye uyabilen desenler
    /// geçersizdir.
    public static func isValid(_ pattern: String) -> Bool {
        guard !pattern.isEmpty, pattern.utf8.count <= 253, pattern.contains("*") else { return false }
        let allowed: (UInt8) -> Bool
        if pattern.contains(":") {
            // IPv6: onaltılık rakamlar ve ":". Noktalı kuyruklu desen ("::ffff:10.*") hiçbir adrese uymaz: IPv4 ile
            // eşlenmiş adresler IPv4 sayılır (IPv4 deseni "10.*" yazılır), öteki IPv6 adresleri onaltılık gruplarla
            // karşılaştırılır.
            allowed = { (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) || $0 == 58 || $0 == 42 }
        } else {
            allowed = { (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95 || $0 == 46 || $0 == 42 }
        }
        guard pattern.utf8.allSatisfy(allowed) else { return false }
        let ipv6 = pattern.contains(":")
        if ipv6 {
            // IPv6 deseni sekiz grubun tam yazımıyla karşılaştırılır; orada boş grup ("::" sıkıştırması, baştaki ya da
            // sondaki ":"), baştaki sıfırla başlayan yarım grup ("01*": gruplar sıfırsız yazılır) ve IPv4 ile eşlenmiş
            // adres öneki ("0:0:0:0:0:ffff:…": eşlenmiş adres IPv4 sayılır, "10.*" yazılır) yoktur. Böyle desenler
            // hiçbir adrese uymaz ya da yazıldığından dar uyar; yenileri kabul edilmez.
            let groups = pattern.split(separator: ":", omittingEmptySubsequences: false)
            guard !groups.contains(where: \.isEmpty) else { return false }
            let leadingZero = groups.contains { group in
                group.contains("*") && group.count > 1 && group.first == "0" && group.dropFirst().first?.isHexDigit == true
            }
            let mapped = trimmedGroups(pattern)
            guard !leadingZero, !mapped.hasPrefix("0:0:0:0:0:ffff:"), !mapped.hasPrefix("0:0:0:0:0:ffff*") else { return false }
        }
        return pattern.split(whereSeparator: { $0 == "." || (ipv6 && $0 == ":") })
            .contains { part in !part.contains("*") && part.contains(where: { $0.isLetter || $0.isNumber }) }
    }

    /// Ad biçimli desen ana makine adına uyuyor mu? Adres biçimli desen hiçbir ada uymaz.
    public static func matchesName(_ pattern: String, _ host: String) -> Bool {
        guard !isAddressShaped(pattern) else { return false }
        let name = host.trimmingCharacters(in: CharacterSet(charactersIn: "."))
        return !name.isEmpty && matches(pattern, name)
    }

    /// Adres biçimli desen adrese uyuyor mu? IPv4 ile eşlenmiş IPv6 (::ffff:a.b.c.d) IPv4 sayılır. IPv4 deseni yalnızca
    /// IPv4'e, IPv6 deseni yalnızca IPv6'ya uyar. IPv6 adresi sıkıştırılmamış sekiz grubuyla ("2001:db8:0:0:0:0:0:5";
    /// gruplar baştaki sıfırlar olmadan, desendeki jokersiz gruplar da öyle) karşılaştırılır: "2001:db8:0:*" deseni
    /// sıkıştırılmış yazılan "2001:db8::5" adresine de uyar. "::" içeren desenler artık yazılamaz; saklanmış eski
    /// desenler sıkıştırılmış metne uymaya devam eder, "X::*" biçimindekiler ayrıca yazarının kastettiği gibi tam metinde
    /// "X:0:*" olarak (X grupları, en az bir sıfır grubu, sonra herhangi gruplar) karşılaştırılır: "2001:db8:abcd::*",
    /// sıkıştırılınca başka biçimde yazılan "2001:db8:abcd:0:1::" adresine de uyar.
    public static func matchesAddress(_ pattern: String, _ address: IPAddress.Value) -> Bool {
        guard isAddressShaped(pattern) else { return false }
        let value = IPAddress.ipv4(fromMapped: address) ?? address
        guard pattern.contains(":") == value.isIPv6 else { return false }
        if value.isIPv6 {
            let full = fullText(value)
            if matches(trimmedGroups(pattern), full) { return true }
            if let prefix = legacyZeroRunPrefix(pattern), full == prefix || full.hasPrefix(prefix + ":") { return true }
        }
        return matches(pattern, IPAddress.canonicalText(value))
    }

    /// Eski "X::*" deseninin tam metindeki karşılığının jokersiz başı: "X:0" (gruplar baştaki sıfırlar olmadan). X
    /// jokersiz, boş grupsuz ve yedi gruptan kısa değilse (sekiz gruba yer yoksa) ya da desen bu biçimde değilse nil.
    static func legacyZeroRunPrefix(_ pattern: String) -> String? {
        guard pattern.hasSuffix("::*") else { return nil }
        let head = String(pattern.dropLast(3))
        let groups = head.split(separator: ":", omittingEmptySubsequences: false)
        guard !head.isEmpty, groups.count <= 7, !groups.contains(where: { $0.isEmpty || $0.contains("*") }) else { return nil }
        return trimmedGroups(head) + ":0"
    }

    /// IPv6 adresinin sıkıştırılmamış sekiz grubu, baştaki sıfırlar olmadan ("2001:db8:0:0:0:0:0:5").
    static func fullText(_ value: IPAddress.Value) -> String {
        stride(from: 0, to: value.bytes.count, by: 2).map { index in
            String(UInt16(value.bytes[index]) << 8 | UInt16(value.bytes[index + 1]), radix: 16)
        }.joined(separator: ":")
    }

    /// IPv6 desenindeki jokersiz onaltılık grupların baştaki sıfırları atılır ("2001:0db8:*" → "2001:db8:*").
    static func trimmedGroups(_ pattern: String) -> String {
        pattern.lowercased().split(separator: ":", omittingEmptySubsequences: false).map { group -> String in
            guard group.count > 1, group.allSatisfy(\.isHexDigit) else { return String(group) }
            let trimmed = group.drop { $0 == "0" }
            return trimmed.isEmpty ? "0" : String(trimmed)
        }.joined(separator: ":")
    }

    /// Adres biçimli desenin baştaki jokersiz bölümünün bit sayısı (öncelikte CIDR ön ekine denk darlık ölçüsü):
    /// "85.140.*.*" → 16, "2001:db8:*" → 32. Eski IPv6 desenindeki "::" en az bir sıfır grubudur ve uyulan adreslerde
    /// o grup da sabittir: "2001:db8:abcd::*" → 64 ("2001:db8:abcd:0:*" gibi).
    public static func addressPrefixBits(_ pattern: String) -> Int {
        let ipv6 = pattern.contains(":")
        var bits = 0
        for part in pattern.split(separator: ipv6 ? ":" : ".", omittingEmptySubsequences: false) {
            if ipv6, part.isEmpty {
                bits += 16
                break
            }
            guard !part.isEmpty, !part.contains("*") else { break }
            bits += ipv6 ? 16 : 8
        }
        return min(bits, ipv6 ? 128 : 32)
    }

    /// `text` desene bütünüyle uyuyor mu? Büyük-küçük harf ayrımı yapılmaz.
    public static func matches(_ pattern: String, _ text: String) -> Bool {
        let p = Array(pattern.lowercased().utf8), t = Array(text.lowercased().utf8)
        let star = UInt8(ascii: "*")
        var pi = 0, ti = 0
        // Son görülen `*` ve onun o ana dek yuttuğu metnin sonu: uyuşmazlıkta `*` bir karakter daha yutar.
        var starIndex: Int?, resume = 0
        while ti < t.count {
            if pi < p.count, p[pi] == star {
                starIndex = pi
                resume = ti
                pi += 1
            } else if pi < p.count, p[pi] == t[ti] {
                pi += 1
                ti += 1
            } else if let starIndex {
                pi = starIndex + 1
                resume += 1
                ti = resume
            } else {
                return false
            }
        }
        while pi < p.count, p[pi] == star { pi += 1 }
        return pi == p.count
    }

    /// Desene kesinlikle uyan örnek bir ad (her `*` yerine "x"): ada bağlı kural denetimleri için.
    public static func sample(_ pattern: String) -> String {
        pattern.lowercased().replacingOccurrences(of: "*", with: "x")
    }

    /// Joker içermeyen parça sayısı (öncelikte darlık ölçüsü: çok olan daha dar). Adlarda ve IPv4'te parçalar noktayla,
    /// IPv6'da iki noktayla (ve noktayla) ayrılır.
    public static func literalLabelCount(_ pattern: String) -> Int {
        let ipv6 = pattern.contains(":")
        return pattern.split(whereSeparator: { $0 == "." || (ipv6 && $0 == ":") }).filter { !$0.contains("*") }.count
    }
}
