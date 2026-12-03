import Foundation
import Network
import os
import SwiftUI
import UniformTypeIdentifiers

struct CanvasMeshModelPreview: View {
    let file: URL
    let resources: URL
    let changed: (String, String?) -> Void
    @State private var session: CanvasMeshModelSession?

    static var bundledResources: URL? {
        guard let root = Bundle.main.resourceURL?.appendingPathComponent("CanvasMeshRenderers"),
              FileManager.default.fileExists(atPath: root.appendingPathComponent("manifest.json").path)
        else { return nil }
        return root
    }

    struct State: Encodable, Equatable {
        let previewUrl: String
    }

    var body: some View {
        ZStack {
            Color.clear
            if let session {
                NativeShellSurface(region: .model, state: State(previewUrl: session.entry.absoluteString)) { action, _ in
                    switch action.name {
                    case "preview_loaded": changed("ready", nil)
                    case "preview_failed": changed("error", "The CanvasMesh preview could not open.")
                    default: break
                    }
                }
                .accessibilityLabel("CanvasMesh 3D Viewer")
            }
        }
        .task {
            do {
                let started = try await CanvasMeshModelSession.start(file: file, resources: resources)
                try Task.checkCancellation()
                session = started
            } catch is CancellationError {
                return
            } catch {
                changed("error", error.localizedDescription)
            }
        }
        .onDisappear { session = nil }
    }
}

private final class CanvasMeshModelSession: Sendable {
    private struct Manifest: Decodable {
        struct Renderer: Decodable {
            let name: String
            let entry: String
            let extensions: [String]
        }
        let version: Int
        let protocolVersion: String
        let renderers: [Renderer]

        enum CodingKeys: String, CodingKey {
            case version, renderers
            case protocolVersion = "protocol"
        }
    }

    private struct Payload: Sendable {
        let resources: URL
        let route = "/" + UUID().uuidString + "/"
        let html: String
        let model: Data
        let title: String
        static let csp = "default-src 'none'; script-src 'self' 'wasm-unsafe-eval'; style-src 'self' 'unsafe-inline'; img-src 'self' data: blob:; connect-src 'self'; worker-src 'self' blob:; font-src 'self'; base-uri 'none'; frame-ancestors 'none'"
        static let entry = "renderers/renderer-3d.html"

