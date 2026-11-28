import Darwin
import Foundation

/// A list entry: domain, IP or CIDR network, with an optional port.
/// Accepted formats: `example.com`, `https://www.example.com/page`, `*.example.com`,
/// `example.com:443`, `1.2.3.4`, `10.0.0.0/8`, `[2001:db8::1]:443`.
public struct BlockEntry: Hashable, CustomStringConvertible {
    public var host: String
    public var port: Int?
    public var maskLength: Int?

    public init(host: String, port: Int? = nil, maskLength: Int? = nil) {
        self.host = host
        self.port = port
        self.maskLength = maskLength
    }

    public var isIPv4: Bool { IPAddress.isIPv4(host) }
    public var isIPv6: Bool { IPAddress.isIPv6(host) }
    public var isIP: Bool { isIPv4 || isIPv6 }

    /// Address in pf format (`1.2.3.0/24`).
    public var addressWithMask: String {
        maskLength.map { "\(host)/\($0)" } ?? host
    }

    public var description: String {
        let base = addressWithMask
        guard let port else { return base }
        return isIPv6 ? "[\(base)]:\(port)" : "\(base):\(port)"
    }

    public static func parse(_ raw: String) -> BlockEntry? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !s.isEmpty, !s.hasPrefix("#") else { return nil }
        if let scheme = s.range(of: "://") { s = String(s[scheme.upperBound...]) }

        var host: String
        var port: Int?
        var mask: Int?

        if s.hasPrefix("[") {
            guard let close = s.firstIndex(of: "]") else { return nil }
            host = String(s[s.index(after: s.startIndex)..<close])
            let rest = s[s.index(after: close)...]
            if rest.hasPrefix(":") {
                guard let p = Int(rest.dropFirst().prefix(while: \.isNumber)) else { return nil }
                port = p
            }
        } else {
            var main = s
            var afterSlash: String?
            if let slash = s.firstIndex(of: "/") {
                main = String(s[..<slash])
                afterSlash = String(s[s.index(after: slash)...])
            }
            // A single ":" means a port. Several mean an IPv6 address without brackets.
            if main.filter({ $0 == ":" }).count == 1, let colon = main.lastIndex(of: ":") {
                guard let p = Int(main[main.index(after: colon)...]) else { return nil }
                port = p
                main = String(main[..<colon])
            }
            host = main
            // After "/": a CIDR mask for an IP, otherwise a URL path (ignored).
            if let afterSlash, IPAddress.isIPv4(host) || IPAddress.isIPv6(host) {
                var maskPart = Substring(afterSlash)
                if let colon = maskPart.firstIndex(of: ":") {
                    guard let p = Int(maskPart[maskPart.index(after: colon)...]) else { return nil }
                    port = p
                    maskPart = maskPart[..<colon]
                }
                guard let m = Int(maskPart) else { return nil }
                mask = m
            }
        }

        if let slash = host.firstIndex(of: "/") {
            guard let m = Int(host[host.index(after: slash)...]) else { return nil }
            mask = m
            host = String(host[..<slash])
        }
        if host.hasPrefix("*.") { host.removeFirst(2) }
        while host.hasSuffix(".") { host.removeLast() }
        guard !host.isEmpty else { return nil }
        if let port, !(1...65_535).contains(port) { return nil }

        if IPAddress.isIPv4(host) {
            if let mask, !(0...32).contains(mask) { return nil }
        } else if IPAddress.isIPv6(host) {
            if let mask, !(0...128).contains(mask) { return nil }
        } else {
            guard mask == nil, isValidDomain(host) else { return nil }
        }
        return BlockEntry(host: host, port: port, maskLength: mask)
    }

    static func isValidDomain(_ host: String) -> Bool {
        guard host.count <= 253, host.contains(".") else { return false }
        let allowed = Set("abcdefghijklmnopqrstuvwxyz0123456789-")
        return host.split(separator: ".", omittingEmptySubsequences: false).allSatisfy { label in
            !label.isEmpty && label.count <= 63 && label.allSatisfy(allowed.contains)
                && !label.hasPrefix("-") && !label.hasSuffix("-")
        }
    }

    /// Normalizes, drops invalid entries and deduplicates while keeping order.
    public static func normalizedList(_ raw: [String]) -> [String] {
        var seen = Set<String>()
        return raw.compactMap { parse($0)?.description }.filter { seen.insert($0).inserted }
    }
}

public enum IPAddress {
    public static func isIPv4(_ s: String) -> Bool {
        var addr = in_addr()
        return s.withCString { inet_pton(AF_INET, $0, &addr) } == 1
    }

    public static func isIPv6(_ s: String) -> Bool {
        var addr = in6_addr()
        return s.withCString { inet_pton(AF_INET6, $0, &addr) } == 1
    }

    /// Addresses not worth blocking (returned by /etc/hosts once a block is active).
    public static func isUnroutable(_ s: String) -> Bool {
        s == "0.0.0.0" || s == "::" || s == "::1" || s.hasPrefix("127.") || s.contains("%")
    }
}

/// Related domains to block along with a given domain.
public enum DomainExpander {
    static let extras: [(suffix: String, domains: [String])] = [
        ("twitter.com", ["api.twitter.com", "mobile.twitter.com"]),
        ("x.com", ["api.x.com"]),
        ("netflix.com", ["assets.nflxext.com", "codex.nflxext.com", "nflxext.com"]),
        ("facebook.com", ["m.facebook.com", "web.facebook.com"]),
        ("instagram.com", ["i.instagram.com"]),
        ("reddit.com", ["old.reddit.com", "new.reddit.com"]),
        ("youtube.com", ["m.youtube.com", "youtu.be"]),
        ("linkedin.com", ["fr.linkedin.com"]),
    ]

    public static func domains(for host: String, includeCommon: Bool) -> [String] {
        var out = [host]
        if includeCommon {
            out.append(host.hasPrefix("www.") ? String(host.dropFirst(4)) : "www." + host)
            for extra in extras where host == extra.suffix || host.hasSuffix("." + extra.suffix) {
                out += extra.domains
            }
        }
        var seen = Set<String>()
        return out.filter { seen.insert($0).inserted }
    }

    /// Google shares its IPs across all its services: blocking google.com by IP
    /// would also cut Gmail, Drive… so Google is only blocked through /etc/hosts.
    public static func isGoogle(_ host: String) -> Bool {
        let labels = host.split(separator: ".")
        guard let index = labels.lastIndex(of: "google") else { return false }
        return labels.count - index <= 3
    }
}
