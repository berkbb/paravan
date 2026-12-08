// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Testing
@testable import ParavanCore

/// Uyarı panelleri, kural düzenleyici ve kural listesi için saf korumalar.
@Suite struct SecurityAlertGateTests {
    // Sabit bir an: testler duvar saatine bağlı değildir.
    let shown = Date(timeIntervalSinceReferenceDate: 1_000_000)

    @Test func decisionsAreIgnoredUntilThePanelHasBeenVisibleForAMoment() {
        #expect(!AlertInputGate.isArmed(shownAt: shown, now: shown))
        #expect(!AlertInputGate.isArmed(shownAt: shown, now: shown.addingTimeInterval(AlertInputGate.armingDelay - 0.05)))
        #expect(AlertInputGate.isArmed(shownAt: shown, now: shown.addingTimeInterval(AlertInputGate.armingDelay)))
        #expect(AlertInputGate.isArmed(shownAt: shown, now: shown.addingTimeInterval(30)))
        // Saat geri alınırsa panel kurulmuş sayılmaz.
        #expect(!AlertInputGate.isArmed(shownAt: shown, now: shown.addingTimeInterval(-5)))
        // Bir çift tıklamanın ikinci tıklaması (en çok ~0,5 sn sonra) yeni panelde yok sayılır.
        #expect(AlertInputGate.armingDelay >= 0.5)
    }

    @Test func queueRowsRearmOnlyWhenRowsMove() {
        let a = UUID(), b = UUID(), c = UUID()
        // Sona eklenen bağlantı satırları kaydırmaz.
        #expect(!AlertInputGate.rowsShifted(from: [a, b], to: [a, b, c]))
        #expect(!AlertInputGate.rowsShifted(from: [a, b], to: [a, b]))
        #expect(!AlertInputGate.rowsShifted(from: [UUID](), to: [a]))
        // Yanıtlanan ya da öne alınan satır, altındakileri aynı yere kaydırır.
        #expect(AlertInputGate.rowsShifted(from: [a, b, c], to: [b, c]))
        #expect(AlertInputGate.rowsShifted(from: [a, b, c], to: [a, c]))
        #expect(AlertInputGate.rowsShifted(from: [a, b], to: [b, a]))
        #expect(AlertInputGate.rowsShifted(from: [a], to: [UUID]()))
    }

    @Test func lockedEditingOffersOnlySessionLifetimes() {
        #expect(AlertInputGate.offeredLifetimes(canEdit: true) == RuleLifetime.presets)
        let locked = AlertInputGate.offeredLifetimes(canEdit: false)
        #expect(!locked.isEmpty && locked.allSatisfy(\.isSession))
        #expect(!locked.contains(.forever) && !locked.contains(.custom) && locked.contains(.untilQuit))
        // Kilitliyken sunulan her süre, modelin kilitli kipte olduğu gibi kaydettiği geçici bir süredir.
        let allTemporary = locked.allSatisfy { $0.isTemporary }
        #expect(allTemporary)
        // Kilitliyken sunulmayan süre kurala yazılmaz.
        for lifetime in RuleLifetime.allCases where !lifetime.isSession {
            #expect(AlertInputGate.effectiveLifetime(lifetime, canEdit: false) == .untilQuit)
        }
        #expect(AlertInputGate.effectiveLifetime(.untilLogout, canEdit: false) == .untilLogout)
        #expect(AlertInputGate.effectiveLifetime(.forever, canEdit: true) == .forever)
        // Özel süre uyarıda hiç sunulmaz.
        #expect(AlertInputGate.effectiveLifetime(.custom, canEdit: true) == .untilQuit)
    }

