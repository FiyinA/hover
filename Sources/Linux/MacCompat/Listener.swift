import Foundation
#if canImport(Glibc)
    import Glibc
#endif

// The part of the Network framework that the browser sign-in uses: one listener on 127.0.0.1, a few short connections.

public enum NWError: Error { case posix(Int32) }
public enum NWEndpoint {
    public enum IPv4: Sendable { case loopback }
    public enum Host: Sendable { case ipv4(IPv4) }
    public struct Port: Sendable, Equatable {
        public let rawValue: UInt16
        public static let any = Port(rawValue: 0)
    }
    case hostPort(host: Host, port: Port)
}
public final class NWParameters {
    public static var tcp: NWParameters { NWParameters() }
    public var requiredLocalEndpoint: NWEndpoint?
}

public final class NWListener: @unchecked Sendable {
    public enum State { case setup, waiting(NWError), ready, failed(NWError), cancelled }
    public var stateUpdateHandler: ((State) -> Void)?
    public var newConnectionHandler: ((NWConnection) -> Void)?
    public private(set) var port: NWEndpoint.Port?
    private let lock = NSLock(), file: Int32
    private var closed = false

    public init(using parameters: NWParameters) throws {
        // Only this PC can reach it.
        guard case .hostPort(.ipv4(.loopback), _)? = parameters.requiredLocalEndpoint else { throw NWError.posix(EINVAL) }
        file = socket(AF_INET, Int32(SOCK_STREAM.rawValue | SOCK_CLOEXEC.rawValue), 0)
        guard file >= 0 else { throw NWError.posix(errno) }
    }
    deinit { cancel() }

    public func start(queue: DispatchQueue) {
        var address = sockaddr_in(), size = socklen_t(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = UInt32(0x7F00_0001).bigEndian
        // No other program can listen on the same port: Linux allows it only when both ask for it.
        let bound = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(file, $0, size) == 0 && listen(file, 8) == 0 && getsockname(file, $0, &size) == 0 }
        }
        guard bound else {
            let error = errno
            return queue.async { self.stateUpdateHandler?(.failed(.posix(error))) }
        }
        port = .init(rawValue: UInt16(bigEndian: address.sin_port))
        queue.async { self.stateUpdateHandler?(.ready) }
        let file = file
        Thread.detachNewThread { [weak self] in
            while true {
                let client = accept(file, nil, nil)
                if client < 0, errno == EINTR || errno == ECONNABORTED { continue }
                guard client >= 0 else { break }
                let connection = NWConnection(client)
                queue.async {
                    guard let self, let handler = self.newConnectionHandler else { return connection.cancel() }
                    handler(connection)
                }
            }
            // Closed by the one that waits on it, or its number could be another file's.
            close(file)
        }
    }
    public func cancel() {
        lock.withLock {
            guard !closed else { return }
            closed = true
            shutdown(file, Int32(SHUT_RDWR))
            if port == nil { close(file) }
        }
    }
}

public final class NWConnection: @unchecked Sendable {
    public enum SendCompletion { case contentProcessed((NWError?) -> Void) }
    private let file: Int32
    private let work = DispatchQueue(label: "hover.connection"), writing = DispatchQueue(label: "hover.connection.write")
    private var queue = DispatchQueue.main
    init(_ file: Int32) { self.file = file }
    /// Nothing reads or writes any more: each of those holds this object.
    deinit { close(file) }

    public func start(queue: DispatchQueue) { self.queue = queue }

    public func receive(minimumIncompleteLength: Int, maximumLength: Int, completion: @escaping (Data?, Any?, Bool, NWError?) -> Void) {
        work.async { [self] in
            var bytes = [UInt8](repeating: 0, count: max(1, maximumLength))
            let n = recv(file, &bytes, bytes.count, 0)
            let error = n < 0 ? NWError.posix(errno) : nil
            queue.async { completion(n > 0 ? Data(bytes.prefix(n)) : nil, nil, n == 0, error) }
        }
    }
    public func send(content: Data, completion: SendCompletion) {
        writing.async { [self] in
            var sent = 0, error: NWError?
            content.withUnsafeBytes { raw in
                while sent < raw.count {
                    let n = Glibc.send(file, raw.baseAddress! + sent, raw.count - sent, Int32(MSG_NOSIGNAL))
                    if n <= 0 { error = .posix(errno); break }
                    sent += n
                }
            }
            shutdown(file, Int32(SHUT_WR))
            queue.async { if case .contentProcessed(let done) = completion { done(error) } }
        }
    }
    public func cancel() { shutdown(file, Int32(SHUT_RDWR)) }
}
