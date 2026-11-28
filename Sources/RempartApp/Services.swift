import Foundation
import RempartCore

struct RempartError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

enum DaemonClient {
    static func send(_ request: DaemonRequest, timeout: TimeInterval = 60) async throws -> DaemonStatus {
        try await Task.detached(priority: .userInitiated) {
            let payload = try RempartJSON.encoder.encode(request)
            let data = try UnixSocket.request(path: RempartPaths.current.socketPath, payload: payload, timeout: timeout)
            let response = try RempartJSON.decoder.decode(DaemonResponse.self, from: data)
            if !response.ok { throw RempartError(message: response.error.map { Bundle.main.localizedString(forKey: $0, value: $0, table: nil) } ?? L("Unknown error")) }
            guard let status = response.status else { throw RempartError(message: L("Empty response from the service")) }
            return status
        }.value
    }
}

/// Installs the root daemon through a macOS administrator prompt (once).
enum HelperInstaller {
    struct Cancelled: Error {}

    static var isInstalled: Bool {
        let paths = RempartPaths.current
        if paths.isDevelopment { return true }
        return FileManager.default.fileExists(atPath: paths.helperPath)
            && FileManager.default.fileExists(atPath: paths.launchDaemonPlistPath)
    }

    static func install() async throws {
        try await runPrivileged(script: "install-helper",
                                prompt: L("Rampart needs to install its blocking service."))
    }

    static func uninstall() async throws {
        try await runPrivileged(script: "uninstall-helper",
                                prompt: L("Rampart needs to remove its blocking service."))
    }

    private static func runPrivileged(script: String, prompt: String) async throws {
        guard let scriptPath = Bundle.main.path(forResource: script, ofType: "sh") else {
            throw RempartError(message: L("Script \(script).sh not found: launch the app from the bundle built by build.sh."))
        }
        let command = ["/bin/zsh", scriptPath, Bundle.main.bundlePath].map(shellQuote).joined(separator: " ")
        let source = "do shell script \(appleScriptString(command)) with prompt \(appleScriptString(prompt)) with administrator privileges"

        try await Task.detached(priority: .userInitiated) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            process.arguments = ["-e", source]
            let errorPipe = Pipe()
            process.standardError = errorPipe
            process.standardOutput = Pipe()
            try process.run()
            let errorData = errorPipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else {
                let text = String(decoding: errorData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                if text.contains("-128") { throw Cancelled() }
                throw RempartError(message: cleanAppleScriptError(text))
            }
        }.value
    }

    static func shellQuote(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    static func appleScriptString(_ s: String) -> String {
        "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    /// "0:123: execution error: message (2)" → "message"
    static func cleanAppleScriptError(_ text: String) -> String {
        guard let range = text.range(of: "execution error: ") else { return text }
        var message = String(text[range.upperBound...])
        if let paren = message.range(of: " (", options: .backwards) { message = String(message[..<paren.lowerBound]) }
        return message
    }
}

/// Imports from SelfControl Scheduler and .selfcontrol files.
enum Importer {
    static let legacySchedulerDomain = "ch.flo.SelfControlScheduler"

    static func legacySchedule() -> (week: [DayPlan], enabled: Bool)? {
        guard let defaults = UserDefaults(suiteName: legacySchedulerDomain),
              let data = defaults.data(forKey: "weeklySchedule"),
              let week = try? JSONDecoder().decode([DayPlan].self, from: data),
              week.count == 7 else { return nil }
        let enabled = defaults.object(forKey: "scheduleEnabled") == nil ? true : defaults.bool(forKey: "scheduleEnabled")
        return (week, enabled)
    }

    /// SelfControl list file (a plist with `HostBlacklist` and `BlockAsWhitelist`).
    static func selfControlList(at url: URL) throws -> (entries: [String], allowlist: Bool) {
        let data = try Data(contentsOf: url)
        guard let plist = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            throw RempartError(message: L("Could not read the .selfcontrol file."))
        }
        let entries = (plist["HostBlacklist"] as? [String]) ?? (plist["Blocklist"] as? [String]) ?? []
        let allowlist = (plist["BlockAsWhitelist"] as? Bool) ?? false
        return (BlockEntry.normalizedList(entries), allowlist)
    }
}
