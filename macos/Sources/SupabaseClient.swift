import Foundation

struct SupabaseError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

final class SupabaseClient: @unchecked Sendable {
    private let session = URLSession.shared

    // MARK: - Email + Password (instant, no email rate limit)

    func signInWithPassword(config: AppConfig, email: String, password: String) async throws -> AuthSession {
        guard config.hasSupabase else {
            throw SupabaseError(message: "Supabase URL and key are not configured yet.")
        }
        let url = URL(string: "\(config.normalizedSupabaseUrl)/auth/v1/token?grant_type=password")!
        return try await performAuthPOST(
            url: url,
            config: config,
            body: [
                "email": email.trimmingCharacters(in: .whitespacesAndNewlines),
                "password": password
            ],
            fallback: "Invalid email or password."
        )
    }

    func signUpWithPassword(config: AppConfig, email: String, password: String) async throws -> AuthSession? {
        guard config.hasSupabase else {
            throw SupabaseError(message: "Supabase URL and key are not configured yet.")
        }
        let url = URL(string: "\(config.normalizedSupabaseUrl)/auth/v1/signup")!
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(config.supabaseAnonKey, forHTTPHeaderField: "apikey")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "email": email.trimmingCharacters(in: .whitespacesAndNewlines),
            "password": password
        ])

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw SupabaseError(message: "Invalid server response.")
        }
        guard (200...299).contains(http.statusCode) else {
            throw SupabaseError(message: Self.extractErrorMessage(from: data, fallback: "Could not create account (\(http.statusCode))."))
        }
        return Self.parseAuthSession(from: data)
    }

    // MARK: - Email Magic Link / 6-Digit OTP

    func sendEmailOTP(config: AppConfig, email: String, redirectTo: String? = nil) async throws {
        guard config.hasSupabase else {
            throw SupabaseError(message: "Supabase URL and key are not configured yet.")
        }
        var components = URLComponents(string: "\(config.normalizedSupabaseUrl)/auth/v1/otp")!
        if let redirectTo, !redirectTo.isEmpty {
            components.queryItems = [URLQueryItem(name: "redirect_to", value: redirectTo)]
        }
        var request = URLRequest(url: components.url!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(config.supabaseAnonKey, forHTTPHeaderField: "apikey")
        let payload: [String: Any] = [
            "email": email.trimmingCharacters(in: .whitespacesAndNewlines),
            "create_user": true
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw SupabaseError(message: "Invalid server response.")
        }
        guard (200...299).contains(http.statusCode) else {
            throw SupabaseError(message: Self.extractErrorMessage(from: data, fallback: "Could not send login email (\(http.statusCode))."))
        }
    }

    func hydrateSession(config: AppConfig, accessToken: String, refreshToken: String, expiresIn: Double) async throws -> AuthSession {
        let url = URL(string: "\(config.normalizedSupabaseUrl)/auth/v1/user")!
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue(config.supabaseAnonKey, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw SupabaseError(message: Self.extractErrorMessage(from: data, fallback: "Could not load account details."))
        }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let userId = json["id"] as? String else {
            throw SupabaseError(message: "Invalid user payload from Supabase.")
        }
        let email = (json["email"] as? String) ?? ""
        return AuthSession(
            accessToken: accessToken,
            refreshToken: refreshToken,
            userId: userId,
            email: email,
            expiresAt: Date().addingTimeInterval(max(60, expiresIn) - 60)
        )
    }

    // MARK: - Token Refresh

    func refresh(config: AppConfig, auth: AuthSession) async throws -> AuthSession {
        let url = URL(string: "\(config.normalizedSupabaseUrl)/auth/v1/token?grant_type=refresh_token")!
        return try await performAuthPOST(
            url: url,
            config: config,
            body: ["refresh_token": auth.refreshToken],
            fallback: "Session expired."
        )
    }

    // MARK: - Session Upload

    func uploadSession(config: AppConfig, auth: AuthSession, timerSession: TimerSession) async throws {
        let sessionsUrl = URL(string: "\(config.normalizedSupabaseUrl)/rest/v1/sessions")!
        let sessionRow: [String: Any] = [
            "id": timerSession.id.uuidString.lowercased(),
            "user_id": auth.userId,
            "session_date": timerSession.sessionDate,
            "started_at": DateHelpers.isoString(from: timerSession.startedAt),
            "ended_at": DateHelpers.isoString(from: timerSession.endedAt),
            "total_seconds": timerSession.totalSeconds
        ]

        try await postJSON(
            url: sessionsUrl,
            config: config,
            accessToken: auth.accessToken,
            body: [sessionRow],
            prefer: "resolution=merge-duplicates,return=minimal"
        )

        guard !timerSession.segments.isEmpty else { return }

        let segmentsUrl = URL(string: "\(config.normalizedSupabaseUrl)/rest/v1/activity_segments")!
        let segmentRows: [[String: Any]] = timerSession.segments.map { seg in
            var row: [String: Any] = [
                "id": seg.id.uuidString.lowercased(),
                "session_id": timerSession.id.uuidString.lowercased(),
                "user_id": auth.userId,
                "app_name": seg.appName,
                "label": seg.label,
                "started_at": DateHelpers.isoString(from: seg.startedAt),
                "ended_at": DateHelpers.isoString(from: seg.endedAt),
                "duration_seconds": seg.durationSeconds
            ]
            row["domain"] = seg.domain as Any? ?? NSNull()
            row["tab_title"] = seg.tabTitle as Any? ?? NSNull()
            return row
        }

        try await postJSON(
            url: segmentsUrl,
            config: config,
            accessToken: auth.accessToken,
            body: segmentRows,
            prefer: "resolution=merge-duplicates,return=minimal"
        )
    }

    private func performAuthPOST(url: URL, config: AppConfig, body: [String: String], fallback: String) async throws -> AuthSession {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(config.supabaseAnonKey, forHTTPHeaderField: "apikey")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw SupabaseError(message: Self.extractErrorMessage(from: data, fallback: fallback))
        }
        guard let auth = Self.parseAuthSession(from: data) else {
            throw SupabaseError(message: "Unexpected auth response from Supabase.")
        }
        return auth
    }

    private func postJSON(url: URL, config: AppConfig, accessToken: String, body: Any, prefer: String) async throws {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(config.supabaseAnonKey, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue(prefer, forHTTPHeaderField: "Prefer")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw SupabaseError(message: "No HTTP response while syncing.")
        }
        guard (200...299).contains(http.statusCode) else {
            throw SupabaseError(message: Self.extractErrorMessage(from: data, fallback: "Sync failed (\(http.statusCode))."))
        }
    }

    private static func parseAuthSession(from data: Data) -> AuthSession? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let accessToken = json["access_token"] as? String,
              let refreshToken = json["refresh_token"] as? String,
              let user = json["user"] as? [String: Any],
              let userId = user["id"] as? String else {
            return nil
        }
        let email = (user["email"] as? String) ?? ""
        let expiresIn = (json["expires_in"] as? Double) ?? 3600
        return AuthSession(
            accessToken: accessToken,
            refreshToken: refreshToken,
            userId: userId,
            email: email,
            expiresAt: Date().addingTimeInterval(expiresIn - 60)
        )
    }

    private static func extractErrorMessage(from data: Data, fallback: String) -> String {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return fallback
        }
        for key in ["error_description", "msg", "message", "error"] {
            if let text = json[key] as? String, !text.isEmpty {
                return text
            }
        }
        return fallback
    }
}
