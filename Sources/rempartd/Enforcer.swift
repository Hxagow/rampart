import Darwin
import Foundation
import RempartCore

struct EnforcerError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

struct CommandResult {
    let status: Int32
    let output: String
}

/// Writes and removes the blocking rules: /etc/hosts + pf anchor.
/// Same approach as SelfControl, rewritten in Swift.
final class BlockEnforcer {
    let paths: RempartPaths
    private let fileManager = FileManager.default

    init(paths: RempartPaths) {
        self.paths = paths
    }

    // MARK: Commands

    @discardableResult
    func run(_ executable: String, _ arguments: [String]) -> CommandResult {
        if paths.isDevelopment {
            log("[dry-run] \(executable) \(arguments.joined(separator: " "))")
            if executable.hasSuffix("pfctl") && arguments.contains("info") {
                return CommandResult(status: 0, output: "Status: Enabled")
            }
            if executable.hasSuffix("pfctl") && arguments.contains("rules") {
                let anchor = read(paths.pfAnchorPath)
                return CommandResult(status: 0, output: anchor)
            }
            if executable.hasSuffix("pfctl") && arguments.contains("-E") {
                return CommandResult(status: 0, output: "Token : 424242")
            }
            return CommandResult(status: 0, output: "")
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do {
            try process.run()
        } catch {
            return CommandResult(status: -1, output: error.localizedDescription)
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return CommandResult(status: process.terminationStatus, output: String(decoding: data, as: UTF8.self))
    }

    // MARK: Files

    func read(_ path: String) -> String {
        (try? String(contentsOfFile: path, encoding: .utf8)) ?? ""
    }

    func write(_ contents: String, to path: String) throws {
        try contents.write(toFile: path, atomically: true, encoding: .utf8)
        chmod(path, 0o644)
    }

    // MARK: DNS resolution

    static func resolve(_ host: String) -> [String] {
        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        hints.ai_socktype = SOCK_STREAM
        var result: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, &hints, &result) == 0, let first = result else { return [] }
        defer { freeaddrinfo(first) }

        var addresses = Set<String>()
        var cursor: UnsafeMutablePointer<addrinfo>? = first
        while let info = cursor {
            var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(info.pointee.ai_addr, info.pointee.ai_addrlen, &buffer,
                           socklen_t(buffer.count), nil, 0, NI_NUMERICHOST) == 0 {
                let ip = String(cString: buffer)
                if !IPAddress.isUnroutable(ip) { addresses.insert(ip) }
            }
            cursor = info.pointee.ai_next
        }
        if addresses.isEmpty { addresses.formUnion(resolveBypassingHosts(host)) }
        return addresses.sorted()
    }

    /// getaddrinfo reads /etc/hosts: once a domain is blocked (by Rampart or
    /// SelfControl) it returns 0.0.0.0, so DNS is queried directly instead.
    static func resolveBypassingHosts(_ host: String) -> Set<String> {
        var addresses = Set<String>()
        for type in ["A", "AAAA"] {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/dig")
            process.arguments = ["+short", "+time=2", "+tries=1", type, host]
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            guard (try? process.run()) != nil else { continue }
            let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            process.waitUntilExit()
            for line in output.split(separator: "\n").map(String.init)
            where (IPAddress.isIPv4(line) || IPAddress.isIPv6(line)) && !IPAddress.isUnroutable(line) {
                addresses.insert(line)
            }
        }
        return addresses
    }

    static func resolveAll(_ hosts: [String]) -> [String: [String]] {
        var results: [String: [String]] = [:]
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: hosts.count) { index in
            let addresses = resolve(hosts[index])
            lock.lock()
            results[hosts[index]] = addresses
            lock.unlock()
        }
        return results
    }

    // MARK: Apply / remove

