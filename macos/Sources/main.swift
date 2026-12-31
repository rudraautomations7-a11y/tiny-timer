import AppKit
import Combine
import SwiftUI

final class FloatingPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

final class KeyableWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var panel: FloatingPanel!
    private var loginWindow: NSWindow?
    private var statusItem: NSStatusItem!
    private let store = TimerStore()
    private let frameKey = "TinyTimer.OverlayOrigin"
    private var cancellables = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        setupEditMenu()
        registerURLHandler()
        setupFloatingPanel()
        setupMenuBarItem()
        observeLoginState()
    }

    private func setupEditMenu() {
        let mainMenu = NSMenu()
        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu
        mainMenu.addItem(editItem)
        NSApp.mainMenu = mainMenu
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            Task { @MainActor in
                await store.handleAuthCallbackURL(url)
            }
        }
    }

    private func registerURLHandler() {
        NSAppleEventManager.shared().setEventHandler(
            self,
            andSelector: #selector(handleGetURL(event:withReplyEvent:)),
            forEventClass: AEEventClass(kInternetEventClass),
            andEventID: AEEventID(kAEGetURL)
        )
    }

    @objc private func handleGetURL(event: NSAppleEventDescriptor, withReplyEvent replyEvent: NSAppleEventDescriptor) {
        guard let urlString = event.paramDescriptor(forKeyword: keyDirectObject)?.stringValue,
              let url = URL(string: urlString) else {
            return
        }
        Task { @MainActor in
            await store.handleAuthCallbackURL(url)
        }
    }

    private func observeLoginState() {
        store.$showLoginWindow
            .receive(on: RunLoop.main)
            .sink { [weak self] shouldShow in
                if shouldShow {
                    self?.presentLoginWindow()
                } else {
                    self?.loginWindow?.orderOut(nil)
                }
            }
            .store(in: &cancellables)
    }

    private func presentLoginWindow() {
        if loginWindow == nil {
            let hosting = NSHostingController(rootView: LoginWindowView(store: store))
            let win = KeyableWindow(contentViewController: hosting)
            win.styleMask = [.borderless, .fullSizeContentView]
            win.isOpaque = false
            win.backgroundColor = .clear
            win.hasShadow = true
            win.isMovableByWindowBackground = true
            win.level = .floating
            win.center()
            loginWindow = win
        }
        loginWindow?.center()
        NSApp.activate(ignoringOtherApps: true)
        loginWindow?.makeKeyAndOrderFront(nil)
    }

    private func setupFloatingPanel() {
        let hostingView = NSHostingView(rootView: OverlayView(store: store))
        let contentRect = NSRect(x: 0, y: 0, width: 224, height: 42)
        hostingView.frame = contentRect

        let newPanel = FloatingPanel(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        newPanel.isFloatingPanel = true
        newPanel.level = .statusBar
        newPanel.collectionBehavior = [
            .canJoinAllSpaces,
            .fullScreenAuxiliary,
            .stationary,
            .ignoresCycle
        ]
        newPanel.isOpaque = false
        newPanel.backgroundColor = .clear
        newPanel.hasShadow = true
        newPanel.isMovableByWindowBackground = true
        newPanel.hidesOnDeactivate = false
        newPanel.contentView = hostingView

        restorePosition(for: newPanel)
        NotificationCenter.default.addObserver(
            forName: NSWindow.didMoveNotification,
            object: newPanel,
            queue: .main
        ) { [weak self, weak newPanel] _ in
            guard let self, let win = newPanel else { return }
            MainActor.assumeIsolated {
                self.savePosition(for: win)
            }
        }

        newPanel.orderFrontRegardless()
        panel = newPanel
    }

    private func restorePosition(for window: NSWindow) {
        if let saved = UserDefaults.standard.dictionary(forKey: frameKey),
           let x = saved["x"] as? CGFloat,
           let y = saved["y"] as? CGFloat {
            let point = NSPoint(x: x, y: y)
            let onScreen = NSScreen.screens.contains { $0.visibleFrame.insetBy(dx: -40, dy: -40).contains(point) }
            if onScreen {
                window.setFrameOrigin(point)
                return
            }
        }
        if let visible = NSScreen.main?.visibleFrame {
            let x = visible.maxX - 224 - 24
            let y = visible.maxY - 42 - 20
            window.setFrameOrigin(NSPoint(x: x, y: y))
        }
    }

    private func savePosition(for window: NSWindow) {
        let origin = window.frame.origin
        UserDefaults.standard.set(["x": origin.x, "y": origin.y], forKey: frameKey)
    }

    private func setupMenuBarItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            let image = NSImage(systemSymbolName: "timer", accessibilityDescription: "TinyTimer")
            image?.isTemplate = true
            button.image = image
        }

        let menu = NSMenu()
        menu.addItem(withTitle: "Show / Hide Timer", action: #selector(togglePanel), keyEquivalent: "t")
        menu.addItem(withTitle: "Open Dashboard", action: #selector(openDashboardAction), keyEquivalent: "d")
        menu.addItem(withTitle: "Sign In…", action: #selector(openSignInAction), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Reset Timer Position", action: #selector(resetPosition), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit TinyTimer", action: #selector(quitApp), keyEquivalent: "q")
        menu.items.forEach { $0.target = self }
        statusItem.menu = menu
    }

    @objc private func togglePanel() {
        if panel.isVisible {
            panel.orderOut(nil)
        } else {
            panel.orderFrontRegardless()
        }
    }

    @objc private func openDashboardAction() {
        store.openDashboard(date: DateHelpers.localDateString(from: Date()))
    }

    @objc private func openSignInAction() {
        store.reopenLoginWindow()
    }

    @objc private func resetPosition() {
        UserDefaults.standard.removeObject(forKey: frameKey)
        restorePosition(for: panel)
        panel.orderFrontRegardless()
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
}
