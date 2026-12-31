import Foundation
import Network

final class LocalServer: @unchecked Sendable {
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "com.tinytimer.local-server", qos: .utility)
    private let webRoot: URL
    private let onGetSessions: () -> Data
    private let onGetConfig: () -> Data
    private let onDeleteSession: (UUID) -> Bool

    private(set) var port: UInt16 = 48123

    var baseURLString: String {
        "http://127.0.0.1:\(port)"
    }

    init(
        webRoot: URL,
        onGetSessions: @escaping () -> Data,
        onGetConfig: @escaping () -> Data,
        onDeleteSession: @escaping (UUID) -> Bool
    ) {
        self.webRoot = webRoot
        self.onGetSessions = onGetSessions
        self.onGetConfig = onGetConfig
        self.onDeleteSession = onDeleteSession
    }

    func start() {
        startListener(preferredPort: 48123)
    }

    func stop() {
        listener?.cancel()
        listener = nil
    }

    private func startListener(preferredPort: UInt16?) {
        do {
            let params = NWParameters.tcp
            params.requiredLocalEndpoint = NWEndpoint.hostPort(
                host: NWEndpoint.Host("127.0.0.1"),
                port: preferredPort.flatMap { NWEndpoint.Port(rawValue: $0) } ?? .any
            )
            let newListener = try NWListener(using: params)
            newListener.stateUpdateHandler = { [weak self, weak newListener] state in
                guard let self else { return }
                switch state {
                case .ready:
                    if let actual = newListener?.port?.rawValue {
                        self.port = actual
                    }
                case .failed:
                    if preferredPort != nil {
                        newListener?.cancel()
                        self.startListener(preferredPort: nil)
                    }
                default:
                    break
                }
            }
            newListener.newConnectionHandler = { [weak self] connection in
                self?.handle(connection: connection)
            }
            newListener.start(queue: queue)
            listener = newListener
        } catch {
            if preferredPort != nil {
                startListener(preferredPort: nil)
            }
        }
    }

    private func handle(connection: NWConnection) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, _, error in
            guard let self, let data, error == nil,
                  let requestText = String(data: data, encoding: .utf8) else {
                connection.cancel()
                return
            }
            let response = self.route(requestText: requestText)
            connection.send(content: response, completion: .contentProcessed { _ in
                connection.cancel()
            })
        }
    }

    private func route(requestText: String) -> Data {
        guard let firstLine = requestText.components(separatedBy: "\r\n").first else {
            return httpResponse(status: "400 Bad Request", contentType: "text/plain", body: Data("Bad Request".utf8))
        }
        let parts = firstLine.split(separator: " ")
        guard parts.count >= 2 else {
            return httpResponse(status: "400 Bad Request", contentType: "text/plain", body: Data("Bad Request".utf8))
        }
        let method = String(parts[0])
        let rawTarget = String(parts[1])
        let pathOnly = rawTarget.components(separatedBy: "?").first ?? "/"

        if method == "OPTIONS" {
            return httpResponse(status: "204 No Content", contentType: "text/plain", body: Data())
        }

        if pathOnly == "/api/sessions" && method == "GET" {
            return httpResponse(status: "200 OK", contentType: "application/json; charset=utf-8", body: onGetSessions())
        }

        if pathOnly == "/api/config" && method == "GET" {
            return httpResponse(status: "200 OK", contentType: "application/json; charset=utf-8", body: onGetConfig())
        }

        if pathOnly.hasPrefix("/api/sessions/") && method == "DELETE" {
            let idString = String(pathOnly.dropFirst("/api/sessions/".count))
            if let uuid = UUID(uuidString: idString), onDeleteSession(uuid) {
                return httpResponse(status: "200 OK", contentType: "application/json", body: Data("{\"ok\":true}".utf8))
            }
            return httpResponse(status: "404 Not Found", contentType: "application/json", body: Data("{\"error\":\"Not found\"}".utf8))
        }

        // Static web app files
        guard method == "GET" || method == "HEAD" else {
            return httpResponse(status: "405 Method Not Allowed", contentType: "text/plain", body: Data("Method Not Allowed".utf8))
        }

        var relative = pathOnly == "/" ? "index.html" : String(pathOnly.dropFirst())
        if relative.contains("..") {
            return httpResponse(status: "403 Forbidden", contentType: "text/plain", body: Data("Forbidden".utf8))
        }

        var fileURL = webRoot.appendingPathComponent(relative)
        var isDir: ObjCBool = false
        if !FileManager.default.fileExists(atPath: fileURL.path, isDirectory: &isDir) || isDir.boolValue {
            relative = "index.html"
            fileURL = webRoot.appendingPathComponent("index.html")
        }

        guard let fileData = try? Data(contentsOf: fileURL) else {
            return httpResponse(status: "404 Not Found", contentType: "text/plain", body: Data("Not Found".utf8))
        }
        let body = method == "HEAD" ? Data() : fileData
        return httpResponse(status: "200 OK", contentType: mimeType(for: fileURL.pathExtension), body: body)
    }

    private func mimeType(for ext: String) -> String {
        switch ext.lowercased() {
        case "html": return "text/html; charset=utf-8"
        case "css": return "text/css; charset=utf-8"
        case "js", "mjs": return "application/javascript; charset=utf-8"
        case "json": return "application/json; charset=utf-8"
        case "svg": return "image/svg+xml"
        case "png": return "image/png"
        case "ico": return "image/x-icon"
        default: return "application/octet-stream"
        }
    }

    private func httpResponse(status: String, contentType: String, body: Data) -> Data {
        var header = "HTTP/1.1 \(status)\r\n"
        header += "Content-Type: \(contentType)\r\n"
        header += "Content-Length: \(body.count)\r\n"
        header += "Cache-Control: no-store\r\n"
        header += "Access-Control-Allow-Origin: *\r\n"
        header += "Access-Control-Allow-Methods: GET, DELETE, OPTIONS\r\n"
        header += "Access-Control-Allow-Headers: Content-Type\r\n"
        header += "Connection: close\r\n\r\n"
        var data = Data(header.utf8)
        data.append(body)
        return data
    }
}
