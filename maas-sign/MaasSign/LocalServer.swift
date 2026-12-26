import Foundation
import Network

/// Minimal HTTP server hosting the signed IPA for installd (semi-local route).
final class LocalServer {
    private var listener: NWListener?
    private(set) var port: UInt16 = 0
    var ipaURL: URL?
    var installPageHTML: String = ""
    var onPayloadStart: (() -> Void)?
    var onPayloadFinish: (() -> Void)?

    func start() throws {
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        let listener = try NWListener(using: params, on: .any)
        self.listener = listener
        let sem = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { state in
            if case .ready = state { sem.signal() }
            if case .failed = state { sem.signal() }
        }
        listener.newConnectionHandler = { [weak self] conn in
            self?.handle(conn)
        }
        listener.start(queue: .global(qos: .userInitiated))
        _ = sem.wait(timeout: .now() + 5)
        port = listener.port?.rawValue ?? 0
    }

    func stop() {
        listener?.cancel()
        listener = nil
    }

    var baseURL: String {
        "http://\(Self.localIP()):\(port)"
    }

    private func handle(_ conn: NWConnection) {
        conn.start(queue: .global(qos: .userInitiated))
        conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, _, _ in
            guard let self, let data,
                  let request = String(data: data, encoding: .utf8) else {
                conn.cancel(); return
            }
            let path = request.split(separator: " ").dropFirst().first.map(String.init) ?? "/"
            if path.hasSuffix(".ipa"), let file = self.ipaURL {
                self.sendFile(conn, file: file, range: Self.parseRange(request))
            } else if path.hasPrefix("/install") {
                self.send(conn, body: Data(self.installPageHTML.utf8),
                          type: "text/html; charset=utf-8")
            } else {
                self.send(conn, body: Data("ok".utf8), type: "text/plain")
            }
        }
    }

    private func send(_ conn: NWConnection, body: Data, type: String) {
        let head = "HTTP/1.1 200 OK\r\nContent-Type: \(type)\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        var out = Data(head.utf8)
        out.append(body)
        conn.send(content: out, completion: .contentProcessed { _ in conn.cancel() })
    }

    /// installd may resume with a Range request; answer 206 for those.
    private static func parseRange(_ request: String) -> (start: Int, end: Int?)? {
        for line in request.split(separator: "\r\n") {
            let lower = line.lowercased()
            guard lower.hasPrefix("range:") else { continue }
            let value = lower.dropFirst("range:".count)
                .trimmingCharacters(in: .whitespaces)
            guard value.hasPrefix("bytes=") else { return nil }
            let parts = value.dropFirst("bytes=".count).split(separator: "-")
            guard let first = parts.first, let start = Int(first) else { return nil }
            let end = parts.count > 1 ? Int(parts[1]) : nil
            return (start, end)
        }
        return nil
    }

    private func sendFile(_ conn: NWConnection, file: URL,
                          range: (start: Int, end: Int?)? = nil) {
        guard let handle = try? FileHandle(forReadingFrom: file) else {
            conn.cancel(); return
        }
        let size = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int) ?? 0
        var start = 0
        var end = size - 1
        var status = "200 OK"
        var extra = ""
        if let range, range.start < size {
            start = range.start
            if let rangeEnd = range.end { end = min(rangeEnd, size - 1) }
            status = "206 Partial Content"
            extra = "Content-Range: bytes \(start)-\(end)/\(size)\r\n"
        }
        onPayloadStart?()
        let finish = onPayloadFinish
        let length = max(0, end - start + 1)
        try? handle.seek(toOffset: UInt64(start))
        var remaining = length
        let head = "HTTP/1.1 \(status)\r\nContent-Type: application/octet-stream\r\nContent-Length: \(length)\r\nAccept-Ranges: bytes\r\n\(extra)Connection: close\r\n\r\n"
        conn.send(content: Data(head.utf8), completion: .contentProcessed { _ in
            func pump() {
                if remaining <= 0 {
                    try? handle.close()
                    conn.cancel()
                    finish?()
                    return
                }
                let chunk = handle.readData(ofLength: min(262144, remaining))
                if chunk.isEmpty {
                    try? handle.close()
                    conn.cancel()
                    return
                }
                remaining -= chunk.count
                conn.send(content: chunk, completion: .contentProcessed { _ in pump() })
            }
            pump()
        })
    }

    static func localIP() -> String {
        var address = "127.0.0.1"
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return address }
        defer { freeifaddrs(ifaddr) }
        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let cur = ptr {
            let flags = Int32(cur.pointee.ifa_flags)
            if (flags & IFF_UP) != 0, (flags & IFF_LOOPBACK) == 0,
               cur.pointee.ifa_addr.pointee.sa_family == UInt8(AF_INET),
               let name = cur.pointee.ifa_name,
               String(cString: name) == "en0" {
                var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                getnameinfo(cur.pointee.ifa_addr, socklen_t(cur.pointee.ifa_addr.pointee.sa_len),
                            &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST)
                address = String(cString: host)
            }
            ptr = cur.pointee.ifa_next
        }
        return address
    }
}
