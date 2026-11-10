// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Bir alt sürecin tamamlanmış çıktısı.
public struct ProcessResult: Sendable, Equatable {
    public let exitCode: Int32
    public let stdout: String
    public let stderr: String

    public init(exitCode: Int32, stdout: String, stderr: String) {
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
    }
}

public enum CommandError: Error, Equatable, Sendable {
    case notFound
    case timedOut
    case cancelled
    case failed(code: Int32, message: String)
}

/// Sistem araçlarını (`lsof`, `nettop`, `networksetup`) çalıştırır; zaman aşımı ve iptal destekler. Yalnızca yolu sabit
/// sistem ikilileri çalıştırılır; kullanıcı girdisi program adı olmaz.
public struct CommandRunner: Sendable {
    public let executableURL: URL

    public init(executableURL: URL) {
        self.executableURL = executableURL
    }

    public init(path: String) {
        self.init(executableURL: URL(fileURLWithPath: path))
    }

    /// stdout en çok bu kadar tutulur (lsof binlerce satır üretebilir; 32 MB bol bol yeter).
    public static let maxOutputBytes = 32 << 20

    /// `quiet`: sürekli tekrarlanan örnekleme çağrıları için başarılı çıkış günlüğe yazılmaz (hatalar her zaman yazılır).
    public func run(_ arguments: [String], timeout: TimeInterval = 20, quiet: Bool = false) async throws -> ProcessResult {
        guard FileManager.default.isExecutableFile(atPath: executableURL.path) else { throw CommandError.notFound }
        let clock = ContinuousClock.now
        let label = executableURL.lastPathComponent
        do {
            let result = try await launch(arguments, timeout: timeout)
            if !quiet || result.exitCode != 0 {
                AppLog.shared.info(.monitor, "\(label) exited with code \(result.exitCode) in \(AppLog.milliseconds(since: clock)) ms")
            }
            return result
        } catch {
            AppLog.shared.warning(.monitor, "\(label) failed after \(AppLog.milliseconds(since: clock)) ms", detail: String(describing: error))
            throw error
        }
    }

    private func launch(_ arguments: [String], timeout: TimeInterval) async throws -> ProcessResult {
        let box = ProcessBox(executableURL: executableURL, arguments: arguments)
        let state = RunState()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<ProcessResult, Error>) in
                let readers = DispatchGroup()
                readers.enter()
                readers.enter()
                box.process.terminationHandler = { finished in
                    let code = finished.terminationStatus
                    readers.notify(queue: .global()) { continuation.resume(with: state.finish(exitCode: code)) }
                }
                do {
                    try box.process.run()
                } catch {
                    box.process.terminationHandler = nil
                    continuation.resume(throwing: CommandError.notFound)
                    return
                }
                DispatchQueue.global().async {
                    box.drain(box.stdoutPipe) { state.append(stdout: $0) }
                    readers.leave()
                }
                DispatchQueue.global().async {
                    box.drain(box.stderrPipe) { state.append(stderr: $0) }
                    readers.leave()
                }
                if state.isCancelled { box.terminate() }
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                    if box.isRunning {
                        state.markTimedOut()
                        box.terminate()
                    }
                }
            }
        } onCancel: {
            state.markCancelled()
            box.terminate()
        }
    }
}

private final class ProcessBox: @unchecked Sendable {
    let process = Process()
    let stdoutPipe = Pipe()
    let stderrPipe = Pipe()

    init(executableURL: URL, arguments: [String]) {
        process.executableURL = executableURL
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
        // Sistem araçları kullanıcının dilinden bağımsız, makinece okunur çıktı versin.
        process.environment = ["LANG": "C", "LC_ALL": "C", "PATH": "/usr/bin:/bin:/usr/sbin:/sbin"]
    }

    var isRunning: Bool { process.isRunning }

    func terminate() {
        guard process.isRunning else { return }
        process.terminate()
        let pid = process.processIdentifier
        DispatchQueue.global().asyncAfter(deadline: .now() + 2) { [self] in
            if process.isRunning { kill(pid, SIGKILL) }
        }
    }

    func drain(_ pipe: Pipe, _ consume: (Data) -> Void) {
        let handle = pipe.fileHandleForReading
        while true {
            let data = handle.availableData
            if data.isEmpty { break }
            consume(data)
        }
    }
}

private final class RunState: @unchecked Sendable {
    private let lock = NSLock()
    private var stdout = Data()
    private var stderr = Data()
    private var cancelled = false
    private var timedOut = false

    var isCancelled: Bool { lock.withLock { cancelled } }
    func markCancelled() { lock.withLock { cancelled = true } }
    func markTimedOut() { lock.withLock { timedOut = true } }

    func append(stdout data: Data) {
        lock.withLock { if stdout.count + data.count <= CommandRunner.maxOutputBytes { stdout.append(data) } }
    }

    func append(stderr data: Data) {
        lock.withLock { if stderr.count < 1 << 20 { stderr.append(data) } }
    }

    func finish(exitCode: Int32) -> Result<ProcessResult, Error> {
        lock.withLock {
            if cancelled { return .failure(CommandError.cancelled) }
            if timedOut { return .failure(CommandError.timedOut) }
            return .success(ProcessResult(exitCode: exitCode, stdout: String(decoding: stdout, as: UTF8.self), stderr: String(decoding: stderr, as: UTF8.self)))
        }
    }
}
