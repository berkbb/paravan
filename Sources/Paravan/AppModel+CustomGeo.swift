// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import Foundation
import ParavanCore
import UniformTypeIdentifiers

extension AppModel {
    // MARK: - Kullanıcının MaxMind / DB-IP veritabanları (.mmdb)

    /// Kural dosyasının yanında (testlerde geçici klasörde).
    var customGeoDirectory: URL { store.fileURL.deletingLastPathComponent().appendingPathComponent("CustomGeo", isDirectory: true) }

    func loadCustomGeoDatabases() {
        let folder = customGeoDirectory
        let files = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension.lowercased() == "mmdb" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        customGeoDatabases = files.compactMap { url in
            do {
                return try CustomGeoDatabase(contentsOf: url)
            } catch {
                log.warning(.monitor, "A custom geolocation database could not be read", detail: url.lastPathComponent + ": " + String(describing: error))
                return nil
            }
        }
        customGeoCache.removeAll()
        geoCountryCache.removeAll()
        geoPlaceCache.removeAll()
        geoPlaceMisses.removeAll()
        asnCache.removeAll()
    }

    /// `.mmdb` dosyası seçilir, okunabildiği denetlenir ve uygulamanın klasörüne kopyalanır.
    func chooseCustomGeoDatabase() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "mmdb") ?? .data]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        importCustomGeoDatabase(from: url)
    }

    func importCustomGeoDatabase(from url: URL) {
        do {
            let database = try CustomGeoDatabase(contentsOf: url)
            try FileManager.default.createDirectory(at: customGeoDirectory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let destination = customGeoDirectory.appendingPathComponent(url.lastPathComponent)
            if FileManager.default.fileExists(atPath: destination.path) { try FileManager.default.removeItem(at: destination) }
            try FileManager.default.copyItem(at: url, to: destination)
            log.info(.monitor, "Custom geolocation database added", detail: database.databaseType + " · " + url.lastPathComponent)
            loadCustomGeoDatabases()
            showToast(t(.customGeoAdded, database.databaseType.isEmpty ? url.lastPathComponent : database.databaseType))
        } catch {
            showError(t(.customGeoInvalid), detail: String(describing: error))
        }
    }

    func removeCustomGeoDatabase(_ fileName: String) {
        try? FileManager.default.removeItem(at: customGeoDirectory.appendingPathComponent(fileName))
        loadCustomGeoDatabases()
    }

    /// İlk sonuç veren kullanıcı veritabanının bilgileri (önbellekli); yoksa nil.
    func customGeo(for address: String) -> CustomGeoDatabase.Result? {
        guard !customGeoDatabases.isEmpty else { return nil }
        if let cached = customGeoCache[address] { return cached }
        if customGeoCache.count > 20_000 { customGeoCache.removeAll() }
        var merged: CustomGeoDatabase.Result?
        for database in customGeoDatabases {
            guard let result = database.lookup(address, language: settings.languageCode) else { continue }
            var current = merged ?? result
            current.country = current.country ?? result.country
            current.city = current.city ?? result.city
            current.region = current.region ?? result.region
            if current.latitude == nil { current.latitude = result.latitude; current.longitude = result.longitude }
            current.organization = current.organization ?? result.organization
            merged = current
        }
        customGeoCache[address] = .some(merged)
        return merged
    }
}
