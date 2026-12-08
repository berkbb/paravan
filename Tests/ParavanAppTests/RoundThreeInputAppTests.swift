// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import CoreGraphics
import Foundation
import Testing
@testable import Paravan
@testable import ParavanCore

/// Üçüncü inceleme turu, A-1: uyarı panelinin gerçek girdi sınıflandırması ve açılır menü izlemesi.
@MainActor
@Suite struct RoundThreeInputAppTests {
    @Test func eventBuiltFromHIDSourceIsNotReal() throws {
        // İncelemedeki saldırının olayı: HID sistem durumundan oluşturulan tuş. Durum kimliği 1'dir; kaynak süreç kimliği
        // oluşturan sürecindir (ölçüldü; gönderimde pencere sunucusu aynı değeri yeniden yazar).
        guard let source = CGEventSource(stateID: .hidSystemState),
              let event = CGEvent(keyboardEventSource: source, virtualKey: 0x7A, keyDown: true) else {
            // Pencere sunucusu bağlantısı olmayan ortamda olay oluşturulamaz; sınıflandırma öteki testlerde sınanır.
            return
        }
        let stateID = event.getIntegerValueField(.eventSourceStateID)
        let sourcePID = event.getIntegerValueField(.eventSourceUnixProcessID)
        #expect(stateID == SyntheticInput.hidSystemState)
        #expect(sourcePID == Int64(getpid()))
        #expect(!AlertRealInput.isReal(type: .keyDown, sourceStateID: stateID, sourcePID: sourcePID))
        #expect(SyntheticInput.isSynthetic(sourceStateID: stateID, sourcePID: sourcePID, voiceOverRunning: false))
    }

    @Test func hardwareClickIsRealButSamePostedClickIsNot() {
        let hid = SyntheticInput.hidSystemState
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .keyDown, .keyUp] {
            #expect(AlertRealInput.isReal(type: type, sourceStateID: hid, sourcePID: 0))
            #expect(!AlertRealInput.isReal(type: type, sourceStateID: hid, sourcePID: 4242))
            #expect(!AlertRealInput.isReal(type: type, sourceStateID: hid, sourcePID: nil))
        }
    }

    @Test func closedMenuNoLongerAcceptsChangesWithoutAnEvent() {
        // Önceki sürüm gerçek girdiyle açılan menü kapandıktan sonra 0,5 sn boyunca olaysız (erişilebilirlik) değişikliği
        // kabul ediyordu. Gerçek seçim menü izlenirken, seçimi yapan olayla gelir (ölçüldü); kapanıştan sonra süre yoktur.
        let tracker = AlertRealInput()
        let menu = NSMenu()
        tracker.beginDispatch(real: true)
        tracker.menuBeganTracking(ObjectIdentifier(menu))
        tracker.endDispatch(real: true)
        #expect(tracker.changeStemsFromRealInput())
        tracker.menuEndedTracking(ObjectIdentifier(menu))
        #expect(!tracker.changeStemsFromRealInput())
    }

    @Test func menuOpenedOutsideARealDispatchIsNotReal() {
        // SwiftUI menüyü tıklamanın iletimi bittikten sonra açar; o anda gerçek iletim yoktur, menü gerçek sayılmaz.
        let tracker = AlertRealInput()
        tracker.beginDispatch(real: true)
        tracker.endDispatch(real: true)
        let menu = NSMenu()
        tracker.menuBeganTracking(ObjectIdentifier(menu))
        #expect(!tracker.changeStemsFromRealInput())
        // Benzetilmiş bir olayın iletimi sırasında açılan menü de sayılmaz.
        let other = NSMenu()
        tracker.beginDispatch(real: false)
        tracker.menuBeganTracking(ObjectIdentifier(other))
        tracker.endDispatch(real: false)
        #expect(!tracker.changeStemsFromRealInput())
    }
}
