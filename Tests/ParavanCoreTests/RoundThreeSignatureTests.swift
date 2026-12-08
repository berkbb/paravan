// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Security
import Testing
@testable import ParavanCore

/// Üçüncü inceleme turu: dosya özeti önbelleği, paketli imzasız programların özeti, biten süreç, kodun kendi paketi.
@Suite struct RoundThreeSignatureTests {
    private func temporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("r3sig-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// İmzasız (betik) ana yürütülebilir dosyalı bir uygulama paketi.
    private func unsignedBundle(in folder: URL, name: String, identifier: String, script: String) throws -> (bundle: URL, executable: URL) {
        let bundle = folder.appendingPathComponent(name + ".app")
        let macOS = bundle.appendingPathComponent("Contents/MacOS")
        try FileManager.default.createDirectory(at: macOS, withIntermediateDirectories: true)
        let info: [String: Any] = ["CFBundleIdentifier": identifier, "CFBundleExecutable": name, "CFBundleName": name, "CFBundlePackageType": "APPL"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: bundle.appendingPathComponent("Contents/Info.plist"))
        let executable = macOS.appendingPathComponent(name)
        try Data(("#!/bin/sh\n" + script + "\n").utf8).write(to: executable)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
        return (bundle, executable)
    }

    // MARK: D-5

    @Test func sameSizeReplacementWithRestoredModificationTimeIsHashedAgain() throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let target = folder.appendingPathComponent("tool").path
        try Data(repeating: 0x41, count: 4096).write(to: URL(fileURLWithPath: target))
        let first = try #require(FileDigest.sha256(path: target))
        var status = stat()
        #expect(stat(target, &status) == 0)
        let times = [status.st_atimespec, status.st_mtimespec]
        // Aynı boyutta başka içerik yerinde yazılır, değişiklik tarihi eski değerine geri konur.
        let descriptor = open(target, O_WRONLY)
        let replacement = [UInt8](repeating: 0x42, count: 4096)
        #expect(write(descriptor, replacement, replacement.count) == replacement.count)
        close(descriptor)
        times.withUnsafeBufferPointer { _ = utimensat(AT_FDCWD, target, $0.baseAddress, 0) }
        var after = stat()
        #expect(stat(target, &after) == 0 && after.st_mtimespec.tv_sec == status.st_mtimespec.tv_sec && after.st_mtimespec.tv_nsec == status.st_mtimespec.tv_nsec)
        let second = try #require(FileDigest.sha256(path: target))
        #expect(second != first)
        #expect(FileDigest.fingerprint(path: target) != nil && FileDigest.fingerprint(path: folder.appendingPathComponent("none").path) == nil)
        // Klasörün özeti yoktur.
        #expect(FileDigest.sha256(path: folder.path) == nil)
    }

    // MARK: B-1