    /// Writes every rule of the block. Updates the session's address cache
    /// and the pf token.
    func apply(session: inout BlockSession, pfToken: inout String?, flushStates: Bool) throws {
        let entries = session.entries.compactMap(BlockEntry.parse)
        var targets = Set<PFTarget>()
        var hostsDomains: [String] = []
        var toResolve: [(domain: String, port: Int?)] = []

        for entry in entries {
            if entry.isIP {
                targets.insert(PFTarget(address: entry.addressWithMask, port: entry.port))
                continue
            }
            let domains = DomainExpander.domains(for: entry.host, includeCommon: session.includeCommonSubdomains)
            if !session.allowlistMode && entry.port == nil { hostsDomains += domains }
            if !session.allowlistMode && DomainExpander.isGoogle(entry.host) { continue }
            toResolve += domains.map { ($0, entry.port) }
        }

        // 1. Resolve DNS before touching /etc/hosts.
        let uniqueDomains = Array(Set(toResolve.map(\.domain)))
        let fresh = Self.resolveAll(uniqueDomains)
        for domain in uniqueDomains {
            var known = Set(session.resolvedAddresses[domain] ?? [])
            known.formUnion(fresh[domain] ?? [])
            session.resolvedAddresses[domain] = known.sorted()
        }
        for item in toResolve {
            for ip in session.resolvedAddresses[item.domain] ?? [] {
                targets.insert(PFTarget(address: ip, port: item.port))
            }
        }

        // 2. /etc/hosts (not needed for an allowlist: pf blocks everything else).
        let hosts = read(paths.hostsPath)
        var seen = Set<String>()
        let updatedHosts = session.allowlistMode
            ? HostsFileEditor.removingBlock(from: hosts)
            : HostsFileEditor.addingBlock(domains: hostsDomains.filter { seen.insert($0).inserted }, to: hosts)
        if updatedHosts != hosts {
            try write(updatedHosts, to: paths.hostsPath)
        }

        // 3. pf anchor.
        try fileManager.createDirectory(atPath: paths.pfAnchorDirectory, withIntermediateDirectories: true)
        let rules = PFConfigEditor.anchorRules(targets: Array(targets), allowlist: session.allowlistMode,
                                               allowLocalNetworks: session.allowLocalNetworks)
        try write(rules, to: paths.pfAnchorPath)

        let conf = read(paths.pfConfPath)
        if !PFConfigEditor.containsAnchor(conf, name: RempartPaths.pfAnchorName, path: paths.pfAnchorPath) {
            if !fileManager.fileExists(atPath: paths.pfConfBackupPath) {
                try? conf.write(toFile: paths.pfConfBackupPath, atomically: true, encoding: .utf8)
            }
            try write(PFConfigEditor.addingAnchor(to: conf, name: RempartPaths.pfAnchorName, path: paths.pfAnchorPath),
                      to: paths.pfConfPath)
        }

        var arguments = ["-f", paths.pfConfPath]
        if flushStates { arguments += ["-F", "states"] }
        if pfToken == nil || !pfIsEnabled() {
            pfToken = nil
            arguments.insert("-E", at: 0)
        }
        let result = run("/sbin/pfctl", arguments)
        if pfToken == nil,
           let line = result.output.components(separatedBy: "\n").first(where: { $0.hasPrefix("Token : ") }) {
            pfToken = String(line.dropFirst("Token : ".count)).trimmingCharacters(in: .whitespaces)
        }
        guard result.status == 0 else {
            throw EnforcerError(message: "pfctl failed: \(result.output.trimmingCharacters(in: .whitespacesAndNewlines))")
        }
        flushDNSCache()
        log("Rules applied: \(entries.count) entries, \(targets.count) pf targets, \(hostsDomains.count) hosts domains")
    }

    func clear(pfToken: inout String?) {
        let hosts = read(paths.hostsPath)
        if HostsFileEditor.containsBlock(hosts) {
            try? write(HostsFileEditor.removingBlock(from: hosts), to: paths.hostsPath)
        }
        if fileManager.fileExists(atPath: paths.pfAnchorPath) {
            try? write("", to: paths.pfAnchorPath)
        }
        let conf = read(paths.pfConfPath)
        if PFConfigEditor.containsAnchor(conf, name: RempartPaths.pfAnchorName, path: paths.pfAnchorPath) {
            try? write(PFConfigEditor.removingAnchor(from: conf, name: RempartPaths.pfAnchorName, path: paths.pfAnchorPath),
                       to: paths.pfConfPath)
        }
        if let token = pfToken {
            run("/sbin/pfctl", ["-X", token, "-f", paths.pfConfPath])
        } else {
            run("/sbin/pfctl", ["-f", paths.pfConfPath])
        }
        pfToken = nil
        flushDNSCache()
        log("Rules removed")
    }

    // MARK: Checks

    func rulesPresent() -> Bool {
        HostsFileEditor.containsBlock(read(paths.hostsPath))
            || PFConfigEditor.containsAnchor(read(paths.pfConfPath), name: RempartPaths.pfAnchorName, path: paths.pfAnchorPath)
    }

    /// Quick check (file reads), run on every tick.
    func filesIntact(for session: BlockSession) -> Bool {
        let hostsOK = session.allowlistMode || HostsFileEditor.containsBlock(read(paths.hostsPath))
        let confOK = PFConfigEditor.containsAnchor(read(paths.pfConfPath), name: RempartPaths.pfAnchorName, path: paths.pfAnchorPath)
        let anchorOK = !read(paths.pfAnchorPath).isEmpty
        return hostsOK && confOK && anchorOK
    }

    /// Full check (calls pfctl), run once a minute.
    func firewallIntact() -> Bool {
        guard pfIsEnabled() else { return false }
        let rules = run("/sbin/pfctl", ["-a", RempartPaths.pfAnchorName, "-s", "rules"]).output
        return rules.contains("quick")
    }

    func pfIsEnabled() -> Bool {
        run("/sbin/pfctl", ["-s", "info"]).output.contains("Status: Enabled")
    }

    func flushDNSCache() {
        run("/usr/bin/dscacheutil", ["-flushcache"])
        run("/usr/bin/killall", ["-HUP", "mDNSResponder"])
    }
}
