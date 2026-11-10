// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Uyarıya gelen tıklama ya da tuşun gerçek bir aygıttan mı, başka bir programın ürettiği benzetilmiş olaydan mı geldiği.
/// Gerçek klavye ve fare olayları HID sistem durumundan (`kCGEventSourceStateHIDSystemState` = 1) gelir; `CGEventPost`
/// ile üretilen olaylar özel (-1) ya da birleşik oturum (0) durumunu taşır. Olay yoksa (erişilebilirlik eylemi) yalnızca
/// VoiceOver açıkken kabul edilir.
public enum SyntheticInput {
    public static let hidSystemState: Int64 = 1

    public static func isSynthetic(sourceStateID: Int64?, voiceOverRunning: Bool) -> Bool {
        guard let sourceStateID else { return !voiceOverRunning }
        return sourceStateID != hidSystemState
    }
}
