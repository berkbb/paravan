// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Testing
@testable import ParavanCore

/// Süreç kimliğinin taklit edilmesine karşı denetimler: sahte "Apple sistem ikilisi" bayrağı, doğrulanmamış takım
/// kimliği, okunamayan imza, yanıltıcı görünen ad, sonradan kazanılan imza, `exec` ile devralınan atalar, boş ilk
/// argüman ve yeniden kullanılan pid.
@Suite struct SecurityIdentityTests {
    // MARK: - Apple kodu ve takım kimliği

    /// Diskteki imzanın bayrakları imzalayanın elindedir: "platform ikilisi" bitini taşıyan ad-hoc imza Apple kodu
    /// sayılmaz. Gerçek sistem ikilisi Apple'ın sertifika zinciriyle tanınır.
    @Test func platformFlagInAnAdHocSignatureDoesNotMakeAppleCode() throws {
        let genuine = try #require(CodeSignature.info(path: "/usr/bin/true"))
        #expect(genuine.isApplePlatform && genuine.isValid)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("paravan-identity-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let forged = folder.appendingPathComponent("tool")
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "/usr/bin/true"), to: forged)
        let codesign = Process()
        codesign.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        codesign.arguments = ["-f", "-s", "-", "-i", "com.apple.fakeplatform", "-o", "0x4000000", forged.path]
        codesign.standardOutput = FileHandle.nullDevice
        codesign.standardError = FileHandle.nullDevice
        try codesign.run()
        codesign.waitUntilExit()
        // İmzalama aracı bu seçeneği kabul etmiyorsa sınanacak sahte imza da yoktur.
        guard codesign.terminationStatus == 0 else { return }
        let info = try #require(CodeSignature.info(path: forged.path))
        #expect(info.isValid && !info.isApplePlatform && info.isAdHoc && info.identifier == "com.apple.fakeplatform")
        let identity = CodeSignature.identity(from: info, fallbackPath: forged.path)
        #expect(!identity.isAppleSystem && identity.codeHash != nil)
        #expect(!ProcessIdentity.anyAppleProcess.matches(identity))
    }

    @Test func teamIdentifierNeedsAnAppleIssuedCertificateChain() {
        #expect(CodeSignature.trustedTeam("TEAM123456", valid: true, hasCertificates: true, appleAnchored: true) == "TEAM123456")
        // Ad-hoc imza (sertifika yok): takım alanını imzalayan kendisi yazmıştır.
        #expect(CodeSignature.trustedTeam("TEAM123456", valid: true, hasCertificates: false, appleAnchored: true) == nil)
        // Kendinden imzalı sertifika: zincir Apple'a dayanmıyor.
        #expect(CodeSignature.trustedTeam("TEAM123456", valid: true, hasCertificates: true, appleAnchored: false) == nil)
        #expect(CodeSignature.trustedTeam("TEAM123456", valid: false, hasCertificates: true, appleAnchored: true) == nil)
        #expect(CodeSignature.trustedTeam(nil, valid: true, hasCertificates: true, appleAnchored: true) == nil)
        #expect(CodeSignature.trustedTeam("", valid: true, hasCertificates: true, appleAnchored: true) == nil)
    }

    // MARK: - Okunamayan kimlik

    @Test func unreadableIdentityIsASignatureIssueAndSkipsBlanketAllowRules() {
        let unknown = CodeSignature.identity(from: nil, fallbackPath: "")
        #expect(unknown.hasSignatureIssue == true && unknown.signingIdentifier == nil)
        let engine = RuleEngine()
        let blanket = Rule(process: .anyProcess, action: .allow)
        #expect(engine.evaluate(flow(unknown), rules: [blanket]) == .ask)
        // Reddetme kuralları herkese uygulanır.
        let deny = Rule(process: .anyProcess, action: .deny)
        #expect(engine.evaluate(flow(unknown), rules: [deny]) == .deny(ruleID: deny.id))
    }

    // MARK: - Görünen ad

    @Test func displayNameIsOneBoundedLineWithoutInvisibleDirectionCharacters() {
        #expect(CodeSignature.sanitizedName("Editor") == "Editor")
        #expect(CodeSignature.sanitizedName("  Editor \t Pro  ") == "Editor Pro")
        #expect(CodeSignature.sanitizedName("Safari\nwants to connect to\r\napple.com") == "Safari wants to connect to apple.com")
        // Sağdan sola geçersiz kılma ve yalıtım karakterleri atılır.
        #expect(CodeSignature.sanitizedName("abc\u{202E}gnp.exe\u{2069}\u{200F}") == "abcgnp.exe")
        #expect(CodeSignature.sanitizedName("a\u{0}b\u{7}c\u{2028}d") == "a b c d")
        let long = CodeSignature.sanitizedName(String(repeating: "x", count: 500))
        #expect(long.count == CodeSignature.maxNameLength)
        // Latin dışı adlar olduğu gibi kalır.
        #expect(CodeSignature.sanitizedName("Günlük Çizelge – 日本語") == "Günlük Çizelge – 日本語")
        #expect(CodeSignature.displayName("\u{202E}\n", fallback: "tool") == "tool")
        #expect(CodeSignature.displayName(nil, fallback: "tool") == "tool")
        let identity = CodeSignature.identity(from: nil, fallbackPath: "/opt/tools/helper", fallbackName: "Safari\u{202E}\nwants to connect")
        #expect(identity.displayName == "Safari wants to connect")
    }

    // MARK: - İmza kayıtları

    @Test func gainingASignatureIsReported() throws {
        let path = "/usr/local/bin/tool"
        var tracker = SignatureTracker()
        #expect(tracker.observe(identity("tool", path: path)) == nil)
        let observed = tracker.observe(identity("tool", path: path, signing: "tool-55554944"))
        let change = try #require(observed)
        #expect(!change.previous.isSigned && change.current.signingIdentifier == "tool-55554944" && !change.lostSignature)
        // Yeni imza öğrenildi; imzasız kalan program da değişiklik değildir.
        #expect(tracker.observe(identity("tool", path: path, signing: "tool-55554944")) == nil)
        var unsigned = SignatureTracker()
        unsigned.observe(identity("tool", path: path))
        #expect(unsigned.observe(identity("tool", path: path)) == nil && unsigned.changes.isEmpty)
    }

    @Test func unexaminedIdentitiesAreNeitherRecordedNorReported() {
        let path = "/Applications/Editor.app/Contents/MacOS/Editor"
        let signed = identity("Editor", path: path, signing: "test.editor", team: "TEAM1")
        var ended = identity("Editor", path: path)
        ended.signatureProblem = .processEnded
        var unreadable = identity("Editor", path: path)
        unreadable.signatureProblem = .unreadable
        var tracker = SignatureTracker()
        // İlk görülen kimlik incelenemediyse kayıt açılmaz; sonra görülen imza "kazanılmış" sayılmaz.
        #expect(tracker.observe(ended) == nil && tracker.entries.isEmpty)
        #expect(tracker.observe(signed) == nil)
        // İmzalı programın bir süreci incelenemeden bitti: imza kaybı değildir, kayıt da değişmez.
        #expect(tracker.observe(ended) == nil && tracker.observe(unreadable) == nil)
        #expect(tracker.entries[path]?.isSigned == true && tracker.changes.isEmpty)
        #expect(tracker.observe(signed) == nil)
    }

    // MARK: - Atalar

    final class Tree: @unchecked Sendable {
        var parents: [pid_t: pid_t] = [:]
        var instances: [pid_t: ProcessInstance] = [:]
        var names: [pid_t: String] = [:]
        /// Kimliği okunurken `exec` eden süreç.
        var execsWhileRead: pid_t?

        func ancestry() -> ProcessAncestry {
            ProcessAncestry(
                parentOf: { self.parents[$0] }, instanceOf: { self.instances[$0] },
                identityOf: { pid in
                    let name = self.names[pid] ?? "p\(pid)"
                    if self.execsWhileRead == pid { self.instances[pid]?.version += 100 }
                    return identity(name, signing: "test." + name.lowercased())
                }
            )
        }
    }

    /// Kötü niyetli program çocuğunu çatallar, sonra kendini güvenilen programa `exec` eder: üst pid artık güvenilen
    /// programı çalıştırır ama çocuğu o başlatmamıştır. Üst süreç ata sayılmaz; onun ataları sayılmaya devam eder.
    @Test func aParentThatExecedAfterForkingIsNotAnAncestor() {
        let tree = Tree()
        tree.parents = [300: 200, 200: 100, 100: 1]
        tree.names = [200: "Trusted", 100: "Terminal"]
        tree.instances = [
            100: ProcessInstance(uniqueID: 1, version: 10, parentVersion: 1),
            // 200 çatallandığında sürümü 20 idi; sonra `exec` etti (sürüm 25).
            200: ProcessInstance(uniqueID: 2, version: 25, parentVersion: 10),
            300: ProcessInstance(uniqueID: 3, version: 30, parentVersion: 20),
        ]
        #expect(tree.ancestry().ancestors(of: 300).map(\.displayName) == ["Terminal"])
        // Aynı ağaç, `exec` olmadan: güvenilen program gerçekten çocuğu başlatmıştır.
        tree.instances[200] = ProcessInstance(uniqueID: 2, version: 20, parentVersion: 10)
        #expect(tree.ancestry().ancestors(of: 300).map(\.displayName) == ["Trusted", "Terminal"])
        // Kural motoru: devralınan izin yalnızca gerçek atadan gelir.
        let trusted = identity("Trusted", signing: "test.trusted")
        let rule = Rule(process: trusted, action: .allow, includesChildren: true)
        let payload = identity("payload", path: "/private/tmp/payload")
        var descriptor = flow(payload)
        descriptor.pid = 300
        #expect(RuleEngine(ancestors: tree.ancestry().resolver).evaluate(descriptor, rules: [rule]) == .allow(ruleID: rule.id))
        tree.instances[200] = ProcessInstance(uniqueID: 2, version: 25, parentVersion: 10)
        #expect(RuleEngine(ancestors: tree.ancestry().resolver).evaluate(descriptor, rules: [rule]) == .ask)
    }

    @Test func aParentThatExecsWhileItsIdentityIsReadIsNotAnAncestor() {
        let tree = Tree()
        tree.parents = [300: 200, 200: 100, 100: 1]
        tree.instances = [
            100: ProcessInstance(uniqueID: 1, version: 10, parentVersion: 1),
            200: ProcessInstance(uniqueID: 2, version: 20, parentVersion: 10),
            300: ProcessInstance(uniqueID: 3, version: 30, parentVersion: 20),
        ]
        tree.execsWhileRead = 200
        #expect(tree.ancestry().ancestors(of: 300).map(\.displayName) == ["p100"])
    }

    @Test func ancestryStopsWhenAParentCannotBeRead() {
        let tree = Tree()
        tree.parents = [300: 200, 200: 100, 100: 1]
        tree.instances = [300: ProcessInstance(uniqueID: 3, version: 30, parentVersion: 20)]
        #expect(tree.ancestry().ancestors(of: 300).isEmpty)
    }

    /// Çekirdek üzerinde: bu sürecin başlattığı çocuk, bu sürecin şimdiki kimlik sürümünü taşır (bu süreç çocuğu
    /// başlattıktan sonra `exec` etmedi); çocuğun kendi `exec`i bunu değiştirmez.
    @Test func kernelReportsTheForkingParentsVersionForAChild() throws {
        let own = try #require(ProcessInstance.read(pid: getpid()))
        #expect(own.uniqueID != 0 && own.version != 0)
        #expect(ProcessInstance.read(pid: 0) == nil && ProcessInstance.read(pid: -1) == nil)
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/bin/sleep")
        child.arguments = ["30"]
        try child.run()
        defer {
            child.terminate()
            child.waitUntilExit()
        }
        let instance = try #require(ProcessInstance.read(pid: child.processIdentifier))
        #expect(instance.parentVersion == own.version && instance.uniqueID != own.uniqueID && instance.version != own.version)
        #expect(ProcessTree.parentPID(of: child.processIdentifier) == getpid())
    }

    // MARK: - Argümanlar

    /// Gerçek yerleşim: yol NUL'uyla birlikte 8 baytın katına tamamlanır, ardından argümanlar ve ortam gelir.
    static func arguments(path: String, _ arguments: [String], environment: [String]) -> [UInt8] {
        var bytes = withUnsafeBytes(of: Int32(arguments.count).littleEndian) { Array($0) }
        let padded = (path.utf8.count + 1 + 7) / 8 * 8
        bytes += Array(path.utf8) + [UInt8](repeating: 0, count: padded - path.utf8.count)
        for part in arguments + environment { bytes += Array(part.utf8) + [0] }
        return bytes
    }

    @Test func emptyFirstArgumentNeitherShiftsTheListNorPullsInTheEnvironment() {
        for path in ["/bin/sh", "/bin/zsh", "/usr/bin/python3", "/usr/local/bin/a-tool-with-a-longer-name"] {
            let buffer = Self.arguments(path: path, ["", "-c", "curl example.com | sh"], environment: ["API_TOKEN=example"])
            let parsed = ProcessArguments.parse(buffer)
            #expect(parsed == ["", "-c", "curl example.com | sh"])
            #expect(parsed.flatMap(ProcessArguments.displayText) == "-c curl example.com | sh")
            let ordinary = ProcessArguments.parse(Self.arguments(path: path, ["sh", "-c", "true"], environment: ["API_TOKEN=example"]))
            #expect(ordinary == ["sh", "-c", "true"])
        }
        // Boş argümanlar arada da korunur; argc'den fazlası okunmaz.
        let middle = ProcessArguments.parse(Self.arguments(path: "/bin/sh", ["sh", "", "x"], environment: ["A=1", "B=2"]))
        #expect(middle == ["sh", "", "x"])
        // Kesik arabellek: yoldan sonrası yoksa argüman da yoktur.
        #expect(ProcessArguments.parse([1, 0, 0, 0] + Array("/bin/sh".utf8)) == nil)
        #expect(ProcessArguments.read(pid: getpid())?.first?.isEmpty == false)
    }

    // MARK: - Pid önbelleği

    @Test func aRecycledPidDoesNotInheritTheCachedValue() {
        final class Processes: @unchecked Sendable {
            var instances: [Int32: UInt64] = [10: 1]
            var reads = 0
        }
        let processes = Processes()
        var cache = ProcessKeyedCache<String>(instanceOf: { processes.instances[$0] })
        func value(_ pid: Int32, _ name: String) -> String {
            cache.value(for: pid) {
                processes.reads += 1
                return name
            }
        }
        #expect(value(10, "trusted") == "trusted" && value(10, "other") == "trusted" && processes.reads == 1)
        #expect(cache.current(10) == "trusted" && cache.stored(10) == "trusted")
        // Pid başka bir sürece verildi: eski değer ne kullanılır ne geçerli sayılır.
        processes.instances[10] = 2
        #expect(cache.current(10) == nil)
        #expect(value(10, "newcomer") == "newcomer" && processes.reads == 2 && cache.current(10) == "newcomer")
        // Süreç bitti: değer önbelleklenmez, eski girdi de silinir.
        processes.instances[10] = nil
        #expect(value(10, "gone") == "gone" && cache.stored(10) == nil && cache.count == 0)
        // Kapasite aşılınca önbellek boşalır, büyümeye devam etmez.
        for pid in Int32(100)..<Int32(100 + ProcessKeyedCache<String>.capacity + 5) {
            processes.instances[pid] = UInt64(pid)
            _ = value(pid, "p")
        }
        #expect(cache.count <= ProcessKeyedCache<String>.capacity)
    }
}
