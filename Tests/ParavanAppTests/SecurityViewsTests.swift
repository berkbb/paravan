// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import Foundation
import SwiftUI
import Testing
@testable import Paravan
@testable import ParavanCore

/// Uyarı panelleri ve kural düzenleyicinin güvenlik düzeltmeleri (pencere açılmadan sınanabilen bölümler).
@MainActor
@Suite struct SecurityViewsTests {
    private func makeModel() throws -> (AppModel, TestDefaults, URL) {
        let defaults = try TestDefaults("ParavanSecurityViews")
        let settings = AppSettings(defaults: defaults.defaults, bundle: .main)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ParavanSecurityViews-\(UUID().uuidString)")
        let store = RuleStore(fileURL: folder.appendingPathComponent("rules.paravanrules"))
        let model = AppModel(settings: settings, store: store, extensionManager: FakeExtensionManager(), loginItem: FakeLoginItem(), historyKeys: InMemoryHistoryKeyProvider())
        return (model, defaults, folder)
    }

    @Test func alertPanelTakesKeyboardFocusOnlyForVoiceOver() {
        // Uyarı odağı çalmaz: başka bir uygulamada yazılan Return bağlantıya izin veremez.
        #expect(!AlertWindowController.takesKeyboardFocusOnPresent(voiceOverRunning: false))
        // VoiceOver açıkken odak uyarıya taşınır; yoksa ekran okuyucu kullanan biri uyarıya ulaşamaz.
        #expect(AlertWindowController.takesKeyboardFocusOnPresent(voiceOverRunning: true))
    }

    @Test func alertAndEditorRenderWithLongNamesAndCustomLifetime() throws {
        let (model, defaults, folder) = try makeModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        // Çok uzun (yanıltıcı) bir ad ve çok uzun bir ana makine adı: görünümler yine düzenlenir.
        let name = "Safari wants to connect to apple.com " + String(repeating: "x", count: 400)
        let process = ProcessIdentity(path: "/tmp/tool", signingIdentifier: "test.tool", teamIdentifier: "TEAM", displayName: name)
        let host = String(repeating: "a", count: 60) + "." + String(repeating: "b", count: 60) + ".example.com"
        let outgoing = FlowDescriptor(process: process, pid: 7, direction: .outgoing, ipProtocol: .tcp, remoteHost: host, remoteAddress: "203.0.113.9", remotePort: 443)
        let incoming = FlowDescriptor(process: process, pid: 7, direction: .incoming, ipProtocol: .tcp, remoteHost: nil, remoteAddress: "203.0.113.9", remotePort: 50000, localPort: 8080)
        var custom = Rule(process: process, action: .allow)
        custom.setCustomLifetime(minutes: 45)
        let views: [AnyView] = [
            AnyView(ConnectionAlertView(flow: outgoing)), AnyView(ConnectionAlertView(flow: incoming)), AnyView(AlertQueueView(current: outgoing.id)),
            AnyView(RuleEditorSheet(rule: custom)),
        ]
        for view in views {
            let hosting = NSHostingView(rootView: view.environment(model).environment(model.settings))
            hosting.frame = NSRect(x: 0, y: 0, width: 800, height: 900)
            hosting.layoutSubtreeIfNeeded()
            #expect(hosting.fittingSize.width >= 0)
        }
    }
}