    @Test func customMinutesAcceptOnlyPlainDigitsInRange() {
        #expect(RuleEditorInput.customMinutes(from: "5") == 5)
        #expect(RuleEditorInput.customMinutes(from: " 45 ") == 45)
        #expect(RuleEditorInput.customMinutes(from: String(RuleLifetime.maxCustomMinutes)) == RuleLifetime.maxCustomMinutes)
        let invalid = [
            "", " ", "0", "-1", "+5", "1.5", "1,000", "1 000", "5m", "0x10", String(RuleLifetime.maxCustomMinutes + 1), "12345678",
            "99999999999999999999", "٥", "５", "५",
        ]
        for text in invalid { #expect(RuleEditorInput.customMinutes(from: text) == nil, "\(text)") }
    }

    @Test func customExpiryIsKeptOnlyWhenTheFieldWasNotEdited() {
        let now = shown
        let expiry = now.addingTimeInterval(90)
        #expect(RuleEditorInput.remainingMinutesText(until: expiry, now: now) == "2")
        #expect(RuleEditorInput.remainingMinutesText(until: now.addingTimeInterval(-600), now: now) == "1")
        // Gösterilen değer her zaman geçerli bir süredir (üst sınırda kesilir).
        let far = RuleEditorInput.remainingMinutesText(until: .distantFuture, now: now)
        #expect(far == String(RuleLifetime.maxCustomMinutes) && RuleEditorInput.customMinutes(from: far) != nil)
        // Değiştirilmeyen alan: bitiş anı korunur (kaydetmek süreyi uzatmaz).
        #expect(RuleEditorInput.keepsCustomExpiry(text: "2", initialText: "2", expiresAt: expiry, now: now))
        #expect(RuleEditorInput.keepsCustomExpiry(text: " 2 ", initialText: "2", expiresAt: expiry, now: now))
        // Değiştirilen alan, başka süreden gelen kural ya da süresi dolmuş kural: süre şimdiden sayılır.
        #expect(!RuleEditorInput.keepsCustomExpiry(text: "5", initialText: "2", expiresAt: expiry, now: now))
        #expect(!RuleEditorInput.keepsCustomExpiry(text: "60", initialText: nil, expiresAt: expiry, now: now))
        #expect(!RuleEditorInput.keepsCustomExpiry(text: "1", initialText: "1", expiresAt: now.addingTimeInterval(-1), now: now))
        #expect(!RuleEditorInput.keepsCustomExpiry(text: "2", initialText: "2", expiresAt: nil, now: now))
    }

    @Test func specificUserNeedsAName() {
        #expect(RuleEditorInput.isMissingUser(text: " "))
        #expect(RuleEditorInput.isMissingUser(text: "   "))
        #expect(!RuleEditorInput.isMissingUser(text: ""))
        #expect(!RuleEditorInput.isMissingUser(text: "alice"))
        #expect(!RuleEditorInput.isMissingUser(text: " alice "))
    }

    @Test func listActionsTargetOnlyVisibleRules() {
        let shownRule = UUID(), otherShown = UUID(), hidden = UUID()
        let visible = [shownRule, otherShown]
        // Seçim görünmeyen bir kuralı (ör. engel listesi girdisi) içerse de işlem ona uygulanmaz.
        let selection: Set<UUID> = [shownRule, hidden]
        let visibleSelection = RuleSelection.visible(selection, in: visible)
        #expect(visibleSelection == [shownRule])
        #expect(RuleSelection.targets(clicked: shownRule, visibleSelection: visibleSelection) == [shownRule])
        // Seçili olmayan satıra sağ tıklanırsa yalnızca o satır hedeftir.
        #expect(RuleSelection.targets(clicked: otherShown, visibleSelection: visibleSelection) == [otherShown])
        #expect(RuleSelection.visible(Set<UUID>(), in: visible).isEmpty)
        #expect(RuleSelection.visible([hidden], in: visible).isEmpty)
    }

    @Test func policyTextNeverCarriesLiveLinks() {
        let text = InternetAccessPolicy.displayText("[Verify](smb://host/share) **now** or see ![x](https://example.com/a.png) https://example.org")
        #expect(text.runs.allSatisfy { $0.link == nil && $0.imageURL == nil })
        let plain = String(text.characters)
        #expect(plain.contains("Verify") && plain.contains("now") && !plain.contains("smb://"))
        // Satır içi biçim korunur.
        #expect(text.runs.contains { $0.inlinePresentationIntent?.contains(.stronglyEmphasized) == true })
        // https bağlantısı da tıklanamaz: güvenlik uyarısının içinde bağlantı olmaz.
        #expect(InternetAccessPolicy.displayText("[site](https://example.com)").runs.allSatisfy { $0.link == nil })
        #expect(String(InternetAccessPolicy.displayText("plain text").characters) == "plain text")
    }

    @Test func policyWebsiteIsHTTPSOnly() {
        func website(_ value: String) -> URL? {
            InternetAccessPolicy.parse(["ApplicationDescription": "x", "Website": value])?.website
        }
        #expect(website("https://example.com")?.host == "example.com")
        #expect(website("HTTPS://example.com/path")?.host == "example.com")
        for value in ["http://example.com", "smb://host/share", "file:///etc/passwd", "javascript:alert(1)", "https:", "example.com"] {
            #expect(website(value) == nil, "\(value)")
        }
    }
}
