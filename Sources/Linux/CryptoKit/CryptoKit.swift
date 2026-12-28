import CHoverWin
import Foundation

// The two parts of CryptoKit the shared code uses, over OpenSSL and the kernel.

public struct SHA256Digest: Sequence, Hashable, Sendable {
    let bytes: [UInt8]
    public static let byteCount = 32
    public func makeIterator() -> IndexingIterator<[UInt8]> { bytes.makeIterator() }
}

public struct SHA256 {
    public static func hash<D: DataProtocol>(data: D) -> SHA256Digest {
        var out = [UInt8](repeating: 0, count: SHA256Digest.byteCount)
        let input = [UInt8](data)
        hv_sha256(input, Int64(input.count), &out)
        return SHA256Digest(bytes: out)
    }
}

public struct SymmetricKeySize: Sendable {
    public let bitCount: Int
    public static let bits256 = SymmetricKeySize(bitCount: 256)
}

/// Random bytes from the system's generator.
public struct SymmetricKey: Sendable {
    private let bytes: [UInt8]
    public init(size: SymmetricKeySize) {
        var random = SystemRandomNumberGenerator()
        bytes = (0..<size.bitCount / 8).map { _ in .random(in: .min ... .max, using: &random) }
    }
    public func withUnsafeBytes<R>(_ body: (UnsafeRawBufferPointer) throws -> R) rethrows -> R { try bytes.withUnsafeBytes(body) }
}
