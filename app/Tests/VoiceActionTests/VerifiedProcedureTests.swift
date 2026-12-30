import Foundation
import Testing
@testable import VoiceAction

@Suite("Procédures avec preuves et reprise")
@MainActor
struct VerifiedProcedureTests {
    let proof = ProcedureProof(summary: "État observé", facts: ["source": "observation"])

    @Test("Un effet déjà observé est enregistré sans rejouer l'action")
    func existingEffectIsNotReplayed() async throws {
        var actions = 0
        let procedure = try VerifiedProcedure(steps: [.init(id: "one", title: "Ouvrir", check: { proof }, perform: { actions += 1 })])
        let receipts = try await procedure.run()
        #expect(actions == 0)
        #expect(receipts.first?.alreadySatisfied == true)
        #expect(procedure.state == .completed)
    }

    @Test("L'absence de preuve bloque la suite même si l'action ne lève aucune erreur")
    func missingProofStopsNextStep() async throws {
        var actions: [Int] = []
        let procedure = try VerifiedProcedure(steps: [
            .init(id: "one", title: "Premier", check: { nil }, perform: { actions.append(1) }),
            .init(id: "two", title: "Deuxième", check: { proof }, perform: { actions.append(2) })
        ], verificationAttempts: 2, interval: .milliseconds(1))
        do { _ = try await procedure.run(); Issue.record("Réussite sans preuve") } catch {}
        #expect(actions == [1])
        #expect(procedure.checkpoint == 0)
        #expect(procedure.receipts.isEmpty)
    }

    @Test("Une reprise relit l'effet d'une action interrompue et évite de le doubler")
    func resumeAfterEffect() async throws {
        var firstDone = false
        var secondDone = false
        var secondStarted = false
        var firstActions = 0
        var secondActions = 0
        let procedure = try VerifiedProcedure(steps: [
            .init(id: "one", title: "Premier", check: { firstDone ? proof : nil }, perform: { firstActions += 1; firstDone = true }),
            .init(id: "two", title: "Deuxième", check: { secondDone ? proof : nil }, perform: {
                secondActions += 1; secondDone = true; secondStarted = true
                try await Task.sleep(for: .seconds(20))
            })
        ])
        let running = Task { try await procedure.run() }
        while !secondStarted { await Task.yield() }
        running.cancel()
        do { _ = try await running.value; Issue.record("Annulation ignorée") } catch is CancellationError {} catch { Issue.record(error) }
        #expect(procedure.state == .paused)
        #expect(procedure.checkpoint == 1)
        let receipts = try await procedure.run()
        #expect(firstActions == 1)
        #expect(secondActions == 1)
        #expect(receipts.count == 2)
        #expect(receipts.last?.alreadySatisfied == true)
    }

    @Test("Relancer une mission terminée revérifie son résultat courant")
    func completedResultIsRechecked() async throws {
        var done = false
        var actions = 0
        let procedure = try VerifiedProcedure(steps: [.init(id: "one", title: "Résultat", check: { done ? proof : nil }, perform: { actions += 1; done = true })])
        _ = try await procedure.run()
        done = false
        let receipts = try await procedure.run()
        #expect(actions == 2)
        #expect(receipts.count == 1)
    }

    @Test("Une pause de validation garde l'étape acquise et laisse la suivante à la reprise")
    func pauseAtVerifiedBoundary() async throws {
        var done: Set<Int> = []
        var actions: [Int] = []
        let procedure = try VerifiedProcedure(steps: [
            .init(id: "finder", title: "Finder", check: { done.contains(1) ? proof : nil }, perform: { actions.append(1); done.insert(1) }),
            .init(id: "editor", title: "Éditeur", check: { done.contains(2) ? proof : nil }, perform: { actions.append(2); done.insert(2) })
        ])
        procedure.requestPause()
        _ = try await procedure.run()
        #expect(procedure.state == .paused)
        #expect(procedure.checkpoint == 1)
        #expect(actions == [1])
        _ = try await procedure.run()
        #expect(actions == [1, 2])
        #expect(procedure.state == .completed)
    }

