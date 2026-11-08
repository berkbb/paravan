// SPDX-License-Identifier: GPL-3.0-only
import CoreLocation
import Foundation
import ParavanCore

/// Coğrafi konum: IP → ülke veritabanı (paketten ya da güncellenmiş kopyadan), ülke önbelleği ve haritadaki "konumum".
extension AppModel {
    /// Güncellenmiş verinin yeri (`~/Library/Application Support/Paravan/GeoIP`).
    static var geoUpdateDirectory: URL { RuleStore.defaultDirectory.appendingPathComponent("GeoIP", isDirectory: true) }

    /// Paketle gelen veri (`Contents/Resources/GeoIP`); `swift run` ve testlerde depo kaynakları.
    static var geoBundledDirectory: URL {
        if let url = Bundle.main.resourceURL?.appendingPathComponent("GeoIP", isDirectory: true),
           FileManager.default.fileExists(atPath: url.appendingPathComponent("ipv4.csv").path) {
            return url
        }
        return URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/GeoIP", isDirectory: true)
    }

    /// Veritabanı arka planda yüklenir; güncellenmiş kopya paketle gelenden yeniyse o kullanılır.
    func loadGeoDatabase() {
        guard !geoLoading else { return }
        geoLoading = true
        let bundled = Self.geoBundledDirectory, updated = Self.geoUpdateDirectory
        Task.detached(priority: .utility) {
            let fromUpdate = GeoIPDatabase.load(directory: updated)
            let fromBundle = GeoIPDatabase.load(directory: bundled)
            let chosen: GeoIPDatabase
            if !fromUpdate.isEmpty, (fromUpdate.downloadedAt ?? .distantPast) >= (fromBundle.downloadedAt ?? .distantPast) {
                chosen = fromUpdate
            } else {
                chosen = fromBundle
            }
            await MainActor.run {
                self.geoDatabase = chosen
                self.geoCountryCache.removeAll()
                self.geoLoading = false
                self.log.info(.monitor, "GeoIP database loaded: \(chosen.ipv4.count) IPv4 and \(chosen.ipv6.count) IPv6 ranges")
            }
        }
    }

    /// Adresin ülke kodu (önbellekli).
    func countryCode(for address: String) -> String? {
        if let cached = geoCountryCache[address] { return cached }
        guard let database = geoDatabase, !database.isEmpty else { return nil }
        let code = database.countryCode(for: address) ?? ""
        if geoCountryCache.count > 20_000 { geoCountryCache.removeAll() }
        geoCountryCache[address] = code
        return code.isEmpty ? nil : code
    }

    func countryName(_ code: String) -> String { Countries.name(for: code, locale: settings.locale) }

    /// RIR istatistiklerini indirir, sıkıştırır ve güncellenmiş kopya olarak yazar.
    func updateGeoDatabase(session: URLSession = .shared) async {
        guard !geoUpdating else { return }
        geoUpdating = true
        geoUpdateError = nil
        defer { geoUpdating = false }
        do {
            var combined = ""
            for source in GeoIPDatabase.sources {
                var request = URLRequest(url: source, timeoutInterval: 120)
                request.setValue("text/plain", forHTTPHeaderField: "Accept")
                let (data, response) = try await session.data(for: request)
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                guard (200..<300).contains(status) else { throw URLError(.badServerResponse) }
                combined += String(decoding: data, as: UTF8.self) + "\n"
            }
            let compacted = GeoIPDatabase.compact(delegated: combined)
            guard compacted.ipv4Count > 100_000 else { throw URLError(.cannotParseResponse) }
            let directory = Self.geoUpdateDirectory
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try compacted.ipv4.write(to: directory.appendingPathComponent("ipv4.csv"), atomically: true, encoding: .utf8)
            try compacted.ipv6.write(to: directory.appendingPathComponent("ipv6.csv"), atomically: true, encoding: .utf8)
            try GeoIPDatabase.sourceText().write(to: directory.appendingPathComponent("SOURCE.txt"), atomically: true, encoding: .utf8)
            settings.geoLastChecked = Date()
            log.info(.monitor, "GeoIP database updated: \(compacted.ipv4Count) IPv4 and \(compacted.ipv6Count) IPv6 ranges")
            loadGeoDatabase()
        } catch {
            geoUpdateError = error.localizedDescription
            settings.geoLastChecked = Date()
            log.warning(.monitor, "GeoIP database update failed", detail: error.localizedDescription)
        }
    }

    /// Ayar açıksa ve son denetim 30 günden eskiyse yeniler.
    func updateGeoDatabaseIfDue() {
        guard settings.geoAutoUpdate else { return }
        let due = settings.geoLastChecked.map { Date().timeIntervalSince($0) > 30 * 24 * 3600 } ?? true
        if due { Task { await updateGeoDatabase() } }
    }

    // MARK: - Konumum

    /// Haritanın merkezi: Konum Servisleri (izin varsa ve ayar açıksa) ya da bölge ayarının ülkesi.
    var homeCoordinate: Countries.Coordinate {
        if settings.monitorAutoLocation, let located = locatedCoordinate { return located }
        let region = Locale.current.region?.identifier ?? "US"
        return Countries.coordinate(for: region) ?? Countries.Coordinate(latitude: 39, longitude: 35)
    }

    func refreshLocationIfNeeded() {
        guard settings.monitorAutoLocation else { return }
        if locationProvider == nil {
            let provider = LocationProvider()
            provider.onUpdate = { [weak self] coordinate in self?.locatedCoordinate = coordinate }
            locationProvider = provider
        }
        locationProvider?.request()
    }

    /// Özet, ülke bilgisiyle.
    var geoSummary: TrafficSummary {
        TrafficSummary(records: connections.records, range: settings.monitorTimeRange, countryOf: { [weak self] in self?.countryCode(for: $0.remoteAddress) })
    }
}

/// Konum Servisleri'nden tek seferlik konum (yaklaşık yeter); izin verilmezse sessizce vazgeçer.
final class LocationProvider: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    var onUpdate: ((Countries.Coordinate) -> Void)?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyThreeKilometers
    }

    func request() {
        switch manager.authorizationStatus {
        case .notDetermined: manager.requestWhenInUseAuthorization()
        case .authorized, .authorizedAlways: manager.requestLocation()
        default: break
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        if manager.authorizationStatus == .authorized || manager.authorizationStatus == .authorizedAlways { manager.requestLocation() }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        onUpdate?(Countries.Coordinate(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude))
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: any Error) {
        AppLog.shared.info(.monitor, "Location lookup failed", detail: error.localizedDescription)
    }
}
