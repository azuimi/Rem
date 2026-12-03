import Foundation
import RemCore
import Network
import Security

enum APIError: LocalizedError {
    case noKey
    case connect(String)
    case http(Int, String)
    case network(String)
    case timeout

    var errorDescription: String? {
        switch self {
        case .noKey: return "还没有设置 DeepSeek API Key（菜单栏图标 → 设置 API Key）"
        case .connect(let s): return "连不上 DeepSeek 服务器：\(s)"
        case .http(401, _): return "API Key 无效（401），请在菜单里重新设置"
        case .http(402, _): return "DeepSeek 账户余额不足（402）"
        case .http(429, _): return "请求太频繁（429），稍后再试"
        case .http(let c, let m): return "DeepSeek 返回错误 \(c)：\(m)"
        case .network(let s): return "网络中断：\(s)"
        case .timeout: return "DeepSeek 响应超时"
        }
    }
}

/// Handle for one streaming request; cancel() closes its connection immediately (stops billing too).
final class StreamTask {
    fileprivate var cancelled = false
    fileprivate var connection: HTTPConnection?
    private let queue: DispatchQueue
    fileprivate init(queue: DispatchQueue) { self.queue = queue }
    func cancel() { queue.async { self.cancelled = true; self.connection?.close() } }
}

/// One TLS connection to a specific server IP (HTTP/1.1, keep-alive).
final class HTTPConnection {
    let nw: NWConnection
    let ip: String
    var lastUsed = DispatchTime.now()
    private(set) var isOpen = true

    init(_ nw: NWConnection, ip: String) {
        self.nw = nw
        self.ip = ip
        nw.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled: self?.isOpen = false
            default: break
            }
        }
    }

    func close() {
        isOpen = false
        nw.cancel()
    }
}

/// Minimal streaming client for DeepSeek chat completions, built on Network.framework so it can:
///  • try each server IP itself (on this network one of api.deepseek.com's two IPs resets TLS),
///    remembering the one that works — while still verifying the certificate for api.deepseek.com;
///  • keep a connection warm: the hotkey starts connecting while the selection is being read.
final class DeepSeekClient {
    static let host = "api.deepseek.com"

    private let queue = DispatchQueue(label: "rem.net", qos: .userInitiated)
    // all state below is only touched on `queue`
    private var idle: [HTTPConnection] = []
    private var warming = false
    private var warmWaiter: ((HTTPConnection?, Error?) -> Void)?
    private var dnsCache: (ips: [String], at: DispatchTime)?
    private var badUntil: [String: DispatchTime] = [:]
    private var goodIP: String? = Settings.lastGoodIP

    /// Start a connection now if none is ready (called on hotkey press).
    func warmUp() {
        queue.async {
            self.pruneIdle()
            guard self.idle.isEmpty, !self.warming else { return }
            self.warming = true
            self.open { conn, err in
                self.warming = false
                if let w = self.warmWaiter {
                    self.warmWaiter = nil
                    w(conn, err)
                } else if let c = conn {
                    self.idle.append(c)
                }
            }
        }
    }

    /// Stream a completion. Callbacks arrive on the main thread.
    func stream(spec: RequestSpec, text: String, apiKey: String,
                onDelta: @escaping (String) -> Void,
                onFinish: @escaping (Result<TokenUsage?, Error>) -> Void) -> StreamTask {
        let task = StreamTask(queue: queue)
        let request = Self.makeRequest(spec: spec, text: text, apiKey: apiKey)
        queue.async {
            self.acquire { conn, reused, err in
                guard let conn else {
                    DispatchQueue.main.async { onFinish(.failure(err ?? APIError.connect("未知错误"))) }
                    return
                }
                self.send(task, request: request, conn: conn, reused: reused, attempt: 1, onDelta: onDelta, onFinish: onFinish)
            }
        }
        return task
    }

    // MARK: - Request / response

    private static func makeRequest(spec: RequestSpec, text: String, apiKey: String) -> Data {
        // thinking is off unless chosen: V4.1 thinks by default, ~10× the tokens for translation
        let json = (try? JSONSerialization.data(withJSONObject: spec.body(text: text))) ?? Data()
        var head = "POST /chat/completions HTTP/1.1\r\n"
        head += "Host: \(host)\r\n"
        head += "Authorization: Bearer \(apiKey)\r\n"
        head += "Content-Type: application/json\r\n"
        head += "Accept: text/event-stream\r\n"
        head += "User-Agent: Rem/0.1\r\n"
        head += "Connection: keep-alive\r\n"
        head += "Content-Length: \(json.count)\r\n\r\n"
        return Data(head.utf8) + json
    }

