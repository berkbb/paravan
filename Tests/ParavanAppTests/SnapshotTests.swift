// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import SwiftUI
import Testing
@testable import Paravan
@testable import ParavanCore

/// Arayüz görüntüleri: `PARAVAN_SNAPSHOT_DIR` verilince ana ekranlar örnek veriyle (gerçek veri değil) ekran dışında
/// çizilip PNG olarak o klasöre yazılır. Değişken yoksa test hiçbir şey yapmaz (olağan test çalıştırması etkilenmez).
@MainActor
@Suite struct SnapshotTests {
    /// Görünüm ekran dışındaki gerçek bir pencerede çizilir (listeler pencere olmadan satır çizmez); pencere arka planı
    /// koyu görünümde verilir.
    static func save<V: View>(_ view: V, size: NSSize, name: String, to folder: URL, dark: Bool = true) {
        _ = NSApplication.shared
        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let hosting = NSHostingView(rootView: view.background(Color(nsColor: .windowBackgroundColor)))
        let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -20_000, y: -20_000), size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = appearance
        window.isReleasedWhenClosed = false
        window.contentView = hosting
        window.orderFrontRegardless()
        // Liste satırları ve görevler bir iki çalışma döngüsü sonra yerleşir.
        for _ in 0..<6 { RunLoop.current.run(until: Date().addingTimeInterval(0.1)) }
        hosting.layoutSubtreeIfNeeded()
        defer { window.orderOut(nil) }
        guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { return }
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent(name + ".png"))
    }

    /// Örnek (uydurma) bağlantılar: belgelenmiş örnek adresler (RFC 5737) ve example alan adları.
    static func sampleRecords() -> [ConnectionRecord] {
        let apps: [(String, String)] = [("Mail", "com.example.mail"), ("Browser", "com.example.browser"), ("Chat", "com.example.chat")]
        let hosts = ["api.example.com", "cdn.example.com", "mail.example.org", "tracker.example.net", "img.example.com"]
        var records: [ConnectionRecord] = []
        let now = Date()
        for (index, host) in hosts.enumerated() {
            for (appIndex, app) in apps.enumerated() where (index + appIndex) % 2 == 0 || appIndex == 0 {
                let process = ProcessIdentity(path: "/Applications/\(app.0).app/Contents/MacOS/\(app.0)", bundleIdentifier: app.1, signingIdentifier: app.1, teamIdentifier: "TEAMID1234", displayName: app.0)
                var record = ConnectionRecord(
                    flow: FlowDescriptor(process: process, pid: Int32(100 + appIndex), direction: index == 4 ? .incoming : .outgoing, ipProtocol: .tcp, remoteHost: host, remoteAddress: "203.0.113.\(10 + index)", remotePort: 443, date: now.addingTimeInterval(-Double(index * 400 + appIndex * 30))),
                    outcome: host.hasPrefix("tracker") ? .denied : .allowed
                )
                record.bytesIn = Int64((index + 1) * 180_000 + appIndex * 9_000)
                record.bytesOut = Int64((index + 1) * 22_000)
                record.decidedByRule = index % 2 == 0
                if index > 2 { record.endedAt = now.addingTimeInterval(-60) }
                records.append(record)
            }
        }
        return records
    }

    @Test func writeSnapshots() throws {
        guard let path = ProcessInfo.processInfo.environment["PARAVAN_SNAPSHOT_DIR"] else { return }
        let out = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let defaults = try TestDefaults("ParavanSnapshots")
        defer { defaults.remove() }
        let settings = AppSettings(defaults: defaults.defaults, bundle: .main)
        settings.setupCompleted = true
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ParavanSnap-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let model = AppModel(settings: settings, store: RuleStore(fileURL: folder.appendingPathComponent("r.paravanrules")), extensionManager: FakeExtensionManager(), loginItem: FakeLoginItem())
        model.extensionStatus = .unavailable(reason: .unsignedBuild)
        let records = Self.sampleRecords()
        for record in records { model.connections.upsert(record) }
        let now = Date()
        for second in stride(from: 600, through: 0, by: -5) {
            model.recordTraffic(TrafficSample(date: now.addingTimeInterval(-Double(second)), bytesIn: Int64(20_000 + (second % 90) * 900), bytesOut: Int64(4_000 + (second % 50) * 300)))
        }
        // Kurallar: grup, sor, birden çok adres, imzasız ve kapsanan kural örnekleri.
        let mail = records[0].process
        model.addFolder(named: "Work")
        let work = try #require(model.folders.first)
        var multi = Rule(process: mail, action: .allow, remote: .domain("example.com"))
        multi.setRemotes([.domain("example.com"), .domain("example.org")])
        multi.folderID = work.id
        let ask = Rule(process: .anyProcess, action: .ask, remote: .bonjour)
        let unsigned = Rule(process: ProcessIdentity(path: "/usr/local/bin/tool-gone", displayName: "tool-gone"), action: .deny, identityLevel: .path)
        model.rules += [multi, ask, unsigned]
        model.addProfile(named: "Home")
        model.profileSwitching.assignments = [
            NetworkAssignment(id: "wifi:Home", displayName: "Home Wi-Fi", profileID: model.profiles.first?.id),
            NetworkAssignment(id: "router:aa", displayName: "Office LAN", profileID: nil, keepsCurrentProfile: true),
        ]
        let env = { (view: AnyView) in view.environment(model).environment(settings) }

        model.selectedSection = .allRules
        Self.save(env(AnyView(ContentView())), size: NSSize(width: 1280, height: 800), name: "01-rules", to: out)
        model.selectedSection = .folder(work.id)
        Self.save(env(AnyView(ContentView())), size: NSSize(width: 1280, height: 800), name: "02-folder", to: out)
        Self.save(env(AnyView(SidebarView())), size: NSSize(width: 260, height: 1100), name: "03-sidebar", to: out)

        settings.monitorViewMode = .list
        Self.save(env(AnyView(MonitorView())), size: NSSize(width: 1400, height: 820), name: "04-monitor-list", to: out)
        settings.monitorTreeView = true
        settings.monitorTreeShape = .appDomainHost
        Self.save(env(AnyView(MonitorView())), size: NSSize(width: 1400, height: 820), name: "05-monitor-tree", to: out)
        settings.monitorTreeView = false
        settings.monitorViewMode = .chart
        model.toggleMonitorFilter(.denied)
        Self.save(env(AnyView(MonitorView())), size: NSSize(width: 1400, height: 820), name: "06-monitor-chart", to: out)
        model.resetMonitorFilters()
        settings.monitorViewMode = .log
        Self.save(env(AnyView(MonitorView())), size: NSSize(width: 1400, height: 820), name: "07-monitor-log", to: out)
        settings.monitorViewMode = .list

        let flow = FlowDescriptor(process: mail, pid: 100, direction: .outgoing, ipProtocol: .tcp, remoteHost: "cdn.example.com", remoteAddress: "203.0.113.5", remotePort: 443)
        Self.save(env(AnyView(ConnectionAlertView(flow: flow))), size: NSSize(width: 560, height: 520), name: "08-alert", to: out)
        settings.alertMinimized = true
        Self.save(env(AnyView(ConnectionAlertView(flow: flow))), size: NSSize(width: 560, height: 90), name: "09-alert-small", to: out)
        settings.alertMinimized = false

        Self.save(env(AnyView(StatusMenuView())), size: NSSize(width: 340, height: 820), name: "10-control-center", to: out)
        // Menü çubuğu simgesi 6 kat büyütülmüş (gözlem kipi açık: etkin simge).
        model.monitorMode = .sampling
        for (style, name) in [(StatusIconStyle.coloredBars, "16-icon-colored"), (.monochromeBars, "17-icon-mono")] {
            if let image = StatusMenuLabel.render(state: model.statusIconState, style: style, showsMode: true, history: model.traffic, text: nil, colored: true, now: now) {
                let scaled = NSImage(size: NSSize(width: image.size.width * 6, height: image.size.height * 6), flipped: false) { rect in
                    NSColor(white: 0.15, alpha: 1).setFill()
                    rect.fill()
                    image.draw(in: rect)
                    return true
                }
                if let tiff = scaled.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) {
                    try? rep.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent(name + ".png"))
                }
            }
        }
        Self.save(env(AnyView(NetworksView())), size: NSSize(width: 900, height: 420), name: "11-networks", to: out)
        Self.save(env(AnyView(ProfileEditorSheet(profile: model.profiles[0], networks: ["wifi:Home"], isNew: false))), size: NSSize(width: 460, height: 480), name: "12-profile-editor", to: out)
        Self.save(env(AnyView(RestoreChooserSheet())), size: NSSize(width: 460, height: 420), name: "13-restore", to: out)
        Self.save(env(AnyView(SettingsView())), size: NSSize(width: 940, height: 660), name: "14-settings", to: out)
        Self.save(env(AnyView(HStack(spacing: 16) {
            ProgressRing()
            ProgressRing(fraction: 0.35, size: 20)
            ProgressRing(fraction: 0.8, size: 28, lineWidth: 3)
        }.padding(20).scaleEffect(4).frame(width: 520, height: 200))), size: NSSize(width: 520, height: 200), name: "18-progress-ring", to: out)
        var editing = multi
        editing.action = .ask
        Self.save(env(AnyView(RuleEditorSheet(rule: editing))), size: NSSize(width: 560, height: 900), name: "15-rule-editor", to: out)
    }
}
