// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Boyutu ve toplam süresi sınırlı indirme. Sınır, yanıt belleğe ya da diske alınırken denetlenir: bitmeyen ya da
/// beklenenden çok büyük bir gövde sınır aşılır aşılmaz kesilir (indirme bittikten sonra bakmak belleği korumaz).
/// Engel listeleri, kural grupları, konum veritabanları, uygulama güncellemesi ve uzak bildirim yanıtı bu yardımcıyı
/// kullanır.
public enum CappedDownload {
    /// Engel listesi ve kural grubu metni: en çok 64 MB.
    public static let blocklistLimit = 64 << 20
    /// Engel listesi indirmesinin toplam süresi (istek zaman aşımı yalnızca boşta kalmayı sayar).
    public static let blocklistDeadline: TimeInterval = 180
    /// Bölgesel kayıt (RIR) istatistik dosyası: gerçek dosyalar 25 MB'ın altındadır.
    public static let registryLimit = 64 << 20
    public static let registryDeadline: TimeInterval = 300

    /// Yayımcının bildirdiği yaklaşık boyuttan sınır: dört katı, en az 64 MB (dosyalar aydan aya büyür).
    public static func limit(forApproximateMegabytes megabytes: Int) -> Int {
        max(64, megabytes * 4) << 20
    }

    /// Uygulama güncellemesinin sürüm listesi ve küçük dosyaları (özet listesi, imza): en çok 8 MB.
    public static let updateMetadataLimit = 8 << 20
    public static let updateMetadataDeadline: TimeInterval = 60
    /// Uygulama güncellemesinin arşivi (.dmg / .zip): en çok 512 MB.
    public static let updateArchiveLimit = 512 << 20
    public static let updateArchiveDeadline: TimeInterval = 1800
    /// Uzak bildirim (webhook) yanıtı: gövde kullanılmaz, yalnızca durum kodu okunur.
    public static let webhookResponseLimit = 1 << 20
    public static let webhookResponseDeadline: TimeInterval = 30

    /// Yönlendirmenin hedefi, ilk adresin geçtiği kurallardan geçer: varsayılan olarak `Blocklist.isAcceptableSource`
    /// (yalnızca https; kullanıcı bilgisi, bu Mac ve yerel ağ adresleri yok). Reddedilen yönlendirme izlenmez; yanıt
    /// 3xx durum koduyla kalır ve başarısız sayılır.
    public typealias RedirectCheck = @Sendable (URL) -> Bool

    /// Gövdeyi belleğe alır. Durum kodu 2xx değilse `badServerResponse`, sınır aşılırsa `dataLengthExceedsMaximum`,
    /// toplam süre dolarsa `timedOut` fırlatır.
    public static func data(
        for request: URLRequest, session: URLSession = .shared, limit: Int, deadline: TimeInterval,
        redirects: @escaping RedirectCheck = Blocklist.isAcceptableSource
    ) async throws -> Data {
        let (data, response) = try await dataResponse(for: request, session: session, limit: limit, deadline: deadline, redirects: redirects)
        try checkStatus(response)
        return data
    }

    /// `data(for:)` gibi, ama durum kodunu çağırana bırakır: 2xx değilse gövde okunmaz ve boş döner.
    public static func dataResponse(
        for request: URLRequest, session: URLSession = .shared, limit: Int, deadline: TimeInterval,
        redirects: @escaping RedirectCheck = Blocklist.isAcceptableSource
    ) async throws -> (Data, URLResponse) {
        try await withDeadline(deadline) {
            let (bytes, response) = try await session.bytes(for: request, delegate: RedirectGuard(redirects))
            guard isSuccess(response) else { return (Data(), response) }
            try check(response, limit: limit)
            var buffer: [UInt8] = []
            let expected = response.expectedContentLength
            if expected > 0 { buffer.reserveCapacity(Int(min(expected, Int64(limit)))) }
            for try await byte in bytes {
                guard buffer.count + 1 < limit else { throw URLError(.dataLengthExceedsMaximum) }
                buffer.append(byte)
            }
            return (Data(buffer), response)
        }
    }