    private func send(_ task: StreamTask, request: Data, conn: HTTPConnection, reused: Bool, attempt: Int,
                      onDelta: @escaping (String) -> Void,
                      onFinish: @escaping (Result<TokenUsage?, Error>) -> Void) {
        if task.cancelled { conn.close(); return }
        task.connection = conn
        let parser = HTTPResponseParser()
        let sse = SSEParser()
        var head: HTTPResponseHead?
        var errorBody: [UInt8] = []
        var usage: TokenUsage?
        var gotBytes = false
        var done = false
        var lastActivity = DispatchTime.now()

        func finish(_ result: Result<TokenUsage?, Error>) {
            guard !done else { return }
            done = true
            DispatchQueue.main.async { onFinish(result) }
        }

        func fail(_ error: Error) {
            guard !done else { return }
            conn.close()
            if task.cancelled { done = true; return }
            // A reused keep-alive connection may have been closed by the server: retry once on a fresh one.
            if !gotBytes && reused && attempt == 1 {
                done = true
                open { fresh, err in
                    guard let fresh else {
                        DispatchQueue.main.async { onFinish(.failure(err ?? error)) }
                        return
                    }
                    self.send(task, request: request, conn: fresh, reused: false, attempt: 2, onDelta: onDelta, onFinish: onFinish)
                }
                return
            }
            finish(.failure(error))
        }

        func handlePayload(_ p: String) {
            guard p != "[DONE]", let obj = (try? JSONSerialization.jsonObject(with: Data(p.utf8))) as? [String: Any] else { return }
            if let choices = obj["choices"] as? [[String: Any]],
               let delta = choices.first?["delta"] as? [String: Any],
               let content = delta["content"] as? String, !content.isEmpty {
                DispatchQueue.main.async { onDelta(content) }
            }
            if let u = TokenUsage(json: obj["usage"] as? [String: Any]) { usage = u }
            if let e = obj["error"] as? [String: Any] {
                fail(APIError.http(head?.status ?? 0, e["message"] as? String ?? "\(e)"))
            }
        }

        func complete() {
            guard let h = head else { return fail(APIError.network("响应不完整")) }
            if h.status == 200 {
                sse.finish().forEach(handlePayload)
                guard !done else { return }
                if h.keepAlive { conn.lastUsed = .now(); checkIn(conn) } else { conn.close() }
                finish(.success(usage))
            } else {
                let body = String(decoding: errorBody, as: UTF8.self)
                var message = body
                if let obj = (try? JSONSerialization.jsonObject(with: Data(errorBody))) as? [String: Any],
                   let e = obj["error"] as? [String: Any], let m = e["message"] as? String { message = m }
                if h.keepAlive { checkIn(conn) } else { conn.close() }
                finish(.failure(APIError.http(h.status, String(message.prefix(200)))))
            }
        }

        func process(_ bytes: [UInt8]) {
            do {
                for ev in try parser.feed(bytes) {
                    switch ev {
                    case .head(let h): head = h
                    case .body(let b):
                        if head?.status == 200 { sse.feed(b).forEach(handlePayload) } else { errorBody += b }
                    case .end: complete()
                    }
                    if done { return }
                }
            } catch {
                fail(APIError.network("响应格式错误 \(error)"))
            }
        }

        func receive() {
            conn.nw.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { data, _, isComplete, error in
                if task.cancelled { conn.close(); done = true; return }
                if done { return }
                if let data, !data.isEmpty {
                    gotBytes = true
                    lastActivity = .now()
                    process(Array(data))
                    if done { return }
                }
                if let error { return fail(APIError.network(error.localizedDescription)) }
                if isComplete {
                    parser.connectionClosed().forEach { if $0 == .end { complete() } }
                    if !done { fail(APIError.network("服务器断开了连接")) }
                    return
                }
                receive()
            }
        }

        func watchdog() {
            queue.asyncAfter(deadline: .now() + 5) {
                guard !done, !task.cancelled else { return }
                let idleSec = Double(DispatchTime.now().uptimeNanoseconds - lastActivity.uptimeNanoseconds) / 1e9
                if idleSec > (gotBytes ? 30 : 25) { fail(APIError.timeout) } else { watchdog() }
            }
        }

        conn.nw.send(content: request, completion: .contentProcessed { error in
            if let error { fail(APIError.network(error.localizedDescription)) }
        })
        receive()
        watchdog()
    }

    // MARK: - Connection pool

    private func pruneIdle() {
        let now = DispatchTime.now().uptimeNanoseconds
        idle.removeAll { c in
            let stale = !c.isOpen || now - c.lastUsed.uptimeNanoseconds > 50_000_000_000   // 50 s
            if stale { c.close() }
            return stale
        }
    }

    private func checkIn(_ c: HTTPConnection) {
        pruneIdle()
        if idle.count < 2 { idle.append(c) } else { c.close() }
    }

