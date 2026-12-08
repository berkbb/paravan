// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Boyutu ve toplam süresi sınırlı indirme. Sınır, yanıt belleğe ya da diske alınırken denetlenir: bitmeyen ya da
/// beklenenden çok büyük bir gövde sınır aşılır aşılmaz kesilir (indirme bittikten sonra bakmak belleği korumaz).
/// Engel listeleri, kural grupları ve konum veritabanları bu yardımcıyı kullanır.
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

    /// Gövdeyi belleğe alır. Durum kodu 2xx değilse `badServerResponse`, sınır aşılırsa `dataLengthExceedsMaximum`,
    /// toplam süre dolarsa `timedOut` fırlatır.
    public static func data(for request: URLRequest, session: URLSession = .shared, limit: Int, deadline: TimeInterval) async throws -> Data {
        try await withDeadline(deadline) {
            let (bytes, response) = try await session.bytes(for: request)
            try check(response, limit: limit)
            var buffer: [UInt8] = []
            let expected = response.expectedContentLength
            if expected > 0 { buffer.reserveCapacity(Int(min(expected, Int64(limit)))) }
            for try await byte in bytes {
                guard buffer.count + 1 < limit else { throw URLError(.dataLengthExceedsMaximum) }
                buffer.append(byte)
            }
            return Data(buffer)
        }
    }

    /// Gövdeyi geçici bir dosyaya yazar ve dosyanın adresini döndürür (silmek çağırana düşer). Hata olursa dosya silinir.
    public static func file(for request: URLRequest, session: URLSession = .shared, limit: Int, deadline: TimeInterval) async throws -> URL {
        try await withDeadline(deadline) {
            let (bytes, response) = try await session.bytes(for: request)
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
                return url
            } catch {
                try? FileManager.default.removeItem(at: url)
                throw error
            }
        }
    }

    static let chunkSize = 64 << 10

    /// Durum kodu ve bildirilen boyut, gövde okunmadan denetlenir.
    static func check(_ response: URLResponse, limit: Int) throws {
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw URLError(.badServerResponse) }
        guard response.expectedContentLength < Int64(limit) else { throw URLError(.dataLengthExceedsMaximum) }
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
