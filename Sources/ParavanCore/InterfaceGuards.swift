// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Uyarı panellerinde yanlışlıkla verilen kararlara karşı korumalar (saf işlevler; görünümler bunları kullanır).
public enum AlertInputGate {
    /// Panel göründükten sonra kararların yok sayıldığı süre: bir önceki uyarıya yapılan çift tıklama, aynı yerde açılan
    /// yeni panele (okunmamış bir bağlantıya) karar olarak geçmesin.
    public static let armingDelay: TimeInterval = 0.8

    /// Panel `shownAt` anında göründüyse `now` anında karar kabul edilir mi? Saat geri alınmışsa kabul edilmez.
    public static func isArmed(shownAt: Date, now: Date = Date(), delay: TimeInterval = armingDelay) -> Bool {
        now.timeIntervalSince(shownAt) >= delay
    }

    /// Bekleyenler listesinde satırlar yer değiştirdi mi? Sona ekleme satırları kaydırmaz; silme ve sıra değişimi kaydırır
    /// (aynı yerdeki düğme artık başka bir bağlantıya aittir).
    public static func rowsShifted<ID: Equatable>(from old: [ID], to new: [ID]) -> Bool {
        !new.starts(with: old)
    }

    /// Uyarıda sunulan süreler: düzenleme kilitliyken yalnızca oturum süreleri (kilitliyken kalıcı kural oluşturulamaz).
    public static func offeredLifetimes(canEdit: Bool) -> [RuleLifetime] {
        canEdit ? RuleLifetime.presets : RuleLifetime.presets.filter(\.isSession)
    }

    /// Uyarıdaki seçici ya da onay kutusu değişikliği kabul edilir mi?
    /// - `pointerOrKeyEvent`: güncel olay bir fare ya da klavye olayı; karar düğmelerle aynı denetimindir (`eventAccepted`).
    /// - Olay yoksa ya da başka türdense (erişilebilirlik eylemi, açılır menü izlemesi) benzetilmiş girdi engeli açıkken
    ///   yalnızca VoiceOver çalışıyorsa ya da değişiklik panele gelen gerçek bir fare / tuş olayından (onunla açılan
    ///   açılır menüden) doğduysa kabul edilir. Erişilebilirlik izni olan bir süreç kapsamı ya da süreyi değiştiremez.
    public static func acceptsControlChange(
        blocksSimulatedInput: Bool, pointerOrKeyEvent: Bool, eventAccepted: Bool, voiceOverRunning: Bool, stemsFromRealInput: Bool
    ) -> Bool {
        if pointerOrKeyEvent { return eventAccepted }
        return !blocksSimulatedInput || voiceOverRunning || stemsFromRealInput
    }

    /// Seçili süre sunulanlar arasında değilse (ör. uyarı açıkken düzenleme kilitlendiyse) "program kapanana dek".
    public static func effectiveLifetime(_ lifetime: RuleLifetime, canEdit: Bool) -> RuleLifetime {
        offeredLifetimes(canEdit: canEdit).contains(lifetime) ? lifetime : .untilQuit
    }
}

/// Kural düzenleyicinin metin alanları için doğrulama (saf işlevler).
public enum RuleEditorInput {
    /// Özel süre alanı (dakika): yalnızca ASCII rakamları, 1 dakika ile bir yıl arası. Başka yazı sistemlerinin rakamları,
    /// binlik ayraçları ve işaretler kabul edilmez; geçersizse nil.
    public static func customMinutes(from text: String) -> Int? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, trimmed.utf8.count <= 7, trimmed.utf8.allSatisfy({ (0x30...0x39).contains($0) }), let value = Int(trimmed),
              (1...RuleLifetime.maxCustomMinutes).contains(value) else { return nil }
        return value
    }

    /// Özel süreli kuralın alanda gösterilen kalan süresi (dakika, yukarı yuvarlanmış; 1 ile üst sınır arası): gösterilen
    /// değer her zaman kaydedilebilir bir değerdir.
    public static func remainingMinutesText(until expiry: Date, now: Date = Date()) -> String {
        let minutes = (expiry.timeIntervalSince(now) / 60).rounded(.up)
        // Sayı olmayan bir süre (NaN) `Int(_:)` ile çökerdi; en kısa kaydedilebilir değer gösterilir.
        guard !minutes.isNaN else { return "1" }
        return String(Int(min(max(minutes, 1), Double(RuleLifetime.maxCustomMinutes))))
    }

    /// Zaten özel süreli kuralın bitiş anı korunur mu: alan açılıştaki değerinden değiştirilmediyse ve bitiş anı
    /// gelmediyse. Değiştirildiyse süre şimdiden yeniden sayılır.
    public static func keepsCustomExpiry(text: String, initialText: String?, expiresAt: Date?, now: Date = Date()) -> Bool {
        guard let initialText, let expiresAt, expiresAt > now else { return false }
        return text.trimmingCharacters(in: .whitespaces) == initialText
    }

    /// "Belirli bir kullanıcı" seçiliyken ad boş bırakılamaz (boş ad kuralı herkese uygulardı).
    public static func isMissingUser(text: String) -> Bool {
        !text.isEmpty && text.trimmingCharacters(in: .whitespaces).isEmpty
    }
}

/// Kural listesindeki işlemlerin hedefi (saf işlevler): işlem yalnızca ekranda görünen kurallara uygulanır. Seçim,
/// bölüm ya da arama değişince görünmeyen kuralları (ör. engel listesi girdilerini) içerebilir.
public enum RuleSelection {
    /// Seçimin görünen bölümü.
    public static func visible<ID: Hashable>(_ selection: Set<ID>, in visible: some Sequence<ID>) -> Set<ID> {
        selection.intersection(visible)
    }

    /// Seçimin görünen öğeleri, listedeki sırayla (menü komutları ve denetçideki sayı ile tek kural ayrıntısı).
    public static func visibleItems<Item: Identifiable>(_ selection: Set<Item.ID>, in visible: [Item]) -> [Item] {
        selection.isEmpty ? [] : visible.filter { selection.contains($0.id) }
    }

    /// Sağ tık menüsünün hedefi: tıklanan satır seçiliyse seçimin görünen bölümü, değilse yalnızca tıklanan satır.
    public static func targets<ID: Hashable>(clicked: ID, visibleSelection: Set<ID>) -> Set<ID> {
        visibleSelection.contains(clicked) ? visibleSelection : [clicked]
    }
}
