#if canImport(Security)
import CryptoKit
import Foundation
import Security

/// Signs requests with the private key Kalshi issued.
public struct KeySigner: RequestSigner {
    public let keyID: String
    private let material: PrivateKeyMaterial

    public init(keyID: String, pem: String) throws {
        self.keyID = keyID.trimmingCharacters(in: .whitespacesAndNewlines)
        self.material = try PrivateKeyMaterial(pem: pem)
        // Fail while the key is being entered, not on the first request.
        _ = try sign(Data("check".utf8))
    }

    public func sign(_ message: Data) throws -> Data {
        switch material {
        case .ed25519(let seed):
            return try Curve25519.Signing.PrivateKey(rawRepresentation: seed).signature(for: message)
        case .rsa(let pkcs1):
            let attributes = [
                kSecAttrKeyType: kSecAttrKeyTypeRSA,
                kSecAttrKeyClass: kSecAttrKeyClassPrivate,
            ] as CFDictionary
            guard let key = SecKeyCreateWithData(pkcs1 as CFData, attributes, nil),
                  let signature = SecKeyCreateSignature(
                    key, .rsaSignatureMessagePSSSHA256, message as CFData, nil)
            else { throw PrivateKeyMaterial.ParseError.damaged }
            return signature as Data
        }
    }
}
#endif
