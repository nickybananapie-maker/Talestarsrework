import XCTest
@testable import TradeCheckKit

/// Keys are made fresh by openssl on every run, so none are stored in the repo.
final class KeyTests: XCTestCase {
    var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    @discardableResult
    func openssl(_ arguments: String...) throws -> Bool { try openssl(arguments) }

    func openssl(_ arguments: [String]) throws -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/openssl")
        process.arguments = arguments
        process.currentDirectoryURL = folder
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        return process.terminationStatus == 0
    }

    func read(_ name: String) throws -> String {
        try String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8)
    }

    func testBothRSAFormatsGiveTheSameKey() throws {
        try openssl("genrsa", "-out", "a.pem", "2048")
        try openssl("pkcs8", "-topk8", "-nocrypt", "-in", "a.pem", "-out", "p8.pem")
        let fromPKCS8 = try PrivateKeyMaterial(pem: read("p8.pem"))
        guard case .rsa(let pkcs1) = fromPKCS8 else { return XCTFail("Expected RSA") }

        let wrapped = "-----BEGIN RSA PRIVATE KEY-----\n\(pkcs1.base64EncodedString())\n-----END RSA PRIVATE KEY-----"
        XCTAssertEqual(try PrivateKeyMaterial(pem: wrapped), fromPKCS8)

        // A phone paste often turns line breaks into spaces and adds stray text.
        let pasted = "  " + (try read("p8.pem")).replacingOccurrences(of: "\n", with: " ") + "\n\n"
        XCTAssertEqual(try PrivateKeyMaterial(pem: pasted), fromPKCS8)
    }

    func testRejectsTheWrongThingWithAReason() throws {
        func problem(_ pem: String) -> PrivateKeyMaterial.ParseError? {
            do { _ = try PrivateKeyMaterial(pem: pem); return nil } catch { return error as? PrivateKeyMaterial.ParseError }
        }
        try openssl("genrsa", "-out", "a.pem", "2048")
        try openssl("rsa", "-in", "a.pem", "-pubout", "-out", "pub.pem")
        try openssl("pkcs8", "-topk8", "-in", "a.pem", "-passout", "pass:x", "-out", "enc.pem")
        XCTAssertEqual(problem("hello"), .notAPrivateKey)
        XCTAssertEqual(problem(try read("pub.pem")), .publicKey)
        XCTAssertEqual(problem(try read("enc.pem")), .encrypted)
        XCTAssertEqual(problem(String(try read("a.pem").prefix(400))), .damaged)
        XCTAssertEqual(problem("-----BEGIN PRIVATE KEY-----\nMIIB\n-----END PRIVATE KEY-----"), .damaged)
        XCTAssertEqual(problem("-----BEGIN PRIVATE KEY-----\n-----END PRIVATE KEY-----"), .damaged)

        try openssl("ecparam", "-name", "prime256v1", "-genkey", "-noout", "-out", "ec.pem")
        try openssl("pkcs8", "-topk8", "-nocrypt", "-in", "ec.pem", "-out", "ec8.pem")
        XCTAssertEqual(problem(try read("ec8.pem")), .unsupported)
    }

    func testReadsEd25519() throws {
        guard try openssl("genpkey", "-algorithm", "ed25519", "-out", "ed.pem") else {
            throw XCTSkip("This openssl can't make Ed25519 keys")
        }
        guard case .ed25519(let seed) = try PrivateKeyMaterial(pem: read("ed.pem")) else { return XCTFail("Expected Ed25519") }
        XCTAssertEqual(seed.count, 32)
    }

    #if canImport(Security)
    /// Kalshi wants RSA-PSS, SHA-256, 32-byte salt. openssl checks all three independently.
    func testSignatureIsWhatKalshiExpects() throws {
        try openssl("genrsa", "-out", "a.pem", "2048")
        try openssl("rsa", "-in", "a.pem", "-pubout", "-out", "pub.pem")
        let signer = try KeySigner(keyID: " key-1\n", pem: read("a.pem"))
        XCTAssertEqual(signer.keyID, "key-1")
        let message = Data("1800000000123GET/trade-api/v2/portfolio/balance".utf8)
        try message.write(to: folder.appendingPathComponent("message"))
        try signer.sign(message).write(to: folder.appendingPathComponent("signature"))
        let check = ["dgst", "-sha256", "-sigopt", "rsa_padding_mode:pss", "-sigopt", "rsa_pss_saltlen:32",
                     "-verify", "pub.pem", "-signature", "signature", "message"]
        XCTAssertTrue(try openssl(check))
        try Data("tampered".utf8).write(to: folder.appendingPathComponent("message"))
        XCTAssertFalse(try openssl(check))
    }
    #endif
}
