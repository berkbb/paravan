// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import Observation
import ParavanCore

/// Günlük penceresinin verisi: `AppLog` kayıtlarını ana iş parçacığında tutar, yeni kayıt gelince yenilenir.
@Observable
final class LogStore {
    static let shared = LogStore(log: .shared)

    enum Scope: String, CaseIterable, Identifiable {
        case all, problems

        var id: String { rawValue }
    }

    private(set) var entries: [AppLog.Entry]
    var scope: Scope = .all
    var searchText = ""
    @ObservationIgnored let log: AppLog
    @ObservationIgnored private var observer: UUID?
    @ObservationIgnored private var refreshPending = false

    init(log: AppLog) {
        self.log = log
        entries = log.entries
        observer = log.observe { [weak self] in
            Task { @MainActor in self?.scheduleRefresh() }
        }
    }

    isolated deinit {
        if let observer { log.removeObserver(observer) }
    }

    var visibleEntries: [AppLog.Entry] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return entries.filter { entry in
            (scope == .all || entry.level.isProblem)
                && (query.isEmpty || entry.message.localizedCaseInsensitiveContains(query)
                    || entry.detail?.localizedCaseInsensitiveContains(query) == true)
        }
    }

    var hasFile: Bool {
        log.fileURL.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
    }

    func refresh() {
        refreshPending = false
        entries = log.entries
    }

    func clear() {
        log.clear()
        refresh()
    }

    func revealFile() {
        guard hasFile, let url = log.fileURL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func openInConsole() {
        guard hasFile, let url = log.fileURL,
              let console = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Console") else { return }
        NSWorkspace.shared.open([url], withApplicationAt: console, configuration: NSWorkspace.OpenConfiguration())
    }

    private func scheduleRefresh() {
        guard !refreshPending else { return }
        refreshPending = true
        Task { @MainActor in self.refresh() }
    }
}
