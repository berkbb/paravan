// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Uyarıya gelen tıklama ya da tuşun gerçek bir aygıttan mı, başka bir programın ürettiği benzetilmiş olaydan mı geldiği.
///
/// Ölçüm (macOS 27.2.1 / 26B131, 2026-12-08): gerçek klavye, fare ve izleme dörtgeni olayları (tıklama, sürükleme,
/// kaydırma, tuş) `eventSourceStateID` = 1 (HID sistem durumu), `eventSourceUnixProcessID` = 0, kaynak kullanıcı ve grup
/// kimliği 0, `eventSourceUserData` = 0 taşır.
/// - Durum kimliği tek başına ayırmaz: `CGEventSource(stateID: .hidSystemState)` ile oluşturulup `postToPid` ya da
///   `post(tap:)` (HID ve oturum noktası) ile gönderilen olay da 1 taşır; alan her kaynaktan `setIntegerValueField` ile 1
///   yapılabilir.
/// - Kaynak süreç kimliğini (ve kullanıcı / grup kimliğini) pencere sunucusu gönderim anında gönderenin değerleriyle
///   yeniden yazar, gönderen alanı 0 yapmış olsa da. Doğrudan gönderilen olaylar bu yüzden ayrılır.
/// - SINIR: etkin bir olay dokunuşu (`CGEvent.tapCreate` ya da `tapCreateForPid`, gönderme ile aynı erişilebilirlik izni)
///   yoldaki olayın alanlarını 0'a çevirebilir; böyle yeniden yazılmış olay donanım olayından ayırt edilemez (ölçüldü).
///   Bu denetim bir engeldir, güvenlik sınırı değildir.
///
/// Olay yoksa (erişilebilirlik eylemi) yalnızca VoiceOver açıkken kabul edilir.
public enum SyntheticInput {
    public static let hidSystemState: Int64 = 1
    /// Donanım olaylarının kaynak süreç kimliği (çekirdek; gönderilen olaylarda gönderenin süreç kimliği yazılır).
    public static let hardwareSourcePID: Int64 = 0

    public static func isSynthetic(sourceStateID: Int64?, sourcePID: Int64?, voiceOverRunning: Bool) -> Bool {
        guard let sourceStateID else { return !voiceOverRunning }
        return sourceStateID != hidSystemState || sourcePID != hardwareSourcePID
    }
}
