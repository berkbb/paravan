// SPDX-License-Identifier: GPL-3.0-only
import CryptoKit
import Foundation

/// GitHub Releases'teki bir Paravan sürümü.
public struct AppRelease: Sendable, Equatable {
    public let version: String
    public let pageURL: URL
    /// .dmg varsa onun, yoksa .zip'in doğrudan indirme adresi.
    public let downloadURL: URL?
    /// `SHA256SUMS.txt` (yayımlandıysa indirilen dosya bununla da doğrulanır; tek başına yetmez).
    public let checksumsURL: URL?
    /// Sürüme bağlı Ed25519 imzası (`<dosya>.relsig`); uygulama içi indirme için zorunludur. Yalnızca dosya baytlarını
    /// kapsayan eski `<dosya>.sig` kurulu eski sürümler içindir ve burada imza sayılmaz.
    public let signatureURL: URL?

    public init(version: String, pageURL: URL, downloadURL: URL?, checksumsURL: URL? = nil, signatureURL: URL? = nil) {
        self.version = version
        self.pageURL = pageURL
        self.downloadURL = downloadURL
        self.checksumsURL = checksumsURL
        self.signatureURL = signatureURL
    }

    /// Sürüm uygulama içinde indirilip doğrulanabilir mi? (indirme adresi ve Ed25519 imzası; özet dosyası arşivle aynı
    /// yerden geldiği için tek başına doğrulama sayılmaz)
    public var canDownloadAndVerify: Bool {
        downloadURL != nil && signatureURL != nil
    }
}

/// Uygulamanın kendi indirdiği ve doğruladığı sürüm dosyası.
public struct VerifiedUpdateResult: Sendable, Equatable {
    public let fileURL: URL
    public let sha256: String
    public let signatureVerified: Bool
    public let checksumVerified: Bool

    public init(fileURL: URL, sha256: String, signatureVerified: Bool, checksumVerified: Bool) {
        self.fileURL = fileURL
        self.sha256 = sha256
        self.signatureVerified = signatureVerified
        self.checksumVerified = checksumVerified
    }
}

/// Paravan'ın kendi güncellemesini GitHub Releases üzerinden denetler.
/// Uygulama ad-hoc imzalı olduğu için kendini kurmaz; kullanıcıya indirme bağlantısı gösterilir.
public enum AppUpdateChecker {
    public enum CheckError: Error, Equatable, Sendable {
        /// Depo özel ya da henüz sürüm yok (GitHub 404 döndürür).
        case noReleases
        case badResponse(Int)
        case invalidData
    }

    public enum VerifiedDownloadError: Error, Equatable, Sendable, LocalizedError {
        case noDownloadURL
        case downloadFailed(Int)
        case missingPublicKey
        case missingVerificationMetadata
        case checksumMismatch(expected: String, actual: String)
        case signatureInvalid

        /// İndirme hatası mı (HTTP), yoksa doğrulama hatası mı?
        public var isTransport: Bool {
            if case .downloadFailed = self { return true }
            return false
        }

        public var errorDescription: String? {
            switch self {
            case .noDownloadURL:
                return "No verified download asset URL found."
            case .downloadFailed(let status):
                return "HTTP \(status)"
            case .missingPublicKey:
                return "Embedded Ed25519 public key (\(UpdateSignature.publicKeyInfoKey)) is missing."
            case .missingVerificationMetadata:
                return "Release does not include the .relsig Ed25519 signature."
            case .checksumMismatch(let expected, let actual):
                return "SHA-256 mismatch (expected \(expected.prefix(12))..., got \(actual.prefix(12))...)."
            case .signatureInvalid:
                return "Ed25519 signature verification failed."
            }
        }
    }

    public static func latestReleaseURL(repository: String) -> URL? {
        URL(string: "https://api.github.com/repos/\(repository)/releases/latest")
    }

