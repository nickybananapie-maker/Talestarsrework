import Foundation

/// Reads the private key file Kalshi gives you. Accepts RSA (PKCS#1 or PKCS#8)
/// and Ed25519 (PKCS#8), and tolerates line breaks lost in a phone paste.
public enum PrivateKeyMaterial: Equatable, Sendable {
    /// PKCS#1 `RSAPrivateKey` DER, the form Apple's Security framework wants.
    case rsa(pkcs1: Data)
    /// 32-byte Ed25519 seed.
    case ed25519(seed: Data)

    public enum ParseError: LocalizedError, Equatable {
        case notAPrivateKey, publicKey, encrypted, damaged, unsupported

        public var errorDescription: String? {
            switch self {
            case .notAPrivateKey:
                return "That isn't a private key. It should start with -----BEGIN and end with PRIVATE KEY-----."
            case .publicKey: return "That's a public key. Kalshi's download is the private key file."
            case .encrypted: return "This key is password protected. Use the key file as Kalshi gave it to you."
            case .damaged: return "Part of the key is missing. Copy the whole file, including the BEGIN and END lines."
            case .unsupported: return "This key type isn't one Kalshi issues (RSA or Ed25519)."
            }
        }
    }

    public init(pem: String) throws {
        let pattern = #"-----BEGIN ([A-Z0-9 ]+)-----([\s\S]*?)-----END \1-----"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: pem, range: NSRange(pem.startIndex..., in: pem)),
              let labelRange = Range(match.range(at: 1), in: pem),
              let bodyRange = Range(match.range(at: 2), in: pem)
        else {
            throw pem.contains("-----BEGIN") ? ParseError.damaged : ParseError.notAPrivateKey
        }
        let label = String(pem[labelRange])
        let body = pem[bodyRange].filter { !$0.isWhitespace }
        if label.contains("PUBLIC") { throw ParseError.publicKey }
        if label.contains("ENCRYPTED") || body.contains("ENCRYPTED") { throw ParseError.encrypted }
        guard let der = Data(base64Encoded: String(body)), !der.isEmpty else { throw ParseError.damaged }

        switch label {
        case "RSA PRIVATE KEY":
            _ = try DER.sequence(der)
            self = .rsa(pkcs1: der)
        case "PRIVATE KEY":
            self = try Self.pkcs8(der)
        default:
            throw ParseError.unsupported
        }
    }

    private static func pkcs8(_ der: Data) throws -> PrivateKeyMaterial {
        let rsaOID: [UInt8] = [0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x01, 0x01]
        let ed25519OID: [UInt8] = [0x2B, 0x65, 0x70]

        // PrivateKeyInfo ::= SEQUENCE { version, algorithm SEQUENCE { OID, ... }, OCTET STRING }
        var outer = DER(try DER.sequence(der))
        _ = try outer.next(tag: 0x02)
        var algorithm = DER(try outer.next(tag: 0x30))
        let oid = [UInt8](try algorithm.next(tag: 0x06))
        let key = try outer.next(tag: 0x04)

        if oid == rsaOID {
            _ = try DER.sequence(key)
            return .rsa(pkcs1: key)
        }
        if oid == ed25519OID {
            var inner = DER(key)
            let seed = try inner.next(tag: 0x04)
            guard seed.count == 32 else { throw ParseError.damaged }
            return .ed25519(seed: seed)
        }
        throw ParseError.unsupported
    }
}

/// Just enough DER to unwrap a private key.
private struct DER {
    private let bytes: [UInt8]
    private var index = 0

    init(_ data: Data) { bytes = [UInt8](data) }

    static func sequence(_ data: Data) throws -> Data {
        var reader = DER(data)
        return try reader.next(tag: 0x30)
    }

    mutating func next(tag: UInt8) throws -> Data {
        guard index + 2 <= bytes.count, bytes[index] == tag else {
            throw PrivateKeyMaterial.ParseError.damaged
        }
        var length = Int(bytes[index + 1])
        index += 2
        if length & 0x80 != 0 {
            let size = length & 0x7F
            guard (1...4).contains(size), index + size <= bytes.count else {
                throw PrivateKeyMaterial.ParseError.damaged
            }
            length = bytes[index..<(index + size)].reduce(0) { $0 << 8 | Int($1) }
            index += size
        }
        guard length <= bytes.count - index else { throw PrivateKeyMaterial.ParseError.damaged }
        defer { index += length }
        return Data(bytes[index..<(index + length)])
    }
}
