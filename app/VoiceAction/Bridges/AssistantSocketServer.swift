import Foundation
import Darwin

/// IPC Unix, sans port réseau. Répertoire 0700, socket 0600, pair de même uid.
/// Une requête JSON par connexion ; lecture bornée et délai empêchent un client
/// muet de bloquer le panneau ou d'épuiser les travailleurs.
final class AssistantSocketServer: @unchecked Sendable {
    static var defaultPath: String { "/private/tmp/voiceaction-assistant-\(geteuid())/bridge.sock" }
    static let maximumBytes = 262_144
    private let path: String
    private let queue = DispatchQueue(label: "VoiceAction.assistant.accept")
    private let workers = DispatchQueue(label: "VoiceAction.assistant.clients", attributes: .concurrent)
    private let slots = DispatchSemaphore(value: 8)
    private var source: DispatchSourceRead?
    private var boundIdentity: UInt64?
    private let handler: @MainActor @Sendable (AssistantRequest) async -> AssistantJSON

    init(path: String = AssistantSocketServer.defaultPath, handler: @escaping @MainActor @Sendable (AssistantRequest) async -> AssistantJSON) {
        self.path = path; self.handler = handler
    }
    @MainActor func start() throws {
        guard source == nil else { return }
        try Self.withAddress(path) { _, _ in () }
        let directory = URL(fileURLWithPath: path).deletingLastPathComponent().path
        var info = stat()
        if lstat(directory, &info) != 0 {
            guard errno == ENOENT, mkdir(directory, 0o700) == 0 else { throw error("Créer le répertoire privé de connexion") }
            guard lstat(directory, &info) == 0 else { throw error("Lire le répertoire privé") }
        }
        guard info.st_mode & S_IFMT == S_IFDIR, info.st_uid == geteuid(), info.st_mode & 0o777 == 0o700 else {
            throw AssistantBridgeError(code: "unsafe_endpoint", message: "Le répertoire de connexion doit appartenir à cet utilisateur et être privé (0700), sans lien symbolique.")
        }
        if lstat(path, &info) == 0 {
            guard info.st_mode & S_IFMT == S_IFSOCK, info.st_uid == geteuid() else { throw error("Chemin de connexion déjà occupé") }
            let probe = socket(AF_UNIX, SOCK_STREAM, 0)
            guard probe >= 0 else { throw error("Vérifier la connexion existante") }
            let active = try Self.withAddress(path) { connect(probe, $0, $1) == 0 }
            let probeError = errno
            Darwin.close(probe)
            guard !active, [ECONNREFUSED, ENOENT].contains(probeError) else {
                throw AssistantBridgeError(code: "already_running", message: "Une autre instance de VoiceAction possède déjà la connexion assistant.")
            }
            guard unlink(path) == 0 else { throw error("Retirer une connexion périmée") }
        }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw error("Créer la connexion") }
        do {
            guard fcntl(fd, F_SETFD, FD_CLOEXEC) == 0 else { throw error("Isoler la connexion des sous-processus") }
            let result = try Self.withAddress(path) { bind(fd, $0, $1) }
            guard result == 0 else { throw error("Lier la connexion") }
            guard lstat(path, &info) == 0 else { throw error("Identifier la connexion privée") }
            boundIdentity = UInt64(info.st_ino)
            guard chmod(path, 0o600) == 0, listen(fd, 8) == 0,
                  fcntl(fd, F_SETFL, O_NONBLOCK) == 0, lstat(path, &info) == 0 else { throw error("Préparer la connexion privée") }
            boundIdentity = UInt64(info.st_ino)
            let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
            let slots = self.slots, workers = self.workers, handler = self.handler
            source.setEventHandler {
                while true {
                    let client = accept(fd, nil, nil)
                    if client < 0 { if errno == EINTR { continue }; break }
                    var uid: uid_t = 0, gid: gid_t = 0
                    // macOS transmet O_NONBLOCK à accept(). Une observation AX
                    // dépasse souvent le tampon d'envoi : une écriture partielle
                    // doit attendre le lecteur, pas fermer la réponse sur EAGAIN.
                    let flags = fcntl(client, F_GETFL)
                    guard flags >= 0, fcntl(client, F_SETFL, flags & ~O_NONBLOCK) == 0,
                          fcntl(client, F_SETFD, FD_CLOEXEC) == 0,
                          getpeereid(client, &uid, &gid) == 0, uid == geteuid(), slots.wait(timeout: .now()) == .success else { Darwin.close(client); continue }
                    var timeout = timeval(tv_sec: 5, tv_usec: 0)
                    _ = setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
                    _ = setsockopt(client, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
                    var noSignal: Int32 = 1
                    _ = setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size))
                    workers.async {
                        do {
                            let data = try Self.readLine(client)
                            let request = try JSONDecoder().decode(AssistantRequest.self, from: data)
                            Task {
                                let response = await handler(request)
                                workers.async { Self.reply(response, to: client); Darwin.close(client); slots.signal() }
                            }
                        } catch {
                            Self.reply(.object(["ok": .bool(false), "error": .object(["code": .string("invalid_transport"), "message": .string("Requête JSON invalide, trop grande ou interrompue.")])]), to: client)
                            Darwin.close(client); slots.signal()
                        }
                    }
                }
            }
            source.setCancelHandler { Darwin.close(fd) }
            self.source = source
            source.resume()
        } catch {
            Darwin.close(fd)
            // Ne jamais supprimer un endpoint qui appartient à une autre instance.
            if boundIdentity != nil { _ = unlink(path) }
            throw error
        }
    }
    @MainActor func stop() {
        source?.cancel(); source = nil
        var info = stat()
        if let identity = boundIdentity, lstat(path, &info) == 0, UInt64(info.st_ino) == identity, info.st_mode & S_IFMT == S_IFSOCK { _ = unlink(path) }
        boundIdentity = nil
    }
    private static func readLine(_ fd: Int32) throws -> Data {
        var data = Data(), bytes = [UInt8](repeating: 0, count: 8192)
        let deadline = ProcessInfo.processInfo.systemUptime + 5
        while data.count <= maximumBytes {
            guard ProcessInfo.processInfo.systemUptime < deadline else { throw AssistantBridgeError.invalid("Délai de lecture dépassé.") }
            let count = recv(fd, &bytes, bytes.count, 0)
            if count < 0 && errno == EINTR { continue }
            guard count > 0 else { throw AssistantBridgeError.invalid("Connexion interrompue.") }
            data.append(contentsOf: bytes.prefix(count))
            if let index = data.firstIndex(of: 10) {
                guard index <= maximumBytes, index == data.count - 1 else { throw AssistantBridgeError.invalid("Une seule requête par connexion.") }
                return Data(data[..<index])
            }
        }
        throw AssistantBridgeError.invalid("Requête trop grande.")
    }
    private static func reply(_ value: AssistantJSON, to fd: Int32) {
        guard var data = try? JSONEncoder().encode(value) else { return }
        data.append(10)
        data.withUnsafeBytes { raw in
            var offset = 0
            while offset < raw.count {
                // Un client peut fermer sa connexion après une sonde ou un
                // délai. EPIPE doit rester une erreur locale, jamais SIGPIPE
                // qui terminerait l'application entière.
                let count = send(fd, raw.baseAddress!.advanced(by: offset), raw.count - offset, MSG_NOSIGNAL)
                if count < 0 && errno == EINTR { continue }
                guard count > 0 else { return }
                offset += count
            }
        }
    }
    private static func withAddress<T>(_ path: String, _ body: (UnsafePointer<sockaddr>, socklen_t) -> T) throws -> T {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8) + [UInt8(0)]
        guard bytes.count <= MemoryLayout.size(ofValue: address.sun_path) else { throw AssistantBridgeError.invalid("Chemin de connexion trop long.") }
        withUnsafeMutableBytes(of: &address.sun_path) { target in target.copyBytes(from: bytes) }
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        return withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
    }
    private func error(_ context: String) -> AssistantBridgeError { .init(code: "transport_error", message: context + " : " + String(cString: strerror(errno))) }
}
