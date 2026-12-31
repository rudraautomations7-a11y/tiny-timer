import Foundation

struct ActivitySnapshot: Equatable, Sendable {
    let appName: String
    let bundleId: String
    let domain: String?
    let tabTitle: String?

    var displayLabel: String {
        if let domain, !domain.isEmpty {
            if let tabTitle, !tabTitle.isEmpty {
                return "\(domain) · \(tabTitle)"
            }
            return domain
        }
        return appName
    }

    var groupKey: String {
        if let domain, !domain.isEmpty {
            return domain
        }
        return appName
    }
}

struct ActivitySegment: Codable, Identifiable, Equatable, Sendable {
    let id: UUID
    let appName: String
    let domain: String?
    let tabTitle: String?
    let label: String
    let startedAt: Date
    var endedAt: Date
    var durationSeconds: Int

    enum CodingKeys: String, CodingKey {
        case id
        case appName = "app_name"
        case domain
        case tabTitle = "tab_title"
        case label
        case startedAt = "started_at"
        case endedAt = "ended_at"
        case durationSeconds = "duration_seconds"
    }
}

struct TimerSession: Codable, Identifiable, Equatable, Sendable {
    let id: UUID
    let sessionDate: String // YYYY-MM-DD in local timezone
    let startedAt: Date
    let endedAt: Date
    let totalSeconds: Int
    var segments: [ActivitySegment]
    var syncedToCloud: Bool

    enum CodingKeys: String, CodingKey {
        case id
        case sessionDate = "session_date"
        case startedAt = "started_at"
        case endedAt = "ended_at"
        case totalSeconds = "total_seconds"
        case segments
        case syncedToCloud = "synced_to_cloud"
    }
}

struct AppConfig: Codable, Equatable, Sendable {
    var supabaseUrl: String = ""
    var supabaseAnonKey: String = ""
    var dashboardUrl: String = "" // Optional deployed Vercel/Netlify URL

    var hasSupabase: Bool {
        !supabaseUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !supabaseAnonKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var normalizedSupabaseUrl: String {
        var trimmed = supabaseUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        return trimmed
    }

    var normalizedDashboardUrl: String {
        var trimmed = dashboardUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        return trimmed
    }
}

struct AuthSession: Codable, Equatable, Sendable {
    let accessToken: String
    let refreshToken: String
    let userId: String
    let email: String
    let expiresAt: Date
}

enum TimerPhase: String, Sendable {
    case idle
    case running
    case paused
}

enum SyncStatus: Equatable, Sendable {
    case localOnly
    case signedOut
    case syncing
    case synced(Date)
    case pending(Int)
    case error(String)

    var label: String {
        switch self {
        case .localOnly: return "Local mode"
        case .signedOut: return "Cloud not signed in"
        case .syncing: return "Syncing…"
        case .synced: return "Synced to cloud"
        case .pending(let count): return "\(count) queued"
        case .error(let msg): return msg
        }
    }
}

enum DateHelpers {
    static let isoEncoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            try container.encode(formatter.string(from: date))
        }
        return encoder
    }()

    static let isoDecoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let raw = try container.decode(String.self)
            let withFractional = ISO8601DateFormatter()
            withFractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = withFractional.date(from: raw) { return date }
            let basic = ISO8601DateFormatter()
            basic.formatOptions = [.withInternetDateTime]
            if let date = basic.date(from: raw) { return date }
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Invalid ISO8601 date: \(raw)"
            )
        }
        return decoder
    }()

    static func localDateString(from date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone.current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    static func isoString(from date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }

    static func formatClock(_ totalSeconds: Int) -> String {
        let clamped = max(0, totalSeconds)
        let hours = clamped / 3600
        let minutes = (clamped % 3600) / 60
        let seconds = clamped % 60
        return String(format: "%02d:%02d:%02d", hours, minutes, seconds)
    }
}

enum AppPaths {
    static var supportDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = base.appendingPathComponent("TinyTimer", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    static var sessionsFile: URL {
        supportDirectory.appendingPathComponent("sessions.json")
    }

    static var configFile: URL {
        supportDirectory.appendingPathComponent("config.json")
    }

    static var authFile: URL {
        supportDirectory.appendingPathComponent("auth.json")
    }
}
