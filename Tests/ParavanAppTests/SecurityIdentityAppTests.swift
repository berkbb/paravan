// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Testing
@testable import Paravan
@testable import ParavanCore

/// Gözlem kipinde incelenemeden biten süreç: örneklemenin geç kalmasıdır, imza sorunu sayılmaz.
@Suite struct SecurityIdentityAppTests {
    @Test func aProcessThatEndedBeforeSamplingIsNotASignatureIssue() throws {
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/usr/bin/true")
        try child.run()
        child.waitUntilExit()
        let identity = AppModel.observedIdentity(pid: child.processIdentifier, command: "true")
        #expect(identity.signatureProblem == .processEnded && identity.hasSignatureIssue == nil && identity.signingIdentifier == nil)
        // Bu kimlik imza kayıtlarına girmez.
        var tracker = SignatureTracker()
        #expect(tracker.observe(identity) == nil && tracker.entries.isEmpty)
        // Süzgecin kimliği ise okunamayan süreci sorunlu sayar.
        #expect(CodeSignature.identity(from: nil, fallbackPath: "").hasSignatureIssue == true)
    }
}
