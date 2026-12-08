// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import ParavanCore

/// pf ile hedef bazında engellemenin durumu (Ayarlar › Güvenlik).
enum PacketFilterState: Equatable {
    /// Uygulanmadı.
    case off
    /// Yüklü ve kurallar güncel.
    case active(since: Date)
    /// Uygulandıktan sonra kurallar değişti.
    case outdated(since: Date)
    /// Mac yeniden başladı; pf kuralları silindi.
    case clearedByRestart
}

extension AppModel {
    // MARK: - pf ile hedef bazında engelleme

    var packetFilterState: PacketFilterState {
        guard settings.pfEnabled, let applied = settings.pfAppliedAt else { return .off }
        if let boot = PacketFilter.bootTime(), applied < boot { return .clearedByRestart }
        let key = PacketFilter.rulesKey(for: rules, activeProfile: activeProfileID)
        return key == settings.pfAppliedKey ? .active(since: applied) : .outdated(since: applied)
    }

    /// Alan adı çözümlemesi yapmadan önizleme: aktarılabilecek ve süreç kuralı olduğu için aktarılamayacak kural sayıları.
    var packetFilterPreview: (eligible: Int, processRules: Int) {
        // Sahte çözümleme: belgeleme aralığından bir adres (yerel ve ayrılmış adresler pf'ye aktarılmadığından 0.0.0.0 olmaz).
        let plan = PacketFilter.plan(for: rules, activeProfile: activeProfileID) { _ in ["192.0.2.1"] }
        return (plan.appliedRuleIDs.count, plan.skippedProcessRules)
    }

    /// Kullanıcı "pf ile Uygula"ya bastı: alan adları çözülür, kurallar yönetici parolasıyla yüklenir, gerekirse pf açılır.
    func applyPacketFilter() async {
        guard requireEditing() else { return }
        let rules = rules, profile = activeProfileID
        let plan = await Task.detached { PacketFilter.plan(for: rules, activeProfile: profile, resolve: PacketFilter.systemResolve) }.value
        // Bu açılışta zaten bir başvuru tutuluyorsa pf yeniden açılmaz (başvurular birikmesin).
        let holdsToken: Bool = {
            guard settings.pfToken > 0, let applied = settings.pfAppliedAt else { return false }
            return PacketFilter.bootTime().map { applied >= $0 } ?? false
        }()
        let command = PacketFilter.applyCommand(ruleText: plan.ruleText, enable: !holdsToken)
        guard let output = await runAsAdministrator(command) else { return }
        if !holdsToken { settings.pfToken = PacketFilter.parseToken(output) ?? 0 }
        settings.pfEnabled = true
        settings.pfAppliedAt = Date()
        settings.pfAppliedKey = PacketFilter.rulesKey(for: rules, activeProfile: profile)
        lastPacketFilterPlan = plan
        log.info(.filter, "pf rules applied: \(plan.appliedRuleIDs.count) rule(s), \(plan.addressCount) address(es), \(plan.unresolvedNames.count) unresolved")
        showToast(t(.pfAppliedToast, plan.appliedRuleIDs.count), systemImage: "shield.lefthalf.filled")
    }

    /// Paravan'ın pf kurallarını kaldırır ve pf başvurusunu bırakır.
    func removePacketFilter() async {
        guard requireEditing() else { return }
        let restarted = packetFilterState == .clearedByRestart
        if !restarted {
            guard await runAsAdministrator(PacketFilter.removeCommand(token: settings.pfToken > 0 ? settings.pfToken : nil)) != nil else { return }
        }
        settings.pfEnabled = false
        settings.pfToken = 0
        settings.pfAppliedAt = nil
        settings.pfAppliedKey = ""
        lastPacketFilterPlan = nil
        log.info(.filter, "pf rules removed")
        showToast(t(.pfRemovedToast), systemImage: "shield.slash")
    }

    /// Sabit `pfctl` komutunu `osascript` ile yönetici parolası sorarak çalıştırır. Vazgeçilirse sessizce nil; başka
    /// hatada hata gösterilir.
    func runAsAdministrator(_ command: String, failure: LKey = .pfFailed) async -> String? {
        let runner = CommandRunner(path: "/usr/bin/osascript")
        do {
            let result = try await runner.run(["-e", PacketFilter.administratorScript(command)], timeout: 180)
            if result.exitCode == 0 { return result.stdout }
            // -128: kullanıcı parola penceresini kapattı.
            if result.stderr.contains("-128") { return nil }
            log.error(.filter, "Privileged command failed", detail: result.stderr + result.stdout)
            showError(t(failure), detail: (result.stderr + result.stdout).trimmingCharacters(in: .whitespacesAndNewlines))
        } catch {
            log.error(.filter, "Privileged command could not be started", detail: String(describing: error))
            showError(t(failure), detail: error.localizedDescription)
        }
        return nil
    }
}
