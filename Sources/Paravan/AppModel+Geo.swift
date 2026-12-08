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
        if let custom = customGeo(for: address)?.country { return custom }
        if let cached = geoCountryCache[address] { return cached.isEmpty ? nil : cached }
        guard let database = geoDatabase, !database.isEmpty else { return nil }
        let code = database.countryCode(for: address) ?? ""
        if geoCountryCache.count > 20_000 { geoCountryCache.removeAll() }
        geoCountryCache[address] = code
        return code.isEmpty ? nil : code
    }

    func countryName(_ code: String) -> String { Countries.name(for: code, locale: settings.locale) }

    /// RIR istatistiklerini indirir, sıkıştırır ve güncellenmiş kopya olarak yazar.
    func updateGeoDatabase(session: URLSession = .shared) async {
        guard !geoUpdating, !uninstallDeletedData else { return }
        geoUpdating = true
        geoUpdateError = nil
        defer { geoUpdating = false }
        do {
            var combined = ""
            for source in GeoIPDatabase.sources {
                var request = URLRequest(url: source, timeoutInterval: 120)
                request.setValue("text/plain", forHTTPHeaderField: "Accept")
                // Boyut indirme sürerken sınırlanır; toplam süre de sınırlıdır.
                let data = try await CappedDownload.data(for: request, session: session, limit: CappedDownload.registryLimit, deadline: CappedDownload.registryDeadline)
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
        // Haritadan elle seçilen konum her şeyden önce gelir.
        if settings.mapManualLocation.count == 2 {
            return Countries.Coordinate(latitude: settings.mapManualLocation[0], longitude: settings.mapManualLocation[1])
        }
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

    /// Özet, ülke bilgisiyle. Bağlantılar, aralık ve ülke verisi değişmedikçe önbellekten döner (Genel Bakış her
    /// çiziminde binlerce kaydı yeniden toplayıp ülke arıyordu).
    var geoSummary: TrafficSummary {
        _ = connections.records.count
        let bucket = monitorSummaryWindow.map { _ in Int(Date().timeIntervalSinceReferenceDate / 10) } ?? 0
        let key = "\(connectionsRevision)|\(settings.monitorTimeRange.rawValue)|\(monitorSummaryWindow ?? 0)|\(bucket)|\(geoDatabase?.isEmpty ?? true)|\(usesCityData)|\(settings.monitorShowHidden)|\(settings.monitorHiddenProcesses.count)"
        if let cache = geoSummaryCache, cache.key == key { return cache.value }
        // "Özet aralığı" seçiliyse yalnızca o süre içinde etkin olan bağlantılar.
        let records: [ConnectionRecord]
        if let window = monitorSummaryWindow {
            let cutoff = Date().addingTimeInterval(-window)
            records = monitoredRecords.filter { $0.isOpen || ($0.endedAt ?? $0.startedAt) >= cutoff }
        } else {
            records = monitoredRecords
        }
        let value = TrafficSummary(records: records, range: settings.monitorTimeRange, countryOf: { [weak self] in self?.countryCode(for: $0.remoteAddress) })
        geoSummaryCache = (key, value)
        return value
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

// MARK: - Şehir düzeyi (isteğe bağlı)

/// Haritadaki bir düğümün yeri: şehir (varsa) ya da ülke merkezi.
struct MapLocation: Equatable {
    let key: String
    let country: String
    /// Şehir adı; ülke düzeyinde nil.
    let city: String?
    let region: String
    let coordinate: Countries.Coordinate

    static let unknownKey = "?unknown"
    /// Atlas Okyanusu'nun ortası: hiçbir ülkenin üstüne düşmez.
    static let unknownCoordinate = Countries.Coordinate(latitude: 30, longitude: -40)
}

extension AppModel {
    /// Şehir veritabanının yeri (`~/Library/Application Support/Paravan/GeoCity/city.bin`).
    static var cityDirectory: URL { RuleStore.defaultDirectory.appendingPathComponent("GeoCity", isDirectory: true) }
    static var cityFileURL: URL { cityDirectory.appendingPathComponent("city.bin") }

    /// Şehir verisi kullanılıyor mu? (ayar açık ve dosya yüklü)
    var usesCityData: Bool { settings.geoCityEnabled && !(cityDatabase?.isEmpty ?? true) }

    func loadCityDatabase() {
        guard !cityLoading else { return }
        let url = Self.cityFileURL
        guard FileManager.default.fileExists(atPath: url.path) else {
            cityDatabase = nil
            return
        }
        cityLoading = true
        Task.detached(priority: .utility) {
            let loaded = try? CityDatabase(contentsOf: url)
            await MainActor.run {
                self.cityDatabase = loaded
                self.geoPlaceCache.removeAll()
                self.geoPlaceMisses.removeAll()
                self.cityLoading = false
                if let loaded {
                    self.log.info(.monitor, "City database loaded: \(loaded.ipv4Count) IPv4 and \(loaded.ipv6Count) IPv6 ranges, \(loaded.placeCount) places")
                } else {
                    self.log.warning(.monitor, "City database could not be read", detail: url.path)
                }
            }
        }
    }

    /// Adresin şehri (önbellekli); şehir verisi kapalıysa nil.
    func place(for address: String) -> CityDatabase.Place? {
        // Kullanıcının veritabanı konum veriyorsa önce o kullanılır.
        if let custom = customGeo(for: address), let latitude = custom.latitude, let longitude = custom.longitude, let country = custom.country {
            return CityDatabase.Place(country: country, region: custom.region ?? "", city: custom.city ?? "", latitude: latitude, longitude: longitude)
        }
        guard usesCityData, let database = cityDatabase else { return nil }
        if let cached = geoPlaceCache[address] { return cached }
        if geoPlaceMisses.contains(address) { return nil }
        if geoPlaceCache.count + geoPlaceMisses.count > 20_000 {
            geoPlaceCache.removeAll()
            geoPlaceMisses.removeAll()
        }
        if let place = database.place(for: address) {
            geoPlaceCache[address] = place
            return place
        }
        geoPlaceMisses.insert(address)
        return nil
    }

    /// Harita düğümü: şehir varsa şehir, yoksa ülke merkezi.
    func mapLocation(for address: String) -> MapLocation? {
        if let place = place(for: address) {
            let city = place.city.isEmpty ? nil : place.city
            return MapLocation(key: place.key, country: place.country, city: city, region: place.region, coordinate: Countries.Coordinate(latitude: place.latitude, longitude: place.longitude))
        }
        guard let code = countryCode(for: address), let center = Countries.coordinate(for: code) else {
            // Konumu bilinmeyen herkese açık sunucular haritadan düşmez: Atlas Okyanusu'nda tek bir yer tutucuda toplanır.
            guard !address.isEmpty, AddressKind.classify(address) == nil, IPAddress.parse(address) != nil else { return nil }
            return MapLocation(key: MapLocation.unknownKey, country: "", city: nil, region: "", coordinate: MapLocation.unknownCoordinate)
        }
        return MapLocation(key: code, country: code, city: nil, region: "", coordinate: center)
    }

    /// Düğüm başlığı: "Şehir, Ülke" ya da ülke adı.
    func mapTitle(_ location: MapLocation) -> String {
        if location.key == MapLocation.unknownKey { return t(.mapUnknownLocation) }
        let country = countryName(location.country)
        guard let city = location.city else { return country }
        return city + ", " + country
    }

    /// Aylık DB-IP City Lite dosyasını indirir, akış halinde ikili veritabanına çevirir ve yükler.
    func downloadCityDatabase(session: URLSession = .shared) async {
        guard !cityUpdating, !uninstallDeletedData else { return }
        cityUpdating = true
        cityProgress = nil
        cityUpdateError = nil
        defer {
            cityUpdating = false
            cityProgress = nil
        }
        do {
            var lastError: any Error = URLError(.fileDoesNotExist)
            var downloaded: URL?
            // Ayın dosyası henüz yayımlanmamışsa bir-iki ay geriye bakılır.
            for monthsBack in 0..<3 {
                let source = CityDatabase.sourceURL(for: Date(), monthsBack: monthsBack)
                do {
                    // Sınır, yayımcının bildirdiği yaklaşık boyutun birkaç katıdır; aşan indirme yarıda kesilir.
                    downloaded = try await CappedDownload.file(
                        for: URLRequest(url: source, timeoutInterval: 900), session: session,
                        limit: CappedDownload.limit(forApproximateMegabytes: CityDatabase.approximateDownloadMegabytes), deadline: 3600
                    )
                    log.info(.monitor, "City database downloaded", detail: source.absoluteString)
                    break
                } catch {
                    lastError = error
                }
            }
            guard let temp = downloaded else { throw lastError }
            defer { try? FileManager.default.removeItem(at: temp) }
            try FileManager.default.createDirectory(at: Self.cityDirectory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let destination = Self.cityFileURL
            cityProgress = 0
            let builder = try await Task.detached(priority: .userInitiated) { () throws -> CityDatabaseBuilder in
                var reported = 0.0
                return try CityDatabaseBuilder.build(fromGzipCSV: temp, to: destination) { value in
                    guard value - reported >= 0.02 || value >= 1 else { return }
                    reported = value
                    Task { @MainActor in self.cityProgress = value }
                }
            }.value
            settings.geoCityLastChecked = Date()
            log.info(.monitor, "City database built: \(builder.ipv4Count) IPv4 and \(builder.ipv6Count) IPv6 ranges, \(builder.placeCount) places, \(builder.skippedLines) lines skipped")
            loadCityDatabase()
        } catch {
            cityUpdateError = error.localizedDescription
            settings.geoCityLastChecked = Date()
            log.warning(.monitor, "City database download failed", detail: error.localizedDescription)
        }
    }

    /// Şehir verisini siler ve ayarı kapatır.
    func removeCityDatabase() {
        cityDatabase = nil
        geoPlaceCache.removeAll()
        geoPlaceMisses.removeAll()
        settings.geoCityEnabled = false
        settings.geoCityLastChecked = nil
        try? FileManager.default.removeItem(at: Self.cityDirectory)
        log.info(.monitor, "City database removed")
    }

    /// Ayar açık, veri yok ya da otomatik güncelleme açıkken 30 günden eskiyse indirir.
    func updateCityDatabaseIfDue() {
        guard settings.geoCityEnabled else { return }
        let missing = !FileManager.default.fileExists(atPath: Self.cityFileURL.path)
        let stale = settings.geoAutoUpdate && (settings.geoCityLastChecked.map { Date().timeIntervalSince($0) > 30 * 24 * 3600 } ?? true)
        if missing || stale { Task { await downloadCityDatabase() } }
    }
}
