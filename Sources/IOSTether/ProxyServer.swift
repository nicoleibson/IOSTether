import Foundation
import Network

/// Servidor SOCKS5 mínimo (solo CONNECT, sin autenticación) que escucha en el
/// iPhone y reenvía el tráfico de la PC usando la conexión de red del teléfono.
final class ProxyServer: ObservableObject {
    @Published private(set) var isRunning = false
    @Published private(set) var activeConnections = 0
    @Published private(set) var totalConnections = 0
    @Published private(set) var bytesUp: UInt64 = 0
    @Published private(set) var bytesDown: UInt64 = 0
    @Published var lastError: String?

    private let queue = DispatchQueue(label: "com.example.IOSTether.proxy", qos: .userInitiated)
    private var listener: NWListener?
    private var connections: [UUID: ProxyConnection] = [:]

    func start(port: UInt16) {
        queue.async { [weak self] in
            guard let self else { return }
            guard let nwPort = NWEndpoint.Port(rawValue: port) else {
                DispatchQueue.main.async {
                    self.lastError = "Puerto inválido"
                }
                return
            }
            do {
                let params = NWParameters.tcp
                params.allowLocalEndpointReuse = true
                let listener = try NWListener(using: params, on: nwPort)
                self.listener = listener

                listener.stateUpdateHandler = { [weak self] state in
                    guard let self else { return }
                    switch state {
                    case .ready:
                        DispatchQueue.main.async {
                            self.isRunning = true
                            self.lastError = nil
                            self.totalConnections = 0
                            self.bytesUp = 0
                            self.bytesDown = 0
                        }
                    case .failed(let error):
                        self.queue.async {
                            self.teardownLocked()
                        }
                        DispatchQueue.main.async {
                            self.isRunning = false
                            if case .posix(let code) = error, code == .EADDRINUSE {
                                self.lastError = "El puerto \(port) está ocupado. Elige otro (por ejemplo, \(port + 1))."
                            } else {
                                self.lastError = "No se pudo abrir el puerto \(port): \(error.localizedDescription)"
                            }
                        }
                    case .cancelled:
                        DispatchQueue.main.async {
                            self.isRunning = false
                        }
                    default:
                        break
                    }
                }

                listener.newConnectionHandler = { [weak self] connection in
                    guard let self else {
                        connection.cancel()
                        return
                    }
                    self.accept(connection)
                }

                listener.start(queue: self.queue)
            } catch {
                self.listener = nil
                DispatchQueue.main.async {
                    self.isRunning = false
                    self.lastError = error.localizedDescription
                }
            }
        }
    }

    func stop() {
        queue.async { [weak self] in
            guard let self else { return }
            self.teardownLocked()
            DispatchQueue.main.async {
                self.isRunning = false
            }
        }
    }

    private func teardownLocked() {
        listener?.stateUpdateHandler = nil
        listener?.newConnectionHandler = nil
        listener?.cancel()
        listener = nil

        let open = connections
        connections.removeAll()
        for connection in open.values {
            connection.close()
        }
        DispatchQueue.main.async {
            self.activeConnections = 0
        }
    }

    private func accept(_ connection: NWConnection) {
        let id = UUID()
        let proxyConnection = ProxyConnection(
            id: id,
            client: connection,
            server: self,
            queue: queue
        )
        connections[id] = proxyConnection
        let active = connections.count
        DispatchQueue.main.async {
            self.activeConnections = active
            self.totalConnections += 1
        }
        connection.start(queue: queue)
        proxyConnection.start()
    }

    /// Debe llamarse desde `queue`.
    func connectionClosed(_ id: UUID) {
        connections.removeValue(forKey: id)
        let active = connections.count
        DispatchQueue.main.async {
            self.activeConnections = active
        }
    }

    func addBytes(up: Int, down: Int) {
        guard up > 0 || down > 0 else { return }
        DispatchQueue.main.async {
            if up > 0 { self.bytesUp &+= UInt64(up) }
            if down > 0 { self.bytesDown &+= UInt64(down) }
        }
    }
}

private final class ProxyConnection {
    private enum Phase {
        case greeting
        case request
        case connecting
        case relaying
        case closed
    }

    private let id: UUID
    private let client: NWConnection
    private weak var server: ProxyServer?
    private let queue: DispatchQueue

    private var upstream: NWConnection?
    private var phase: Phase = .greeting
    private var buffer = Data()

    init(id: UUID, client: NWConnection, server: ProxyServer, queue: DispatchQueue) {
        self.id = id
        self.client = client
        self.server = server
        self.queue = queue
    }

