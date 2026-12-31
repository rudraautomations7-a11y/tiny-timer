import AppKit
import Combine
import Foundation

@MainActor
final class TimerStore: ObservableObject {
    @Published private(set) var phase: TimerPhase = .idle
    @Published private(set) var elapsedSeconds: Int = 0
    @Published private(set) var currentActivity: ActivitySnapshot?
    @Published private(set) var sessions: [TimerSession] = []
    @Published private(set) var syncStatus: SyncStatus = .localOnly
    @Published var config: AppConfig = AppConfig()
    @Published private(set) var authSession: AuthSession?
    @Published var authError: String?
    @Published var authNotice: String?
    @Published var authBusy: Bool = false
    @Published var otpSentToEmail: String?
    @Published var showLoginWindow: Bool = false

    private let tracker = ActivityTracker()
    private let supabase = SupabaseClient()
    private var localServer: LocalServer?

    private var timer: Timer?
    private var accumulatedSeconds: TimeInterval = 0
    private var currentRunStart: Date?
    private var sessionStartDate: Date?

    private var completedSegments: [ActivitySegment] = []
    private var openSegmentSnapshot: ActivitySnapshot?
    private var openSegmentStart: Date?

    private var isPollingActivity = false
    private var isSyncing = false

    var displayClock: String {
        DateHelpers.formatClock(elapsedSeconds)
    }

    var canEnd: Bool {
        phase != .idle || elapsedSeconds > 0
    }

    var currentTrackingHint: String {
        if phase == .paused { return "Paused" }
        if phase == .idle { return "Ready — click Play to start" }
        return currentActivity?.displayLabel ?? "Detecting active app…"
    }

    init() {
        loadConfig()
        loadAuth()
        loadSessions()
        refreshSyncStatus()
        startLocalServer()
        if config.hasSupabase && authSession == nil {
            showLoginWindow = true
        }
    }

    deinit {
        timer?.invalidate()
        localServer?.stop()
    }

    // MARK: - Timer Controls

    func togglePlayPause() {
        switch phase {
        case .idle:
            startNewSession()
        case .running:
            pauseSession()
        case .paused:
            resumeSession()
        }
    }

    func startNewSession() {
        let now = Date()
        sessionStartDate = now
        accumulatedSeconds = 0
        currentRunStart = now
        elapsedSeconds = 0
        completedSegments = []
        openSegmentSnapshot = nil
        openSegmentStart = nil
        phase = .running
        startTicking()
        pollActivityNow()
    }

    func pauseSession() {
        guard phase == .running else { return }
        let now = Date()
        if let runStart = currentRunStart {
            accumulatedSeconds += now.timeIntervalSince(runStart)
            currentRunStart = nil
        }
        elapsedSeconds = Int(accumulatedSeconds.rounded(.down))
        finalizeOpenSegment(at: now)
        phase = .paused
        stopTicking()
    }

    func resumeSession() {
        guard phase == .paused else { return }
        currentRunStart = Date()
        phase = .running
        startTicking()
        pollActivityNow()
    }

    func endSession() {
        guard canEnd else { return }
        let now = Date()

        if phase == .running, let runStart = currentRunStart {
            accumulatedSeconds += now.timeIntervalSince(runStart)
            currentRunStart = nil
        }
        finalizeOpenSegment(at: now)
        stopTicking()

        let finalSeconds = max(1, Int(accumulatedSeconds.rounded()))
        let started = sessionStartDate ?? now.addingTimeInterval(-Double(finalSeconds))
        let sessionDate = DateHelpers.localDateString(from: started)

        let finished = TimerSession(
            id: UUID(),
            sessionDate: sessionDate,
            startedAt: started,
            endedAt: now,
            totalSeconds: finalSeconds,
            segments: completedSegments,
            syncedToCloud: false
        )

        // Reset timer state cleanly back to 00:00:00
        phase = .idle
        elapsedSeconds = 0
        accumulatedSeconds = 0
        sessionStartDate = nil
        completedSegments = []
        openSegmentSnapshot = nil
        openSegmentStart = nil
        currentActivity = nil

        sessions.insert(finished, at: 0)
        saveSessions()
        refreshSyncStatus()

        if config.hasSupabase && authSession != nil {
            Task { [weak self] in
                await self?.syncPendingSessions()
            }
        }

        openDashboard(date: sessionDate, sessionId: finished.id)
    }

