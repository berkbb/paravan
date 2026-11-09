// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// TLS ClientHello'dan sunucu adını (SNI, RFC 6066) okur. Uzantı, adı bilinmeyen giden TCP akışının ilk baytlarına
/// bakar; sistem bir ad bildirmediğinde kural bu adla değerlendirilir. Ayrıştırıcı yalnızca okur, her alanın
/// uzunluğunu sınırlar ve eksik ya da bozuk veride nil döndürür.
public enum TLSClientHello {
    /// Ad okumak için bakılacak giden bayt sayısı (çoğu ClientHello tek kayıtta 512–2048 bayttır).
    public static let peekBytes = 2048
    /// İstemcinin önce konuştuğu (TLS) bağlantı noktaları: yalnızca bunlarda ilk baytlar beklenir.
    public static let ports: Set<UInt16> = [443, 853, 993, 995, 465, 8443]

    public static func serverName(in data: Data) -> String? {
        var reader = Reader(bytes: [UInt8](data.prefix(16 * 1024 + 5)))
        // Kayıt üstbilgisi: tür 22 (el sıkışma), sürüm 3.x, uzunluk.
        guard reader.u8() == 22, reader.u8() == 3, reader.skip(1), let recordLength = reader.u16(), recordLength > 0 else { return nil }
        // El sıkışma: tür 1 (ClientHello), 24 bit uzunluk, istemci sürümü, 32 bayt rastgele.
        guard reader.u8() == 1, reader.skip(3), reader.skip(2), reader.skip(32) else { return nil }
        guard let sessionLength = reader.u8(), reader.skip(Int(sessionLength)),
              let suitesLength = reader.u16(), reader.skip(Int(suitesLength)),
              let compressionLength = reader.u8(), reader.skip(Int(compressionLength)),
              let extensionsLength = reader.u16() else { return nil }
        let end = reader.offset + Int(extensionsLength)
        while reader.offset + 4 <= end {
            guard let type = reader.u16(), let length = reader.u16() else { return nil }
            guard type == 0 else {
                guard reader.skip(Int(length)) else { return nil }
                continue
            }
            // server_name: liste uzunluğu, sonra (tür 0 = host_name, uzunluk, ad) öğeleri.
            guard let listLength = reader.u16() else { return nil }
            let listEnd = reader.offset + Int(listLength)
            while reader.offset + 3 <= listEnd {
                guard let nameType = reader.u8(), let nameLength = reader.u16(), let bytes = reader.take(Int(nameLength)) else { return nil }
                if nameType == 0 { return hostName(bytes) }
            }
            return nil
        }
        return nil
    }

    /// Yalnızca geçerli DNS adları kabul edilir (harf, rakam, tire, nokta; IP adresi değil).
    static func hostName(_ bytes: [UInt8]) -> String? {
        guard !bytes.isEmpty, bytes.count <= 253,
              let text = String(bytes: bytes, encoding: .ascii)?.lowercased() else { return nil }
        let name = text.hasSuffix(".") ? String(text.dropLast()) : text
        let allowed = Set("abcdefghijklmnopqrstuvwxyz0123456789-._")
        guard !name.isEmpty, name.allSatisfy(allowed.contains), name.contains("."),
              !name.split(separator: ".", omittingEmptySubsequences: false).contains(where: { $0.isEmpty || $0.count > 63 }),
              IPAddress.parse(name) == nil else { return nil }
        return name
    }

    private struct Reader {
        let bytes: [UInt8]
        var offset = 0

        mutating func u8() -> UInt8? {
            guard offset < bytes.count else { return nil }
            defer { offset += 1 }
            return bytes[offset]
        }

        mutating func u16() -> UInt16? {
            guard let high = u8(), let low = u8() else { return nil }
            return UInt16(high) << 8 | UInt16(low)
        }

        mutating func skip(_ count: Int) -> Bool {
            guard count >= 0, offset + count <= bytes.count else { return false }
            offset += count
            return true
        }

        mutating func take(_ count: Int) -> [UInt8]? {
            guard count >= 0, offset + count <= bytes.count else { return nil }
            defer { offset += count }
            return Array(bytes[offset ..< offset + count])
        }
    }
}
