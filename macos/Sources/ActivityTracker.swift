import AppKit
import Foundation

final class ActivityTracker: @unchecked Sendable {
    private let ownBundleId = Bundle.main.bundleIdentifier ?? "com.tinytimer.app"
    private let queue = DispatchQueue(label: "com.tinytimer.activity-tracker", qos: .utility)

    private let chromiumBundleIds: Set<String> = [
        "com.google.Chrome",
        "com.google.Chrome.canary",
        "com.google.Chrome.beta",
        "company.thebrowser.Browser", // Arc
        "com.brave.Browser",
        "com.microsoft.edgemac",
        "com.vivaldi.Vivaldi",
        "com.operasoftware.Opera"
    ]

    private let safariBundleIds: Set<String> = [
        "com.apple.Safari",
        "com.apple.SafariTechnologyPreview"
    ]

    func captureCurrent(completion: @escaping @Sendable (ActivitySnapshot?) -> Void) {
        queue.async { [weak self] in
            guard let self else {
                completion(nil)
                return
            }
            completion(self.readFrontmostSync())
        }
    }

    private func readFrontmostSync() -> ActivitySnapshot? {
        guard let app = NSWorkspace.shared.frontmostApplication else {
            return nil
        }

        let bundleId = app.bundleIdentifier ?? ""
        if bundleId == ownBundleId {
            return nil // Ignore clicking our own floating pill
        }

        let appName = app.localizedName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "Unknown App"
        if chromiumBundleIds.contains(bundleId) {
            if let tab = readChromiumActiveTab(appName: appName) {
                return ActivitySnapshot(
                    appName: appName,
                    bundleId: bundleId,
                    domain: Self.extractDomain(from: tab.url),
                    tabTitle: Self.cleanTitle(tab.title)
                )
            }
        } else if safariBundleIds.contains(bundleId) {
            if let tab = readSafariActiveTab(appName: appName) {
                return ActivitySnapshot(
                    appName: appName,
                    bundleId: bundleId,
                    domain: Self.extractDomain(from: tab.url),
                    tabTitle: Self.cleanTitle(tab.title)
                )
            }
        }

        return ActivitySnapshot(
            appName: appName,
            bundleId: bundleId,
            domain: nil,
            tabTitle: nil
        )
    }

    private func readChromiumActiveTab(appName: String) -> (url: String, title: String)? {
        let escapedApp = appName.replacingOccurrences(of: "\"", with: "\\\"")
        let script = """
        tell application "\(escapedApp)"
            if (count of windows) > 0 then
                set activeUrl to URL of active tab of front window
                set activeTitle to title of active tab of front window
                return activeUrl & linefeed & activeTitle
            end if
        end tell
        """
        return runTabAppleScript(script)
    }

    private func readSafariActiveTab(appName: String) -> (url: String, title: String)? {
        let escapedApp = appName.replacingOccurrences(of: "\"", with: "\\\"")
        let script = """
        tell application "\(escapedApp)"
            if (count of documents) > 0 then
                set activeUrl to URL of front document
                set activeTitle to name of front document
                return activeUrl & linefeed & activeTitle
            end if
        end tell
        """
        return runTabAppleScript(script)
    }

    private func runTabAppleScript(_ source: String) -> (url: String, title: String)? {
        guard let appleScript = NSAppleScript(source: source) else { return nil }
        var errorDict: NSDictionary?
        let output = appleScript.executeAndReturnError(&errorDict)
        if errorDict != nil {
            return nil
        }
        guard let raw = output.stringValue, !raw.isEmpty else { return nil }
        let parts = raw.components(separatedBy: "\n")
        let url = parts.first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let title = parts.dropFirst().joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        if url.isEmpty && title.isEmpty { return nil }
        return (url, title)
    }

    static func extractDomain(from urlString: String) -> String? {
        guard !urlString.isEmpty else { return nil }
        if urlString.hasPrefix("chrome://") || urlString.hasPrefix("edge://") || urlString.hasPrefix("arc://") {
            let trimmed = urlString.components(separatedBy: "/").prefix(3).joined(separator: "/")
            return trimmed
        }
        if urlString.hasPrefix("file://") {
            return "Local File"
        }
        guard let url = URL(string: urlString), var host = url.host?.lowercased(), !host.isEmpty else {
            return nil
        }
        if host.hasPrefix("www.") {
            host = String(host.dropFirst(4))
        }
        return host
    }

    static func cleanTitle(_ title: String) -> String? {
        var cleaned = title
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.isEmpty { return nil }
        if cleaned.count > 72 {
            let index = cleaned.index(cleaned.startIndex, offsetBy: 71)
            cleaned = String(cleaned[..<index]).trimmingCharacters(in: .whitespaces) + "…"
        }
        return cleaned
    }
}
