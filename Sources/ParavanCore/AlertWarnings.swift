// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Uyarıda gösterilen ipuçları: imza sorunlarına ek olarak, yeri değiştirilerek çalıştırılan uygulama (App
/// Translocation), benzer görünen uluslararası alan adı ve başkası adına bağlanan genel amaçlı ağ araçları.
public enum AlertWarning: Equatable, Sendable {
    /// macOS uygulamayı rastgele bir yoldan çalıştırıyor: yola bağlı kalıcı kurallar tutmayabilir.
    case translocated
    /// Alan adı uluslararası karakterler içeriyor; iki biçimi de gösterilir.
    case internationalizedDomain(unicode: String, ascii: String)
    /// Karşı uç internette görülmemesi gereken özel bir adres (belgelendirme, deneme, ayrılmış …).
    case unusualAddress(address: String, kind: AddressKind, range: String)
    /// Süreç macOS'un genel amaçlı bir ağ aracı (curl, ssh, kabuk, yorumlayıcı …): onu çalıştıran adına bağlanır.
    case networkTool(name: String)

    public static func warnings(processPath: String, host: String?, address: String = "", process: ProcessIdentity? = nil) -> [AlertWarning] {
        var list: [AlertWarning] = []
        if let process, NetworkTools.contains(process) { list.append(.networkTool(name: URL(fileURLWithPath: process.path).lastPathComponent)) }
        if let special = AddressKind.classify(address), special.kind.isUnusual { list.append(.unusualAddress(address: address, kind: special.kind, range: special.range)) }
        if isTranslocated(processPath) { list.append(.translocated) }
        if let host, let forms = IDN.forms(of: host) { list.append(.internationalizedDomain(unicode: forms.unicode, ascii: forms.ascii)) }
        return list
    }

    public static func isTranslocated(_ path: String) -> Bool {
        path.contains("/AppTranslocation/")
    }
}

/// Uluslararası alan adları: Punycode (RFC 3492) ile ASCII ve Unicode biçimleri arasında dönüşüm.
public enum IDN {
    /// Ad uluslararasıysa (bir etiketi `xn--` ile başlıyor ya da ASCII dışı karakter içeriyor) iki biçimi; değilse nil.
    public static func forms(of host: String) -> (unicode: String, ascii: String)? {
        let labels = host.lowercased().split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard labels.contains(where: { $0.hasPrefix("xn--") || !$0.allSatisfy(\.isASCII) }) else { return nil }
        var unicode: [String] = [], ascii: [String] = []
        for label in labels {
            if label.hasPrefix("xn--") {
                guard let decoded = Punycode.decode(String(label.dropFirst(4))) else { return nil }
                unicode.append(decoded)
                ascii.append(label)
            } else if label.allSatisfy(\.isASCII) {
                unicode.append(label)
                ascii.append(label)
            } else {
                guard let encoded = Punycode.encode(label) else { return nil }
                unicode.append(label)
                ascii.append("xn--" + encoded)
            }
        }
        return (unicode.joined(separator: "."), ascii.joined(separator: "."))
    }
}

/// RFC 3492 Punycode (önek `xn--` olmadan).
public enum Punycode {
    static let base = 36, tMin = 1, tMax = 26, skew = 38, damp = 700, initialBias = 72, initialN = 128

    static func adapt(_ delta: Int, _ count: Int, _ first: Bool) -> Int {
        var delta = first ? delta / damp : delta / 2
        delta += delta / count
        var k = 0
        while delta > ((base - tMin) * tMax) / 2 {
            delta /= base - tMin
            k += base
        }
        return k + (base - tMin + 1) * delta / (delta + skew)
    }

    static func digit(_ c: Character) -> Int? {
        guard let a = c.asciiValue else { return nil }
        switch a {
        case 48...57: return Int(a) - 22 // 0-9 → 26-35
        case 65...90: return Int(a) - 65
        case 97...122: return Int(a) - 97
        default: return nil
        }
    }

    static func character(_ d: Int) -> Character {
        Character(UnicodeScalar(UInt8(d < 26 ? d + 97 : d + 22)))
    }

    public static func decode(_ input: String) -> String? {
        var output: [UnicodeScalar] = []
        var rest = Substring(input)
        if let dash = input.lastIndex(of: "-") {
            guard input[..<dash].allSatisfy(\.isASCII) else { return nil }
            output = input[..<dash].unicodeScalars.map { $0 }
            rest = input[input.index(after: dash)...]
        }
        var n = initialN, i = 0, bias = initialBias
        var characters = Array(rest)
        while !characters.isEmpty {
            let oldI = i
            var w = 1, k = base
            while true {
                guard !characters.isEmpty, let d = digit(characters.removeFirst()) else { return nil }
                let (product, overflow) = d.multipliedReportingOverflow(by: w)
                guard !overflow, i <= Int.max - product else { return nil }
                i += product
                let t = k <= bias ? tMin : (k >= bias + tMax ? tMax : k - bias)
                if d < t { break }
                guard w <= Int.max / (base - t) else { return nil }
                w *= base - t
                k += base
            }
            bias = adapt(i - oldI, output.count + 1, oldI == 0)
            // Toplama taşabilir (özel hazırlanmış etiket `i`yi Int.max'a kadar çıkarır): önce denetlenir.
            let (next, overflow) = n.addingReportingOverflow(i / (output.count + 1))
            guard !overflow, next <= 0x10FFFF else { return nil }
            n = next
            i %= output.count + 1
            guard let scalar = UnicodeScalar(n), output.count < 256 else { return nil }
            output.insert(scalar, at: i)
            i += 1
        }
        var text = ""
        text.unicodeScalars.append(contentsOf: output)
        return text
    }

    public static func encode(_ input: String) -> String? {
        let scalars = input.unicodeScalars.map { Int($0.value) }
        var output = String(input.unicodeScalars.filter(\.isASCII).map(Character.init))
        let basicCount = output.count
        var handled = basicCount
        if basicCount > 0 { output.append("-") }
        var n = initialN, delta = 0, bias = initialBias
        while handled < scalars.count {
            guard let m = scalars.filter({ $0 >= n }).min() else { return nil }
            delta += (m - n) * (handled + 1)
            n = m
            for c in scalars {
                if c < n { delta += 1 }
                if c == n {
                    var q = delta, k = base
                    while true {
                        let t = k <= bias ? tMin : (k >= bias + tMax ? tMax : k - bias)
                        if q < t { break }
                        output.append(character(t + (q - t) % (base - t)))
                        q = (q - t) / (base - t)
                        k += base
                    }
                    output.append(character(q))
                    bias = adapt(delta, handled + 1, handled == basicCount)
                    delta = 0
                    handled += 1
                }
            }
            delta += 1
            n += 1
        }
        return output
    }
}
