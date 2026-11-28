import Darwin
import Foundation
import RempartCore

func log(_ message: String) {
    let stamp = ISO8601DateFormatter().string(from: Date())
    FileHandle.standardError.write(Data("[\(stamp)] \(message)\n".utf8))
}

struct DaemonError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// The root service: applies the schedule, starts and ends blocks,
/// and answers the app over a Unix socket.
final class Daemon {
    private let paths: RempartPaths
    private let enforcer: BlockEnforcer
    private let queue = DispatchQueue(label: "ch.flo.rempart.daemon")
    private var config: RempartConfig
    private var state: DaemonState
    private var lastError: String?
    private var appliedThisRun = false
    private var needsApply = false
    private var lastApply = Date.distantPast
    private var lastDeepCheck = Date.distantPast
    private var server: UnixSocketServer?
    private var timer: DispatchSourceTimer?

    static let tickInterval: TimeInterval = 5
    static let deepCheckInterval: TimeInterval = 60
    /// Big websites change IPs, so they are resolved again regularly.
    static let refreshInterval: TimeInterval = 30 * 60

    init(paths: RempartPaths) {
        self.paths = paths
        enforcer = BlockEnforcer(paths: paths)
        try? FileManager.default.createDirectory(atPath: paths.supportDirectory, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o755])
        config = Self.load(RempartConfig.self, from: paths.configPath)?.sanitized() ?? RempartConfig()
        state = Self.load(DaemonState.self, from: paths.statePath) ?? DaemonState()
    }

    static func load<T: Decodable>(_ type: T.Type, from path: String) -> T? {
        guard let data = FileManager.default.contents(atPath: path) else { return nil }
        do {
            return try RempartJSON.decoder.decode(type, from: data)
        } catch {
            log("Could not read \(path): \(error)")
            return nil
        }
    }

    private func save<T: Encodable>(_ value: T, to path: String) {
        do {
            try RempartJSON.encoder.encode(value).write(to: URL(fileURLWithPath: path), options: .atomic)
            chmod(path, 0o644)
        } catch {
            log("Could not write \(path): \(error)")
        }
    }

    private func saveState() { save(state, to: paths.statePath) }

    func run() -> Never {
        do {
            let server = UnixSocketServer(path: paths.socketPath)
            try server.start { [weak self] data in self?.handle(data) ?? Data() }
            self.server = server
            log("Rampart \(RempartVersion.build) listening on \(paths.socketPath)\(paths.isDevelopment ? " (dry-run)" : "")")
        } catch {
            log("Socket unavailable: \(error.localizedDescription) — the schedule is still enforced")
        }

        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: Self.tickInterval, leeway: .seconds(1))
        timer.setEventHandler { [weak self] in self?.tick() }
        timer.resume()
        self.timer = timer
        dispatchMain()
    }

    // MARK: Requests

    private func handle(_ data: Data) -> Data {
        let response: DaemonResponse = queue.sync {
            do {
                switch try RempartJSON.decoder.decode(DaemonRequest.self, from: data) {
                case .status:
                    break
                case .updateConfig(let newConfig):
                    try updateConfig(newConfig)
                case .startBlock(let minutes):
                    try startBlock(minutes: minutes)
                }
                return DaemonResponse(ok: true, error: nil, status: makeStatus())
            } catch {
                return DaemonResponse(ok: false, error: error.localizedDescription, status: makeStatus())
            }
        }
        return (try? RempartJSON.encoder.encode(response)) ?? Data()
    }

    private func makeStatus() -> DaemonStatus {
        var session = state.session
        session?.resolvedAddresses = [:]
        return DaemonStatus(
            version: RempartVersion.build,
            config: config,
            session: session,
            rulesApplied: appliedThisRun && state.session != nil,
            lastError: lastError,
            serverTime: Date(),
            developmentMode: paths.isDevelopment
        )
    }

    private func updateConfig(_ newConfig: RempartConfig) throws {
        config = newConfig.sanitized()
        save(config, to: paths.configPath)
        log("Configuration updated (schedule \(config.scheduleEnabled ? "on" : "off"), \(config.blocklist.count) entries)")

        if let session = state.session, session.endDate > Date() {
            let merged = SessionPolicy.merge(session, with: config)
            if merged != session {
                state.session = merged
                needsApply = true
                saveState()
            }
        }
        tick()
    }

    private func startBlock(minutes: Int) throws {
        guard (1...SessionPolicy.maxManualMinutes).contains(minutes) else {
            throw DaemonError(message: "Invalid duration.")
        }
        let now = Date()
        if state.session == nil && !config.allowlistMode && config.blocklist.isEmpty {
            throw DaemonError(message: "The blocklist is empty.")
        }
        let before = state.session
        state.session = SessionPolicy.extend(before, until: now.addingTimeInterval(TimeInterval(minutes * 60)),
                                             config: config, now: now)
        if before == nil { needsApply = true }
        log("Manual block requested: \(minutes) min, ends \(state.session!.endDate)")
        saveState()
        tick()
    }

    // MARK: Main loop

    private func tick() {
        let now = Date()

        if let session = state.session, session.endDate <= now {
            log("Block ended")
            state.session = nil
            saveState()
        }

        if config.scheduleEnabled, let window = ScheduleEngine.activeWindow(at: now, week: config.week) {
            let before = state.session
            let extended = SessionPolicy.extend(before, until: window.end, config: config, now: now)
            if extended != before {
                if before == nil {
                    log("Time window active until \(window.end)")
                    needsApply = true
                }
                state.session = extended
                saveState()
            }
        }

        guard var session = state.session else {
            if enforcer.rulesPresent() {
                enforcer.clear(pfToken: &state.pfToken)
                saveState()
            }
            appliedThisRun = false
            lastError = nil
            return
        }

        var mustApply = needsApply || !appliedThisRun
            || now.timeIntervalSince(lastApply) > Self.refreshInterval
            || !enforcer.filesIntact(for: session)
        if !mustApply && now.timeIntervalSince(lastDeepCheck) > Self.deepCheckInterval {
            lastDeepCheck = now
            if !enforcer.firewallIntact() {
                log("Firewall changed externally: reapplying")
                mustApply = true
            }
        }
        guard mustApply else { return }

        let flushStates = needsApply || !appliedThisRun
        do {
            try enforcer.apply(session: &session, pfToken: &state.pfToken, flushStates: flushStates)
            appliedThisRun = true
            needsApply = false
            lastApply = now
            lastDeepCheck = now
            lastError = nil
        } catch {
            lastError = error.localizedDescription
            log("Error: \(error.localizedDescription)")
        }
        state.session = session
        saveState()
    }
}

// MARK: - Entry point

let arguments = CommandLine.arguments
let paths = RempartPaths.current

if arguments.contains("--version") {
    print(RempartVersion.build)
    exit(0)
}

/// Used by the uninstall script: removes the rules, unless a block
/// is still running.
if arguments.contains("--cleanup") {
    var state = Daemon.load(DaemonState.self, from: paths.statePath) ?? DaemonState()
    if let session = state.session, session.endDate > Date() {
        FileHandle.standardError.write(Data("A block is in progress until \(session.endDate). Uninstall refused.\n".utf8))
        exit(2)
    }
    BlockEnforcer(paths: paths).clear(pfToken: &state.pfToken)
    exit(0)
}

guard paths.isDevelopment || getuid() == 0 else {
    log("rempartd must run as root (or with REMPART_DEV_ROOT for dry-run mode).")
    exit(1)
}

signal(SIGPIPE, SIG_IGN)
// Strong reference: the timer and the socket capture the daemon weakly.
let daemon = Daemon(paths: paths)
daemon.run()
