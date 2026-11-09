// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Şifreli DNS yapılandırması. Uygulama bunu `NEDNSSettingsManager` ile sisteme uygular (DoH/DoT); Paravan kendi
/// DNS vekili çalıştırmaz: sistem çözücüsü doğrudan şifreli sunucuya gider.
public struct DNSEncryption: Codable, Equatable, Sendable {
    public enum Transport: String, Codable, CaseIterable, Sendable {
        case https
        case tls
    }

    public struct Provider: Codable, Equatable, Identifiable, Sendable {
        public var id: String
        /// Çevrilmeyen marka adı ("Quad9", "Cloudflare"); özel sunucu için kullanıcı adı yazar.
        public var name: String
        public var httpsURL: URL?
        public var tlsHost: String?
        public var addresses: [String]

        public init(id: String, name: String, httpsURL: URL?, tlsHost: String?, addresses: [String]) {
            self.id = id
            self.name = name
            self.httpsURL = httpsURL
            self.tlsHost = tlsHost
            self.addresses = addresses
        }

        public func supports(_ transport: Transport) -> Bool {
            switch transport {
            case .https: httpsURL != nil
            case .tls: tlsHost != nil
            }
        }
    }

    public static let customProviderID = "custom"

    /// Yerleşik sağlayıcılar (herkese açık, belgelenmiş uç noktalar).
    public static let builtinProviders: [Provider] = [
        Provider(id: "quad9", name: "Quad9", httpsURL: URL(string: "https://dns.quad9.net/dns-query"), tlsHost: "dns.quad9.net", addresses: ["9.9.9.9", "149.112.112.112", "2620:fe::fe", "2620:fe::9"]),
        Provider(id: "cloudflare", name: "Cloudflare", httpsURL: URL(string: "https://cloudflare-dns.com/dns-query"), tlsHost: "one.one.one.one", addresses: ["1.1.1.1", "1.0.0.1", "2606:4700:4700::1111", "2606:4700:4700::1001"]),
        Provider(id: "google", name: "Google", httpsURL: URL(string: "https://dns.google/dns-query"), tlsHost: "dns.google", addresses: ["8.8.8.8", "8.8.4.4", "2001:4860:4860::8888", "2001:4860:4860::8844"]),
        Provider(id: "mullvad", name: "Mullvad", httpsURL: URL(string: "https://dns.mullvad.net/dns-query"), tlsHost: "dns.mullvad.net", addresses: ["194.242.2.2", "2a07:e340::2"]),
        Provider(id: "adguard", name: "AdGuard", httpsURL: URL(string: "https://dns.adguard-dns.com/dns-query"), tlsHost: "dns.adguard-dns.com", addresses: ["94.140.14.14", "94.140.15.15", "2a10:50c0::ad1:ff", "2a10:50c0::ad2:ff"]),
    ]

    public var isEnabled: Bool
    public var providerID: String
    public var transport: Transport
    public var customURL: String
    public var customHost: String
    public var customAddresses: String
    /// Şifreleme dışında bırakılan alan adları (ör. şirket içi ağ adları).
    public var exceptions: [String]

    public init(
        isEnabled: Bool = false, providerID: String = "quad9", transport: Transport = .https, customURL: String = "",
        customHost: String = "", customAddresses: String = "", exceptions: [String] = []
    ) {
        self.isEnabled = isEnabled
        self.providerID = providerID
        self.transport = transport
        self.customURL = customURL
        self.customHost = customHost
        self.customAddresses = customAddresses
        self.exceptions = exceptions
    }

    /// Sisteme verilecek istisnalar: geçerli, küçük harfli, "*." öneki ve sondaki nokta atılmış, tekrarsız alan adları.
    public var normalizedExceptions: [String] {
        var seen: Set<String> = []
        return exceptions.compactMap { raw in
            var name = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if name.hasPrefix("*.") { name.removeFirst(2) }
            while name.hasSuffix(".") { name.removeLast() }
            guard DomainName.isValid(name), seen.insert(name).inserted else { return nil }
            return name
        }
    }

    public var provider: Provider? {
        if providerID == Self.customProviderID {
            let addresses = customAddresses.split(whereSeparator: { $0 == "," || $0 == " " || $0 == "\n" }).map(String.init)
                .filter { IPAddress.parse($0) != nil }
            return Provider(
                id: Self.customProviderID, name: "", httpsURL: URL(string: customURL.trimmingCharacters(in: .whitespaces)),
                tlsHost: customHost.trimmingCharacters(in: .whitespaces).isEmpty ? nil : customHost.trimmingCharacters(in: .whitespaces),
                addresses: addresses
            )
        }
        return Self.builtinProviders.first { $0.id == providerID }
    }

    /// Yapılandırma uygulanabilir mi? Özel sunucu için seçilen taşımanın uç noktası girilmiş olmalı; DoH adresi https olmalı.
    public var isValid: Bool {
        guard let provider else { return false }
        switch transport {
        case .https:
            guard let url = provider.httpsURL, url.scheme?.lowercased() == "https", url.host != nil else { return false }
            return true
        case .tls:
            return provider.tlsHost.map(DomainName.isValid) ?? false
        }
    }

    /// Ayarlardaki açıklama için uç nokta metni.
    public var endpointDescription: String {
        guard let provider else { return "" }
        switch transport {
        case .https: return provider.httpsURL?.absoluteString ?? ""
        case .tls: return provider.tlsHost ?? ""
        }
    }
}
