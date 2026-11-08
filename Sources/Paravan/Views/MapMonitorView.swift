// SPDX-License-Identifier: GPL-3.0-only
import MapKit
import ParavanCore
import SwiftUI

/// Harita görünümü: konumumdan bağlantıların gittiği ülkelere kavisli hatlar; her ülke düğümünün boyutu trafiğine göre.
/// Veri ülke düzeyindedir (RIR kayıtları); şehir gösterilmez.
struct MapMonitorView: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings
    @State private var position: MapCameraPosition = .automatic
    @State private var selectedCountry: String?

    /// Ülke düğümü: kod, toplam baytlar, bağlantı sayısı, reddedilen sayısı.
    struct Node: Identifiable {
        let code: String
        let coordinate: CLLocationCoordinate2D
        var bytes: Int64
        var connections: Int
        var denied: Int
        var active: Bool
        var id: String { code }
    }

    var body: some View {
        let nodes = nodes()
        let home = CLLocationCoordinate2D(latitude: model.homeCoordinate.latitude, longitude: model.homeCoordinate.longitude)
        let peak = max(1, nodes.map(\.bytes).max() ?? 1)
        ZStack(alignment: .bottomLeading) {
            Map(position: $position, selection: $selectedCountry) {
                ForEach(nodes) { node in
                    MapPolyline(coordinates: Self.arc(from: home, to: node.coordinate))
                        .stroke(node.active ? TrafficGraphView.outboundColor.opacity(0.9) : Color.white.opacity(0.45), style: StrokeStyle(lineWidth: node.active ? 3 : 1.5, lineCap: .round))
                    Annotation(model.countryName(node.code), coordinate: node.coordinate) {
                        ZStack {
                            Circle()
                                .fill(node.denied > 0 ? Color.red.opacity(0.85) : Color.white.opacity(0.9))
                                .frame(width: size(for: node.bytes, peak: peak), height: size(for: node.bytes, peak: peak))
                                .shadow(radius: 3)
                            Text(Countries.flag(node.code)).font(.system(size: 11))
                        }
                        .accessibilityLabel(model.countryName(node.code))
                    }
                    .tag(node.code)
                }
                Annotation(settings.t(.mapMyLocation), coordinate: home) {
                    Image(systemName: "laptopcomputer")
                        .font(.system(size: 14, weight: .semibold))
                        .padding(7)
                        .background(Color.white.opacity(0.95), in: Circle())
                        .foregroundStyle(.black)
                        .shadow(radius: 3)
                        .accessibilityLabel(settings.t(.mapMyLocation))
                }
            }
            .mapStyle(.hybrid(elevation: .flat, pointsOfInterest: .excludingAll, showsTraffic: false))
            .mapControls {
                MapZoomStepper()
                MapCompass()
            }
            legend(nodes: nodes)
        }
        .overlay {
            if model.geoDatabase?.isEmpty ?? true {
                ContentUnavailableView {
                    Label(settings.t(.mapNoDataTitle), systemImage: "globe.badge.chevron.backward")
                } description: {
                    Text(settings.t(model.geoLoading ? .mapLoading : .mapNoDataMessage))
                } actions: {
                    if !model.geoLoading {
                        Button(settings.t(.settingsGeoCheck)) { Task { await model.updateGeoDatabase() } }
                            .disabled(model.geoUpdating)
                    }
                }
                .background(.regularMaterial)
            }
        }
        .accessibilityIdentifier("paravan.monitor.map")
    }

    private func nodes() -> [Node] {
        var table: [String: Node] = [:]
        for record in model.visibleConnections {
            guard let code = model.countryCode(for: record.remoteAddress), let center = Countries.coordinate(for: code) else { continue }
            var node = table[code] ?? Node(code: code, coordinate: CLLocationCoordinate2D(latitude: center.latitude, longitude: center.longitude), bytes: 0, connections: 0, denied: 0, active: false)
            node.bytes += record.totalBytes
            node.connections += 1
            if record.outcome == .denied { node.denied += 1 }
            if record.isOpen { node.active = true }
            table[code] = node
        }
        return table.values.sorted { $0.bytes > $1.bytes }
    }

    private func size(for bytes: Int64, peak: Int64) -> CGFloat {
        18 + 18 * CGFloat(Double(bytes) / Double(peak)).squareRoot()
    }

    /// Büyük daire yaklaşımı: iki nokta arasında orta noktası kutuplara doğru kaydırılmış ikinci dereceden kavis.
    static func arc(from start: CLLocationCoordinate2D, to end: CLLocationCoordinate2D, segments: Int = 24) -> [CLLocationCoordinate2D] {
        var points: [CLLocationCoordinate2D] = []
        var deltaLon = end.longitude - start.longitude
        if deltaLon > 180 { deltaLon -= 360 } else if deltaLon < -180 { deltaLon += 360 }
        let distance = (pow(end.latitude - start.latitude, 2) + pow(deltaLon, 2)).squareRoot()
        let bulge = min(25, distance * 0.18)
        let midLat = (start.latitude + end.latitude) / 2 + (start.latitude + end.latitude >= 0 ? bulge : -bulge)
        let midLon = start.longitude + deltaLon / 2
        for index in 0...segments {
            let t = Double(index) / Double(segments)
            let lat = pow(1 - t, 2) * start.latitude + 2 * (1 - t) * t * midLat + pow(t, 2) * end.latitude
            var lon = pow(1 - t, 2) * start.longitude + 2 * (1 - t) * t * midLon + pow(t, 2) * (start.longitude + deltaLon)
            if lon > 180 { lon -= 360 } else if lon < -180 { lon += 360 }
            points.append(CLLocationCoordinate2D(latitude: max(-85, min(85, lat)), longitude: lon))
        }
        return points
    }

    private func legend(nodes: [Node]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(settings.t(.mapLegendTitle, nodes.count)).font(.caption.weight(.semibold))
            if let selected = selectedCountry, let node = nodes.first(where: { $0.code == selected }) {
                Text("\(Countries.flag(node.code)) \(model.countryName(node.code))").font(.caption)
                Text(settings.t(.mapNodeDetail, node.connections, settings.bytes(node.bytes), node.denied)).font(.caption2).foregroundStyle(.secondary)
            } else {
                Text(settings.t(.mapLegendHint)).font(.caption2).foregroundStyle(.secondary)
            }
            if let date = model.geoDatabase?.downloadedAt {
                Text(settings.t(.mapDataDate, settings.date(date))).font(.caption2).foregroundStyle(.tertiary)
            }
        }
        .padding(10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
        .padding(12)
    }
}

/// Büyük trafik grafiği: seçili zaman aralığının tamamı, saniye yerine aralığa uygun kovalarla.
struct ChartMonitorView: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings

    var body: some View {
        let window = settings.monitorTimeRange.seconds ?? 3600
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                RatePill(rate: model.currentRates.outbound, outbound: true).frame(maxWidth: 220)
                RatePill(rate: model.currentRates.inbound, outbound: false).frame(maxWidth: 220)
                Spacer()
                Text(settings.t(settings.monitorTimeRange.titleKey)).font(.callout).foregroundStyle(.secondary)
            }
            TrafficGraphView(history: model.traffic, window: min(window, Double(model.traffic.capacity)), buckets: 90, colored: settings.monitorColoredGraph)
                .frame(maxHeight: .infinity)
            Text(settings.t(.chartHistoryNote, Int(Double(model.traffic.capacity) / 60)))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(16)
    }
}
