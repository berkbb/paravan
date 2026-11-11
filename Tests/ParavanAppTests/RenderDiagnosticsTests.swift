// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import SwiftUI
import Testing
@testable import Paravan
@testable import ParavanCore

/// Görünümleri ekran dışı bir pencerede çizip boş kalıp kalmadıklarını ölçer (boş pencere hatası için güvence).
@MainActor
@Suite struct RenderDiagnosticsTests {
    /// Görünümü verilen boyutta çizer; farklı piksel renklerinin sayısını ve sığdırma boyutunu döndürür.
    static func render<V: View>(_ view: V, size: NSSize) -> (colors: Int, fitting: NSSize) {
        let hosting = NSHostingView(rootView: view)
        hosting.frame = NSRect(origin: .zero, size: size)
        hosting.layoutSubtreeIfNeeded()
        guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { return (0, hosting.fittingSize) }
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        var colors: Set<UInt32> = []
        let step = 7
        var y = 0
        while y < rep.pixelsHigh {
            var x = 0
            while x < rep.pixelsWide {
                if let color = rep.colorAt(x: x, y: y) {
                    let key = UInt32(color.redComponent * 255) << 16 | UInt32(color.greenComponent * 255) << 8 | UInt32(color.blueComponent * 255)
                    colors.insert(key)
                }
                x += step
            }
            y += step
        }
        return (colors.count, hosting.fittingSize)
    }

    @Test func sidebarAndContentAreNotBlank() throws {
        let defaults = try TestDefaults("ParavanSettings")
        defer { defaults.remove() }
        let settings = AppSettings(defaults: defaults.defaults, bundle: .main)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ParavanRender-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let model = AppModel(settings: settings, store: RuleStore(fileURL: folder.appendingPathComponent("r.paravanrules")), extensionManager: FakeExtensionManager(), loginItem: FakeLoginItem())
        model.extensionStatus = .unavailable(reason: .unsignedBuild)

        let footer = Self.render(FilterStatusFooter().environment(model).environment(settings), size: NSSize(width: 240, height: 200))
        let sidebar = Self.render(SidebarView().environment(model).environment(settings), size: NSSize(width: 240, height: 600))
        let content = Self.render(ContentView().environment(model).environment(settings), size: NSSize(width: 1200, height: 760))
        let overview = Self.render(OverviewView().environment(model).environment(settings), size: NSSize(width: 1100, height: 760))
        let settingsView = Self.render(SettingsView().environment(model).environment(settings), size: NSSize(width: 940, height: 660))
        let statusMenu = Self.render(StatusMenuView().environment(model).environment(settings), size: NSSize(width: 340, height: 600))
        let alert = Self.render(ConnectionAlertView(flow: FlowDescriptor(process: ProcessIdentity(path: "/Applications/Test.app/Contents/MacOS/Test"), pid: 1, direction: .outgoing, ipProtocol: .tcp, remoteHost: "cdn.example.com", remoteAddress: "203.0.113.5", remotePort: 443)).environment(model).environment(settings), size: NSSize(width: 540, height: 400))
        let adBlocker = Self.render(AdBlockerView().environment(model).environment(settings), size: NSSize(width: 900, height: 700))
        #expect(adBlocker.colors > 6 && adBlocker.fitting.width <= 900)
        settings.setupCompleted = false
        // Sihirbaz bir sayfada pencere arka planı üzerinde çizilir; testte o arka plan verilir.
        let wizard = Self.render(SetupWizardView().environment(model).environment(settings).background(Color(nsColor: .windowBackgroundColor)), size: NSSize(width: 520, height: 400))
        // Ekran dışı çizim bu görünümü (içinde sayfa sunumu var) boş yakalıyor; burada yalnızca yerleşim denetlenir.
        #expect(wizard.fitting.width <= 520 && wizard.fitting.height > 150)
        let ring = Self.render(TrafficRing(bytesIn: 300, bytesOut: 100).environment(settings).frame(width: 60, height: 60), size: NSSize(width: 60, height: 60))
        #expect(ring.colors > 3)
        model.controlCenterWidgets = [.trafficRatio, .sent24h]
        let widgets = Self.render(ControlCenterWidgets(data: model.controlCenterSnapshot()).environment(model).environment(settings).frame(width: 312), size: NSSize(width: 312, height: 140))
        #expect(widgets.colors > 3 && widgets.fitting.width <= 312)
        print("RENDER footer=\(footer) sidebar=\(sidebar) content=\(content) overview=\(overview) settings=\(settingsView) status=\(statusMenu) alert=\(alert)")
        #expect(overview.colors > 10 && overview.fitting.width.isFinite)
        #expect(settingsView.colors > 6 && settingsView.fitting.width <= 940)
        #expect(statusMenu.colors > 6 && statusMenu.fitting.width <= 340)
        #expect(alert.colors > 6 && alert.fitting.width <= 560)
        let monitor = Self.render(MonitorView().environment(model).environment(settings), size: NSSize(width: 1200, height: 700))
        #expect(monitor.colors > 6 && monitor.fitting.width.isFinite)
        #expect(footer.colors > 3 && footer.fitting.width.isFinite && footer.fitting.height.isFinite)
        // Kenar çubuğu sütunu en çok 320 pt: içerik daha geniş bir ideal genişlik isterse pencere boş kalır (2026-11-08).
        #expect(footer.fitting.width <= 320)
        #expect(sidebar.colors > 3 && sidebar.fitting.width <= 320)
        #expect(content.colors > 6 && content.fitting.width.isFinite && content.fitting.height.isFinite)

        // Süzgeç çubuğu tek satıra sığmalı ve kapsülleri çizmeli; harita görünümü boş kalmamalı.
        model.monitorMode = .sampling
        model.toggleMonitorFilter(.denied)
        model.toggleMonitorSinceNow()
        let filterBar = Self.render(MonitorFilterBar().environment(model).environment(settings), size: NSSize(width: 880, height: 44))
        // Akış düzeni genişliğe göre sarar: 880 pt önerildiğinde tek satır (≤ 44 pt) olmalı.
        let barHost = NSHostingView(rootView: MonitorFilterBar().environment(model).environment(settings).frame(width: 880))
        let barHeight = barHost.fittingSize.height
        print("RENDER filterBar=\(filterBar) height@880=\(barHeight)")
        #expect(filterBar.colors > 4 && barHeight <= 44)
        let map = Self.render(MapMonitorView().environment(model).environment(settings), size: NSSize(width: 800, height: 500))
        #expect(map.fitting.width.isFinite && map.fitting.height.isFinite)

        // Menü çubuğu simgesi: 60 saniyelik pencere, örnek varken eğri çizilir ve resim şablon değildir (renkli biçim).
        var history = TrafficHistory()
        let now = Date()
        for second in stride(from: 58, through: 0, by: -2) {
            history.append(TrafficSample(date: now.addingTimeInterval(-Double(second)), bytesIn: Int64(second * 100), bytesOut: Int64((60 - second) * 50)))
        }
        let image = try #require(StatusMenuLabel.render(state: model.statusIconState, style: .coloredBars, showsMode: true, history: history, text: nil, colored: true, now: now))
        #expect(image.size.height == 18 && image.size.width >= 26 && !image.isTemplate)
        let later = try #require(StatusMenuLabel.render(state: model.statusIconState, style: .coloredBars, showsMode: true, history: history, text: nil, colored: true, now: now.addingTimeInterval(10)))
        #expect(later.tiffRepresentation != image.tiffRepresentation)
    }

