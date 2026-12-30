import AppKit
import FoundationModels
import CryptoKit

@Generable
struct FileOpenIntent {
    var supported: Bool
    @Guide(description: "Nom EXACT d'un des fichiers proposés. Ne jamais inventer un chemin.")
    var filename: String
}

struct FileSelectionRequired: LocalizedError {
    let filenames: [String]
    let reason: String
    var errorDescription: String? { reason + " Fichiers disponibles : " + filenames.joined(separator: ", ") + ". Dis le nom du document." }
}

struct FileMissionCatalog: Sendable {
    let directory: URL
    var isDemonstration = false
    static let demoFilenames = ["Planning-Jarvis.txt", "Idees-accessibilite.txt"]

    static var demo: Self {
        .init(directory: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("VoiceAction/Documents-demo", isDirectory: true), isDemonstration: true)
    }

    /// Documents appartenant au test, dans le dossier privé de l'application.
    /// Aucun besoin d'accéder à l'ensemble du dossier Documents de l'utilisateur.
    func prepareDemo() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let samples = [
            "Planning-Jarvis.txt": "Planning Jarvis\n\n1. Faire fonctionner la commande vocale sans clavier.\n2. Vérifier chaque résultat dans l'application utilisée.\n3. Tester arrêter, reprendre et corriger une mission.\n\nRepère du document : JARVIS-PLANNING-7304.\n",
            "Idees-accessibilite.txt": "Idées pour l'accessibilité\n\nDire une demande, voir le résultat et répondre à la voix.\nGarder un arrêt immédiatement disponible.\nExpliquer clairement ce qui a réussi et ce qui reste à faire.\n\nRepère du document : ACCESSIBILITE-IDEES-9162.\n"
        ]
        for (name, content) in samples where !FileManager.default.fileExists(atPath: directory.appendingPathComponent(name).path) {
            try Data(content.utf8).write(to: directory.appendingPathComponent(name), options: .withoutOverwriting)
        }
    }

    func names() throws -> [String] {
        try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension.lowercased() == "txt" && !$0.lastPathComponent.hasPrefix(".") }
            .map(\.lastPathComponent).sorted()
    }

    func resolve(_ filename: String) throws -> URL {
        guard !filename.isEmpty, !filename.contains("/"), !filename.contains("\\"),
              try names().contains(filename) else { throw MissionAgentError.invalidFile }
        let root = directory.resolvingSymlinksInPath().standardizedFileURL
        let file = root.appendingPathComponent(filename).resolvingSymlinksInPath().standardizedFileURL
        guard file.deletingLastPathComponent() == root,
              try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw MissionAgentError.invalidFile
        }
        return file
    }

    func explicitMatches(in goal: String) throws -> [String] {
        let normalized = goal.precomposedStringWithCanonicalMapping.lowercased()
        return try names().filter { normalized.contains($0.precomposedStringWithCanonicalMapping.lowercased()) }
    }
}

@MainActor
enum FileNavigationMission {
    static func chooseFile(goal: String, catalog: FileMissionCatalog) async throws -> URL {
        if catalog.isDemonstration { try await Task.detached { try catalog.prepareDemo() }.value }
        let names = try await Task.detached { try catalog.names() }.value
        let explicit = FileVoiceTarget.matches(goal, filenames: names)
        if explicit.count == 1 { return try await Task.detached { try catalog.resolve(explicit[0]) }.value }
        guard explicit.isEmpty else { throw FileSelectionRequired(filenames: explicit, reason: "Plusieurs fichiers correspondent.") }
        guard !names.isEmpty else { throw MissionAgentError.unverified("Le dossier choisi ne contient aucun document .txt.") }
        if FileVoiceTarget.hasExplicitExtension(goal) {
            throw FileSelectionRequired(filenames: names, reason: "Ce fichier n'est pas dans le dossier choisi.")
        }
        guard case .available = SystemLanguageModel.default.availability else { throw MissionAgentError.unavailable }
        let session = LanguageModelSession(instructions: """
        Choisis le fichier demandé parmi les noms fournis. supported=true seulement si un seul fichier
        correspond à la demande d'ouverture. Si la demande est ambiguë ou demande d'écrire, supprimer,
        déplacer ou envoyer un fichier, supported=false. N'invente jamais de fichier ni de chemin.
        """)
        let intent = try await session.respond(to: "FICHIERS: \(names.joined(separator: ", "))\nDEMANDE: \(goal)",
            generating: FileOpenIntent.self, options: GenerationOptions(temperature: 0)).content
        guard intent.supported else { throw FileSelectionRequired(filenames: names, reason: "Quel document veux-tu ouvrir ?") }
        let filename = intent.filename
        return try await Task.detached { try catalog.resolve(filename) }.value
    }

    static func selectedFileProof(_ scene: DesktopScene, file: URL) -> ProcedureProof? {
        guard scene.bundleID == "com.apple.finder",
              scene.controls.contains(where: { $0.selected && sameFile($0.url, file) }) else { return nil }
        return .init(summary: "\(file.lastPathComponent) sélectionné dans Finder.",
            facts: ["app": scene.bundleID, "file": file.absoluteString])
    }

