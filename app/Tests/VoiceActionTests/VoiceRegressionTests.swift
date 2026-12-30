import Foundation
import Testing
@testable import VoiceAction

@Suite("Régressions des consignes vocales")
struct VoiceRegressionTests {
    @Test("Une transcription vide de fin de flux ne perd pas les mots reconnus")
    func emptyFinalDoesNotEraseInstruction() {
        var utterance = VoiceUtterance()
        let start = Date()
        utterance.receive("Ouvre mon projet", at: start)
        utterance.receive("  \n", at: start.addingTimeInterval(1))
        utterance.receive(nil, at: start.addingTimeInterval(2))
        #expect(utterance.text == "Ouvre mon projet")
        #expect(utterance.lastChangeAt == start)
    }

    @Test("Un résultat non vide révisé remplace le précédent")
    func realRevisionIsKept() {
        var utterance = VoiceUtterance()
        utterance.receive("Ouvre mon", at: Date())
        utterance.receive("Ouvre mon projet", at: Date())
        #expect(utterance.text == "Ouvre mon projet")
        #expect(VoiceUtterance().text.isEmpty)
    }

    @Test("La parole continue empêche une coupure causée par le retard du texte")
    func speechActivityKeepsListening() {
        var utterance = VoiceUtterance()
        let start = Date()
        utterance.receive("Ouvre", at: start)
        utterance.receiveAudio(rms: 0.05, at: start.addingTimeInterval(2))
        #expect(!utterance.shouldFinish(at: start.addingTimeInterval(2.5)))
        utterance.receiveAudio(rms: 0.001, at: start.addingTimeInterval(3))
        #expect(utterance.shouldFinish(at: start.addingTimeInterval(4)))
    }

    @Test("La répétition d'un résultat identique ne repousse pas la fin de phrase")
    func duplicatePartialDoesNotExtendSilence() {
        var utterance = VoiceUtterance()
        let start = Date()
        utterance.receive("Je valide", at: start)
        utterance.receive("Je valide", at: start.addingTimeInterval(1.5))
        #expect(utterance.shouldFinish(at: start.addingTimeInterval(2)))
    }

    @Test("Le nom parlé sans tiret ni extension retrouve le fichier autorisé")
    func spokenFilename() {
        let names = ["Mon-projet.txt", "Idees-accessibilite.txt"]
        #expect(FileVoiceTarget.matches("Ouvre le projet", filenames: names) == ["Mon-projet.txt"])
        #expect(FileVoiceTarget.matches("Ouvre le fichier mon projet point TXT", filenames: names) == ["Mon-projet.txt"])
        #expect(FileVoiceTarget.matches("Retrouve les idées pour l'accessibilité", filenames: names) == ["Idees-accessibilite.txt"])
        #expect(FileVoiceTarget.matches("Ouvre TextEdit", filenames: names).isEmpty)
    }

    @Test("Les cibles ambiguës et inexistantes ne sont pas choisies arbitrairement")
    func ambiguousOrMissingFilename() {
        let names = ["Mon-projet.txt", "Projet.txt"]
        #expect(FileVoiceTarget.matches("Ouvre le projet", filenames: names).count == 2)
        #expect(FileVoiceTarget.matches("Ouvre le fichier Projet-absent.txt", filenames: names).isEmpty)
        #expect(!FileVoiceTarget.isOpening("écris ouvre dans le document"))
        #expect(FileVoiceTarget.isOpening("Peux-tu ouvrir mon projet ?"))
    }

    @Test("Un fichier explicitement absent est refusé sans décision du modèle")
    @MainActor
    func missingExplicitFileIsRejected() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try "Texte test".write(to: root.appendingPathComponent("Projet.txt"), atomically: true, encoding: .utf8)
        do {
            _ = try await FileNavigationMission.chooseFile(goal: "ouvre Projet-absent.txt", catalog: .init(directory: root))
            Issue.record("Un fichier absent a été remplacé par un autre")
        } catch let selection as FileSelectionRequired {
            #expect(selection.reason.contains("pas dans le dossier"))
        }
    }

    @Test("Le choix réel du fichier accepte le nom transcrit sans extension")
    @MainActor
    func spokenNameUsesActualCatalog() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("Mon-projet.txt")
        try "Texte test".write(to: file, atomically: true, encoding: .utf8)
        let selected = try await FileNavigationMission.chooseFile(goal: "Ouvre le projet", catalog: .init(directory: root))
        #expect(selected == file)
        try "Autre texte".write(to: root.appendingPathComponent("Projet.txt"), atomically: true, encoding: .utf8)
        do {
            _ = try await FileNavigationMission.chooseFile(goal: "Ouvre le projet", catalog: .init(directory: root))
            Issue.record("Cible ambiguë acceptée")
        } catch let selection as FileSelectionRequired {
            #expect(selection.reason.contains("Plusieurs fichiers"))
        }
    }
}
