import AppKit
import SwiftUI

struct VisualEffectBackdrop: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    let blendingMode: NSVisualEffectView.BlendingMode

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        view.appearance = NSAppearance(named: .darkAqua)
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
        nsView.appearance = NSAppearance(named: .darkAqua)
    }
}

struct OverlayView: View {
    @ObservedObject var store: TimerStore
    @State private var showPopover = false
    @State private var showCloudConfig = false

    private var statusColor: Color {
        switch store.phase {
        case .running: return Color(red: 0.20, green: 0.83, blue: 0.60)
        case .paused: return Color(red: 0.98, green: 0.75, blue: 0.14)
        case .idle: return Color.white.opacity(0.32)
        }
    }

    var body: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(statusColor)
                .frame(width: 7, height: 7)
                .shadow(color: store.phase == .running ? statusColor.opacity(0.7) : .clear, radius: 4)
                .animation(.easeInOut(duration: 0.25), value: store.phase)

            Text(store.displayClock)
                .font(.system(size: 16, weight: .medium, design: .monospaced))
                .monospacedDigit()
                .foregroundColor(.white.opacity(0.95))
                .lineLimit(1)
                .fixedSize()

            Spacer(minLength: 2)

            Button(action: { store.togglePlayPause() }) {
                Image(systemName: store.phase == .running ? "pause.fill" : "play.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.white.opacity(0.95))
                    .frame(width: 24, height: 24)
                    .background(
                        Circle()
                            .fill(store.phase == .running
                                  ? Color.white.opacity(0.14)
                                  : Color(red: 0.20, green: 0.83, blue: 0.60).opacity(0.28))
                    )
            }
            .buttonStyle(.plain)
            .help(store.phase == .running ? "Pause" : (store.phase == .paused ? "Resume" : "Start"))

            Button(action: { store.endSession() }) {
                Image(systemName: "stop.fill")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundColor(store.canEnd ? Color(red: 1.0, green: 0.42, blue: 0.42) : .white.opacity(0.22))
                    .frame(width: 24, height: 24)
                    .background(
                        Circle()
                            .fill(store.canEnd
                                  ? Color(red: 1.0, green: 0.35, blue: 0.35).opacity(0.18)
                                  : Color.white.opacity(0.05))
                    )
            }
            .buttonStyle(.plain)
            .disabled(!store.canEnd)
            .help("End session & open dashboard")

            Button(action: { showPopover.toggle() }) {
                Image(systemName: "ellipsis")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.white.opacity(0.55))
                    .frame(width: 18, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Tracking info, dashboard & account")
            .popover(isPresented: $showPopover, arrowEdge: .bottom) {
                SettingsPopoverView(
                    store: store,
                    showCloudConfig: $showCloudConfig,
                    onClose: { showPopover = false }
                )
            }
        }
        .padding(.leading, 13)
        .padding(.trailing, 8)
        .frame(width: 224, height: 42)
        .background(
            ZStack {
                VisualEffectBackdrop(material: .hudWindow, blendingMode: .behindWindow)
                Color.black.opacity(0.46)
            }
        )
        .clipShape(Capsule())
        .overlay(
            Capsule()
                .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.8)
        )
        .help(store.currentTrackingHint)
        .preferredColorScheme(.dark)
    }
}

struct LoginWindowView: View {
    @ObservedObject var store: TimerStore
    @State private var email: String = ""
    @State private var password: String = ""
    @State private var useMagicLink: Bool = false