        func receive(_ connection: NWConnection, port: UInt16, prefix: Data = Data()) {
            connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { data, _, complete, error in
                guard error == nil, let data else { connection.cancel(); return }
                let header = prefix + data
                guard header.count <= 8192 else { connection.cancel(); return }
                guard let end = header.range(of: Data("\r\n\r\n".utf8)) else {
                    if complete { connection.cancel() } else { receive(connection, port: port, prefix: header) }
                    return
                }
                let lines = String(decoding: header[..<end.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
                let request = lines.first?.split(separator: " ") ?? []
                let host = "localhost:\(port)"
                let origin = "http://\(host)"
                let headers = lines.dropFirst().map { $0.lowercased() }
                guard request.count == 3, request[0] == "GET",
                      headers.filter({ $0.hasPrefix("host:") }) == ["host: \(host)"],
                      !headers.contains(where: { $0.hasPrefix("origin:") && $0 != "origin: \(origin)" }),
                      !headers.contains("sec-fetch-site: cross-site"),
                      request[1].hasPrefix(route)
                else { send(nil, type: "text/plain", to: connection); return }

                let path = String(request[1].dropFirst(route.count))
                if path == Self.entry {
                    let source = origin + route + "model.stl"
                    let message = Bootstrap(parentOrigin: origin, payload: .init(fileUrl: source, mime: "model/stl", ext: "stl", title: title))
                    guard let json = try? JSONEncoder().encode(message) else { connection.cancel(); return }
                    let safe = String(decoding: json, as: UTF8.self).replacingOccurrences(of: "<", with: "\\u003c")
                    let response = html.replacingOccurrences(of: "</head>",
                        with: "<script type=\"application/json\" id=\"cm-renderer-init\">\(safe)</script></head>")
                    send(Data(response.utf8), type: "text/html; charset=utf-8", to: connection)
                } else if path == "model.stl" {
                    send(model, type: "application/octet-stream", to: connection)
                } else if path.hasPrefix("assets/") {
                    let name = String(path.dropFirst("assets/".count))
                    let url = resources.appendingPathComponent("assets").appendingPathComponent(name)
                    guard !name.isEmpty, !name.hasPrefix("."), name.utf8.allSatisfy({
                        ($0 >= 48 && $0 <= 57) || ($0 >= 65 && $0 <= 90) || ($0 >= 97 && $0 <= 122) || [45, 46, 95].contains($0)
                    }) else { send(nil, type: "text/plain", to: connection); return }
                    let type = switch url.pathExtension {
                    case "js", "mjs": "text/javascript"
                    case "css": "text/css"
                    case "wasm": "application/wasm"
                    default: UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
                    }
                    send(try? Data(contentsOf: url, options: [.mappedIfSafe]), type: type, to: connection)
                } else {
                    send(nil, type: "text/plain", to: connection)
                }
            }
        }

        private struct Bootstrap: Encodable {
            struct Source: Encodable {
                let fileUrl: String
                let mime: String
                let ext: String
                let title: String
            }
            let parentOrigin: String
            let payload: Source
        }

        private func send(_ body: Data?, type: String, to connection: NWConnection) {
            let status = body == nil ? "404 Not Found" : "200 OK"
            let header = Data(("HTTP/1.1 \(status)\r\nContent-Type: \(type)\r\nContent-Length: \(body?.count ?? 0)\r\n" +
                "Content-Security-Policy: \(Self.csp)\r\nX-Content-Type-Options: nosniff\r\n" +
                "Referrer-Policy: no-referrer\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n").utf8)
            connection.send(content: header, completion: .contentProcessed { error in
                guard error == nil, let body else { connection.cancel(); return }
                connection.send(content: body, completion: .contentProcessed { _ in connection.cancel() })
            })
        }
    }

    private final class Connections: Sendable {
        private struct State {
            var closed = false
            var active: [ObjectIdentifier: NWConnection] = [:]
        }

        private let state = OSAllocatedUnfairLock(initialState: State())

        func track(_ connection: NWConnection) -> Bool {
            let id = ObjectIdentifier(connection)
            connection.stateUpdateHandler = { [weak self] update in
                if case .cancelled = update {
                    self?.state.withLock { _ = $0.active.removeValue(forKey: id) }
                }
            }
            return state.withLock {
                guard !$0.closed else { return false }
                $0.active[id] = connection
                return true
            }
        }

        func close() {
            let active = state.withLock {
                $0.closed = true
                let active = $0.active
                $0.active.removeAll()
                return active
            }
            for connection in active.values { connection.cancel() }
        }
    }

    let entry: URL
    private let listener: NWListener
    private let connections: Connections

    private init(listener: NWListener, connections: Connections, port: UInt16, route: String) {
        self.listener = listener
        self.connections = connections
        entry = URL(string: "http://localhost:\(port)" + route + Payload.entry)!
    }

    @MainActor static func start(file: URL, resources: URL) async throws -> CanvasMeshModelSession {
        let maxBytes = ModelPreviewSession.maxBytes
        let payload = try await Task.detached(priority: .userInitiated) {
            let manifestURL = resources.appendingPathComponent("manifest.json")
            let manifest = try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: manifestURL))
            guard manifest.version == 1, manifest.protocolVersion == "1.0",
                  manifest.renderers.contains(where: { $0.name == "3d-viewer" && $0.entry == Payload.entry && $0.extensions.contains("stl") })
            else { throw CoreError(message: "This CanvasMesh renderer bundle is incompatible.") }

            let attributes = try file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            guard attributes.isRegularFile == true, let size = attributes.fileSize,
                  size > 0, size <= maxBytes
            else { throw CoreError(message: "The model is empty or exceeds the 128 MiB preview limit.") }
            let handle: FileHandle
            do {
                handle = try FileHandle(forReadingFrom: file)
            } catch let error as CocoaError
                where error.code == .fileReadNoPermission || error.code == .fileWriteNoPermission {
                throw CoreError(message: "Folio doesn’t have permission to read this model.")
            }
            defer { try? handle.close() }
            guard let bytes = try handle.read(upToCount: maxBytes + 1),
                  !bytes.isEmpty, bytes.count <= maxBytes
            else { throw CoreError(message: "The model exceeds the preview limit.") }
            let html = try String(contentsOf: resources.appendingPathComponent(Payload.entry), encoding: .utf8)
            guard html.contains("</head>") else { throw CoreError(message: "The CanvasMesh renderer entry is invalid.") }
            return Payload(resources: resources, html: html, model: bytes, title: file.lastPathComponent)
        }.value

        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        let listener = try NWListener(using: parameters)
        let connections = Connections()
        let queue = DispatchQueue(label: "Folio.CanvasMeshRenderer")
        listener.newConnectionHandler = { [weak listener] connection in
            guard let port = listener?.port?.rawValue, connections.track(connection) else {
                connection.cancel()
                return
            }
            connection.start(queue: queue)
            payload.receive(connection, port: port)
            queue.asyncAfter(deadline: .now() + 30) { [weak connection] in connection?.cancel() }
        }
        let port: UInt16 = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                listener.stateUpdateHandler = { [weak listener] state in
                    guard let listener else { return }
                    switch state {
                    case .ready:
                        listener.stateUpdateHandler = nil
                        guard let port = listener.port?.rawValue else {
                            continuation.resume(throwing: URLError(.cannotConnectToHost))
                            return
                        }
                        continuation.resume(returning: port)
                    case .failed(let error):
                        listener.stateUpdateHandler = nil
                        listener.cancel()
                        continuation.resume(throwing: error)
                    case .cancelled:
                        listener.stateUpdateHandler = nil
                        continuation.resume(throwing: CancellationError())
                    default: break
                    }
                }
                listener.start(queue: queue)
            }
        } onCancel: {
            connections.close()
            listener.cancel()
        }
        return CanvasMeshModelSession(listener: listener, connections: connections, port: port, route: payload.route)
    }

    deinit {
        connections.close()
        listener.cancel()
    }
}