    @Test func unsignedBundledProgramIsPinnedToItsMainExecutable() throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let real = try unsignedBundle(in: folder, name: "Real", identifier: "com.example.shared", script: "echo real")
        let impostor = try unsignedBundle(in: folder, name: "Impostor", identifier: "com.example.shared", script: "echo impostor")
        let expected = try #require(FileDigest.sha256(path: real.executable.path))
        // Kural: kullanıcının seçtiği yürütülebilir dosyadan; çalışan süreç ise paketin kendisinden de okunabilir.
        let ruleIdentity = CodeSignature.identity(from: CodeSignature.info(path: real.executable.path), fallbackPath: real.executable.path)
        let running = CodeSignature.identity(from: CodeSignature.info(path: real.bundle.path), fallbackPath: real.bundle.path)
        #expect(ruleIdentity.signingIdentifier == nil && ruleIdentity.bundleIdentifier == "com.example.shared")
        #expect(ruleIdentity.fileHash == expected && running.fileHash == expected)
        let other = CodeSignature.identity(from: CodeSignature.info(path: impostor.executable.path), fallbackPath: impostor.executable.path)
        #expect(other.bundleIdentifier == "com.example.shared" && other.fileHash != nil && other.fileHash != expected)
        #expect(ruleIdentity.matches(running))
        #expect(!ruleIdentity.matches(other))
        // Özeti olmayan eski kurallar eskisi gibi paket kimliğiyle eşleşir (toplu uyuşmazlık olmaz).
        var legacy = ruleIdentity
        legacy.fileHash = nil
        #expect(legacy.matches(running) && legacy.matches(other))
    }

    // MARK: B-7

    @Test func aProcessThatEndsDuringTheLookupIsNotASignatureChange() throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sleep")
        process.arguments = ["30"]
        try process.run()
        var code: SecCode?
        let attributes = [kSecGuestAttributePid: process.processIdentifier] as CFDictionary
        #expect(SecCodeCopyGuestWithAttributes(nil, attributes, [], &code) == errSecSuccess)
        let dynamic = try #require(code)
        var staticCode: SecStaticCode?
        #expect(SecCodeCopyStaticCode(dynamic, [], &staticCode) == errSecSuccess)
        let onDisk = try #require(staticCode)
        #expect(CodeSignature.info(staticCode: onDisk, dynamic: dynamic)?.isApplePlatform == true)
        process.terminate()
        process.waitUntilExit()
        // Biten süreç: kimlik okunamadı (nil), "kütüphaneyle geçersizleşmiş" ya da "Apple kökü değil" değil.
        #expect(CodeSignature.info(staticCode: onDisk, dynamic: dynamic) == nil)
        #expect(CodeSignature.isProcessGone(errSecCSNoSuchCode) && !CodeSignature.isProcessGone(errSecCSUnsigned))
        // Çağıranın işaretlediği "süreç bitti" kimliği imza kayıtlarına girmez.
        var identity = CodeSignature.identity(from: nil, fallbackPath: "/bin/sleep")
        identity.signatureProblem = .processEnded
        var tracker = SignatureTracker()
        tracker.observe(ProcessIdentity(path: "/bin/sleep", signingIdentifier: "com.apple.sleep", displayName: "sleep", isAppleSystem: true))
        #expect(tracker.observe(identity) == nil && tracker.changes.isEmpty)
    }

    // MARK: D-4

    @Test func nameComesFromTheCodesOwnBundleNotFromAnOuterBundle() throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let outer = folder.appendingPathComponent("Updater.app")
        let helpers = outer.appendingPathComponent("Contents/Helpers")
        try FileManager.default.createDirectory(at: helpers, withIntermediateDirectories: true)
        let info: [String: Any] = ["CFBundleIdentifier": "example.updater", "CFBundleDisplayName": "Software Update"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: outer.appendingPathComponent("Contents/Info.plist"))
        let tool = helpers.appendingPathComponent("tool")
        try FileManager.default.copyItem(atPath: "/usr/bin/xmllint", toPath: tool.path)
        let signature = try #require(CodeSignature.info(path: tool.path))
        let identity = CodeSignature.identity(from: signature, fallbackPath: tool.path)
        #expect(signature.path == tool.path && identity.displayName == "tool")
        #expect(CodeSignature.ownBundle(of: tool.path) == nil)
        // Paketin ana yürütülebilir dosyası ve paket klasörü aynı pakete çıkar.
        let app = try unsignedBundle(in: folder, name: "Own", identifier: "com.example.own", script: "true")
        #expect(CodeSignature.ownBundle(of: app.executable.path)?.url.path == app.bundle.path)
        #expect(CodeSignature.ownBundle(of: app.bundle.path)?.name == "Own")
    }

    @Test func policyTextsAreSingleLineAndCapped() throws {
        let long = String(repeating: "a", count: 2_000)
        let dictionary: [String: Any] = [
            "ApplicationDescription": "First line\nsecond\u{202E}line\u{200B}" + long,
            "DeveloperName": "  Dev\n\tName  " + long,
            "Connections": [["Host": "a.example, b.example\n", "Purpose": "Sync\r\nnow", "DenyConsequences": "\u{0007}Stops"]],
            "Services": [["Name": "Svc\nName", "Purpose": "x"]],
        ]
        let policy = try #require(InternetAccessPolicy.parse(dictionary))
        #expect(policy.applicationDescription.hasPrefix("First line secondline"))
        #expect(policy.applicationDescription.count == InternetAccessPolicy.textLimit)
        #expect(policy.developerName?.hasPrefix("Dev Name") == true && policy.developerName?.count == CodeSignature.maxNameLength)
        #expect(policy.connections.first?.hosts == ["a.example", "b.example"] && policy.connections.first?.purpose == "Sync now")
        #expect(policy.connections.first?.denyConsequences == "Stops" && policy.services.first?.name == "Svc Name")
        #expect(!policy.applicationDescription.contains("\n") && !policy.applicationDescription.unicodeScalars.contains { $0.value == 0x202E || $0.value == 0x200B })
        #expect(CodeSignature.sanitizedText("a\nb", limit: 2) == "a ")
    }
}
