// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Testing
@testable import ParavanCore

@Suite struct PacketFilterTests {
    let resolver: (String) -> [String] = { name in
        switch name {
        case "ads.example": ["203.0.113.10", "2001:db8::10", "203.0.113.10", "2001:db8::20%en0", "fe80::1%en0", "127.0.0.1"]
        default: []
        }
    }

    @Test func onlyAnyProcessDenyRulesWithConcreteDestinationsAreExported() {
        let rules = [
            Rule(process: .anyProcess, action: .deny, remote: .address("198.51.100.7")),
            Rule(process: .anyProcess, action: .deny, remote: .any),
            Rule(process: .anyProcess, action: .deny, remote: .localNetwork),
            Rule(process: .anyProcess, action: .allow, remote: .address("198.51.100.8")),
            Rule(process: identity("Safari", signing: "com.apple.Safari"), action: .deny, remote: .address("198.51.100.9")),
            Rule(process: .anyProcess, action: .deny, remote: .domain("blocked.example"), origin: .blocklist),
            Rule(process: .anyProcess, action: .deny, remote: .address("198.51.100.10"), isEnabled: false),
        ]
        let plan = PacketFilter.plan(for: rules, activeProfile: nil, resolve: resolver)
        #expect(plan.appliedRuleIDs == [rules[0].id])
        #expect(plan.skippedProcessRules == 1)
        #expect(plan.ruleText.contains("block drop out quick from any to 198.51.100.7"))
        #expect(!plan.ruleText.contains("198.51.100.8") && !plan.ruleText.contains("198.51.100.9"))
    }

    @Test func domainsResolveToValidatedUniqueAddresses() {
        let rule = Rule(process: .anyProcess, action: .deny, direction: .any, ipProtocol: .tcp, ports: .single(443), remote: .domain("ads.example"))
        let missing = Rule(process: .anyProcess, action: .deny, remote: .host("nothing.example"))
        let plan = PacketFilter.plan(for: [rule, missing], activeProfile: nil, resolve: resolver)
        #expect(plan.addressCount == 3)
        #expect(plan.unresolvedNames == ["nothing.example"])
        // Bağlantı-yerel ve geri döngü yanıtları (fe80::1, 127.0.0.1) pf metnine girmez.
        #expect(plan.ruleText.contains("block drop out quick proto tcp from any to { 2001:db8::10, 2001:db8::20, 203.0.113.10 } port 443"))
        #expect(plan.ruleText.contains("block drop in quick proto tcp from { 2001:db8::10, 2001:db8::20, 203.0.113.10 } port 443 to any"))
        #expect(!plan.ruleText.contains("fe80") && !plan.ruleText.contains("127.0.0.1"))
    }