    /// GitHub API yanıtını okur. Taslak ve ön sürümler yok sayılır.
    ///
    /// "İndir" bağlantısı `NSWorkspace` ile açıldığı için sayfa ve indirme adresi yalnızca bu deponun GitHub sürümlerini
    /// gösterebilir (`https://github.com/<depo>/releases/…`). Yanıttaki başka bir site, `file://` ya da bir uygulamayı
    /// açan özel URL şeması kabul edilmez: sayfa geçersizse yanıt reddedilir, indirme adresi geçersizse sayfa açılır.
    public static func parse(_ data: Data, repository: String, allowPrerelease: Bool = false) throws -> AppRelease {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw CheckError.invalidData }
        return try parse(object, repository: repository, allowPrerelease: allowPrerelease)
    }

    /// Sürüm listesi (`/releases`): taslaklar atlanır, ön sürümler yalnızca istenirse; ilk geçerli sürüm döner.
    public static func parseList(_ data: Data, repository: String, allowPrerelease: Bool) throws -> AppRelease {
        guard let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { throw CheckError.invalidData }
        for object in list {
            if let release = try? parse(object, repository: repository, allowPrerelease: allowPrerelease) { return release }
        }
        throw CheckError.noReleases
    }

    static func parse(_ object: [String: Any], repository: String, allowPrerelease: Bool) throws -> AppRelease {
        guard let tag = object["tag_name"] as? String,
              let page = (object["html_url"] as? String).flatMap(URL.init(string:)),
              object["draft"] as? Bool != true, allowPrerelease || object["prerelease"] as? Bool != true else {
            throw CheckError.invalidData
        }
        guard isReleaseURL(page, repository: repository, download: false) else {
            AppLog.shared.warning(.update, "Ignored a release page outside the GitHub releases of \(repository)", detail: page.absoluteString)
            throw CheckError.invalidData
        }
        let assets = (object["assets"] as? [[String: Any]]) ?? []
        func asset(withSuffix suffix: String) -> URL? {
            guard let url = assets.first(where: { ($0["name"] as? String)?.lowercased().hasSuffix(suffix) == true })
                .flatMap({ $0["browser_download_url"] as? String })
                .flatMap(URL.init(string:)) else { return nil }
            guard isReleaseURL(url, repository: repository, download: true) else {
                AppLog.shared.warning(.update, "Ignored a download address outside the GitHub releases of \(repository)", detail: url.absoluteString)
                return nil
            }
            return url
        }
        let download = asset(withSuffix: ".dmg") ?? asset(withSuffix: ".zip")
        // Sürüm numarasını da kapsayan imza aranır; yalnızca eski `.sig` dosyasını taşıyan sürüm imzasız sayılır.
        let signatureName = download.map { $0.lastPathComponent.lowercased() + ".relsig" }
        return AppRelease(
            version: normalizedVersion(tag),
            pageURL: page,
            downloadURL: download,
            checksumsURL: asset(withSuffix: "sha256sums.txt"),
            signatureURL: signatureName.flatMap { asset(withSuffix: $0) }
        )
    }

    /// Adres bu deponun GitHub sürümlerinden biri mi? Yalnızca `https`, ana makine tam olarak `github.com` (kullanıcı adı,
    /// parola, başka bağlantı noktası yok) ve yol `/<depo>/releases/` (indirmede `/<depo>/releases/download/`) ile başlar;
    /// ".." bileşenleri önce çözülür.
    static func isReleaseURL(_ url: URL, repository: String, download: Bool) -> Bool {
        guard url.scheme?.lowercased() == "https", url.host?.lowercased() == "github.com",
              url.user == nil, url.password == nil, url.port == nil || url.port == 443 else { return false }
        let prefix = "/" + repository.lowercased() + (download ? "/releases/download/" : "/releases/")
        return url.standardized.path.lowercased().hasPrefix(prefix)
    }

    /// Kısa bir sürüm numarası mı: "1.2.3", "1.2.3-beta1"; en çok 40 karakter, yalnızca ASCII harf, rakam, nokta, tire, artı.
    /// İmzalanan iletiye girdiği için satır sonu ya da başka bir karakter taşıyan etiket kabul edilmez.
    static func isVersionText(_ text: String) -> Bool {
        guard (1...40).contains(text.count), text.first?.isASCII == true, text.first?.isNumber == true else { return false }
        return text.unicodeScalars.allSatisfy { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || $0 == "." || $0 == "-" || $0 == "+") }
    }

    /// "v1.2.3" → "1.2.3"
    public static func normalizedVersion(_ tag: String) -> String {
        tag.hasPrefix("v") || tag.hasPrefix("V") ? String(tag.dropFirst()) : tag
    }

    /// Sayısal karşılaştırma; eksik bileşenler 0 sayılır ("1.1" == "1.1.0", "1.0.10" > "1.0.9"). Ön sürüm eki ("-rc1")
    /// aynı numaralı sürümden eskidir ("2.0.0-rc1" < "2.0.0"); iki ön sürüm eki parça parça, sayılar sayı olarak
    /// karşılaştırılır ("rc2" < "rc10"). Yapı eki ("+…") yok sayılır.
    public static func isNewer(_ candidate: String, than current: String) -> Bool {
        func split(_ value: String) -> (numbers: [Int], prerelease: [Substring]) {
            let core = normalizedVersion(value).split(separator: "+", maxSplits: 1, omittingEmptySubsequences: false).first ?? ""
            let pieces = core.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
            let numbers = (pieces.first ?? "").split(separator: ".").map { Int($0.prefix { $0.isNumber }) ?? 0 }
            let prerelease = pieces.count > 1 ? pieces[1].split(separator: ".", omittingEmptySubsequences: false) : []
            return (numbers, prerelease)
        }
        let lhs = split(candidate), rhs = split(current)
        for index in 0..<max(lhs.numbers.count, rhs.numbers.count) {
            let left = index < lhs.numbers.count ? lhs.numbers[index] : 0
            let right = index < rhs.numbers.count ? rhs.numbers[index] : 0
            if left != right { return left > right }
        }
        // Numaralar aynı: ön sürüm eki olmayan daha yenidir.
        if lhs.prerelease.isEmpty || rhs.prerelease.isEmpty { return lhs.prerelease.isEmpty && !rhs.prerelease.isEmpty }
        for (left, right) in zip(lhs.prerelease, rhs.prerelease) {
            let order = String(left).compare(String(right), options: [.numeric, .caseInsensitive])
            if order != .orderedSame { return order == .orderedDescending }
        }
        return lhs.prerelease.count > rhs.prerelease.count
    }

    /// Yalnızca herkese açık sürüm listesi istenir; kullanıcı verisi gönderilmez.
    public static func latest(repository: String, includePrereleases: Bool = false, session: URLSession = .shared) async throws -> AppRelease {
        if includePrereleases {
            // Ön sürümler `/releases/latest` yanıtında yoktur: liste okunur.
            guard let url = URL(string: "https://api.github.com/repos/\(repository)/releases?per_page=15") else { throw CheckError.invalidData }
            var request = URLRequest(url: url, timeoutInterval: 20)
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            let (data, response) = try await metadata(request, session: session)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if status == 404 { throw CheckError.noReleases }
            guard (200..<300).contains(status) else { throw CheckError.badResponse(status) }
            return try parseList(data, repository: repository, allowPrerelease: true)
        }
        guard let url = latestReleaseURL(repository: repository) else { throw CheckError.invalidData }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, response) = try await metadata(request, session: session)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 404 { throw CheckError.noReleases }
        guard (200..<300).contains(status) else { throw CheckError.badResponse(status) }
        return try parse(data, repository: repository)
    }

    /// Sürüm listesi, özet listesi ve imza: boyutu ve süresi sınırlı; yönlendirmeler de yalnızca https ve yerel olmayan
    /// adreslere izlenir (`CappedDownload`). Durum kodu çağırana kalır.
    static func metadata(_ request: URLRequest, session: URLSession) async throws -> (Data, URLResponse) {
        try await CappedDownload.dataResponse(
            for: request, session: session, limit: CappedDownload.updateMetadataLimit, deadline: CappedDownload.updateMetadataDeadline
        )
    }

    /// İndirilenler'de aynı adda bir dosya varsa onun yerine "Ad 2.dmg", "Ad 3.dmg" … seçilir: kullanıcının dosyası
    /// silinmez. Taşıma da var olan dosyanın üzerine yazmaz.
    static func availableURL(for fileName: String, in directory: URL) -> URL {
        // Kırık simgesel bağ da (`fileExists` false döndürür) dolu bir ad sayılır.
        func isTaken(_ url: URL) -> Bool {
            FileManager.default.fileExists(atPath: url.path) || (try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)) != nil
        }
        let first = directory.appendingPathComponent(fileName)
        guard isTaken(first) else { return first }
        let base = (fileName as NSString).deletingPathExtension
        let ext = (fileName as NSString).pathExtension
        var number = 2
        while true {
            let candidate = directory.appendingPathComponent(base + " " + String(number) + (ext.isEmpty ? "" : "." + ext))
            if !isTaken(candidate) { return candidate }
            number += 1
        }
    }

    /// Sürüm arşivini geçici bir dosyaya indirir; Ed25519 `.relsig` imzasını (zorunlu) ve varsa SHA-256 özetini doğruladıktan sonra hedef klasöre taşır.
    /// İmza dosyanın özetini VE sürüm numarasını kapsar (`UpdateSignature.message`): eski bir sürümün imzalı dosyası yeni sürüm diye kabul edilmez.
    /// Dosyayı uygulama kendisi indirdiği için karantina özniteliği taşımaz; bütünlük denetimi yalnızca bu doğrulamadır.
    public static func downloadAndVerify(
        release: AppRelease,
        destinationDirectory: URL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory,
        publicKeyOverride: String? = nil,
        session: URLSession = .shared
    ) async throws -> VerifiedUpdateResult {
        guard let downloadURL = release.downloadURL else {
            throw VerifiedDownloadError.noDownloadURL
        }
        // İmzasız sürüm indirilmez: `SHA256SUMS.txt` sürüm dosyalarını değiştirebilen birine karşı hiçbir şey kanıtlamaz.
        guard release.signatureURL != nil else {
            throw VerifiedDownloadError.missingVerificationMetadata
        }
        // Dosya adı adresin son bileşenidir ve yanıttan gelir: "..", "." ya da "/" (%2F) içeren bir ad geçici klasörün ya da
        // hedef klasörün dışını gösterebilirdi; hiçbir istek yapılmadan reddedilir.
        if let name = release.downloadURL?.lastPathComponent, name.isEmpty || name == "." || name == ".." || name.contains("/") {
            throw VerifiedDownloadError.noDownloadURL
        }
        // Sürüm numarası imzalanan iletinin parçasıdır: düz sürüm metni olmayan bir etiket için geçerli imza olamaz.
        guard isVersionText(release.version) else {
            throw VerifiedDownloadError.signatureInvalid
        }

        let fm = FileManager.default
        let stagingDir = fm.temporaryDirectory.appendingPathComponent("ParavanUpdate-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: stagingDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: stagingDir) }

        // Arşiv boyutu ve süresi sınırlıdır; yönlendirmeler yalnızca https ve yerel olmayan adreslere izlenir.
        let (downloadedURL, archiveResponse) = try await CappedDownload.fileResponse(
            for: URLRequest(url: downloadURL), session: session,
            limit: CappedDownload.updateArchiveLimit, deadline: CappedDownload.updateArchiveDeadline
        )
        guard let archiveTempURL = downloadedURL else {
            throw VerifiedDownloadError.downloadFailed((archiveResponse as? HTTPURLResponse)?.statusCode ?? 0)
        }

        let fileName = downloadURL.lastPathComponent
        let stagedFileURL = stagingDir.appendingPathComponent(fileName)
        if fm.fileExists(atPath: stagedFileURL.path) {
            try fm.removeItem(at: stagedFileURL)
        }
        do {
            try fm.moveItem(at: archiveTempURL, to: stagedFileURL)
        } catch {
            try? fm.removeItem(at: archiveTempURL)
            throw error
        }

        let actualSHA = try UpdateChecksums.sha256(of: stagedFileURL)
        var checksumVerified = false
        var signatureVerified = false

        if let checksumsURL = release.checksumsURL {
            let (sumData, sumResponse) = try await metadata(URLRequest(url: checksumsURL), session: session)
            let sumStatus = (sumResponse as? HTTPURLResponse)?.statusCode ?? 0
            guard (200..<300).contains(sumStatus) else {
                throw VerifiedDownloadError.downloadFailed(sumStatus)
            }
            let table = UpdateChecksums.parse(String(decoding: sumData, as: UTF8.self))
            guard let expectedSHA = table[fileName] ?? table["./\(fileName)"] else {
                throw VerifiedDownloadError.checksumMismatch(expected: "missing", actual: actualSHA)
            }
            guard expectedSHA.caseInsensitiveCompare(actualSHA) == .orderedSame else {
                throw VerifiedDownloadError.checksumMismatch(expected: expectedSHA, actual: actualSHA)
            }
            checksumVerified = true
        }

        if let signatureURL = release.signatureURL {
            guard let publicKey = publicKeyOverride ?? UpdateSignature.bundledPublicKey, !publicKey.isEmpty else {
                throw VerifiedDownloadError.missingPublicKey
            }
            let (sigData, sigResponse) = try await metadata(URLRequest(url: signatureURL), session: session)
            let sigStatus = (sigResponse as? HTTPURLResponse)?.statusCode ?? 0
            guard (200..<300).contains(sigStatus) else {
                throw VerifiedDownloadError.downloadFailed(sigStatus)
            }
            let sigText = String(decoding: sigData, as: UTF8.self)
            let isValid = UpdateSignature.isValid(version: release.version, sha256: actualSHA, signatureBase64: sigText, publicKeyBase64: publicKey)
            guard isValid else {
                throw VerifiedDownloadError.signatureInvalid
            }
            signatureVerified = true
        }

        guard signatureVerified else {
            throw VerifiedDownloadError.missingVerificationMetadata
        }

        try fm.createDirectory(at: destinationDirectory, withIntermediateDirectories: true)
        // Aynı adda bir dosya varsa silinmez; yeni dosya çakışmayan bir ad alır.
        let finalURL = availableURL(for: fileName, in: destinationDirectory)
        try fm.moveItem(at: stagedFileURL, to: finalURL)

        AppLog.shared.info(.update, "Verified update downloaded to \(finalURL.path)", detail: "SHA-256: \(actualSHA), Ed25519: \(signatureVerified)")
        return VerifiedUpdateResult(
            fileURL: finalURL,
            sha256: actualSHA,
            signatureVerified: signatureVerified,
            checksumVerified: checksumVerified
        )
    }
}

