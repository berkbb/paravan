// swift-tools-version: 6.2
// SPDX-License-Identifier: GPL-3.0-only
import PackageDescription

let package = Package(
    name: "Paravan",
    platforms: [.macOS(.v26)],
    targets: [
        // Kural modeli ve motoru, bağlantı kayıtları, engel listeleri, XPC sözleşmesi, yerelleştirme
        // (arayüzden bağımsız, test edilebilir; uygulama ve ağ uzantısı ikisi de kullanır).
        .target(
            name: "ParavanCore",
            linkerSettings: [.linkedFramework("Security")]
        ),
        // SwiftUI arayüzü: kurallar penceresi, ağ izleyici, durum menüsü, bağlantı uyarısı, ayarlar.
        .executableTarget(
            name: "Paravan",
            dependencies: ["ParavanCore"],
            swiftSettings: [.defaultIsolation(MainActor.self)],
            linkerSettings: [
                .linkedFramework("NetworkExtension"),
                .linkedFramework("SystemExtensions"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("UserNotifications"),
                .linkedFramework("CoreWLAN"),
                .linkedFramework("SystemConfiguration"),
            ]
        ),
        // Ağ sistem uzantısı: NEFilterDataProvider ile bağlantı süzme ve uygulamaya XPC ile bildirme.
        .executableTarget(
            name: "ParavanExtension",
            dependencies: ["ParavanCore"],
            linkerSettings: [.linkedFramework("NetworkExtension")]
        ),
        // Komut satırı aracı (`paravan-cli`): kuralları listeler, bağlantı sınar, yedek alır; belgeyi yalnızca okur.
        .executableTarget(name: "ParavanCLI", dependencies: ["ParavanCore"]),
        .testTarget(name: "ParavanCoreTests", dependencies: ["ParavanCore"]),
        // Uygulama modeli (AppModel) akışları; uzantı olmadan örnekleme kipiyle çalışır.
        .testTarget(name: "ParavanAppTests", dependencies: ["Paravan", "ParavanCore"]),
    ]
)