    @Test("Le document doit correspondre au chemin et au texte, pas seulement au titre")
    func documentProofChecksIdentityAndContent() {
        let file = URL(fileURLWithPath: "/tmp/voiceaction-demo/test.txt")
        let text = DesktopControl(id: 1, role: "AXTextArea", label: "", value: "Contenu attendu", actions: [], editable: true, enabled: true)
        var scene = DesktopScene(revision: UUID(), bundleID: "com.apple.TextEdit", windowTitle: "test.txt", controls: [text], documentURL: file.absoluteString)
        #expect(FileNavigationMission.documentProof(scene, file: file, expected: "Contenu attendu") != nil)
        #expect(FileNavigationMission.documentProof(scene, file: file, expected: "Autre texte") == nil)
        scene.documentURL = "file:///tmp/autre/test.txt"
        #expect(FileNavigationMission.documentProof(scene, file: file, expected: "Contenu attendu") == nil)
    }

    @Test("Finder doit sélectionner le bon fichier ; le montrer seul ne suffit pas")
    func finderProofRequiresSelection() {
        let file = URL(fileURLWithPath: "/tmp/test.txt")
        var item = DesktopControl(id: 1, role: "AXTextField", label: "test.txt", value: "test.txt", actions: [], editable: true, enabled: true, url: file.absoluteString)
        var scene = DesktopScene(revision: UUID(), bundleID: "com.apple.finder", windowTitle: "tmp", controls: [item])
        #expect(FileNavigationMission.selectedFileProof(scene, file: file) == nil)
        item.selected = true
        scene = .init(revision: UUID(), bundleID: scene.bundleID, windowTitle: "tmp", controls: [item])
        #expect(FileNavigationMission.selectedFileProof(scene, file: file) != nil)
    }

    @Test("Le catalogue refuse un lien symbolique qui sort du dossier autorisé")
    func catalogRejectsEscapingSymlink() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("secret.txt"), withDestinationURL: URL(fileURLWithPath: "/tmp/outside.txt"))
        let catalog = FileMissionCatalog(directory: root)
        #expect(throws: MissionAgentError.self) { try catalog.resolve("secret.txt") }
        #expect(throws: MissionAgentError.self) { try catalog.resolve("../secret.txt") }
    }

    @Test("Les commandes vocales de contrôle n'interprètent pas un mot dans une phrase comme un arrêt")
    func voiceControlsAreExplicit() {
        #expect(VoiceControlCommand.parse("Arrête !") == .stop)
        #expect(VoiceControlCommand.parse("Je valide.") == .validate)
        #expect(VoiceControlCommand.parse("Reprends") == .resume)
        #expect(VoiceControlCommand.parse("écris le mot stop dans mon document") == .instruction)
        #expect(VoiceControlCommand.parse("continue le texte sur mon planning") == .instruction)
    }

    @Test("Un catalogue choisi ne reçoit aucun fichier de démonstration")
    func selectedCatalogIsReadOnly() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("Mon-test.txt")
        try "Document de test".write(to: file, atomically: true, encoding: .utf8)
        let selected = try await FileNavigationMission.chooseFile(goal: "ouvre le fichier Mon-test.txt", catalog: .init(directory: root))
        #expect(selected == file)
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path) == ["Mon-test.txt"])
        #expect(try String(contentsOf: file, encoding: .utf8) == "Document de test")
    }

    @Test("Le dossier choisi est restauré, puis le retour au mode démo efface son signet")
    func selectedFolderPersists() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let suite = "voiceaction.test.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let original = DocumentFolderScope(defaults: defaults)
        try await original.select(root)
        let restored = DocumentFolderScope(defaults: defaults)
        try await restored.restore()
        #expect(restored.directory?.standardizedFileURL == root.standardizedFileURL)
        #expect(restored.catalog.isDemonstration == false)
        restored.useDemo()
        let empty = DocumentFolderScope(defaults: defaults)
        try await empty.restore()
        #expect(empty.directory == nil)
        #expect(empty.catalog.isDemonstration == true)
    }
}
