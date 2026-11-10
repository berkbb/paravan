// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Haritada uzaklaştırınca yakın noktaları toplar: görünen boylam genişliğine göre bir ızgara hücresi seçilir ve aynı
/// hücredeki noktalar tek kümede birleşir. Yakınlaşınca (`minimumSpan` altında) her nokta tek başına kalır.
public enum MapClustering {
    public struct Point: Equatable, Sendable {
        public var id: String
        public var latitude: Double
        public var longitude: Double

        public init(id: String, latitude: Double, longitude: Double) {
            self.id = id
            self.latitude = latitude
            self.longitude = longitude
        }
    }

    public struct Cluster: Equatable, Sendable {
        public var ids: [String]
        public var latitude: Double
        public var longitude: Double
        /// Üyelerin kapladığı alan (yakınlaştırma için): güney-batı ve kuzey-doğu köşeleri.
        public var minLatitude: Double, maxLatitude: Double, minLongitude: Double, maxLongitude: Double
    }

    public static let cellsAcross = 14.0
    public static let minimumSpan = 12.0

    /// Görünen boylam genişliği `span` dereceyken kümeler; sıralama ilk görülen noktaya göredir (kararlı).
    public static func clusters(_ points: [Point], span: Double) -> [Cluster] {
        guard span >= minimumSpan else { return points.map(single) }
        let cell = max(0.5, span / cellsAcross)
        var order: [String] = []
        var groups: [String: [Point]] = [:]
        for point in points {
            let key = "\(Int((point.latitude / cell).rounded(.down)))|\(Int((point.longitude / cell).rounded(.down)))"
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(point)
        }
        return order.compactMap { key in
            guard let members = groups[key] else { return nil }
            let latitudes = members.map(\.latitude), longitudes = members.map(\.longitude)
            return Cluster(
                ids: members.map(\.id), latitude: latitudes.reduce(0, +) / Double(members.count), longitude: longitudes.reduce(0, +) / Double(members.count),
                minLatitude: latitudes.min() ?? 0, maxLatitude: latitudes.max() ?? 0, minLongitude: longitudes.min() ?? 0, maxLongitude: longitudes.max() ?? 0
            )
        }
    }

    static func single(_ point: Point) -> Cluster {
        Cluster(ids: [point.id], latitude: point.latitude, longitude: point.longitude, minLatitude: point.latitude, maxLatitude: point.latitude,
                minLongitude: point.longitude, maxLongitude: point.longitude)
    }
}