    // MARK: - Ticking & Activity Polling

    private func startTicking() {
        stopTicking()
        let t = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.onTick()
            }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func stopTicking() {
        timer?.invalidate()
        timer = nil
    }

    private func onTick() {
        guard phase == .running else { return }
        if let runStart = currentRunStart {
            let total = accumulatedSeconds + Date().timeIntervalSince(runStart)
            elapsedSeconds = Int(total.rounded(.down))
        }
        pollActivityNow()
    }

    private func pollActivityNow() {
        guard phase == .running, !isPollingActivity else { return }
        isPollingActivity = true
        tracker.captureCurrent { [weak self] snapshot in
            Task { @MainActor in
                guard let self else { return }
                self.isPollingActivity = false
                guard self.phase == .running, let snapshot else { return }
                self.record(snapshot: snapshot, at: Date())
            }
        }
    }

    private func record(snapshot: ActivitySnapshot, at now: Date) {
        currentActivity = snapshot
        if let openSnapshot = openSegmentSnapshot, openSnapshot == snapshot {
            return
        }
        finalizeOpenSegment(at: now)
        openSegmentSnapshot = snapshot
        openSegmentStart = now
    }

    private func finalizeOpenSegment(at end: Date) {
        guard let snapshot = openSegmentSnapshot, let start = openSegmentStart else { return }
        let duration = max(0, Int(end.timeIntervalSince(start).rounded()))
        if duration > 0 {
            if let lastIndex = completedSegments.indices.last,
               completedSegments[lastIndex].label == snapshot.displayLabel,
               abs(start.timeIntervalSince(completedSegments[lastIndex].endedAt)) <= 1.5 {
                completedSegments[lastIndex].endedAt = end
                completedSegments[lastIndex].durationSeconds += duration
            } else {
                completedSegments.append(
                    ActivitySegment(
                        id: UUID(),
                        appName: snapshot.appName,
                        domain: snapshot.domain,
                        tabTitle: snapshot.tabTitle,
                        label: snapshot.displayLabel,
                        startedAt: start,
                        endedAt: end,
                        durationSeconds: duration
                    )
                )
            }
        }
        openSegmentSnapshot = nil
        openSegmentStart = nil
    }

    // MARK: - Dashboard

