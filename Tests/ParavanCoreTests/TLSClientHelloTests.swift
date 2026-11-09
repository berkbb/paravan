// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Testing
@testable import ParavanCore

@Suite struct TLSClientHelloTests {
    /// En küçük geçerli ClientHello: isteğe bağlı bir ek ve ardından server_name eki.
    static func hello(name: String?, nameType: UInt8 = 0) -> Data {
        func u16(_ value: Int) -> [UInt8] { [UInt8(value >> 8), UInt8(value & 0xFF)] }
        var extensions: [UInt8] = [0x00, 0x0B] + u16(2) + [0x01, 0x00] // ec_point_formats
        if let name {
            let bytes = Array(name.utf8)
            let entry = [nameType] + u16(bytes.count) + bytes
            let list = u16(entry.count) + entry
            extensions += [0x00, 0x00] + u16(list.count) + list
        }
        var body: [UInt8] = [0x03, 0x03] + Array(repeating: 0xAB, count: 32)
        body += [0x00] + u16(2) + [0x13, 0x01] + [0x01, 0x00] + u16(extensions.count) + extensions
        let handshake: [UInt8] = [0x01, 0x00] + u16(body.count) + body
        return Data([0x16, 0x03, 0x01] + u16(handshake.count) + handshake)
    }

    @Test func readsTheServerName() {
        #expect(TLSClientHello.serverName(in: Self.hello(name: "WWW.Example.com.")) == "www.example.com")
    }

    @Test func rejectsMissingBrokenOrInvalidNames() {
        #expect(TLSClientHello.serverName(in: Self.hello(name: nil)) == nil)
        #expect(TLSClientHello.serverName(in: Self.hello(name: "93.184.216.34")) == nil)
        #expect(TLSClientHello.serverName(in: Self.hello(name: "bad name.com")) == nil)
        #expect(TLSClientHello.serverName(in: Self.hello(name: "example.com", nameType: 1)) == nil)
        #expect(TLSClientHello.serverName(in: Data("GET / HTTP/1.1\r\n".utf8)) == nil)
        let full = Self.hello(name: "www.example.com")
        for length in [0, 5, 40, full.count - 3] {
            #expect(TLSClientHello.serverName(in: full.prefix(length)) == nil)
        }
    }
}
