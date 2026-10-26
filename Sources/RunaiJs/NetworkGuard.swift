import Foundation

/// Keeps `fetch` from reaching this Mac or the local network (routers, NAS drives,
/// dev servers) unless the user allows it from the Run menu. Code pasted from the
/// internet could otherwise probe or drive devices that trust anything on the LAN.
///
/// Host names are resolved and every address is checked before connecting, and
/// again for each redirect. A DNS answer that changes between the check and the
/// connection (DNS rebinding) is not caught; the macOS sandbox is the backstop.
enum NetworkGuard {
    static let allowLocalKey = "allowLocalNetwork"

    static var allowsLocalNetwork: Bool { UserDefaults.standard.bool(forKey: allowLocalKey) }

    /// Why a request to `url` is refused, or nil if it may go ahead. Blocks while resolving the host.
    static func refusal(for url: URL) -> String? {
        guard ["http", "https"].contains(url.scheme?.lowercased()) else {
            return "only http and https URLs are supported (\(url.absoluteString))"
        }
        guard !allowsLocalNetwork else { return nil }
        guard let host = url.host?.lowercased(), !host.isEmpty else { return "the URL has no host" }
        let blocked = "\(host) is on this Mac or the local network. Allow it with Run ▸ Allow Requests to Local Network."
        if host == "localhost" || host.hasSuffix(".localhost") || host.hasSuffix(".local") { return blocked }
        let addresses = resolve(host)
        if addresses.isEmpty { return nil }  // Let URLSession report the DNS failure.
        return addresses.contains(where: isLocal) ? blocked : nil
    }

    private static func resolve(_ host: String) -> [[UInt8]] {
        var hints = addrinfo(ai_flags: 0, ai_family: AF_UNSPEC, ai_socktype: SOCK_STREAM, ai_protocol: 0,
                             ai_addrlen: 0, ai_canonname: nil, ai_addr: nil, ai_next: nil)
        var list: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host.trimmingCharacters(in: CharacterSet(charactersIn: "[]")), nil, &hints, &list) == 0 else { return [] }
        defer { freeaddrinfo(list) }
        var addresses: [[UInt8]] = []
        var node = list
        while let info = node?.pointee {
            if info.ai_family == AF_INET, let addr = info.ai_addr {
                addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) {
                    addresses.append(withUnsafeBytes(of: $0.pointee.sin_addr) { Array($0) })
                }
            } else if info.ai_family == AF_INET6, let addr = info.ai_addr {
                addr.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) {
                    addresses.append(withUnsafeBytes(of: $0.pointee.sin6_addr) { Array($0) })
                }
            }
            node = info.ai_next
        }
        return addresses
    }

    /// Loopback, private, link-local, carrier-grade NAT, multicast and unspecified addresses.
    static func isLocal(_ bytes: [UInt8]) -> Bool {
        if bytes.count == 4 {
            let (a, b) = (bytes[0], bytes[1])
            return a == 0 || a == 10 || a == 127 || a >= 224
                || (a == 100 && (64...127).contains(b))
                || (a == 169 && b == 254)
                || (a == 172 && (16...31).contains(b))
                || (a == 192 && b == 168)
        }
        guard bytes.count == 16 else { return true }
        if bytes[0..<10].allSatisfy({ $0 == 0 }), bytes[10] == 0xFF, bytes[11] == 0xFF {
            return isLocal(Array(bytes[12...]))  // IPv4-mapped
        }
        if bytes[0..<15].allSatisfy({ $0 == 0 }) { return true }  // :: and ::1
        return (bytes[0] & 0xFE) == 0xFC  // fc00::/7 unique local
            || (bytes[0] == 0xFE && (bytes[1] & 0xC0) == 0x80)  // fe80::/10 link-local
            || bytes[0] == 0xFF  // multicast
    }

    /// The session `fetch` uses: no cookies or cache shared with anything else, and
    /// every redirect is checked like the original request.
    static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        return URLSession(configuration: configuration, delegate: RedirectChecker(), delegateQueue: nil)
    }()

    /// Why a task's redirect was refused (it then fails as cancelled), read once by the caller.
    static func takeRedirectRefusal(for task: URLSessionTask) -> String? {
        refusalsLock.withLock { redirectRefusals.removeValue(forKey: task.taskIdentifier) }
    }

    private static let refusalsLock = NSLock()
    nonisolated(unsafe) private static var redirectRefusals: [Int: String] = [:]

    private final class RedirectChecker: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            let reason = request.url.map(refusal(for:)) ?? "the redirect has no URL"
            if let reason {
                refusalsLock.withLock { redirectRefusals[task.taskIdentifier] = "redirect refused: " + reason }
                task.cancel()
                completionHandler(nil)
            } else {
                completionHandler(request)
            }
        }
    }
}
