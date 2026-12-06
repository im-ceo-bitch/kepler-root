import Foundation
import CryptoKit
import Darwin

struct Failure: Error, CustomStringConvertible { let description: String; init(_ s: String) { description = s } }
func load(_ p: String, max: Int) throws -> Data {
    let u = URL(fileURLWithPath: p)
    let values = try u.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
    guard values.isRegularFile == true, let size = values.fileSize, size <= max else { throw Failure("Invalid input file") }
    let d = try Data(contentsOf: u); guard d.count <= max else { throw Failure("Input too large") }; return d
}
func writeExclusive(_ data: Data, _ path: String, mode: mode_t) throws {
    let fd = Darwin.open(path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, mode)
    guard fd >= 0 else { throw Failure("Cannot create output (already exists or inaccessible)") }
    let h = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    do { try h.write(contentsOf: data); try h.synchronize(); try h.close() }
    catch { try? h.close(); _ = Darwin.unlink(path); throw error }
}
func run() throws {
    let a = CommandLine.arguments
    switch a.dropFirst().first {
    case "keygen" where a.count == 4:
        let k = Curve25519.Signing.PrivateKey()
        try writeExclusive(k.rawRepresentation, a[2], mode: 0o600)
        do { try writeExclusive(k.publicKey.rawRepresentation, a[3], mode: 0o644) }
        catch { _ = Darwin.unlink(a[2]); throw error }
    case "sign" where a.count == 5:
        let k = try Curve25519.Signing.PrivateKey(rawRepresentation: load(a[2], max: 32))
        let s = try k.signature(for: load(a[3], max: 66000))
        try writeExclusive(s, a[4], mode: 0o600)
    case "verify" where a.count == 5:
        let k = try Curve25519.Signing.PublicKey(rawRepresentation: load(a[2], max: 32))
        guard k.isValidSignature(try load(a[4], max: 64), for: try load(a[3], max: 66000)) else { throw Failure("Invalid Ed25519 signature") }
    default: throw Failure("Usage: keygen PRIVATE PUBLIC | sign PRIVATE MESSAGE SIG | verify PUBLIC MESSAGE SIG")
    }
}
do { try run() } catch { FileHandle.standardError.write(Data("\(error)\n".utf8)); exit(1) }
