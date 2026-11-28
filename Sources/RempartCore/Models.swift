import Foundation

// MARK: - Schedule

/// A time window in minutes since midnight (0…1439).
/// If `end < start`, the window ends the next day (e.g. 22:00 → 07:00).
public struct TimeSlot: Codable, Equatable, Hashable, Identifiable {
    public var id: UUID
    public var start: Int
    public var end: Int

    public init(id: UUID = UUID(), start: Int, end: Int) {
        self.id = id
        self.start = start
        self.end = end
    }

    public var isValid: Bool {
        (0..<1440).contains(start) && (0..<1440).contains(end) && start != end
    }

    public var crossesMidnight: Bool { end < start }
}

/// One day of the schedule. `id` follows `Calendar.weekday`: 1 = Sunday … 7 = Saturday.
/// Compatible with the SelfControl Scheduler JSON format (the `name` field is ignored).
public struct DayPlan: Codable, Equatable, Identifiable {
    public let id: Int
    public var enabled: Bool
    public var slots: [TimeSlot]

    public init(id: Int, enabled: Bool, slots: [TimeSlot]) {
        self.id = id
        self.enabled = enabled
        self.slots = slots
    }

    public static let maxSlots = 8
    /// Display order: Monday → Sunday.
    public static let displayOrder = [2, 3, 4, 5, 6, 7, 1]

    /// Empty week: users create their own windows instead of finding
    /// a pre-filled schedule they never chose.
    public static var defaultWeek: [DayPlan] {
        displayOrder.map { DayPlan(id: $0, enabled: true, slots: []) }
    }
}

// MARK: - Configuration

public struct RempartConfig: Codable, Equatable {
    public var scheduleEnabled: Bool
    public var week: [DayPlan]
    /// Normalized entries (see `BlockEntry`).
    public var blocklist: [String]
    /// Allowlist: everything is blocked except the entries.
    public var allowlistMode: Bool
    public var includeCommonSubdomains: Bool
    public var allowLocalNetworks: Bool

    public static let defaultBlocklist = [
        "instagram.com", "cdninstagram.com",
        "tiktok.com", "tiktokcdn.com", "tiktokv.com",
        "facebook.com", "fb.com", "fbcdn.net",
        "netflix.com", "nflxvideo.net",
        "linkedin.com",
        "x.com", "twitter.com", "t.co", "twimg.com",
    ]

    /// The schedule is off by default: installing the service must never
    /// start a block without an explicit action.
    public init(
        scheduleEnabled: Bool = false,
        week: [DayPlan] = DayPlan.defaultWeek,
        blocklist: [String] = RempartConfig.defaultBlocklist,
        allowlistMode: Bool = false,
        includeCommonSubdomains: Bool = true,
        allowLocalNetworks: Bool = true
    ) {
        self.scheduleEnabled = scheduleEnabled
        self.week = week
        self.blocklist = blocklist
        self.allowlistMode = allowlistMode
        self.includeCommonSubdomains = includeCommonSubdomains
        self.allowLocalNetworks = allowLocalNetworks
    }

    enum CodingKeys: String, CodingKey {
        case scheduleEnabled, week, blocklist, allowlistMode, includeCommonSubdomains, allowLocalNetworks
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = RempartConfig()
        scheduleEnabled = try c.decodeIfPresent(Bool.self, forKey: .scheduleEnabled) ?? d.scheduleEnabled
        week = try c.decodeIfPresent([DayPlan].self, forKey: .week) ?? d.week
        blocklist = try c.decodeIfPresent([String].self, forKey: .blocklist) ?? d.blocklist
        allowlistMode = try c.decodeIfPresent(Bool.self, forKey: .allowlistMode) ?? d.allowlistMode
        includeCommonSubdomains = try c.decodeIfPresent(Bool.self, forKey: .includeCommonSubdomains) ?? d.includeCommonSubdomains
        allowLocalNetworks = try c.decodeIfPresent(Bool.self, forKey: .allowLocalNetworks) ?? d.allowLocalNetworks
    }

    /// Guarantees 7 days (Monday → Sunday), at most 8 valid windows per day,
    /// and a normalized, deduplicated entry list.
    public func sanitized() -> RempartConfig {
        var copy = self
        copy.week = DayPlan.displayOrder.map { id in
            guard var plan = week.first(where: { $0.id == id }) else {
                return DayPlan(id: id, enabled: false, slots: [])
            }
            plan.slots = Array(plan.slots.filter(\.isValid).prefix(DayPlan.maxSlots))
            return plan
        }
        copy.blocklist = BlockEntry.normalizedList(blocklist)
        return copy
    }
}

// MARK: - Daemon state

/// A running block. Its list is frozen when it starts: websites can be
/// added but not removed, and its end can only move later.
public struct BlockSession: Codable, Equatable {
    public var startedAt: Date
    public var endDate: Date
    public var entries: [String]
    public var allowlistMode: Bool
    public var includeCommonSubdomains: Bool
    public var allowLocalNetworks: Bool
    /// Domain → IP cache. Once `/etc/hosts` is edited, DNS resolution
    /// returns 0.0.0.0, so known addresses are kept.
    public var resolvedAddresses: [String: [String]]

    public init(startedAt: Date, endDate: Date, entries: [String], allowlistMode: Bool,
                includeCommonSubdomains: Bool, allowLocalNetworks: Bool,
                resolvedAddresses: [String: [String]] = [:]) {
        self.startedAt = startedAt
        self.endDate = endDate
        self.entries = entries
        self.allowlistMode = allowlistMode
        self.includeCommonSubdomains = includeCommonSubdomains
        self.allowLocalNetworks = allowLocalNetworks
        self.resolvedAddresses = resolvedAddresses
    }
}

public struct DaemonState: Codable, Equatable {
    public var session: BlockSession?
    public var pfToken: String?

    public init(session: BlockSession? = nil, pfToken: String? = nil) {
        self.session = session
        self.pfToken = pfToken
    }
}

// MARK: - App ↔ daemon protocol

public struct DaemonStatus: Codable, Equatable {
    public var version: String
    public var config: RempartConfig
    public var session: BlockSession?
    public var rulesApplied: Bool
    public var lastError: String?
    public var serverTime: Date
    public var developmentMode: Bool

    public init(version: String, config: RempartConfig, session: BlockSession?, rulesApplied: Bool,
                lastError: String?, serverTime: Date, developmentMode: Bool) {
        self.version = version
        self.config = config
        self.session = session
        self.rulesApplied = rulesApplied
        self.lastError = lastError
        self.serverTime = serverTime
        self.developmentMode = developmentMode
    }
}

public enum DaemonRequest: Codable, Equatable {
    case status
    case updateConfig(RempartConfig)
    case startBlock(minutes: Int)
}

public struct DaemonResponse: Codable {
    public var ok: Bool
    public var error: String?
    public var status: DaemonStatus?

    public init(ok: Bool, error: String?, status: DaemonStatus?) {
        self.ok = ok
        self.error = error
        self.status = status
    }
}

public enum RempartJSON {
    public static var encoder: JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.sortedKeys]
        return e
    }

    public static var decoder: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }
}
