// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Testing
@testable import ParavanCore

/// Arayüz dosyalarında dil tablosu yerine gömülü metin bulunmaz; simgeden ibaret düğmeler erişilebilirlik etiketi taşır.
@Suite struct HardcodedTextGuardTests {
    static let sourceFolders = ["Sources/Paravan"]
    static let untranslatableNames: Set<String> = ["Paravan", "https://…", "example.com", "www.example.com", "203.0.113.5", "203.0.113.0/24", "https://dns.example/dns-query", "dns.example", "203.0.113.1, 203.0.113.2", "intranet.example", "→", "–", "—"]

    private static let pattern = try! NSRegularExpression(
        pattern: #"(?:\b(?:Text|Label|Button|Toggle|Section|Picker|Menu|TextField|SecureField|ContentUnavailableView|LabeledContent|GroupBox|Tab)|\.(?:help|navigationTitle|navigationSubtitle|alert|confirmationDialog|accessibilityLabel))\(\s*"((?:[^"\\]|\\.)*)""#
    )

    static func visibleText(of literal: String) -> String {
        var result = ""
        var depth = 0
        var index = literal.startIndex
        while index < literal.endIndex {
            let character = literal[index]
            if character == "\\", literal.index(after: index) < literal.endIndex, literal[literal.index(after: index)] == "(" {
                depth += 1
                index = literal.index(index, offsetBy: 2)
                continue
            }
            if depth > 0 {
                if character == "(" { depth += 1 } else if character == ")" { depth -= 1 }
            } else {
                result.append(character)
            }
            index = literal.index(after: index)
        }
        return result
    }

    static func violations(in source: String) -> [String] {
        var found: [String] = []
        for line in source.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("//") { continue }
            let text = String(line)
            for match in pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                guard let range = Range(match.range(at: 1), in: text) else { continue }
                let literal = String(text[range])
                let visible = visibleText(of: literal).trimmingCharacters(in: .whitespaces)
                if visible.contains(where: \.isLetter), !untranslatableNames.contains(visible) {
                    found.append(trimmed)
                }
            }
        }
        return found
    }

    @Test func viewsHaveNoHardcodedText() throws {
        var report: [String] = []
        for folder in Self.sourceFolders {
            let url = packageRoot.appendingPathComponent(folder)
            let enumerator = try #require(FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil))
            for case let file as URL in enumerator where file.pathExtension == "swift" {
                let source = try String(contentsOf: file, encoding: .utf8)
                for violation in Self.violations(in: source) { report.append("\(file.lastPathComponent): \(violation)") }
            }
        }
        #expect(report.isEmpty, Comment(rawValue: "Dil tablosu yerine gömülü metin:\n" + report.joined(separator: "\n")))
    }

    @Test func guardCatchesLiteralsAndIgnoresAllowedPatterns() {
        #expect(Self.violations(in: #"Text("Kural Yok")"#).count == 1)
        #expect(Self.violations(in: #".help("Open rules")"#).count == 1)
        #expect(Self.violations(in: #"Text(settings.t(.appName))"#).isEmpty)
        #expect(Self.violations(in: #"Text("•")"#).isEmpty)
        #expect(Self.violations(in: #"Text("\(language.flag)  \(language.nativeName ?? settings.t(.languageSystem))")"#).isEmpty)
    }
}

@Suite struct AppLogTests {
    @Test func inMemoryLogKeepsCapacityAndNotifies() async {
        let log = AppLog(directory: nil, capacity: 3)
        let counter = Counter()
        let token = log.observe { counter.increment() }
        for index in 0..<5 { log.info(.filter, "message \(index)") }
        #expect(log.entries.count == 3 && log.entries.last?.message == "message 4")
        #expect(counter.value == 5)
        log.removeObserver(token)
        log.warning(.rules, "problem", detail: "detail")
        #expect(log.entries.last?.level == .warning && log.entries.last?.detail == "detail" && log.entries.last!.level.isProblem)
        log.clear()
        #expect(log.entries.isEmpty)
    }

    @Test func fileRoundTrip() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ParavanLog-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let log = AppLog(directory: folder)
        log.error(.dns, "tab\tand\nnewline", detail: "x\\y")
        let reopened = AppLog(directory: folder)
        #expect(reopened.entries.count == 1)
        #expect(reopened.entries.first?.message == "tab\tand\nnewline" && reopened.entries.first?.detail == "x\\y")
        #expect(AppLog.describe(CommandError.timedOut).kind == "system tool timed out")
        #expect(AppLog.isCancellation(CommandError.cancelled))
    }
}