// MARK: - Ed25519 Update Signatures

public enum UpdateSignature {
    public static let publicKeyInfoKey = "ParavanUpdatePublicEDKey"

    /// The base64 Ed25519 public key that release DMGs must be signed with.
    public static var bundledPublicKey: String? {
        Bundle.main.object(forInfoDictionaryKey: publicKeyInfoKey) as? String
    }

    /// Sürüm imzasının kapsadığı ileti: sabit bir önek, sürüm numarası ve dosyanın SHA-256 özeti. `Scripts/update_signing.swift`
    /// (`sign-release`) aynı iletiyi imzalar; biri değişirse öbürü de değişmelidir.
    public static let messagePrefix = "paravan-update-v1"

    public static func message(version: String, sha256: String) -> Data {
        Data("\(messagePrefix)\n\(version)\n\(sha256.lowercased())\n".utf8)
    }

    /// Returns true when `signatureBase64` is a valid Ed25519 signature of this version and this digest for `publicKeyBase64`.
    public static func isValid(version: String, sha256: String, signatureBase64: String, publicKeyBase64: String) -> Bool {
        guard
            let signature = Data(base64Encoded: signatureBase64.trimmingCharacters(in: .whitespacesAndNewlines)),
            let publicKeyData = Data(base64Encoded: publicKeyBase64),
            let publicKey = try? Curve25519.Signing.PublicKey(rawRepresentation: publicKeyData)
        else {
            return false
        }
        return publicKey.isValidSignature(signature, for: message(version: version, sha256: sha256))
    }
}

// MARK: - SHA-256 Checksums

public enum UpdateChecksums {
    /// İndirilen dosya listedeki SHA-256 değerine uyuyor mu? Listede yoksa false.
    public static func verify(fileURL: URL, name: String, checksumsText: String) throws -> Bool {
        guard let expected = parse(checksumsText)[name] else { return false }
        return try sha256(of: fileURL) == expected.lowercased()
    }

    /// Parses `shasum -a 256` output into a file name → lowercase hex digest map.
    public static func parse(_ text: String) -> [String: String] {
        var result: [String: String] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            let parts = line.split(maxSplits: 1, whereSeparator: \.isWhitespace)
            guard parts.count == 2 else { continue }
            let digest = parts[0].lowercased()
            guard digest.count == 64, digest.allSatisfy(\.isHexDigit) else { continue }
            var fileName = parts[1].trimmingCharacters(in: .whitespaces)
            if fileName.hasPrefix("*") {
                fileName.removeFirst()
            }
            result[fileName] = digest
        }
        return result
    }

    /// Streams the file through SHA-256 and returns the lowercase hex digest.
    public static func sha256(of fileURL: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