    private let emerald = Color(red: 0.20, green: 0.83, blue: 0.60)

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack(spacing: 9) {
                Circle()
                    .fill(emerald)
                    .frame(width: 10, height: 10)
                    .shadow(color: emerald.opacity(0.7), radius: 6)
                Text("TinyTimer")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundColor(.white)
                Spacer()
                Button(action: { store.dismissLoginWindow() }) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(.white.opacity(0.55))
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(Color.white.opacity(0.08)))
                }
                .buttonStyle(.plain)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("Sign in with email")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundColor(.white)
                Text(useMagicLink
                     ? "We'll email you a one-click sign-in link."
                     : "Instant sign-in to sync across your Mac & phone.")
                    .font(.system(size: 12.5))
                    .foregroundColor(.white.opacity(0.62))
            }

            VStack(alignment: .leading, spacing: 10) {
                TextField("you@example.com", text: $email)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13.5))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(RoundedRectangle(cornerRadius: 9).fill(Color.black.opacity(0.35)))
                    .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color.white.opacity(0.16), lineWidth: 1))

                if useMagicLink {
                    Button(action: {
                        Task { await store.sendEmailOTP(email: email) }
                    }) {
                        Text(store.authBusy ? "Sending…" : "Send login link")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundColor(Color(red: 0.02, green: 0.18, blue: 0.12))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(RoundedRectangle(cornerRadius: 10).fill(emerald))
                    }
                    .buttonStyle(.plain)
                    .disabled(store.authBusy || email.trimmingCharacters(in: .whitespaces).isEmpty)
                } else {
                    SecureField("Password (6+ chars)", text: $password)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13.5))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(RoundedRectangle(cornerRadius: 9).fill(Color.black.opacity(0.35)))
                        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color.white.opacity(0.16), lineWidth: 1))

                    HStack(spacing: 8) {
                        Button(action: {
                            Task { await store.signInWithPassword(email: email, password: password) }
                        }) {
                            Text(store.authBusy ? "Signing in…" : "Sign In")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(Color(red: 0.02, green: 0.18, blue: 0.12))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(RoundedRectangle(cornerRadius: 10).fill(emerald))
                        }
                        .buttonStyle(.plain)
                        .disabled(store.authBusy || email.trimmingCharacters(in: .whitespaces).isEmpty || password.isEmpty)

                        Button(action: {
                            Task { await store.signUpWithPassword(email: email, password: password) }
                        }) {
                            Text("Create")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundColor(.white)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 10)
                                .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.1)))
                                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.white.opacity(0.14), lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        .disabled(store.authBusy || email.trimmingCharacters(in: .whitespaces).isEmpty || password.count < 6)
                    }
                }
            }

            if let notice = store.authNotice {
                Text(notice)
                    .font(.system(size: 11.5))
                    .foregroundColor(emerald.opacity(0.95))
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let error = store.authError {
                Text(error)
                    .font(.system(size: 11.5))
                    .foregroundColor(Color(red: 1.0, green: 0.50, blue: 0.50))
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Button(useMagicLink ? "Use password instead" : "Email me a magic link instead") {
                    useMagicLink.toggle()
                    store.resetOTPFlow()
                }
                .font(.system(size: 11.5))
                .foregroundColor(.white.opacity(0.62))
                .buttonStyle(.plain)

                Spacer()

                Button("Skip (local only)") {
                    store.dismissLoginWindow()
                }
                .font(.system(size: 11.5))
                .foregroundColor(.white.opacity(0.45))
                .buttonStyle(.plain)
            }
        }
        .padding(24)
        .frame(width: 350)
        .background(
            ZStack {
                VisualEffectBackdrop(material: .hudWindow, blendingMode: .behindWindow)
                Color(red: 0.06, green: 0.07, blue: 0.09).opacity(0.88)
            }
        )
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .overlay(
            RoundedRectangle(cornerRadius: 18)
                .strokeBorder(Color.white.opacity(0.15), lineWidth: 1)
        )
        .preferredColorScheme(.dark)
    }
}

struct SettingsPopoverView: View {
    @ObservedObject var store: TimerStore
    @Binding var showCloudConfig: Bool
    var onClose: () -> Void