@Suite struct AppUpdateTests {
    @Test func parsesReleaseAndRejectsForeignURLs() throws {
        let repo = "berkbb/paravan-mac-universal"
        let json = """
        {"tag_name":"v1.2.0","html_url":"https://github.com/\(repo)/releases/tag/v1.2.0","draft":false,"prerelease":false,
         "assets":[{"name":"Paravan-1.2.0.dmg","browser_download_url":"https://github.com/\(repo)/releases/download/v1.2.0/Paravan-1.2.0.dmg"},
                   {"name":"evil.dmg","browser_download_url":"https://evil.example/x.dmg"}]}
        """
        let release = try AppUpdateChecker.parse(Data(json.utf8), repository: repo)
        #expect(release.version == "1.2.0")
        #expect(release.downloadURL?.host == "github.com")
        let foreign = json.replacingOccurrences(of: "https://github.com/\(repo)/releases/tag/v1.2.0", with: "https://evil.example/")
        #expect(throws: AppUpdateChecker.CheckError.self) { try AppUpdateChecker.parse(Data(foreign.utf8), repository: repo) }
        #expect(AppUpdateChecker.isNewer("1.0.10", than: "1.0.9"))
        #expect(!AppUpdateChecker.isNewer("1.1", than: "1.1.0"))
    }

    @Test func checksumsAndDNSModel() {
        let parsed = UpdateChecksums.parse("0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef  Paravan-1.0.0.dmg\nbad line")
        #expect(parsed["Paravan-1.0.0.dmg"]?.count == 64 && parsed.count == 1)
        var dns = DNSEncryption()
        #expect(dns.isValid && dns.provider?.name == "Quad9")
        dns.providerID = DNSEncryption.customProviderID
        #expect(!dns.isValid)
        dns.customURL = "https://dns.example/dns-query"
        #expect(dns.isValid && dns.endpointDescription == "https://dns.example/dns-query")
        dns.transport = .tls
        #expect(!dns.isValid)
        dns.customHost = "dns.example"
        #expect(dns.isValid)
    }

    @Test func ipcRoundTrip() {
        let configuration = FilterConfiguration(rules: [Rule(process: .anyProcess, action: .deny)], operationMode: .silentDeny, alertTimeout: 30)
        let decoded = ParavanIPC.decode(FilterConfiguration.self, from: ParavanIPC.encode(configuration))
        #expect(decoded == configuration)
        let events: [FilterEvent] = [.sample(TrafficSample(date: Date(), bytesIn: 1, bytesOut: 2)), .rulesPruned([UUID()])]
        #expect(ParavanIPC.decode([FilterEvent].self, from: ParavanIPC.encode(events))?.count == 2)
        #expect(ParavanIPC.machServiceName(teamIdentifier: "ABC") == "ABC.com.babadogantech.paravan.extension")
    }
}

/// Gözlemci çağrılarını sayar (eşzamanlı kapanışta değişken yakalanamaz).
final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var value: Int { lock.withLock { count } }
    func increment() { lock.withLock { count += 1 } }
}

@Suite struct UpdateVerificationTests {
    @Test func releaseCarriesChecksumAndSignatureAssets() throws {
        let json = #"{"tag_name":"v1.2.0","html_url":"https://github.com/o/r/releases/tag/v1.2.0","assets":[{"name":"Paravan-1.2.0.dmg","browser_download_url":"https://github.com/o/r/releases/download/v1.2.0/Paravan-1.2.0.dmg"},{"name":"SHA256SUMS.txt","browser_download_url":"https://github.com/o/r/releases/download/v1.2.0/SHA256SUMS.txt"},{"name":"Paravan-1.2.0.dmg.relsig","browser_download_url":"https://github.com/o/r/releases/download/v1.2.0/Paravan-1.2.0.dmg.relsig"}]}"#
        let release = try AppUpdateChecker.parse(Data(json.utf8), repository: "o/r")
        #expect(release.checksumsURL?.lastPathComponent == "SHA256SUMS.txt")
        #expect(release.signatureURL?.lastPathComponent == "Paravan-1.2.0.dmg.relsig")
    }

    @Test func checksumVerification() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("paravan-update-\(UUID().uuidString).dmg")
        defer { try? FileManager.default.removeItem(at: file) }
        try Data("payload".utf8).write(to: file)
        let digest = try UpdateChecksums.sha256(of: file)
        #expect(try UpdateChecksums.verify(fileURL: file, name: "Paravan.dmg", checksumsText: "\(digest)  Paravan.dmg\n"))
        #expect(try !UpdateChecksums.verify(fileURL: file, name: "Paravan.dmg", checksumsText: "\(String(repeating: "0", count: 64))  Paravan.dmg\n"))
        #expect(try !UpdateChecksums.verify(fileURL: file, name: "Other.dmg", checksumsText: "\(digest)  Paravan.dmg\n"))
    }
}
