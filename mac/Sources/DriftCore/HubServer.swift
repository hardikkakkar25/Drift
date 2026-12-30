import Foundation
import Network

/// Merges a phone's data and answers with what it's missing.
public final class Hub {
    public enum Rejection: Error { case badRequest, unauthorized }
    let store: Store
    public let id: String
    public init(store: Store) throws { self.store = store; id = try store.value("hubId") { UUID().uuidString } }

    public var code: String { (try? store.value("pairingCode", orCreate: Pairing.newCode)) ?? "" }
    public func resetCode() throws { try store.set("pairingCode", Pairing.newCode()) }

    public func handle(_ body: Data, now: Millis = nowMillis()) throws -> Data {
        guard let plain = try? Pairing.open(body, code: code, role: "req") else { throw Rejection.unauthorized }
        guard let r = try? JSONDecoder().decode(SyncRequest.self, from: plain), r.v == 1, !r.device.id.isEmpty else { throw Rejection.badRequest }
        // Old captures can't be replayed. Ten minutes leaves room for clocks that disagree a little.
        guard abs(now - r.ts) < 600_000 else { throw Rejection.unauthorized }
        let horizon = now + 600_000
        let response = try store.transaction { () -> SyncResponse in
            try store.save(Device(id: r.device.id, name: String(r.device.name.prefix(60)), kind: "android", seen: now))
            for s in r.sessions where s.end >= s.start && s.end < horizon && s.end - s.start < 86_400_000 && !s.name.isEmpty {
                try store.upsert(s, device: r.device.id)
            }
            for o in r.overrides where o.at < horizon { try store.save(o) }
            if r.settings.at < horizon { try store.save(r.settings) }
            let c = try store.changes(since: r.hub == id ? r.since : 0, excluding: r.device.id)
            return SyncResponse(nonce: r.nonce, hub: id, seq: c.seq, more: c.more, devices: try store.devices(),
                                sessions: c.sessions, overrides: try store.overrides(), settings: store.settings())
        }
        return try Pairing.seal(JSONEncoder().encode(response), code: code, role: "res")
    }
}

/// A one-route HTTP server for the local network, announced over Bonjour as _drift._tcp.
public final class HubServer {
    public static let defaultPort: UInt16 = 47321
    static let maxBody = 8 << 20
    private let hub: Hub
    private let queue = DispatchQueue(label: "drift.hub")
    private var listener: NWListener?
    private var open = 0
    public var onSync: () -> Void = {}
    public var onState: (String?) -> Void = { _ in }

    public init(hub: Hub) { self.hub = hub }

    public func start(port: UInt16 = HubServer.defaultPort, name: String) {
        do {
            let p = NWParameters.tcp
            p.allowLocalEndpointReuse = true
            let l = try NWListener(using: p, on: NWEndpoint.Port(rawValue: port)!)
            l.service = .init(name: name, type: "_drift._tcp")
            l.newConnectionHandler = { [weak self] in self?.accept($0) }
            l.stateUpdateHandler = { [weak self] s in
                switch s {
                case .ready: self?.onState(nil)
                case .failed(let e), .waiting(let e): self?.onState(e.localizedDescription)
                default: break
                }
            }
            l.start(queue: queue)
            listener = l
        } catch { onState(error.localizedDescription) }
    }

    private func accept(_ c: NWConnection) {
        guard open < 16 else { c.cancel(); return }
        open += 1
        c.stateUpdateHandler = { [weak self, weak c] s in
            switch s {
            case .failed: c?.cancel()
            case .cancelled: self?.open -= 1; c?.stateUpdateHandler = nil
            default: break
            }
        }
        c.start(queue: queue)
        queue.asyncAfter(deadline: .now() + 20) { [weak c] in c?.cancel() }
        read(c, Data())
    }

    private func read(_ c: NWConnection, _ buffer: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) { [weak self] data, _, done, error in
            guard let self, error == nil else { c.cancel(); return }
            let buf = buffer + (data ?? Data())
            if let end = buf.range(of: Data("\r\n\r\n".utf8)) {
                let head = String(decoding: buf[..<end.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
                let length = head.dropFirst().first { $0.lowercased().hasPrefix("content-length:") }
                    .flatMap { Int($0.dropFirst(15).trimmingCharacters(in: .whitespaces)) }
                guard head[0].hasPrefix("POST /sync "), let length, (1...Self.maxBody).contains(length) else { return self.reply(c, 400, Data()) }
                let body = buf[end.upperBound...]
                if body.count >= length { return self.respond(c, Data(body.prefix(length))) }
            } else if buf.count > 16_384 { return self.reply(c, 400, Data()) }
            if done { c.cancel() } else { self.read(c, buf) }
        }
    }

    private func respond(_ c: NWConnection, _ body: Data) {
        do { reply(c, 200, try hub.handle(body)); onSync() }
        catch Hub.Rejection.unauthorized { reply(c, 401, Data()) }
        catch Hub.Rejection.badRequest { reply(c, 400, Data()) }
        catch { reply(c, 500, Data()) }
    }

    private func reply(_ c: NWConnection, _ status: Int, _ body: Data) {
        let head = "HTTP/1.1 \(status) \(status == 200 ? "OK" : "Error")\r\nContent-Type: application/octet-stream\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        c.send(content: Data(head.utf8) + body, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in
            self.queue.asyncAfter(deadline: .now() + 0.5) { c.cancel() }
        })
    }
}