    func start() {
        client.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled:
                self?.close()
            default:
                break
            }
        }
        receiveFromClient()
    }

    func close() {
        guard phase != .closed else { return }
        phase = .closed
        teardown()
    }

    private func teardown() {
        client.stateUpdateHandler = nil
        upstream?.stateUpdateHandler = nil
        client.cancel()
        upstream?.cancel()
        upstream = nil
        server?.connectionClosed(id)
    }

    // MARK: - Lado cliente

    private func receiveFromClient() {
        client.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if let data, !data.isEmpty {
                switch self.phase {
                case .greeting, .request:
                    self.buffer.append(data)
                    self.processHandshake()
                    if self.phase == .greeting || self.phase == .request {
                        self.receiveFromClient()
                    }
                case .relaying:
                    self.server?.addBytes(up: data.count, down: 0)
                    self.upstream?.send(content: data, completion: .contentProcessed { [weak self] sendError in
                        if sendError != nil { self?.close() }
                    })
                    self.receiveFromClient()
                default:
                    break
                }
            } else if isComplete || error != nil {
                self.close()
            }
        }
    }

    // MARK: - Handshake SOCKS5

    private func processHandshake() {
        while true {
            switch phase {
            case .greeting:
                guard buffer.count >= 2 else { return }
                let version = buffer[buffer.startIndex]
                let methodCount = Int(buffer[buffer.startIndex + 1])
                guard version == 5 else {
                    sendRawAndClose(Data([0x05, 0xFF]))
                    return
                }
                guard methodCount > 0 else {
                    sendRawAndClose(Data([0x05, 0xFF]))
                    return
                }
                guard buffer.count >= 2 + methodCount else { return }
                let methods = buffer[buffer.startIndex + 2 ..< buffer.startIndex + 2 + methodCount]
                buffer.removeFirst(2 + methodCount)
                guard methods.contains(0x00) else {
                    sendRawAndClose(Data([0x05, 0xFF]))
                    return
                }
                sendRaw(Data([0x05, 0x00]))
                phase = .request

            case .request:
                guard buffer.count >= 4 else { return }
                let version = buffer[buffer.startIndex]
                let command = buffer[buffer.startIndex + 1]
                let addressType = buffer[buffer.startIndex + 3]

                guard version == 5 else {
                    sendReplyFailure(0x01)
                    return
                }
                guard command == 0x01 else {
                    // Solo CONNECT; UDP ASSOCIATE / BIND no soportados.
                    sendReplyFailure(0x07)
                    return
                }

                var addressLength = 0
                switch addressType {
                case 0x01:
                    addressLength = 4
                case 0x04:
                    addressLength = 16
                case 0x03:
                    guard buffer.count >= 5 else { return }
                    addressLength = Int(buffer[buffer.startIndex + 4])
                    guard addressLength > 0 else {
                        sendReplyFailure(0x01)
                        return
                    }
                default:
                    sendReplyFailure(0x08)
                    return
                }

                let headerLength = 4 + (addressType == 0x03 ? 1 : 0) + addressLength + 2
                guard buffer.count >= headerLength else { return }

                let addressStart = buffer.startIndex + 4 + (addressType == 0x03 ? 1 : 0)
                let addressBytes = buffer[addressStart ..< addressStart + addressLength]
                let portStart = buffer.startIndex + headerLength - 2
                let port = (UInt16(buffer[portStart]) << 8) | UInt16(buffer[portStart + 1])
                buffer.removeFirst(headerLength)

                let host: String
                switch addressType {
                case 0x01:
                    host = addressBytes.map { String($0) }.joined(separator: ".")
                case 0x04:
                    host = Self.formatIPv6(addressBytes)
                default:
                    host = String(decoding: addressBytes, as: UTF8.self)
                }

                phase = .connecting
                connectUpstream(host: host, port: port)
                return

            default:
                return
            }
        }
    }

    private func sendRaw(_ data: Data) {
        client.send(content: data, completion: .contentProcessed { _ in })
    }

    private func sendRawAndClose(_ data: Data) {
        guard phase != .closed else { return }
        phase = .closed
        client.send(content: data, completion: .contentProcessed { [weak self] _ in
            self?.teardown()
        })
    }

    private func sendReplyFailure(_ code: UInt8) {
        guard phase != .closed else { return }
        phase = .closed
        let reply = Data([0x05, code, 0x00, 0x01, 0, 0, 0, 0, 0, 0])
        client.send(content: reply, completion: .contentProcessed { [weak self] _ in
            self?.teardown()
        })
    }

    private static func formatIPv6(_ data: Data) -> String {
        let bytes = Array(data)
        guard bytes.count == 16 else { return "::1" }
        var groups: [String] = []
        for index in stride(from: 0, to: 16, by: 2) {
            let value = (UInt16(bytes[index]) << 8) | UInt16(bytes[index + 1])
            groups.append(String(format: "%x", value))
        }
        return groups.joined(separator: ":")
    }

    // MARK: - Upstream

    private func connectUpstream(host: String, port: UInt16) {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            sendReplyFailure(0x01)
            return
        }
        let connection = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: .tcp)
        upstream = connection
        connection.stateUpdateHandler = { [weak self] state in
            guard let self, self.phase == .connecting else { return }
            switch state {
            case .ready:
                self.startRelay()
            case .waiting:
                self.sendReplyFailure(0x03)
            case .failed:
                self.sendReplyFailure(0x05)
            default:
                break
            }
        }
        connection.start(queue: queue)
    }

    private func startRelay() {
        guard phase == .connecting, let upstream else { return }
        let reply = Data([0x05, 0x00, 0x00, 0x01, 0, 0, 0, 0, 0, 0])
        client.send(content: reply, completion: .contentProcessed { [weak self] error in
            guard let self else { return }
            if error != nil {
                self.close()
                return
            }
            self.phase = .relaying
            if !self.buffer.isEmpty {
                let pending = self.buffer
                self.buffer.removeAll()
                self.server?.addBytes(up: pending.count, down: 0)
                upstream.send(content: pending, completion: .contentProcessed { [weak self] sendError in
                    if sendError != nil { self?.close() }
                })
            }
            self.receiveFromClient()
            self.receiveFromUpstream()
        })
    }

    private func receiveFromUpstream() {
        guard let upstream, phase == .relaying else { return }
        upstream.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if let data, !data.isEmpty {
                self.server?.addBytes(up: 0, down: data.count)
                self.client.send(content: data, completion: .contentProcessed { [weak self] sendError in
                    if sendError != nil { self?.close() }
                })
                self.receiveFromUpstream()
            } else if isComplete || error != nil {
                self.close()
            }
        }
    }
}
