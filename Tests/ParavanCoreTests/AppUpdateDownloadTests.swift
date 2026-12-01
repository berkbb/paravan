// SPDX-License-Identifier: GPL-3.0-only
import CryptoKit
import Foundation
import Testing
@testable import ParavanCore

private let repository = "berkbb/paravan-mac-universal"

private func releaseJSON(tag: String, assets: [String]) -> Data {
    let assetObjects = assets.map {
        ["name": $0, "browser_download_url": "https://github.com/\(repository)/releases/download/\(tag)/\($0)"]
    }
    let object: [String: Any] = [
        "tag_name": tag, "html_url": "https://github.com/\(repository)/releases/tag/\(tag)",
        "draft": false, "prerelease": false, "assets": assetObjects,
    ]
    return try! JSONSerialization.data(withJSONObject: object)
}

@Test func parseFindsTheSignatureAndChecksumAssets() throws {
    let release = try AppUpdateChecker.parse(
        releaseJSON(tag: "v9.9.0", assets: ["Paravan-9.9.0.dmg", "Paravan-9.9.0.dmg.sig", "SHA256SUMS.txt"]),
        repository: repository
    )
    #expect(release.downloadURL?.lastPathComponent == "Paravan-9.9.0.dmg")
    #expect(release.signatureURL?.lastPathComponent == "Paravan-9.9.0.dmg.sig")
    #expect(release.checksumsURL?.lastPathComponent == "SHA256SUMS.txt")
    #expect(release.canDownloadAndVerify)

    let bare = try AppUpdateChecker.parse(releaseJSON(tag: "v9.9.0", assets: ["Paravan-9.9.0.dmg"]), repository: repository)
    #expect(bare.signatureURL == nil && bare.checksumsURL == nil)
    #expect(!bare.canDownloadAndVerify)
    // Yalnızca SHA256SUMS.txt yayımlayan sürüm uygulama içinde indirilmez: Ed25519 imzası zorunludur.
    let unsigned = try AppUpdateChecker.parse(releaseJSON(tag: "v9.9.0", assets: ["Paravan-9.9.0.dmg", "SHA256SUMS.txt"]), repository: repository)
    #expect(unsigned.checksumsURL != nil && unsigned.signatureURL == nil)
    #expect(!unsigned.canDownloadAndVerify)
}

