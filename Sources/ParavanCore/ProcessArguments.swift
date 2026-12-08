// SPDX-License-Identifier: GPL-3.0-only
import Darwin
import Foundation

/// Çalışan bir sürecin komut satırı argümanları (`KERN_PROCARGS2`). Yorumlayıcılarda (python3, node, java …) hangi
/// betiğin bağlandığını gösterir. Yalnızca ekranda gösterilir: argümanlar parola ya da belirteç taşıyabileceğinden
/// günlüğe, geçmişe ya da dışa aktarımlara yazılmaz. Başka kullanıcının süreçleri için sistem nil döndürür.
public enum ProcessArguments {
    /// Gösterilecek en çok argüman ve tek argümanın en çok uzunluğu.
    public static let maxCount = 64
    public static let maxLength = 512

    /// Sürecin argümanları (ilk öğe programın kendisi); okunamazsa nil.
    public static func read(pid: pid_t) -> [String]? {
        guard pid > 0 else { return nil }
        var mib = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0 else { return nil }
        return parse(Array(buffer.prefix(size)))
    }

    /// `KERN_PROCARGS2` arabelleği: 4 bayt argc, yürütülebilir dosyanın yolu, NUL dolgusu, sonra argc adet NUL ile biten
    /// argüman (ardından ortam değişkenleri gelir; okunmaz). Yol, sonlandırıcı NUL'uyla birlikte 8 baytın katına
    /// tamamlanır ve ilk argüman tam orada başlar. Dolgu "ilk NUL olmayan bayta kadar" atlanmaz: boş bir ilk argüman da
    /// tek bir NUL'dur; öyle atlanırsa liste kayar ve sona bir ortam değişkeni girer.
    public static func parse(_ buffer: [UInt8]) -> [String]? {
        guard buffer.count > 4 else { return nil }
        let argc = buffer.prefix(4).enumerated().reduce(Int32(0)) { $0 | Int32($1.element) << (8 * Int32($1.offset)) }
        guard argc > 0 else { return nil }
        var index = 4
        while index < buffer.count, buffer[index] != 0 { index += 1 } // yürütülebilir dosyanın yolu
        index = 4 + (index - 4 + 1 + 7) / 8 * 8 // yol + NUL, 8 baytın katına tamamlanmış
        var arguments: [String] = []
        while index < buffer.count, arguments.count < Int(argc), arguments.count < maxCount {
            var end = index
            while end < buffer.count, buffer[end] != 0 { end += 1 }
            arguments.append(String(decoding: buffer[index..<min(end, index + maxLength)], as: UTF8.self))
            index = end + 1
        }
        return arguments.isEmpty ? nil : arguments
    }

    /// Programın kendisi (ilk öğe) dışındaki argümanlar, tek satır; yoksa nil.
    public static func displayText(_ arguments: [String]) -> String? {
        let rest = arguments.dropFirst()
        return rest.isEmpty ? nil : rest.joined(separator: " ")
    }
}