    @State private var supabaseUrl: String = ""
    @State private var supabaseAnonKey: String = ""
    @State private var dashboardUrl: String = ""
    @State private var savedBanner = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text("TinyTimer")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.white)
                    Spacer()
                    Text(store.syncStatus.label)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(.white.opacity(0.55))
                }
                Text(store.currentTrackingHint)
                    .font(.system(size: 11))
                    .foregroundColor(.white.opacity(0.72))
                    .lineLimit(2)
                    .truncationMode(.tail)
            }

            Divider().background(Color.white.opacity(0.12))

            if let auth = store.authSession {
                VStack(alignment: .leading, spacing: 6) {
                    Text(auth.email)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(Color(red: 0.20, green: 0.83, blue: 0.60))
                        .lineLimit(1)
                    HStack(spacing: 8) {
                        Button("Sync Now") {
                            Task { await store.syncPendingSessions() }
                        }
                        .font(.system(size: 11))
                        Button("Sign Out") {
                            store.signOut()
                        }
                        .font(.system(size: 11))
                    }
                }
            } else if store.config.hasSupabase {
                Button(action: {
                    onClose()
                    store.reopenLoginWindow()
                }) {
                    Label("Sign In with Email", systemImage: "envelope")
                        .font(.system(size: 11.5, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .background(Color(red: 0.20, green: 0.83, blue: 0.60).opacity(0.22))
                        .foregroundColor(Color(red: 0.20, green: 0.83, blue: 0.60))
                        .cornerRadius(7)
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 8) {
                Button(action: {
                    store.openDashboard(date: DateHelpers.localDateString(from: Date()))
                    onClose()
                }) {
                    Label("Dashboard", systemImage: "chart.bar.xaxis")
                        .font(.system(size: 11.5, weight: .medium))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background(Color.white.opacity(0.12))
                        .foregroundColor(.white)
                        .cornerRadius(7)
                }
                .buttonStyle(.plain)

                Button(action: {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        showCloudConfig.toggle()
                    }
                }) {
                    Label("Setup", systemImage: showCloudConfig ? "chevron.up" : "gearshape")
                        .font(.system(size: 11.5, weight: .medium))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.white.opacity(0.08))
                        .foregroundColor(.white.opacity(0.9))
                        .cornerRadius(7)
                }
                .buttonStyle(.plain)
            }

            if showCloudConfig {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Cloud Configuration")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(.white.opacity(0.85))

                    TextField("Supabase Project URL", text: $supabaseUrl)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11))

                    SecureField("Supabase Publishable / Anon Key", text: $supabaseAnonKey)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11))

                    TextField("Web Dashboard URL (Vercel/Netlify)", text: $dashboardUrl)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11))

                    Button(savedBanner ? "Saved ✓" : "Save Settings") {
                        store.updateConfig(
                            supabaseUrl: supabaseUrl,
                            supabaseAnonKey: supabaseAnonKey,
                            dashboardUrl: dashboardUrl
                        )
                        savedBanner = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                            savedBanner = false
                        }
                    }
                    .font(.system(size: 11, weight: .medium))
                }
                .padding(10)
                .background(Color.white.opacity(0.05))
                .cornerRadius(8)
            }

            Divider().background(Color.white.opacity(0.12))

            HStack {
                Text("\(store.sessions.count) session\(store.sessions.count == 1 ? "" : "s") saved")
                    .font(.system(size: 10.5))
                    .foregroundColor(.white.opacity(0.45))
                Spacer()
                Button("Quit") {
                    NSApp.terminate(nil)
                }
                .font(.system(size: 11))
                .foregroundColor(.white.opacity(0.65))
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .frame(width: 266)
        .background(Color(red: 0.09, green: 0.09, blue: 0.11))
        .preferredColorScheme(.dark)
        .onAppear {
            supabaseUrl = store.config.supabaseUrl
            supabaseAnonKey = store.config.supabaseAnonKey
            dashboardUrl = store.config.dashboardUrl
        }
    }
}