    func openDashboard(date: String? = nil, sessionId: UUID? = nil) {
        let base: String
        if !config.normalizedDashboardUrl.isEmpty {
            base = config.normalizedDashboardUrl
        } else {
            base = localServer?.baseURLString ?? "http://127.0.0.1:48123"
        }

        guard var components = URLComponents(string: base) else { return }
        var queryItems: [URLQueryItem] = []
        if let date {
            queryItems.append(URLQueryItem(name: "date", value: date))
        }
        if let sessionId {
            queryItems.append(URLQueryItem(name: "session", value: sessionId.uuidString.lowercased()))
        }
        if !queryItems.isEmpty {
            components.queryItems = queryItems
        }
        if let url = components.url {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - Local Server

    private func resolveWebRoot() -> URL {
        if let bundled = Bundle.main.resourceURL?.appendingPathComponent("web", isDirectory: true),
           FileManager.default.fileExists(atPath: bundled.appendingPathComponent("index.html").path) {
            return bundled
        }
        let cwdWeb = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("web", isDirectory: true)
        if FileManager.default.fileExists(atPath: cwdWeb.appendingPathComponent("index.html").path) {
            return cwdWeb
        }
        return Bundle.main.bundleURL
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("web", isDirectory: true)
    }

    private func startLocalServer() {
        let server = LocalServer(
            webRoot: resolveWebRoot(),
            onGetSessions: {
                // Thread-safe read directly from disk to avoid hopping actors inside NWListener queue
                return (try? Data(contentsOf: AppPaths.sessionsFile)) ?? Data("[]".utf8)
            },
            onGetConfig: {
                let data = (try? Data(contentsOf: AppPaths.configFile)) ?? Data("{}".utf8)
                return data
            },
            onDeleteSession: { [weak self] id in
                var deleted = false
                let sem = DispatchSemaphore(value: 0)
                Task { @MainActor in
                    if let self, let idx = self.sessions.firstIndex(where: { $0.id == id }) {
                        self.sessions.remove(at: idx)
                        self.saveSessions()
                        self.refreshSyncStatus()
                        deleted = true
                    }
                    sem.signal()
                }
                _ = sem.wait(timeout: .now() + 2.0)
                return deleted
            }
        )
        server.start()
        localServer = server
    }

    // MARK: - Supabase Config & Auth

    func updateConfig(supabaseUrl: String, supabaseAnonKey: String, dashboardUrl: String) {
        config = AppConfig(
            supabaseUrl: supabaseUrl.trimmingCharacters(in: .whitespacesAndNewlines),
            supabaseAnonKey: supabaseAnonKey.trimmingCharacters(in: .whitespacesAndNewlines),
            dashboardUrl: dashboardUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        saveConfig()
        refreshSyncStatus()
    }

    func signInWithPassword(email: String, password: String) async {
        authError = nil
        authNotice = nil
        authBusy = true
        defer { authBusy = false }
        do {
            let auth = try await supabase.signInWithPassword(config: config, email: email, password: password)
            completeSignIn(auth)
            await syncPendingSessions()
        } catch {
            authError = error.localizedDescription
        }
    }

    func signUpWithPassword(email: String, password: String) async {
        authError = nil
        authNotice = nil
        authBusy = true
        defer { authBusy = false }
        do {
            if let auth = try await supabase.signUpWithPassword(config: config, email: email, password: password) {
                completeSignIn(auth)
                await syncPendingSessions()
            } else {
                authNotice = "Account created! Check your email to confirm, then sign in."
            }
        } catch {
            authError = error.localizedDescription
        }
    }

    func sendEmailOTP(email: String) async {
        let trimmed = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        authError = nil
        authNotice = nil
        authBusy = true
        defer { authBusy = false }
        do {
            try await supabase.sendEmailOTP(
                config: config,
                email: trimmed,
                redirectTo: "tinytimer://auth/callback"
            )
            otpSentToEmail = trimmed
            authNotice = "Login link sent to \(trimmed). Check your inbox and click it!"
        } catch {
            authError = error.localizedDescription
        }
    }

    func handleAuthCallbackURL(_ url: URL) async {
        guard url.scheme == "tinytimer" else { return }
        let fragment = url.fragment ?? ""
        let query = url.query ?? ""
        let params = Self.parseKeyValues(fragment).merging(Self.parseKeyValues(query)) { first, _ in first }

        if let errDesc = params["error_description"] ?? params["error"] {
            showLoginWindow = true
            authError = errDesc.replacingOccurrences(of: "+", with: " ")
            authNotice = nil
            return
        }

        guard let accessToken = params["access_token"],
              let refreshToken = params["refresh_token"] else {
            return
        }
        let expiresIn = Double(params["expires_in"] ?? "3600") ?? 3600

        authBusy = true
        authError = nil
        defer { authBusy = false }
        do {
            let auth = try await supabase.hydrateSession(
                config: config,
                accessToken: accessToken,
                refreshToken: refreshToken,
                expiresIn: expiresIn
            )
            completeSignIn(auth)
            await syncPendingSessions()
        } catch {
            showLoginWindow = true
            authError = error.localizedDescription
        }
    }

    func resetOTPFlow() {
        otpSentToEmail = nil
        authNotice = nil
        authError = nil
    }

    func dismissLoginWindow() {
        showLoginWindow = false
    }

    func reopenLoginWindow() {
        authError = nil
        authNotice = nil
        showLoginWindow = true
    }

    private func completeSignIn(_ auth: AuthSession) {
        authSession = auth
        saveAuth(auth)
        otpSentToEmail = nil
        authNotice = nil
        authError = nil
        showLoginWindow = false
        refreshSyncStatus()
    }

    func signOut() {
        authSession = nil
        try? FileManager.default.removeItem(at: AppPaths.authFile)
        authError = nil
        authNotice = nil
        otpSentToEmail = nil
        refreshSyncStatus()
    }

    private static func parseKeyValues(_ raw: String) -> [String: String] {
        var result: [String: String] = [:]
        for pair in raw.split(separator: "&") {
            let parts = pair.split(separator: "=", maxSplits: 1)
            guard parts.count == 2 else { continue }
            let key = String(parts[0]).removingPercentEncoding ?? String(parts[0])
            let val = String(parts[1]).removingPercentEncoding ?? String(parts[1])
            result[key] = val
        }
        return result
    }

    func syncPendingSessions() async {
        guard config.hasSupabase, var auth = authSession, !isSyncing else { return }
        let pendingIndices = sessions.indices.filter { !sessions[$0].syncedToCloud }
        guard !pendingIndices.isEmpty else {
            syncStatus = .synced(Date())
            return
        }

        isSyncing = true
        syncStatus = .syncing
        defer { isSyncing = false }

        // Refresh token if near expiry
        if auth.expiresAt <= Date() {
            do {
                let refreshed = try await supabase.refresh(config: config, auth: auth)
                auth = refreshed
                authSession = refreshed
                saveAuth(refreshed)
            } catch {
                syncStatus = .error("Session expired — sign in again")
                return
            }
        }

        var failed = 0
        var lastError = ""
        for idx in pendingIndices {
            let item = sessions[idx]
            do {
                try await supabase.uploadSession(config: config, auth: auth, timerSession: item)
                sessions[idx].syncedToCloud = true
            } catch {
                failed += 1
                lastError = error.localizedDescription
            }
        }

        saveSessions()
        if failed == 0 {
            syncStatus = .synced(Date())
        } else {
            syncStatus = .error(lastError.isEmpty ? "\(failed) failed to sync" : lastError)
        }
    }

    private func refreshSyncStatus() {
        if !config.hasSupabase {
            syncStatus = .localOnly
            return
        }
        if authSession == nil {
            syncStatus = .signedOut
            return
        }
        let pending = sessions.filter { !$0.syncedToCloud }.count
        if pending > 0 {
            syncStatus = .pending(pending)
        } else {
            syncStatus = .synced(Date())
        }
    }

    // MARK: - Persistence

    private func loadSessions() {
        guard let data = try? Data(contentsOf: AppPaths.sessionsFile),
              let decoded = try? DateHelpers.isoDecoder.decode([TimerSession].self, from: data) else {
            sessions = []
            return
        }
        sessions = decoded.sorted { $0.startedAt > $1.startedAt }
    }

    private func saveSessions() {
        if let data = try? DateHelpers.isoEncoder.encode(sessions) {
            try? data.write(to: AppPaths.sessionsFile, options: .atomic)
        }
    }

    private func loadConfig() {
        guard let data = try? Data(contentsOf: AppPaths.configFile),
              let decoded = try? JSONDecoder().decode(AppConfig.self, from: data) else {
            config = AppConfig()
            return
        }
        config = decoded
    }

    private func saveConfig() {
        if let data = try? JSONEncoder().encode(config) {
            try? data.write(to: AppPaths.configFile, options: .atomic)
        }
    }

    private func loadAuth() {
        guard let data = try? Data(contentsOf: AppPaths.authFile),
              let decoded = try? DateHelpers.isoDecoder.decode(AuthSession.self, from: data) else {
            authSession = nil
            return
        }
        authSession = decoded
    }

    private func saveAuth(_ auth: AuthSession) {
        if let data = try? DateHelpers.isoEncoder.encode(auth) {
            try? data.write(to: AppPaths.authFile, options: .atomic)
            try? FileManager.default.setAttributes(
                [.posixPermissions: 0o600],
                ofItemAtPath: AppPaths.authFile.path
            )
        }
    }
}