    /// Dinleyenler ve akışlar görünümleri sıfır genişlikte ölçülünce de küçük kalmalı: başlık metni dikey `fixedSize`
    /// ile harf harf sarılıp ~1760 pt yükseklik bildirince bölünmüş görünüm pencereden taşıyor, liste araç çubuğunun
    /// altına kayıyordu (2026-11-11). İzleyici de en küçük çerçevesinde pencereye sığmalı.
    @Test func monitorModesFitTheWindow() throws {
        let defaults = try TestDefaults("ParavanSettings")
        defer { defaults.remove() }
        let settings = AppSettings(defaults: defaults.defaults, bundle: .main)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ParavanRender-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let model = AppModel(settings: settings, store: RuleStore(fileURL: folder.appendingPathComponent("r.paravanrules")), extensionManager: FakeExtensionManager(), loginItem: FakeLoginItem())
        model.extensionStatus = .unavailable(reason: .unsignedBuild)
        let process = ProcessIdentity(path: "/Applications/Server.app/Contents/MacOS/Server", bundleIdentifier: "test.server", signingIdentifier: "test.server", teamIdentifier: "TEAM", displayName: "Server")
        model.listeningSockets = (0..<6).map { ListeningSocket(process: process, pids: [7], ipProtocol: .tcp, localAddress: $0 % 2 == 0 ? "127.0.0.1" : "*", port: UInt16(49_000 + $0)) }
        model.listeningUpdatedAt = Date()
        defer { model.stopListeningRefresh() }
        for language in AppLanguage.allCases where language != .system {
            settings.language = language
            let listening = NSHostingController(rootView: ListeningSocketsView().environment(model).environment(settings)).sizeThatFits(in: .zero)
            let flows = NSHostingController(rootView: ExportedFlowsView().environment(model).environment(settings)).sizeThatFits(in: .zero)
            #expect(listening.height < 120 && flows.height < 120, "\(language): listening=\(listening) flows=\(flows)")
            for mode in MonitorViewMode.allCases {
                settings.monitorViewMode = mode
                let hosting = NSHostingView(rootView: MonitorView().environment(model).environment(settings).frame(minWidth: 900, minHeight: 520))
                let fitting = hosting.fittingSize
                #expect(fitting.height <= 600 && fitting.width <= 1400, "\(language)/\(mode.rawValue): \(fitting)")
            }
        }
    }
}
