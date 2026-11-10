// SPDX-License-Identifier: GPL-3.0-only
import Darwin
import Foundation

/// Ağ arayüzlerinin toplam bayt ve paket sayaçları (`getifaddrs`, çekirdekten doğrudan; alt süreç yok). Canlı hız ve
/// grafik için saniyede bir okunur; süreç başına dağılım ayrıca `nettop`tan gelir. Geri döngü (lo0) sayılmaz.
public struct InterfaceCounters: Equatable, Sendable {
    public var bytesIn: UInt64
    public var bytesOut: UInt64
    public var packetsIn: UInt64
    public var packetsOut: UInt64

    public init(bytesIn: UInt64 = 0, bytesOut: UInt64 = 0, packetsIn: UInt64 = 0, packetsOut: UInt64 = 0) {
        self.bytesIn = bytesIn
        self.bytesOut = bytesOut
        self.packetsIn = packetsIn
        self.packetsOut = packetsOut
    }

    /// Bütün arayüzlerin (lo0 ve `excluding` dışında) toplamı; okunamazsa nil.
    public static func read(excluding: Set<String> = ["lo0"]) -> InterfaceCounters? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return nil }
        defer { freeifaddrs(list) }
        var total = InterfaceCounters()
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let entry = cursor {
            defer { cursor = entry.pointee.ifa_next }
            // Sayaçlar yalnızca AF_LINK girdilerinde (arayüz başına bir kez) bulunur.
            guard let address = entry.pointee.ifa_addr, address.pointee.sa_family == UInt8(AF_LINK),
                  let raw = entry.pointee.ifa_data else { continue }
            let name = String(cString: entry.pointee.ifa_name)
            guard !excluding.contains(name) else { continue }
            let data = raw.assumingMemoryBound(to: if_data.self).pointee
            total.bytesIn += UInt64(data.ifi_ibytes)
            total.bytesOut += UInt64(data.ifi_obytes)
            total.packetsIn += UInt64(data.ifi_ipackets)
            total.packetsOut += UInt64(data.ifi_opackets)
        }
        return total
    }

    /// Sayaç farkı; 32 bitlik arayüz sayaçları taşınca (4 GB) baştan başlar, fark buna göre düzeltilir.
    public static func delta(from previous: InterfaceCounters, to current: InterfaceCounters) -> InterfaceCounters {
        func step(_ old: UInt64, _ new: UInt64) -> UInt64 {
            new >= old ? new - old : (new &+ (UInt64(UInt32.max) + 1) &- old) & UInt64(UInt32.max)
        }
        return InterfaceCounters(
            bytesIn: step(previous.bytesIn, current.bytesIn), bytesOut: step(previous.bytesOut, current.bytesOut),
            packetsIn: step(previous.packetsIn, current.packetsIn), packetsOut: step(previous.packetsOut, current.packetsOut)
        )
    }

    /// Farkı trafik örneğine çevirir.
    public func sample(at date: Date = Date()) -> TrafficSample {
        TrafficSample(date: date, bytesIn: Int64(min(bytesIn, UInt64(Int64.max))), bytesOut: Int64(min(bytesOut, UInt64(Int64.max))), packetsIn: Int64(min(packetsIn, UInt64(Int64.max))), packetsOut: Int64(min(packetsOut, UInt64(Int64.max))))
    }
}
