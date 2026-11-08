// SPDX-License-Identifier: GPL-3.0-only
import Foundation
@testable import ParavanCore

/// Depo kökü (`Tests/ParavanCoreTests/TestSupport.swift` → üç üst klasör).
let packageRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

func identity(_ name: String, path: String? = nil, signing: String? = nil, team: String? = nil, apple: Bool = false) -> ProcessIdentity {
    ProcessIdentity(path: path ?? "/Applications/\(name).app/Contents/MacOS/\(name)", bundleIdentifier: "test.\(name.lowercased())", signingIdentifier: signing, teamIdentifier: team, displayName: name, isAppleSystem: apple)
}

func flow(_ process: ProcessIdentity = identity("Safari", signing: "com.apple.Safari"), direction: ConnectionDirection = .outgoing, proto: IPProtocol = .tcp, host: String? = "www.apple.com", address: String = "17.253.144.10", port: UInt16? = 443) -> FlowDescriptor {
    FlowDescriptor(process: process, pid: 100, direction: direction, ipProtocol: proto, remoteHost: host, remoteAddress: address, remotePort: port)
}
