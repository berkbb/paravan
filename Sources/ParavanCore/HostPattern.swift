// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Joker karakterli karşı uç deseni: `*` herhangi bir karakter dizisine (boş dahil, noktalar dahil) uyar.
/// Ör. "api-*.example.com", "*.cdn-*.example.net", "85.140.*.*". Düzenli ifade değildir; eşleştirme doğrusal bellekle,
/// en kötü durumda desen × metin uzunluğunda çalışır (ikisi de en çok 253 karakter).
public enum HostPattern {
    /// Geçerli desen: en az bir `*`, en az bir harf ya da rakam; yalnızca ad ve adres karakterleri.
    public static func isValid(_ pattern: String) -> Bool {
        guard !pattern.isEmpty, pattern.utf8.count <= 253, pattern.contains("*") else { return false }
        guard pattern.contains(where: { $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return false }
        return pattern.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "-_.:*".contains($0)) }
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

    /// Joker içermeyen etiket sayısı (öncelikte darlık ölçüsü: çok olan daha dar).
    public static func literalLabelCount(_ pattern: String) -> Int {
        pattern.split(separator: ".").filter { !$0.contains("*") }.count
    }
}