    /// (connection, reused?, error)
    private func acquire(_ done: @escaping (HTTPConnection?, Bool, Error?) -> Void) {
        pruneIdle()
        if !idle.isEmpty {
            let c = idle.removeLast()
            done(c, true, nil)
        } else if warming && warmWaiter == nil {
            warmWaiter = { c, e in done(c, false, e) }        // the hotkey already started connecting
        } else {
            open { c, e in done(c, false, e) }
        }
    }

    /// Connect to the first server IP that completes a verified TLS handshake.
    private func open(_ done: @escaping (HTTPConnection?, Error?) -> Void) {
        let ips = orderedIPs()
        guard !ips.isEmpty else { return done(nil, APIError.connect("无法解析 \(Self.host)，请检查网络")) }
        tryConnect(ips, 0, failures: [], done)
    }

    private func tryConnect(_ ips: [String], _ i: Int, failures: [String],
                            _ done: @escaping (HTTPConnection?, Error?) -> Void) {
        guard i < ips.count else { return done(nil, APIError.connect(failures.joined(separator: "；"))) }
        let ip = ips[i]
        let t0 = DispatchTime.now()
        let nw = NWConnection(host: NWEndpoint.Host(ip), port: 443, using: tlsParameters())
        var finished = false
        func finish(ok: Bool, why: String) {
            guard !finished else { return }
            finished = true
            if ok {
                badUntil[ip] = nil
                if goodIP != ip { goodIP = ip; Settings.lastGoodIP = ip }
                Log.debug("connected \(ip) in \(Int(ms(since: t0))) ms")
                done(HTTPConnection(nw, ip: ip), nil)
            } else {
                nw.stateUpdateHandler = nil
                nw.cancel()
                badUntil[ip] = .now() + .seconds(600)
                Log.debug("connect \(ip) failed after \(Int(ms(since: t0))) ms: \(why)")
                tryConnect(ips, i + 1, failures: failures + ["\(ip) \(why)"], done)
            }
        }
        nw.stateUpdateHandler = { state in
            switch state {
            case .ready: finish(ok: true, why: "")
            case .failed(let e), .waiting(let e): finish(ok: false, why: "\(e)")
            default: break
            }
        }
        nw.start(queue: queue)
        queue.asyncAfter(deadline: .now() + 3) { finish(ok: false, why: "超时") }
    }

    private func tlsParameters() -> NWParameters {
        let tls = NWProtocolTLS.Options()
        let sec = tls.securityProtocolOptions
        sec_protocol_options_set_tls_server_name(sec, Self.host)            // SNI even though we dial an IP
        sec_protocol_options_add_tls_application_protocol(sec, "http/1.1")
        sec_protocol_options_set_verify_block(sec, { _, trust, complete in
            // Full certificate validation against api.deepseek.com (not the IP we dialed).
            let t = sec_trust_copy_ref(trust).takeRetainedValue()
            SecTrustSetPolicies(t, SecPolicyCreateSSL(true, DeepSeekClient.host as CFString))
            var err: CFError?
            complete(SecTrustEvaluateWithError(t, &err))
        }, queue)
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.connectionTimeout = 3
        return NWParameters(tls: tls, tcp: tcp)
    }

    /// Last known-good IP first, then the rest; IPs that failed recently go last.
    private func orderedIPs() -> [String] {
        var ips = resolve()
        if let g = goodIP {
            ips.removeAll { $0 == g }
            ips.insert(g, at: 0)        // also covers DNS failure
        }
        let now = DispatchTime.now()
        let ok = ips.filter { (badUntil[$0] ?? DispatchTime(uptimeNanoseconds: 0)) <= now }
        return ok + ips.filter { !ok.contains($0) }
    }

    private func resolve() -> [String] {
        if let c = dnsCache, DispatchTime.now().uptimeNanoseconds - c.at.uptimeNanoseconds < 300_000_000_000 {
            return c.ips
        }
        var hints = addrinfo(ai_flags: 0, ai_family: AF_UNSPEC, ai_socktype: SOCK_STREAM, ai_protocol: IPPROTO_TCP,
                             ai_addrlen: 0, ai_canonname: nil, ai_addr: nil, ai_next: nil)
        var res: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(Self.host, "443", &hints, &res) == 0, let first = res else { return [] }
        defer { freeaddrinfo(first) }
        var v4: [String] = [], v6: [String] = []
        var p: UnsafeMutablePointer<addrinfo>? = first
        while let a = p {
            var buf = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(a.pointee.ai_addr, a.pointee.ai_addrlen, &buf, socklen_t(buf.count), nil, 0, NI_NUMERICHOST) == 0 {
                let s = String(cString: buf)
                if a.pointee.ai_family == AF_INET { if !v4.contains(s) { v4.append(s) } } else if !v6.contains(s) { v6.append(s) }
            }
            p = a.pointee.ai_next
        }
        let ips = v4 + v6
        if !ips.isEmpty { dnsCache = (ips, .now()) }
        return ips
    }
}
