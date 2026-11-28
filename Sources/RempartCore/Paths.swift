import Foundation

/// System locations used by the app and the daemon.
///
/// In development, the `REMPART_DEV_ROOT` environment variable redirects
/// every file to a local folder and the daemon no longer runs `pfctl`
/// (dry-run mode, no root needed). Keep the path short: a Unix socket path
/// is limited to 104 characters.
public struct RempartPaths {
    public let root: String

    public static let current: RempartPaths = {
        let env = ProcessInfo.processInfo.environment["REMPART_DEV_ROOT"] ?? ""
        return RempartPaths(root: env)
    }()

    public init(root: String) {
        self.root = root.hasSuffix("/") ? String(root.dropLast()) : root
    }

    public var isDevelopment: Bool { !root.isEmpty }

    public static let daemonLabel = "ch.flo.rempart.daemon"

    private func path(_ production: String, dev: String) -> String {
        isDevelopment ? root + "/" + dev : production
    }

    public var socketPath: String { path("/var/run/ch.flo.rempart.sock", dev: "r.sock") }
    public var supportDirectory: String { path("/Library/Application Support/Rempart", dev: "support") }
    public var configPath: String { supportDirectory + "/config.json" }
    public var statePath: String { supportDirectory + "/state.json" }
    public var pfConfBackupPath: String { supportDirectory + "/pf.conf.original" }
    public var helperPath: String { path("/Library/PrivilegedHelperTools/\(Self.daemonLabel)", dev: "helper") }
    public var launchDaemonPlistPath: String { path("/Library/LaunchDaemons/\(Self.daemonLabel).plist", dev: "helper.plist") }
    public var hostsPath: String { path("/private/etc/hosts", dev: "etc/hosts") }
    public var pfConfPath: String { path("/private/etc/pf.conf", dev: "etc/pf.conf") }
    public var pfAnchorDirectory: String { path("/private/etc/pf.anchors", dev: "etc/pf.anchors") }
    public var pfAnchorPath: String { pfAnchorDirectory + "/" + Self.pfAnchorName }

    public static let pfAnchorName = "rempart"
}

public enum RempartVersion {
    /// Bump when the daemon changes: the app will offer to update it.
    public static let build = "1.0.1"
}