    /// Gövdeyi geçici bir dosyaya yazar ve dosyanın adresini döndürür (silmek çağırana düşer). Hata olursa dosya silinir.
    public static func file(
        for request: URLRequest, session: URLSession = .shared, limit: Int, deadline: TimeInterval,
        redirects: @escaping RedirectCheck = Blocklist.isAcceptableSource
    ) async throws -> URL {
        let (url, response) = try await fileResponse(for: request, session: session, limit: limit, deadline: deadline, redirects: redirects)
        guard let url else {
            try checkStatus(response)
            throw URLError(.badServerResponse)
        }
        return url
    }

    /// `file(for:)` gibi, ama durum kodunu çağırana bırakır: 2xx değilse dosya oluşturulmaz ve adres nil döner.
    public static func fileResponse(
        for request: URLRequest, session: URLSession = .shared, limit: Int, deadline: TimeInterval,
        redirects: @escaping RedirectCheck = Blocklist.isAcceptableSource
    ) async throws -> (URL?, URLResponse) {
        try await withDeadline(deadline) {
            let (bytes, response) = try await session.bytes(for: request, delegate: RedirectGuard(redirects))
            guard isSuccess(response) else { return (nil, response) }
            try check(response, limit: limit)
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("paravan-download-" + UUID().uuidString)
            guard FileManager.default.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
                throw URLError(.cannotCreateFile)
            }
            do {
                let handle = try FileHandle(forWritingTo: url)
                defer { try? handle.close() }
                var chunk: [UInt8] = []
                chunk.reserveCapacity(chunkSize)
                var total = 0
                for try await byte in bytes {
                    total += 1
                    guard total < limit else { throw URLError(.dataLengthExceedsMaximum) }
                    chunk.append(byte)
                    if chunk.count == chunkSize {
                        try handle.write(contentsOf: chunk)
                        chunk.removeAll(keepingCapacity: true)
                    }
                }
                if !chunk.isEmpty { try handle.write(contentsOf: chunk) }
                return (url, response)
            } catch {
                try? FileManager.default.removeItem(at: url)
                throw error
            }
        }
    }

    static let chunkSize = 64 << 10

    /// Durum kodu ve bildirilen boyut, gövde okunmadan denetlenir.
    static func check(_ response: URLResponse, limit: Int) throws {
        try checkStatus(response)
        guard response.expectedContentLength < Int64(limit) else { throw URLError(.dataLengthExceedsMaximum) }
    }

    static func isSuccess(_ response: URLResponse) -> Bool {
        (200..<300).contains((response as? HTTPURLResponse)?.statusCode ?? 0)
    }

    static func checkStatus(_ response: URLResponse) throws {
        guard isSuccess(response) else { throw URLError(.badServerResponse) }
    }

    /// Her yönlendirmede hedefi denetleyen görev temsilcisi.
    final class RedirectGuard: NSObject, URLSessionTaskDelegate, Sendable {
        let accepts: RedirectCheck

        init(_ accepts: @escaping RedirectCheck) {
            self.accepts = accepts
        }

        func urlSession(
            _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest
        ) async -> URLRequest? {
            guard let url = request.url, accepts(url) else {
                AppLog.shared.warning(.app, "A redirect to an unacceptable address was not followed", detail: request.url?.host())
                return nil
            }
            return request
        }
    }

    /// İşi toplam süreyle yarıştırır; süre dolarsa iş iptal edilir ve `timedOut` fırlatılır.
    static func withDeadline<T: Sendable>(_ seconds: TimeInterval, _ work: @escaping @Sendable () async throws -> T) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask { try await work() }
            group.addTask {
                try await Task.sleep(for: .seconds(seconds))
                throw URLError(.timedOut)
            }
            defer { group.cancelAll() }
            guard let first = try await group.next() else { throw URLError(.timedOut) }
            return first
        }
    }
}
