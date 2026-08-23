import Foundation

/// A parsed HTTP/1.1 request.
///
/// This is a deliberately small subset: enough for a loopback-scale control protocol on the
/// local network, and nothing more. Chunked transfer encoding, pipelining, and keep-alive are
/// not supported — every response closes the connection.
struct HTTPRequest {
    let method: String
    let path: String
    let query: [String: String]
    let headers: [String: String]   // keys lowercased
    let body: Data

    func header(_ name: String) -> String? {
        headers[name.lowercased()]
    }

    var bearerToken: String? {
        guard let value = header("authorization") else { return nil }
        let parts = value.split(separator: " ", maxSplits: 1)
        guard parts.count == 2, parts[0].lowercased() == "bearer" else { return nil }
        return String(parts[1])
    }
}

enum HTTPParseError: Error {
    case incomplete          // need more bytes; not a failure
    case malformed(String)
    case bodyTooLarge(Int)
}

enum HTTPRequestParser {
    /// Guards against a malicious or buggy peer streaming an unbounded body into memory.
    static let maxBodyBytes = 64 * 1024

    /// Attempts to parse a complete request from `buffer`.
    ///
    /// Returns `nil` when more bytes are needed, so the caller can keep receiving. Throws only
    /// when the input cannot become valid no matter what arrives next.
    static func parse(_ buffer: Data) throws -> HTTPRequest? {
        guard let headerEndRange = buffer.firstRange(of: Data("\r\n\r\n".utf8)) else {
            return nil
        }

        let headerData = buffer[buffer.startIndex..<headerEndRange.lowerBound]
        guard let headerText = String(data: headerData, encoding: .utf8) else {
            throw HTTPParseError.malformed("Headers were not valid UTF-8.")
        }

        var lines = headerText.components(separatedBy: "\r\n")
        guard !lines.isEmpty else { throw HTTPParseError.malformed("Empty request.") }

        let requestLine = lines.removeFirst().split(separator: " ")
        guard requestLine.count >= 2 else {
            throw HTTPParseError.malformed("Malformed request line.")
        }
        let method = String(requestLine[0]).uppercased()
        let target = String(requestLine[1])

        var headers: [String: String] = [:]
        for line in lines where !line.isEmpty {
            guard let separator = line.firstIndex(of: ":") else { continue }
            let name = line[line.startIndex..<separator].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: separator)...].trimmingCharacters(in: .whitespaces)
            headers[name] = value
        }

        let contentLength = Int(headers["content-length"] ?? "0") ?? 0
        guard contentLength >= 0 else { throw HTTPParseError.malformed("Negative Content-Length.") }
        guard contentLength <= maxBodyBytes else { throw HTTPParseError.bodyTooLarge(contentLength) }

        let bodyStart = headerEndRange.upperBound
        let available = buffer.distance(from: bodyStart, to: buffer.endIndex)
        guard available >= contentLength else { return nil }

        let bodyEnd = buffer.index(bodyStart, offsetBy: contentLength)
        let body = Data(buffer[bodyStart..<bodyEnd])

        // Split "/path?a=b&c=d" without pulling in URLComponents, which rejects some
        // perfectly routable targets.
        let path: String
        var query: [String: String] = [:]
        if let questionMark = target.firstIndex(of: "?") {
            path = String(target[target.startIndex..<questionMark])
            for pair in target[target.index(after: questionMark)...].split(separator: "&") {
                let kv = pair.split(separator: "=", maxSplits: 1)
                guard let key = kv.first?.removingPercentEncoding else { continue }
                query[String(key)] = kv.count > 1 ? String(kv[1]).removingPercentEncoding ?? "" : ""
            }
        } else {
            path = target
        }

        return HTTPRequest(method: method, path: path, query: query, headers: headers, body: body)
    }
}

/// An HTTP response ready to serialise.
struct HTTPResponse {
    let status: Int
    let reason: String
    var headers: [String: String] = [:]
    var body: Data = Data()

    static func json<T: Encodable>(_ value: T, status: Int = 200, reason: String = "OK") -> HTTPResponse {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        let data = (try? encoder.encode(value)) ?? Data("{}".utf8)
        return HTTPResponse(
            status: status,
            reason: reason,
            headers: ["Content-Type": "application/json; charset=utf-8"],
            body: data
        )
    }

    static func empty(status: Int, reason: String) -> HTTPResponse {
        HTTPResponse(status: status, reason: reason)
    }

    func serialized() -> Data {
        var head = "HTTP/1.1 \(status) \(reason)\r\n"
        var allHeaders = headers
        allHeaders["Content-Length"] = String(body.count)
        // No keep-alive: one request per connection keeps the server's state machine trivial.
        allHeaders["Connection"] = "close"
        for (name, value) in allHeaders.sorted(by: { $0.key < $1.key }) {
            head += "\(name): \(value)\r\n"
        }
        head += "\r\n"
        return Data(head.utf8) + body
    }
}