    static func documentProof(_ scene: DesktopScene, file: URL, expected: String) -> ProcedureProof? {
        guard scene.bundleID == "com.apple.TextEdit", sameFile(scene.documentURL, file) else { return nil }
        let text = scene.controls.filter { $0.role == "AXTextArea" }
        guard text.count == 1, text[0].value == expected else { return nil }
        let digest = SHA256.hash(data: Data(text[0].value.utf8)).map { String(format: "%02x", $0) }.joined()
        return .init(summary: "\(file.lastPathComponent) ouvert dans TextEdit ; \(expected.count) caractères relus à l'identique.",
            facts: ["app": scene.bundleID, "file": file.absoluteString, "characters": String(expected.count), "sha256": digest])
    }

    static func build(file: URL, runtime: DesktopRuntime, diagnostic: @escaping (String) -> Void = { _ in }) async throws -> VerifiedProcedure {
        let data = try await read(file)
        guard data.count <= 12000, let expected = String(data: data, encoding: .utf8), !expected.isEmpty else {
            throw MissionAgentError.unverified("Le pilote de démonstration accepte un document UTF-8 non vide de 12000 octets maximum.")
        }
        var finderChecks = 0
        var documentChecks = 0
        return try VerifiedProcedure(steps: [
            .init(id: "finder.reveal", title: "Retrouver \(file.lastPathComponent) dans Finder", check: {
                guard let scene = try observeIfInScope(runtime), scene.bundleID == "com.apple.finder" else { return nil }
                finderChecks += 1
                if finderChecks == 2 {
                    let target = scene.controls.filter { sameFile($0.url, file) }
                    diagnostic("Finder observé : \(scene.bundleID), \(scene.controls.count) contrôles ; cible \(file.lastPathComponent) : \(target.count) contrôle(s), sélectionnée=\(target.contains(where: \.selected)).")
                }
                return selectedFileProof(scene, file: file)
            }, perform: {
                try Task.checkCancellation()
                guard try await read(file) == data else { throw MissionAgentError.unverified("Le fichier a changé depuis la préparation.") }
                try Task.checkCancellation()
                // Finder peut n'avoir que le Bureau ouvert. Dans cet état,
                // activateFileViewerSelecting ne suffit pas toujours à ouvrir
                // une fenêtre : ouvrir d'abord le dossier avec Finder.
                guard let finder = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.finder") else { throw DesktopRuntimeError.outsideScope }
                let config = NSWorkspace.OpenConfiguration()
                config.activates = true
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                    NSWorkspace.shared.open([file.deletingLastPathComponent()], withApplicationAt: finder, configuration: config) { _, error in
                        if let error { continuation.resume(throwing: error) } else { continuation.resume() }
                    }
                }
                try Task.checkCancellation()
                NSWorkspace.shared.activateFileViewerSelecting([file])
                // L'ouverture du dossier ne garantit pas le premier plan :
                // céder l'activation et attendre la fenêtre réellement visible.
                try await runtime.openApplication("com.apple.finder")
            }),
            .init(id: "textedit.open-and-read", title: "Ouvrir et relire le document dans TextEdit", check: {
                guard let scene = try observeIfInScope(runtime), scene.bundleID == "com.apple.TextEdit" else { return nil }
                documentChecks += 1
                if documentChecks == 2 {
                    diagnostic("Document observé : \(scene.bundleID), chemin=\(scene.documentURL), textes=" + scene.controls.filter { $0.role == "AXTextArea" }.map { "\($0.value.count) caractères" }.joined(separator: ", "))
                }
                return documentProof(scene, file: file, expected: expected)
            }, perform: {
                try Task.checkCancellation()
                guard try await read(file) == data else { throw MissionAgentError.unverified("Le fichier a changé depuis la préparation.") }
                try Task.checkCancellation()
                guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.TextEdit") else { throw DesktopRuntimeError.outsideScope }
                let config = NSWorkspace.OpenConfiguration()
                config.activates = true
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                    NSWorkspace.shared.open([file], withApplicationAt: app, configuration: config) { _, error in
                        if let error { continuation.resume(throwing: error) } else { continuation.resume() }
                    }
                }
                try await runtime.openApplication("com.apple.TextEdit")
            })
        ], verificationAttempts: 50)
    }

    private static func read(_ file: URL) async throws -> Data {
        try await Task.detached { try Data(contentsOf: file, options: .mappedIfSafe) }.value
    }

    private static func observeIfInScope(_ runtime: DesktopRuntime) throws -> DesktopScene? {
        do { return try runtime.observe() }
        catch DesktopRuntimeError.outsideScope { return nil }
        catch DesktopRuntimeError.missingControl { return nil }
    }

    private static func sameFile(_ observed: String, _ expected: URL) -> Bool {
        guard let url = URL(string: observed), url.isFileURL else { return false }
        return url.standardizedFileURL == expected.standardizedFileURL
    }
}
