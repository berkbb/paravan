// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import NetworkExtension
import ParavanCore

// Sistem uzantısı girişi: NetworkExtension sağlayıcısını başlatır, uygulama için XPC dinleyicisini açar.
autoreleasepool {
    AppLog.shared.info(.filter, "Network extension starting")
    ExtensionService.shared.startListener()
    NEProvider.startSystemExtensionMode()
}
dispatchMain()