/// Ağ yerine sabit yanıtlar döndürür; yalnızca `updateDownloadIsVerifiedBeforeItReachesTheDestination` kullanır.
private final class MockUpdateURLProtocol: URLProtocol {
    nonisolated(unsafe) static var responses: [URL: (status: Int, body: Data)] = [:]
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!
        let entry = Self.responses[url] ?? (404, Data())
        let response = HTTPURLResponse(url: url, statusCode: entry.status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: entry.body)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@Test func updateDownloadIsVerifiedBeforeItReachesTheDestination() async throws {
    let key = Curve25519.Signing.PrivateKey()
    let publicKey = key.publicKey.rawRepresentation.base64EncodedString()
    let payload = Data("paravan-verified-dmg-payload".utf8)
    let signature = Data(try key.signature(for: payload).base64EncodedString().utf8)
    let digest = SHA256.hash(data: payload).map { String(format: "%02x", $0) }.joined()
    let checksums = Data("\(digest)  Paravan-9.9.0.dmg\n".utf8)

    let base = "https://github.com/\(repository)/releases/download/v9.9.0/"
    let dmgURL = URL(string: base + "Paravan-9.9.0.dmg")!
    let sigURL = URL(string: base + "Paravan-9.9.0.dmg.sig")!
    let sumURL = URL(string: base + "SHA256SUMS.txt")!
    let full = AppRelease(version: "9.9.0", pageURL: dmgURL, downloadURL: dmgURL, checksumsURL: sumURL, signatureURL: sigURL)

    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [MockUpdateURLProtocol.self]
    let session = URLSession(configuration: configuration)
    let destination = FileManager.default.temporaryDirectory.appendingPathComponent("paravan-update-test-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: destination) }
    let finalPath = destination.appendingPathComponent("Paravan-9.9.0.dmg").path

    func verify(_ release: AppRelease, key: String? = publicKey) async throws -> VerifiedUpdateResult {
        try await AppUpdateChecker.downloadAndVerify(
            release: release, destinationDirectory: destination, publicKeyOverride: key, session: session
        )
    }
    func expectRejected(_ expected: AppUpdateChecker.VerifiedDownloadError?, _ release: AppRelease, key: String? = publicKey) async {
        try? FileManager.default.removeItem(at: destination)
        do {
            _ = try await verify(release, key: key)
            Issue.record("the download was accepted")
        } catch let error as AppUpdateChecker.VerifiedDownloadError {
            if let expected { #expect(error == expected) }
        } catch {
            Issue.record("unexpected error: \(error)")
        }
        // Doğrulanmayan dosya hedef klasöre hiç ulaşmamalı.
        #expect(!FileManager.default.fileExists(atPath: finalPath))
    }

    // Geçerli SHA-256 + Ed25519
    MockUpdateURLProtocol.responses = [dmgURL: (200, payload), sigURL: (200, signature), sumURL: (200, checksums)]
    let verified = try await verify(full)
    #expect(verified.signatureVerified && verified.checksumVerified)
    #expect(verified.sha256 == digest)
    #expect(try Data(contentsOf: verified.fileURL) == payload)

    // Değiştirilmiş arşiv: özet tutmaz.
    MockUpdateURLProtocol.responses[dmgURL] = (200, Data("tampered".utf8))
    await expectRejected(nil, full)
    // Özet dosyası da saldırganın elindeyse imza yine reddeder.
    let tamperedDigest = SHA256.hash(data: Data("tampered".utf8)).map { String(format: "%02x", $0) }.joined()
    MockUpdateURLProtocol.responses[sumURL] = (200, Data("\(tamperedDigest)  Paravan-9.9.0.dmg\n".utf8))
    await expectRejected(.signatureInvalid, full)

    // Başka bir anahtarla atılmış imza ve gömülü anahtarın eksikliği.
    MockUpdateURLProtocol.responses = [dmgURL: (200, payload), sigURL: (200, signature), sumURL: (200, checksums)]
    await expectRejected(.signatureInvalid, full, key: Curve25519.Signing.PrivateKey().publicKey.rawRepresentation.base64EncodedString())
    await expectRejected(.missingPublicKey, full, key: "")

    // Özet tablosunda dosya yoksa, HTTP hatasında ve doğrulama dosyası hiç yoksa indirme reddedilir.
    MockUpdateURLProtocol.responses[sumURL] = (200, Data("\(digest)  Other.dmg\n".utf8))
    await expectRejected(.checksumMismatch(expected: "missing", actual: digest), full)
    MockUpdateURLProtocol.responses[sumURL] = (200, checksums)
    MockUpdateURLProtocol.responses[sigURL] = (500, Data())
    await expectRejected(.downloadFailed(500), full)
    MockUpdateURLProtocol.responses[dmgURL] = (404, Data())
    await expectRejected(.downloadFailed(404), full)
    await expectRejected(.missingVerificationMetadata, AppRelease(version: "9.9.0", pageURL: dmgURL, downloadURL: dmgURL))
    // İmzasız sürüm, özeti tutsa bile reddedilir (özet dosyası arşivle aynı yerden gelir; tek başına kanıt değildir).
    MockUpdateURLProtocol.responses = [dmgURL: (200, payload), sumURL: (200, checksums)]
    await expectRejected(.missingVerificationMetadata, AppRelease(version: "9.9.0", pageURL: dmgURL, downloadURL: dmgURL, checksumsURL: sumURL))
    // Yalnızca imza yayımlayan sürüm kabul edilir.
    MockUpdateURLProtocol.responses = [dmgURL: (200, payload), sigURL: (200, signature)]
    let signedOnly = try await verify(AppRelease(version: "9.9.0", pageURL: dmgURL, downloadURL: dmgURL, signatureURL: sigURL))
    #expect(signedOnly.signatureVerified && !signedOnly.checksumVerified)
    await expectRejected(.noDownloadURL, AppRelease(version: "9.9.0", pageURL: dmgURL, downloadURL: nil, signatureURL: sigURL))
}
