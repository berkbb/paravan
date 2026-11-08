// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import NetworkExtension
import ParavanCore
import SystemExtensions

/// Ağ sistem uzantısının kurulumu (`OSSystemExtensionRequest`) ve içerik süzgeci yapılandırması (`NEFilterManager`).
/// Testler alt sınıfla ya da sahte durumla çalışır.
class ExtensionManager: NSObject, @preconcurrency OSSystemExtensionRequestDelegate {
    private var continuation: CheckedContinuation<Void, Error>?
    private var needsApproval = false

    enum ActivationError: LocalizedError {
        case needsUserApproval
        case replaced
        case failed(String)

        var errorDescription: String? {
            switch self {
            case .needsUserApproval: "needs user approval"
            case .replaced: "request superseded"
            case .failed(let message): message
            }
        }
    }

    /// Uzantının paket içindeki yeri.
    static var extensionBundleURL: URL {
        Bundle.main.bundleURL
            .appendingPathComponent("Contents/Library/SystemExtensions", isDirectory: true)
            .appendingPathComponent(ParavanIPC.extensionBundleIdentifier + ".systemextension", isDirectory: true)
    }

    /// Bu derleme uzantı yükleyebilir mi? Ad-hoc imzada (takım kimliği yok) macOS ağ uzantısı yetkisini vermez;
    /// uygulama yalnızca gözlem kipinde çalışır.
    func unavailableReason() -> ExtensionUnavailableReason? {
        guard FileManager.default.fileExists(atPath: Self.extensionBundleURL.path) else { return .notBundled }
        guard AppInfo.teamIdentifier != nil else { return .unsignedBuild }
        let path = Bundle.main.bundlePath
        if !path.hasPrefix("/Applications/") && !path.hasPrefix(FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications").path) {
            return .notInApplications
        }
        return nil
    }

    func currentStatus() async -> ExtensionStatus {
        if let reason = unavailableReason() { return .unavailable(reason: reason) }
        if needsApproval { return .needsApproval }
        let manager = NEFilterManager.shared()
        do {
            try await manager.loadFromPreferences()
        } catch {
            return .failed(error.localizedDescription)
        }
        guard manager.providerConfiguration != nil else { return .notInstalled }
        return manager.isEnabled ? .running : .installedDisabled
    }

    func activate() async throws {
        needsApproval = false
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            self.continuation = continuation
            let request = OSSystemExtensionRequest.activationRequest(forExtensionWithIdentifier: ParavanIPC.extensionBundleIdentifier, queue: .main)
            request.delegate = self
            OSSystemExtensionManager.shared.submitRequest(request)
        }
    }

    func deactivate() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            self.continuation = continuation
            let request = OSSystemExtensionRequest.deactivationRequest(forExtensionWithIdentifier: ParavanIPC.extensionBundleIdentifier, queue: .main)
            request.delegate = self
            OSSystemExtensionManager.shared.submitRequest(request)
        }
    }

    /// İçerik süzgecini açar: yuva düzeyinde süzme, paket düzeyinde değil.
    func enableFilter(description: String) async throws {
        let manager = NEFilterManager.shared()
        try await manager.loadFromPreferences()
        if manager.providerConfiguration == nil {
            let configuration = NEFilterProviderConfiguration()
            configuration.filterSockets = true
            configuration.filterPackets = false
            manager.providerConfiguration = configuration
        }
        manager.localizedDescription = description
        manager.isEnabled = true
        try await manager.saveToPreferences()
    }

    func disableFilter() async throws {
        let manager = NEFilterManager.shared()
        try await manager.loadFromPreferences()
        guard manager.providerConfiguration != nil else { return }
        manager.isEnabled = false
        try await manager.saveToPreferences()
    }

    // MARK: OSSystemExtensionRequestDelegate

    func request(_ request: OSSystemExtensionRequest, actionForReplacingExtension existing: OSSystemExtensionProperties, withExtension ext: OSSystemExtensionProperties) -> OSSystemExtensionRequest.ReplacementAction {
        .replace
    }

    func requestNeedsUserApproval(_ request: OSSystemExtensionRequest) {
        needsApproval = true
        AppLog.shared.info(.filter, "System extension needs user approval in System Settings")
    }

    func request(_ request: OSSystemExtensionRequest, didFinishWithResult result: OSSystemExtensionRequest.Result) {
        needsApproval = false
        if result == .willCompleteAfterReboot {
            AppLog.shared.warning(.filter, "System extension will complete after reboot")
        }
        continuation?.resume()
        continuation = nil
    }

    func request(_ request: OSSystemExtensionRequest, didFailWithError error: any Error) {
        needsApproval = false
        continuation?.resume(throwing: ActivationError.failed(error.localizedDescription))
        continuation = nil
    }
}
