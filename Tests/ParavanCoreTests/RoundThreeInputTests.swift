// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Testing
@testable import ParavanCore

/// Üçüncü inceleme turu, A-1: benzetilmiş girdi sınıflandırması. Değerler 2026-12-08'de macOS 27.2.1 üzerinde ölçüldü
/// (`SyntheticInput` açıklaması).
@Suite struct RoundThreeInputTests {
    @Test func hardwareEventsCarryHIDStateAndKernelSourcePID() {
        // Ölçülen gerçek klavye / fare / izleme dörtgeni olayı: durum 1, kaynak süreç 0.
        #expect(!SyntheticInput.isSynthetic(sourceStateID: 1, sourcePID: 0, voiceOverRunning: false))
        #expect(!SyntheticInput.isSynthetic(sourceStateID: 1, sourcePID: 0, voiceOverRunning: true))
    }

    @Test func postedEventWithHIDStateIsSynthetic() {
        // `CGEventSource(stateID: .hidSystemState)` + `postToPid` / `post(tap:)`: durum 1, kaynak süreç gönderenin kimliği
        // (pencere sunucusu yazar, alan 0 yapılsa da). Önceki denetim bunu gerçek sayıyordu.
        #expect(SyntheticInput.isSynthetic(sourceStateID: 1, sourcePID: 4242, voiceOverRunning: false))
        // VoiceOver çalışması olaylı benzetilmiş girdiyi kabul ettirmez.
        #expect(SyntheticInput.isSynthetic(sourceStateID: 1, sourcePID: 4242, voiceOverRunning: true))
        // Kaynak süreci okunamayan olay gerçek sayılmaz.
        #expect(SyntheticInput.isSynthetic(sourceStateID: 1, sourcePID: nil, voiceOverRunning: false))
        // Öteki olay kaynağı durumları kaynak süreç 0 olsa da benzetilmiştir.
        #expect(SyntheticInput.isSynthetic(sourceStateID: 0, sourcePID: 0, voiceOverRunning: false))
        #expect(SyntheticInput.isSynthetic(sourceStateID: -1, sourcePID: 0, voiceOverRunning: false))
    }

    @Test func missingEventIsAcceptedOnlyWhileVoiceOverRuns() {
        #expect(SyntheticInput.isSynthetic(sourceStateID: nil, sourcePID: nil, voiceOverRunning: false))
        #expect(!SyntheticInput.isSynthetic(sourceStateID: nil, sourcePID: nil, voiceOverRunning: true))
    }
}
