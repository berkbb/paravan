// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import Darwin
import MapKit
import SwiftUI
import Testing
@testable import Paravan
@testable import ParavanCore

/// Harita çizim maliyeti tanısı: `PARAVAN_MAP_BENCH=1` verilince ekranda küçük bir pencerede birkaç harita çeşidi
/// gösterilir ve her birinin işlemci süresi yazdırılır (MapKit'in çizim döngüsünü neyin canlı tuttuğunu bulmak için).
/// Değişken yoksa test hiçbir şey yapmaz.
@MainActor
@Suite struct MapRenderCostTests {
    static func cpuSeconds() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        return Double(usage.ru_utime.tv_sec) + Double(usage.ru_utime.tv_usec) / 1e6 + Double(usage.ru_stime.tv_sec) + Double(usage.ru_stime.tv_usec) / 1e6
    }

    static func measure<V: View>(_ name: String, _ view: V, seconds: Double = 4, size: NSSize = NSSize(width: 480, height: 320)) -> Double {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: 40, y: 40, width: size.width, height: size.height), styleMask: [.titled], backing: .buffered, defer: false)
        window.title = "Paravan map bench: " + name
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: view)
        window.orderFrontRegardless()
        // Yerleşme ve karo yüklemesi için ısınma, sonra ölçüm.
        RunLoop.current.run(until: Date().addingTimeInterval(3))
        let start = cpuSeconds()
        RunLoop.current.run(until: Date().addingTimeInterval(seconds))
        let cost = cpuSeconds() - start
        window.orderOut(nil)
        window.contentView = nil
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        print(String(format: "MAPBENCH %-32@ %.2f s CPU in %.0f s (%.0f%%)", name, cost, seconds, cost / seconds * 100))
        return cost
    }

    static let home = CLLocationCoordinate2D(latitude: 39.9, longitude: 32.8)
    static let targets: [CLLocationCoordinate2D] = (0..<30).map { (index: Int) -> CLLocationCoordinate2D in
        let latitude: Double = Double(-40 + index * 3)
        let longitude: Double = Double(-150 + index * 10)
        return CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
    static let hybrid = MapStyle.hybrid(elevation: .flat, pointsOfInterest: .excludingAll, showsTraffic: false)
    static let standard = MapStyle.standard(elevation: .flat, pointsOfInterest: .excludingAll, showsTraffic: false)

    @MapContentBuilder
    static func lines() -> some MapContent {
        ForEach(Array(targets.enumerated()), id: \.offset) { _, target in
            MapPolyline(coordinates: MapMonitorView.arc(from: home, to: target)).stroke(Color.purple, lineWidth: 2)
        }
    }

    @MapContentBuilder
    static func annotations(shadow: Bool) -> some MapContent {
        ForEach(Array(targets.enumerated()), id: \.offset) { _, target in
            Annotation("x", coordinate: target) {
                Circle().fill(Color.white).frame(width: 24, height: 24).shadow(radius: shadow ? 3 : 0)
            }
        }
    }

    static func emptyMap(_ style: MapStyle) -> some View { Map().mapStyle(style) }
    static func linesMap() -> some View { Map { lines() }.mapStyle(hybrid) }
    static func annotationsMap(shadow: Bool) -> some View { Map { annotations(shadow: shadow) }.mapStyle(hybrid) }
    static func bothMap() -> some View {
        Map {
            lines()
            annotations(shadow: true)
        }
        .mapStyle(hybrid)
        .mapControls {
            MapZoomStepper()
            MapCompass()
        }
    }

    struct SpinnerOverlay: View {
        var body: some View { Map().mapStyle(MapRenderCostTests.hybrid).overlay(alignment: .bottomLeading) { ProgressView().controlSize(.mini).padding() } }
    }

    struct AnimatedZStack: View {
        @State private var selected: String?
        var body: some View { ZStack { Map { MapRenderCostTests.annotations(shadow: true) }.mapStyle(MapRenderCostTests.hybrid) }.animation(.spring(duration: 0.3), value: selected) }
    }

    struct RebuiltEverySecond: View {
        var body: some View {
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                Map(position: .constant(.automatic)) {
                    MapRenderCostTests.lines()
                    MapRenderCostTests.annotations(shadow: true)
                }
                .mapStyle(MapRenderCostTests.hybrid)
            }
        }
    }

    struct ReaderAndGestures: View {
        @State private var position: MapCameraPosition = .automatic
        @State private var span: Double = 360
        var body: some View {
            MapReader { proxy in
                Map(position: $position) { MapRenderCostTests.annotations(shadow: true) }
                    .mapStyle(MapRenderCostTests.hybrid)
                    .onMapCameraChange(frequency: .onEnd) { context in span = context.region.span.longitudeDelta }
                    .onTapGesture(coordinateSpace: .local) { point in _ = proxy.convert(point, from: .local) }
            }
        }
    }

    struct MaterialOverlay: View {
        var body: some View {
            ZStack(alignment: .bottomLeading) {
                Map { MapRenderCostTests.annotations(shadow: true) }.mapStyle(MapRenderCostTests.hybrid)
                VStack(alignment: .leading) {
                    Text("Legend").font(.caption.weight(.semibold))
                    ProgressView().controlSize(.mini)
                }
                .padding(10)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
                .padding(12)
            }
        }
    }

    struct GlassOverMap: View {
        var body: some View {
            ZStack(alignment: .topTrailing) {
                Map { MapRenderCostTests.annotations(shadow: true) }.mapStyle(MapRenderCostTests.hybrid)
                Button("Glass") {}.buttonStyle(.glass).padding(12)
            }
        }
    }

    /// Gerçek izleyici haritası: sahte ülke veritabanı ve üç ülkeye dağılmış örnek bağlantılarla.
    @Test func realMapView() throws {
        guard ProcessInfo.processInfo.environment["PARAVAN_MAP_BENCH"] != nil else { return }
        let defaults = try TestDefaults("ParavanMapBench")
        defer { defaults.remove() }
        let settings = AppSettings(defaults: defaults.defaults, bundle: .main)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ParavanMapBench-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let model = AppModel(settings: settings, store: RuleStore(fileURL: folder.appendingPathComponent("r.paravanrules")), extensionManager: FakeExtensionManager(), loginItem: FakeLoginItem())
        model.extensionStatus = .unavailable(reason: .unsignedBuild)
        model.monitorMode = .sampling
        // 203.0.113.0/24 → TR, 198.51.100.0/24 → DE, 192.0.2.0/24 → US (belgeleme adresleri).
        model.geoDatabase = GeoIPDatabase(ipv4: [
            GeoIPDatabase.IPv4Range(start: 0xCB00_7100, count: 256, country: "TR"),
            GeoIPDatabase.IPv4Range(start: 0xC633_6400, count: 256, country: "DE"),
            GeoIPDatabase.IPv4Range(start: 0xC000_0200, count: 256, country: "US"),
        ], ipv6: [])
        let prefixes = ["203.0.113.", "198.51.100.", "192.0.2."]
        for index in 0..<30 {
            let process = ProcessIdentity(path: "/Applications/App\(index % 5).app/Contents/MacOS/App", bundleIdentifier: "test.app\(index % 5)", signingIdentifier: "test.app\(index % 5)", teamIdentifier: "TEAM", displayName: "App \(index % 5)")
            var record = ConnectionRecord(
                flow: FlowDescriptor(process: process, pid: Int32(100 + index), direction: .outgoing, ipProtocol: .tcp, remoteHost: "h\(index).example.com", remoteAddress: prefixes[index % 3] + String(10 + index), remotePort: 443),
                outcome: index % 7 == 0 ? .denied : .allowed
            )
            record.bytesIn = Int64(10_000 * (index + 1))
            record.bytesOut = Int64(2_000 * (index + 1))
            if index % 2 == 0 { record.endedAt = Date() }
            model.connections.upsert(record)
        }
        settings.monitorViewMode = .map
        _ = Self.measure("real MapMonitorView", MapMonitorView().environment(model).environment(settings), seconds: 6)
        _ = Self.measure("real MonitorView (map mode)", MonitorView().environment(model).environment(settings), seconds: 6)
        // Canlı veri: saniyede bir trafik örneği ve saat; iki saniyede bir bağlantı baytları ve açık/kapalı durumu.
        var tick = 0
        let timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
            MainActor.assumeIsolated {
                tick += 1
                model.clock = Date()
                model.recordTraffic(TrafficSample(date: Date(), bytesIn: Int64(5_000 + tick * 300), bytesOut: Int64(1_000 + tick * 50)))
                if tick % 2 == 0 {
                    for record in model.connections.records {
                        model.connections.update(id: record.id) { r in
                            r.bytesIn += Int64(tick * 1_000)
                            if tick % 4 == 0 { r.endedAt = r.endedAt == nil ? Date() : nil }
                        }
                    }
                }
            }
        }
        _ = Self.measure("real MapMonitorView + live data", MapMonitorView().environment(model).environment(settings), seconds: 8)
        _ = Self.measure("real MonitorView (map) + live data", MonitorView().environment(model).environment(settings), seconds: 8)
        _ = Self.measure("real MonitorView (map) + live, 1440x990", MonitorView().environment(model).environment(settings), seconds: 8, size: NSSize(width: 1440, height: 990))
        settings.monitorViewMode = .list
        _ = Self.measure("real MonitorView (list) + live, 1440x990", MonitorView().environment(model).environment(settings), seconds: 8, size: NSSize(width: 1440, height: 990))
        settings.monitorViewMode = .map
        timer.invalidate()
    }

    /// Canlı sütun (hız kutuları + grafik) tek başına: saniyede bir trafik örneğiyle hangi parça ne kadar tutuyor?
    @Test func liveColumn() throws {
        guard ProcessInfo.processInfo.environment["PARAVAN_MAP_BENCH"] != nil else { return }
        let defaults = try TestDefaults("ParavanLiveBench")
        defer { defaults.remove() }
        let settings = AppSettings(defaults: defaults.defaults, bundle: .main)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ParavanLiveBench-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let model = AppModel(settings: settings, store: RuleStore(fileURL: folder.appendingPathComponent("r.paravanrules")), extensionManager: FakeExtensionManager(), loginItem: FakeLoginItem())
        for second in 0..<600 { model.recordTraffic(TrafficSample(date: Date().addingTimeInterval(Double(second - 600)), bytesIn: Int64(1_000 + second * 7), bytesOut: Int64(300 + second * 3))) }
        var tick = 0
        let timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
            MainActor.assumeIsolated {
                tick += 1
                model.clock = Date()
                model.recordTraffic(TrafficSample(date: Date(), bytesIn: Int64(5_000 + tick * 300), bytesOut: Int64(1_000 + tick * 50)))
            }
        }
        _ = Self.measure("pills only", LiveRatePills().padding(10).environment(model).environment(settings), seconds: 8)
        _ = Self.measure("graph only (bars)", LiveTrafficGraph(window: 600, buckets: 120).frame(height: 70).padding(10).environment(model).environment(settings), seconds: 8)
        settings.trafficGraphShape = .area
        _ = Self.measure("graph only (area)", LiveTrafficGraph(window: 600, buckets: 120).frame(height: 70).padding(10).environment(model).environment(settings), seconds: 8)
        settings.trafficGraphShape = .bars
        _ = Self.measure("column in IsolatedHost", IsolatedHost { VStack(spacing: 6) { LiveRatePills(); LiveTrafficGraph(window: 600, buckets: 120).frame(height: 70) }.padding(10).environment(model).environment(settings) }.frame(height: 124), seconds: 8)
        _ = Self.measure("AppKit LiveColumnView", LiveColumnView(model: model, settings: settings).frame(height: 124), seconds: 8)
        _ = Self.measure("static graph (no ticks)", TrafficGraphView(history: model.traffic, window: 600, buckets: 120, frozenAt: Date()).frame(height: 70).padding(10).environment(settings), seconds: 8)
        timer.invalidate()
    }

    struct RingOverMap: View {
        var body: some View {
            ZStack(alignment: .bottomLeading) {
                Map { MapRenderCostTests.annotations(shadow: true) }.mapStyle(MapRenderCostTests.hybrid)
                HStack { Text("3 active").font(.caption); ProgressRing(size: 12) }.padding(10).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10)).padding(12)
            }
        }
    }

    @Test func ringOverMap() {
        guard ProcessInfo.processInfo.environment["PARAVAN_MAP_BENCH"] != nil else { return }
        _ = Self.measure("ring (CA spin) over map", RingOverMap(), seconds: 6)
        _ = Self.measure("ring alone", HStack { ProgressRing(size: 12); ProgressRing(fraction: 0.5) }.padding(40), seconds: 6)
    }

    @Test func suspects() {
        guard ProcessInfo.processInfo.environment["PARAVAN_MAP_BENCH"] != nil else { return }
        _ = Self.measure("material legend + spinner", MaterialOverlay())
        _ = Self.measure("glass button over map", GlassOverMap())
        _ = Self.measure("spinner overlay", SpinnerOverlay())
        _ = Self.measure("animation(value:) zstack", AnimatedZStack())
        _ = Self.measure("rebuilt every 1 s, .automatic", RebuiltEverySecond())
        _ = Self.measure("MapReader + camera + tap", ReaderAndGestures())
    }

    @Test func mapVariants() {
        guard ProcessInfo.processInfo.environment["PARAVAN_MAP_BENCH"] != nil else { return }
        _ = Self.measure("empty hybrid flat", Self.emptyMap(Self.hybrid))
        _ = Self.measure("empty standard flat", Self.emptyMap(Self.standard))
        _ = Self.measure("hybrid + 30 lines", Self.linesMap())
        _ = Self.measure("hybrid + 30 annotations shadow", Self.annotationsMap(shadow: true))
        _ = Self.measure("hybrid + 30 annotations flat", Self.annotationsMap(shadow: false))
        _ = Self.measure("hybrid + lines + annot + controls", Self.bothMap())
    }
}
