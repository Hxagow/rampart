import AppKit
import Combine
import RempartCore
import ServiceManagement
import SwiftUI

@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()

    /// Last known daemon state (nil when unreachable).
    @Published private(set) var status: DaemonStatus?
    @Published private(set) var connectionError: String?
    /// Draft edited in the window; sent to the daemon with Apply.
    @Published var draft = RempartConfig()
    @Published private(set) var busy = false
    @Published private(set) var helperInstalled = HelperInstaller.isInstalled
    @Published private(set) var launchAtLogin = false
    @Published var notice: String?

    private var timer: Timer?
    #if DEBUG
    var previewFrozen = false
    #endif

    private init() {
        refreshLoginItem()
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            Task { await self?.refresh() }
        }
        Task { await refresh() }
    }

    // MARK: Derived state

    var savedConfig: RempartConfig? { status?.config }
    var isDirty: Bool { savedConfig.map { draft.sanitized() != $0 } ?? false }

    var session: BlockSession? {
        guard let session = status?.session, session.endDate > Date() else { return nil }
        return session
    }

    var isBlocking: Bool { session != nil }

    var helperNeedsUpdate: Bool {
        guard let status, !status.developmentMode else { return false }
        return status.version != RempartVersion.build
    }

    // MARK: Daemon

    func refresh() async {
        #if DEBUG
        if previewFrozen { return }
        #endif
        helperInstalled = HelperInstaller.isInstalled
        do {
            let newStatus = try await DaemonClient.send(.status, timeout: 10)
            adopt(newStatus)
            connectionError = nil
        } catch {
            status = nil
            connectionError = helperInstalled ? L("Service not responding: \(error.localizedDescription)") : nil
        }
    }

    private func adopt(_ newStatus: DaemonStatus, replaceDraft: Bool = false) {
        let keepDraft = isDirty && !replaceDraft
        status = newStatus
        if !keepDraft { draft = newStatus.config }
    }

    /// Asks what to do with unapplied changes.
    /// Returns true when it is fine to continue (close the window, quit).
    func resolvePendingChanges() async -> Bool {
        guard isDirty else { return true }
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = L("Apply your schedule changes?")
        alert.informativeText = L("Changes only take effect once applied. If you discard them, they will be lost.")
        alert.addButton(withTitle: L("Apply"))
        alert.addButton(withTitle: L("Discard Changes"))
        alert.addButton(withTitle: L("Cancel"))
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            await applyDraft()
            return !isDirty
        case .alertSecondButtonReturn:
            discardDraft()
            return true
        default:
            return false
        }
    }

    func discardDraft() {
        if let savedConfig { draft = savedConfig }
    }

    func applyDraft() async {
        guard let savedConfig else { return }
        let config = draft.sanitized()
        let now = Date()

        if config.scheduleEnabled,
           let window = ScheduleEngine.activeWindow(at: now, week: config.week),
           window.end > (session?.endDate ?? .distantPast) {
            let verb = isBlocking ? L("extend the current block") : L("start a block right away")
            guard confirm(
                title: L("A time window covers the current time"),
                message: L("Applying this schedule will \(verb) until \(Formatters.dateTime(window.end)). It cannot be undone."),
                confirmTitle: L("Apply Anyway")
            ) else { return }
        }

        var info: String?
        if let session {
            if session.allowlistMode != config.allowlistMode {
                info = L("The mode change will apply from the next block.")
            } else if !session.allowlistMode && !Set(session.entries).isSubset(of: Set(config.blocklist)) {
                info = L("Removed websites stay blocked until the current block ends.")
            } else if session.allowlistMode && !Set(config.blocklist).isSubset(of: Set(session.entries)) {
                info = L("Websites added to the allowlist will be allowed from the next block.")
            }
        }

        busy = true
        defer { busy = false }
        do {
            adopt(try await DaemonClient.send(.updateConfig(config)), replaceDraft: true)
            notice = info ?? (config == savedConfig ? nil : L("Changes applied."))
        } catch {
            showError(L("Could not apply your changes"), error)
        }
    }

    func startBlock(minutes: Int) async {
        guard let config = savedConfig else { return }
        let end = Date().addingTimeInterval(TimeInterval(minutes * 60))
        let message: String
        if let session {
            guard end > session.endDate else {
                notice = L("The current block already lasts longer.")
                return
            }
            message = L("The current block will be extended until \(Formatters.dateTime(end)).")
        } else {
            let what = config.allowlistMode
                ? L("The whole internet except \(Formatters.entryCount(config.blocklist.count)) will be blocked")
                : L("\(Formatters.entryCount(config.blocklist.count)) will be blocked")
            message = L("\(what) until \(Formatters.dateTime(end)). This block cannot be stopped early, not even by restarting your Mac.")
        }
        guard confirm(title: L("Start the block?"), message: message, confirmTitle: L("Start Block")) else { return }

        busy = true
        defer { busy = false }
        do {
            adopt(try await DaemonClient.send(.startBlock(minutes: minutes)))
        } catch {
            showError(L("Could not start the block"), error)
        }
    }

    // MARK: Service

    func installHelper() async {
        busy = true
        defer { busy = false }
        do {
            try await HelperInstaller.install()
            helperInstalled = HelperInstaller.isInstalled
            for _ in 0..<10 {
                try? await Task.sleep(nanoseconds: 500_000_000)
                await refresh()
                if status != nil { break }
            }
            notice = status == nil ? L("Service installed, waiting for it to start…") : L("Blocking service installed.")
        } catch is HelperInstaller.Cancelled {
        } catch {
            showError(L("Installation failed"), error)
        }
    }

    func uninstallHelper() async {
        guard !isBlocking else { return }
        guard confirm(title: L("Uninstall the service?"),
                      message: L("Your schedule will no longer be applied until the service is reinstalled."),
                      confirmTitle: L("Uninstall")) else { return }
        busy = true
        defer { busy = false }
        do {
            try await HelperInstaller.uninstall()
            await refresh()
            notice = L("Service uninstalled.")
        } catch is HelperInstaller.Cancelled {
        } catch {
            showError(L("Uninstall failed"), error)
        }
    }

    // MARK: Launch at login

    func refreshLoginItem() {
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            showError(L("Launch at login"), error)
        }
        refreshLoginItem()
    }

    // MARK: Imports

    var legacyScheduleAvailable: Bool { Importer.legacySchedule() != nil }

    func importLegacySchedule() {
        guard let legacy = Importer.legacySchedule() else { return }
        draft.week = legacy.week
        draft.scheduleEnabled = legacy.enabled
        draft = draft.sanitized()
        notice = L("Schedule imported from SelfControl Scheduler. Review it, then click Apply.")
    }

    func importSelfControlList() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = []
        panel.allowsOtherFileTypes = true
        panel.message = L("Choose a SelfControl list (.selfcontrol)")
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let list = try Importer.selfControlList(at: url)
            let merged = BlockEntry.normalizedList(draft.blocklist + list.entries)
            let added = merged.count - draft.blocklist.count
            draft.blocklist = merged
            if list.allowlist != draft.allowlistMode {
                notice = (list.allowlist ? L("\(Formatters.entryCount(added)) added. Note: this file was an allowlist.") : L("\(Formatters.entryCount(added)) added. Note: this file was a blocklist."))
            } else {
                notice = L("\(Formatters.entryCount(added)) added.")
            }
        } catch {
            showError(L("Import failed"), error)
        }
    }

    // MARK: Dialogs

    func confirm(title: String, message: String, confirmTitle: String) -> Bool {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = .warning
        alert.addButton(withTitle: confirmTitle)
        alert.addButton(withTitle: L("Cancel"))
        return alert.runModal() == .alertFirstButtonReturn
    }

    func showError(_ title: String, _ error: Error) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = error.localizedDescription
        alert.alertStyle = .critical
        alert.runModal()
    }
}

