import AppKit

/// Outils réels, limités aux documents créés par cette instance de l'agent.
/// Aucun shell, envoi de message ou écrasement d'un fichier personnel.
@MainActor
final class DocumentMissionRuntime {
    let directory: URL
    private var owned: Set<String> = []
    private var lastResult = "Aucune action effectuée."
    private var lastShown: String?
    var trace: [MissionTrace] = []
    var onProgress: ((String) -> Void)?

    init(directory: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("VoiceAction/Missions/\(UUID().uuidString)", isDirectory: true)) {
        self.directory = directory
    }

    func io() -> LocalMissionAgent.IO {
        .init(observe: { try await self.observe() }, execute: { try await self.execute($0) }, record: {
            self.trace.append($0)
            self.onProgress?("Étape \($0.step) — \($0.explanation)")
        })
    }

    func observe() async throws -> MissionObservation {
        try Task.checkCancellation()
        var files: [String: String] = [:]
        for name in owned.sorted() {
            files[name] = try String(contentsOf: directory.appendingPathComponent(name), encoding: .utf8)
        }
        var shown: String?
        var text: String?
        if let lastShown, NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.TextEdit" {
            // Lecture native du document affiché, indépendante de l'annonce d'ouverture.
            let name = try script("tell application \"TextEdit\" to get name of front document")
            if name == lastShown {
                let path = try script("tell application \"TextEdit\" to get path of front document")
                if URL(fileURLWithPath: path).standardizedFileURL == directory.appendingPathComponent(lastShown).standardizedFileURL {
                    shown = name
                    text = try script("tell application \"TextEdit\" to get text of front document")
                }
            }
        }
        return MissionObservation(files: files, displayedFilename: shown, displayedContent: text, lastActionResult: lastResult)
    }

    func execute(_ decision: MissionDecision) async throws {
        try Task.checkCancellation()
        let name = decision.filename
        guard !name.isEmpty, name.count < 120, name.hasSuffix(".txt"),
              !name.contains("/"), !name.contains("\\"), !name.hasPrefix("."),
              !name.contains("\n"), !name.contains("\r") else { throw MissionAgentError.invalidFile }
        let file = directory.appendingPathComponent(name)
        switch decision.action {
        case .writeDocument:
            guard !decision.content.isEmpty, decision.content.count <= 12000 else {
                throw MissionAgentError.unverified("document vide ou trop long")
            }
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: file.path) && !owned.contains(name) {
                throw MissionAgentError.unverified("ce fichier préexistait à la mission")
            }
            // Ne pas remplacer sur disque un document ouvert ayant des changements manuels.
            if owned.contains(name), lastShown == name {
                let current = try await observe()
                guard current.displayedContent == current.files[name] else {
                    throw MissionAgentError.unverified("le document ouvert a changé ou n'est plus au premier plan")
                }
                _ = try script("tell application \"TextEdit\" to close front document saving no")
                lastShown = nil
            }
            try Task.checkCancellation()
            try decision.content.write(to: file, atomically: true, encoding: .utf8)
            owned.insert(name)
            let reread = try String(contentsOf: file, encoding: .utf8)
            guard reread == decision.content else { throw MissionAgentError.unverified("relecture différente") }
            lastResult = "Document écrit et relu : \(name), \(reread.count) caractères."
            try await execute(MissionDecision(action: .showDocument, filename: name, content: "", explanation: "Présenter le document qui vient d'être écrit."))
        case .showDocument:
            guard owned.contains(name) else { throw MissionAgentError.unverified("document inexistant") }
            guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.TextEdit") else {
                throw MissionAgentError.unverified("TextEdit introuvable")
            }
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                NSWorkspace.shared.open([file], withApplicationAt: app, configuration: config) { _, error in
                    if let error { continuation.resume(throwing: error) }
                    else { continuation.resume() }
                }
            }
            try Task.checkCancellation()
            lastShown = name
            for _ in 0..<20 {
                if NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.TextEdit" { break }
                try await Task.sleep(for: .milliseconds(100))
            }
            lastResult = "Ouverture demandée : \(name). La prochaine observation doit relire TextEdit."
        case .finish, .askUser: break
        }
    }

    private func script(_ source: String) throws -> String {
        var error: NSDictionary?
        let result = NSAppleScript(source: source)?.executeAndReturnError(&error)
        if let error { throw MissionAgentError.unverified("TextEdit : \(error[NSAppleScript.errorMessage] ?? "lecture refusée")") }
        return result?.stringValue ?? ""
    }
}
