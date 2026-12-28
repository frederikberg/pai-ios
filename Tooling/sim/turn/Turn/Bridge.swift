import Darwin
import Foundation

/// The app's debug bridge, asked from inside a UI test: a finger or a turn of the device from here, and what
/// the app itself says about where its list stands, in fractions of a point and also for what no element shows.
enum Bridge {

    static func post(_ path: String) -> Any { ask("POST", path) }

    /// The answer, or what went wrong as `{"failed": …}`. A plain socket: a test runner may be
    /// refused unencrypted requests, and this one stays on the machine.
    static func ask(_ method: String, _ path: String) -> Any {
        let handle = socket(AF_INET, SOCK_STREAM, 0)
        guard handle >= 0 else { return ["failed": "no socket"] }
        defer { close(handle) }
        var patience = timeval(tv_sec: 70, tv_usec: 0)
        setsockopt(handle, SOL_SOCKET, SO_RCVTIMEO, &patience, socklen_t(MemoryLayout<timeval>.size))
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = UInt16(8765).bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let connected = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(handle, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard connected == 0 else { return ["failed": "the bridge does not listen"] }

        let request = Array("\(method) \(path) HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Length: 0\r\n\r\n".utf8)
        guard send(handle, request, request.count, 0) == request.count else { return ["failed": "could not ask"] }
        var answer = Data()
        var chunk = [UInt8](repeating: 0, count: 65536)
        while true {
            let count = recv(handle, &chunk, chunk.count, 0)
            guard count > 0 else { break }
            answer.append(contentsOf: chunk[0..<count])
        }
        guard let head = answer.range(of: Data("\r\n\r\n".utf8)),
            let body = try? JSONSerialization.jsonObject(with: answer[head.upperBound...])
        else { return ["failed": "no answer to \(path)"] }
        return body
    }
}