enum Formatters {
    private static var calendar: Calendar {
        var c = Calendar.current
        c.locale = AppLocale.current
        return c
    }

    static func time(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(AppLocale.current))
    }

    static func dateTime(_ date: Date) -> String {
        if calendar.isDateInToday(date) { return time(date) }
        if calendar.isDateInTomorrow(date) { return L("tomorrow \(time(date))") }
        return date.formatted(Date.FormatStyle().weekday(.wide).day().month().hour().minute().locale(AppLocale.current))
    }

    static func remaining(_ interval: TimeInterval) -> String {
        let total = max(0, Int(interval))
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    /// "30 min", "2 h", "1 h 30": notation readable in English and French alike.
    static func duration(minutes: Int) -> String {
        let h = minutes / 60, m = minutes % 60
        if h == 0 { return "\(m) min" }
        return m == 0 ? "\(h) h" : "\(h) h \(String(format: "%02d", m))"
    }

    static func entrySummary(_ session: BlockSession) -> String {
        let n = session.entries.count
        if session.allowlistMode { return n == 1 ? L("1 website allowed") : L("\(n) websites allowed") }
        return n == 1 ? L("1 website") : L("\(n) websites")
    }

    static func entryCount(_ n: Int) -> String {
        n == 1 ? L("1 entry") : L("\(n) entries")
    }

    static func shortDayName(_ weekday: Int) -> String {
        symbol(calendar.shortStandaloneWeekdaySymbols, weekday)
    }

    static func dayName(_ weekday: Int) -> String {
        symbol(calendar.standaloneWeekdaySymbols, weekday)
    }

    private static func symbol(_ symbols: [String], _ weekday: Int) -> String {
        let name = symbols[max(1, min(7, weekday)) - 1].replacingOccurrences(of: ".", with: "")
        return name.prefix(1).uppercased() + name.dropFirst()
    }
}

#if DEBUG
extension AppModel {
    /// Offscreen rendering for design checks (`Rampart --render-previews <folder>`).
    func debugUse(status: DaemonStatus?) {
        previewFrozen = true
        self.status = status
        if let status { draft = status.config }
        helperInstalled = true
        connectionError = nil
    }
}
#endif