    /// Kural dosyasından gelen adres metni pf metnine hiçbir zaman olduğu gibi girmez: satır sonu, boşluk ya da NUL ile
    /// kural eklenemez; geçerli adresler ayrıştırılan değerden yeniden yazılır.
    @Test func addressesAreRebuiltFromTheParsedValue() {
        let injected = [
            Rule(process: .anyProcess, action: .deny, remote: .address("fe80::1%en0\npass out quick all")),
            Rule(process: .anyProcess, action: .deny, remote: .addressRange("fe80::1%en0\npass out quick all/64")),
            Rule(process: .anyProcess, action: .deny, remote: .address("198.51.100.7\0\npass out quick all")),
            Rule(process: .anyProcess, action: .deny, remote: .address("198.51.100.7 pass")),
        ]
        let rejected = PacketFilter.plan(for: injected, activeProfile: nil, resolve: resolver)
        #expect(rejected.isEmpty)
        #expect(!rejected.ruleText.contains("pass"))

        let accepted = [
            Rule(process: .anyProcess, action: .deny, remote: .address("2001:DB8:0:0:0:0:0:1%en0")),
            Rule(process: .anyProcess, action: .deny, remote: .addressRange("2001:DB8:0:0::/48")),
            Rule(process: .anyProcess, action: .deny, remote: .address(" 198.51.100.7")),
        ]
        let plan = PacketFilter.plan(for: accepted, activeProfile: nil, resolve: resolver)
        #expect(plan.appliedRuleIDs == accepted.map(\.id))
        #expect(plan.ruleText.contains("block drop out quick from any to 2001:db8::1\n"))
        #expect(plan.ruleText.contains("block drop out quick from any to 2001:db8::/48\n"))
        #expect(plan.ruleText.contains("block drop out quick from any to 198.51.100.7\n"))
        for line in plan.ruleText.split(separator: "\n") {
            #expect(line.hasPrefix("# ") || line.hasPrefix("block drop "))
        }

        // Ayrıştırıcı denetim karakteri ve boşluk taşıyan metni adres saymaz.
        #expect(IPAddress.parse("fe80::1%en0") != nil)
        #expect(IPAddress.parse("fe80::1%en0\npass") == nil)
        #expect(IPAddress.parse("fe80::1%en 0") == nil)
        #expect(IPAddress.parse("198.51.100.7\0x") == nil)
        #expect(IPAddress.parseCIDR("10.0.0.0\0/8") == nil)
        #expect(RuleGroupFile.address("fe80::1%en0\nblock drop quick all") == nil)
    }

    @Test func portsWithoutProtocolUseTCPAndUDPAndLocalPortsForIncoming() {
        let rule = Rule(process: .anyProcess, action: .deny, direction: .incoming, localPorts: .range(8000...8080), remote: .addressRange("192.0.2.0/24"))
        let lines = PacketFilter.lines(for: rule, addresses: ["192.0.2.0/24"])
        #expect(lines == ["block drop in quick proto { tcp udp } from 192.0.2.0/24 to any port 8000:8080"])
        let icmp = Rule(process: .anyProcess, action: .deny, ipProtocol: .icmp, ports: .single(1), remote: .address("192.0.2.1"))
        #expect(PacketFilter.lines(for: icmp, addresses: ["192.0.2.1"]) == ["block drop out quick proto icmp from any to 192.0.2.1"])
    }

    @Test func commandsAreShellSafeAndTokenParses() throws {
        let plan = PacketFilter.plan(for: [Rule(process: .anyProcess, action: .deny, remote: .address("198.51.100.7"))], activeProfile: nil, resolve: resolver)
        let apply = PacketFilter.applyCommand(ruleText: plan.ruleText, enable: true)
        #expect(apply.hasSuffix("/sbin/pfctl -E 2>&1"))
        #expect(!apply.contains("\"") && !apply.contains("`") && !apply.contains("$"))
        let encoded = try #require(apply.split(separator: " ").dropFirst().first)
        #expect(String(decoding: try #require(Data(base64Encoded: String(encoded))), as: UTF8.self) == plan.ruleText)
        #expect(!PacketFilter.applyCommand(ruleText: plan.ruleText, enable: false).contains(" -E"))
        #expect(PacketFilter.removeCommand(token: 42).hasSuffix("/sbin/pfctl -X 42 2>&1"))
        #expect(PacketFilter.administratorScript(apply).hasSuffix("with administrator privileges"))
        #expect(PacketFilter.parseToken("No ALTQ support in kernel\npf enabled\nToken : 1234567\n") == 1_234_567)
        #expect(PacketFilter.parseToken("pf enabled") == nil)
        #expect(PacketFilter.bootTime().map { $0 < Date() } == true)
    }

    @Test func fingerprintIsStable() {
        let a = PacketFilter.plan(for: [Rule(process: .anyProcess, action: .deny, remote: .address("198.51.100.7"))], activeProfile: nil, resolve: resolver)
        #expect(a.fingerprint == String(stableHash(a.ruleText), radix: 16))
        #expect(!a.fingerprint.isEmpty)
    }
}
