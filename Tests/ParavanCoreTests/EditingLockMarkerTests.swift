// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Testing
@testable import ParavanCore

@Suite struct EditingLockMarkerTests {
    @Test func userOwnedFileDoesNotCountAsMarker() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("paravan-lock-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: url) }
        let marker = EditingLockMarker(fileURL: url)
        #expect(!marker.isPresent)
        try Data().write(to: url)
        #expect(!marker.isPresent) // kullanıcıya ait: sahte işaret
        #expect(EditingLockMarker(fileURL: URL(fileURLWithPath: "/etc/hosts")).isPresent) // root'a ait
    }

    @Test func commandsQuoteThePathAndSetRootOwnership() {
        let marker = EditingLockMarker()
        #expect(marker.createCommand.contains("'/Library/Application Support/Paravan/editing-lock'"))
        #expect(marker.createCommand.contains("chown root:wheel"))
        #expect(!marker.createCommand.contains("\""))
        #expect(marker.removeCommand == "/bin/rm -f '/Library/Application Support/Paravan/editing-lock'")
        #expect(PacketFilter.administratorScript(marker.createCommand).hasPrefix("do shell script"))
    }
}
