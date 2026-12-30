import Foundation
import Darwin
import Testing
@testable import VoiceAction

@MainActor @Suite("IPC assistant : transport privé et gros messages")
struct AssistantSocketTests {
    nonisolated private static func exchange(path: String, request: Data) throws -> Data {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw AssistantBridgeError.invalid("socket") }
        defer { Darwin.close(fd) }
        var timeout = timeval(tv_sec: 8, tv_usec: 0), noSignal: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_un(); address.sun_family = sa_family_t(AF_UNIX); address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        let bytes = Array(path.utf8) + [UInt8(0)]
        guard bytes.count <= MemoryLayout.size(ofValue: address.sun_path) else { throw AssistantBridgeError.invalid("path") }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        let connected = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
        guard connected == 0 else { throw AssistantBridgeError.invalid("connect") }
        try request.withUnsafeBytes { raw in
            var offset = 0
            while offset < raw.count {
                let count = send(fd, raw.baseAddress!.advanced(by: offset), min(19, raw.count - offset), MSG_NOSIGNAL)
                guard count > 0 else { throw AssistantBridgeError.invalid("send") }
                offset += count
            }
        }
        var output = Data(), buffer = [UInt8](repeating: 0, count: 4096)
        while output.last != 10 {
            let count = recv(fd, &buffer, buffer.count, 0)
            guard count > 0 else { throw AssistantBridgeError.invalid("Réponse tronquée") }
            output.append(contentsOf: buffer.prefix(count))
            guard output.count < 2_000_000 else { throw AssistantBridgeError.invalid("response") }
        }
        return output
    }
    private func directory() throws -> URL {
        let url = URL(fileURLWithPath: "/private/tmp").appendingPathComponent("va-ipc-test-" + UUID().uuidString.prefix(8))
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        return url
    }
    @Test("Une réponse bien plus grande que le tampon socket est transmise entière") func largeReply() async throws {
        let directory = try directory(), text = String(repeating: "é", count: 400_000)
        let path = directory.appendingPathComponent("bridge.sock").path
        let server = AssistantSocketServer(path: path) { request in
            .object(["id": .string(request.id), "ok": .bool(true), "result": .string(text)])
        }
        defer { server.stop(); try? FileManager.default.removeItem(at: directory) }
        try server.start()
        let permissions = try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? NSNumber
        #expect(permissions?.intValue == 0o600)
        let request = Data("{\"id\":\"fragment\",\"method\":\"status\",\"params\":{}}\n".utf8)
        let response = try await Task.detached { try Self.exchange(path: path, request: request) }.value
        #expect(try JSONDecoder().decode(AssistantJSON.self, from: response).object?["result"]?.string == text)
        let competing = AssistantSocketServer(path: path) { _ in .null }
        #expect(throws: AssistantBridgeError.self) { try competing.start() }
        competing.stop() // Ne doit pas retirer le socket du vrai propriétaire.
        #expect(FileManager.default.fileExists(atPath: path))
    }
    @Test("Un répertoire public ou un lien symbolique ne peut héberger le pilote") func unsafeDirectory() throws {
        let parent = try directory()
        defer { try? FileManager.default.removeItem(at: parent) }
        let publicDirectory = parent.appendingPathComponent("public")
        try FileManager.default.createDirectory(at: publicDirectory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o755])
        let server = AssistantSocketServer(path: publicDirectory.appendingPathComponent("bridge.sock").path) { _ in .null }
        #expect(throws: AssistantBridgeError.self) { try server.start() }
        let link = parent.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: parent)
        let linked = AssistantSocketServer(path: link.appendingPathComponent("bridge.sock").path) { _ in .null }
        #expect(throws: AssistantBridgeError.self) { try linked.start() }
    }
    @Test("Un JSON incomplet est refusé sans appeler le moteur") func malformed() async throws {
        let directory = try directory(), path = directory.appendingPathComponent("bridge.sock").path
        var called = false
        let server = AssistantSocketServer(path: path) { _ in called = true; return .null }
        defer { server.stop(); try? FileManager.default.removeItem(at: directory) }
        try server.start()
        let response = try await Task.detached { try Self.exchange(path: path, request: Data("{broken}\n".utf8)) }.value
        let value = try JSONDecoder().decode(AssistantJSON.self, from: response)
        #expect(!called)
        #expect(value.object?["error"]?.object?["code"]?.string == "invalid_transport")
    }
}
