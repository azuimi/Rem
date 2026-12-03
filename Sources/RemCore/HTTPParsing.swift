import Foundation

public struct HTTPResponseHead: Equatable {
    public let status: Int
    /// Header names lowercased.
    public let headers: [String: String]
    public var keepAlive: Bool { headers["connection"]?.lowercased() != "close" }
}

public enum HTTPParseError: Error, Equatable { case badStatusLine, badChunk, headTooLarge }

/// Incremental HTTP/1.1 response parser (chunked, Content-Length, or read-until-close bodies).
public final class HTTPResponseParser {
    public enum Event: Equatable { case head(HTTPResponseHead), body([UInt8]), end }

    private enum State { case head, chunkSize, chunkData(Int), chunkDataEnd, trailer, fixed(Int), untilClose, done }
    private var state: State = .head
    private var buf: [UInt8] = []
    private var pos = 0

    public init() {}

    public var isDone: Bool { if case .done = state { return true }; return false }

    public func feed(_ data: [UInt8]) throws -> [Event] {
        buf.append(contentsOf: data)
        var events: [Event] = []
        loop: while true {
            switch state {
            case .head:
                guard let end = find([13, 10, 13, 10]) else {
                    if buf.count - pos > 64 * 1024 { throw HTTPParseError.headTooLarge }
                    break loop
                }
                let text = String(decoding: buf[pos..<end], as: UTF8.self)
                pos = end + 4
                let head = try parseHead(text)
                events.append(.head(head))
                if head.status == 204 || head.status == 304 || (100..<200).contains(head.status) {
                    state = .done; events.append(.end); break loop
                }
                if head.headers["transfer-encoding"]?.lowercased().contains("chunked") == true {
                    state = .chunkSize
                } else if let n = head.headers["content-length"].flatMap({ Int($0.trimmingCharacters(in: .whitespaces)) }) {
                    state = n == 0 ? .done : .fixed(n)
                    if n == 0 { events.append(.end) }
                } else {
                    state = .untilClose
                }
            case .chunkSize:
                guard let end = find([13, 10]) else { break loop }
                let line = String(decoding: buf[pos..<end], as: UTF8.self)
                pos = end + 2
                let hex = line.split(separator: ";").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
                guard let n = Int(hex, radix: 16) else { throw HTTPParseError.badChunk }
                state = n == 0 ? .trailer : .chunkData(n)
            case .chunkData(let remaining):
                let avail = buf.count - pos
                guard avail > 0 else { break loop }
                let take = min(avail, remaining)
                events.append(.body(Array(buf[pos..<pos + take])))
                pos += take
                state = take == remaining ? .chunkDataEnd : .chunkData(remaining - take)
            case .chunkDataEnd:
                guard buf.count - pos >= 2 else { break loop }
                guard buf[pos] == 13, buf[pos + 1] == 10 else { throw HTTPParseError.badChunk }
                pos += 2
                state = .chunkSize
            case .trailer:
                guard let end = find([13, 10]) else { break loop }
                let empty = end == pos
                pos = end + 2
                if empty { state = .done; events.append(.end); break loop }
            case .fixed(let remaining):
                let avail = buf.count - pos
                guard avail > 0 else { break loop }
                let take = min(avail, remaining)
                events.append(.body(Array(buf[pos..<pos + take])))
                pos += take
                if take == remaining { state = .done; events.append(.end); break loop }
                state = .fixed(remaining - take)
            case .untilClose:
                if pos < buf.count { events.append(.body(Array(buf[pos...]))); pos = buf.count }
                break loop
            case .done:
                break loop
            }
        }
        // compact consumed bytes
        if pos > 0 && (pos == buf.count || pos > 16 * 1024) {
            buf.removeFirst(pos); pos = 0
        }
        return events
    }

    /// Call when the server closed the connection. Ends a read-until-close body.
    public func connectionClosed() -> [Event] {
        if case .untilClose = state { state = .done; return [.end] }
        return []
    }

    private func find(_ pattern: [UInt8]) -> Int? {
        guard buf.count - pos >= pattern.count else { return nil }
        var i = pos
        let last = buf.count - pattern.count
        while i <= last {
            if buf[i] == pattern[0] {
                var ok = true
                for j in 1..<pattern.count where buf[i + j] != pattern[j] { ok = false; break }
                if ok { return i }
            }
            i += 1
        }
        return nil
    }

    private func parseHead(_ text: String) throws -> HTTPResponseHead {
        let lines = text.components(separatedBy: "\r\n")
        let parts = lines[0].split(separator: " ", maxSplits: 2)
        guard parts.count >= 2, parts[0].hasPrefix("HTTP/"), let status = Int(parts[1]) else {
            throw HTTPParseError.badStatusLine
        }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let c = line.firstIndex(of: ":") else { continue }
            let k = line[..<c].trimmingCharacters(in: .whitespaces).lowercased()
            let v = line[line.index(after: c)...].trimmingCharacters(in: .whitespaces)
            headers[k] = headers[k].map { $0 + ", " + v } ?? v
        }
        return HTTPResponseHead(status: status, headers: headers)
    }
}

/// Server-Sent Events parser: feed raw body bytes, get the `data` payload of each complete event.
public final class SSEParser {
    private var line: [UInt8] = []
    private var data: [String] = []
    private var lastWasCR = false

    public init() {}

    public func feed(_ bytes: [UInt8]) -> [String] {
        var out: [String] = []
        for b in bytes {
            if b == 10 && lastWasCR { lastWasCR = false; continue }   // \r\n counts once
            lastWasCR = b == 13
            if b == 10 || b == 13 {
                handleLine(&out)
            } else {
                line.append(b)
            }
        }
        return out
    }

    /// Flush a final event that wasn't followed by a blank line.
    public func finish() -> [String] {
        var out: [String] = []
        if !line.isEmpty { handleLine(&out) }
        if !data.isEmpty { out.append(data.joined(separator: "\n")); data.removeAll() }
        return out
    }

    private func handleLine(_ out: inout [String]) {
        defer { line.removeAll(keepingCapacity: true) }
        if line.isEmpty {
            if !data.isEmpty { out.append(data.joined(separator: "\n")); data.removeAll() }
            return
        }
        if line[0] == 58 { return }                      // ":" comment / keep-alive
        let s = String(decoding: line, as: UTF8.self)
        guard s.hasPrefix("data:") else { return }       // ignore event:, id:, retry:
        var v = s.dropFirst(5)
        if v.first == " " { v = v.dropFirst() }
        data.append(String(v))
    }
}
