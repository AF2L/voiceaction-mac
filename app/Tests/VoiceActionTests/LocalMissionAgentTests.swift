import Foundation
import Testing
@testable import VoiceAction

@Suite("Boucle autonome : observation, correction, preuve")
@MainActor
struct LocalMissionAgentTests {
    @Test("Le moteur corrige un résultat rejeté puis vérifie de nouveau")
    func repairsRejectedResult() async throws {
        var observed = MissionObservation(files: [:], lastActionResult: "")
        var decisions = 0
        var judgments = 0
        let agent = LocalMissionAgent(decide: { _, state, history in
            decisions += 1
            if decisions == 2 {
                #expect(state.files["test.txt"] == "incomplet")
                #expect(history.contains { $0.contains("titre manquant") })
            }
            return MissionDecision(action: .writeDocument, filename: "test.txt", content: decisions == 1 ? "incomplet" : "Titre\nContenu", explanation: "Rédiger")
        }, judge: { _, state in
            judgments += 1
            let ok = state.files["test.txt"] == "Titre\nContenu"
            return MissionJudgment(complete: ok, evidence: ok ? "Titre présent" : "titre manquant")
        })
        let result = try await agent.run(goal: "Rédiger avec un titre", io: .init(observe: { observed }, execute: {
            observed.files[$0.filename] = $0.content
            observed.displayedFilename = $0.filename
            observed.displayedContent = $0.content
        }, record: { _ in }))
        guard case .completed = result else { Issue.record("mission non terminée"); return }
        #expect(decisions == 2)
        #expect(judgments == 2)
    }

    @Test("Le modèle ne peut déclarer terminé sans document relu dans l'app")
    func fakeFinishRejected() async {
        var judgments = 0
        let agent = LocalMissionAgent(decide: { _, _, _ in
            MissionDecision(action: .finish, filename: "", content: "", explanation: "Fini")
        }, judge: { _, _ in judgments += 1; return MissionJudgment(complete: true, evidence: "inventé") })
        do {
            _ = try await agent.run(goal: "Document", io: .init(observe: { MissionObservation(files: ["a.txt":"texte"], lastActionResult: "") }, execute: { _ in Issue.record("aucune action attendue") }, record: { _ in }))
            Issue.record("Une fausse fin a été acceptée")
        } catch { #expect(judgments == 0) }
    }

    @Test("Annuler pendant la décision empêche l'exécution tardive")
    func lateDecisionRejected() async throws {
        var continuation: CheckedContinuation<Void, Never>?
        var actions = 0
        let agent = LocalMissionAgent(decide: { _, _, _ in
            await withCheckedContinuation { continuation = $0 }
            return MissionDecision(action: .writeDocument, filename: "a.txt", content: "texte", explanation: "Écrire")
        }, judge: { _, _ in MissionJudgment(complete: true, evidence: "") })
        let task = Task {
            try await agent.run(goal: "Test", io: .init(observe: { MissionObservation(files: [:], lastActionResult: "") }, execute: { _ in actions += 1 }, record: { _ in }))
        }
        for _ in 0..<100 {
            if continuation != nil { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        task.cancel()
        continuation?.resume()
        do { _ = try await task.value; Issue.record("Annulation ignorée") }
        catch is CancellationError {} catch { Issue.record("Mauvaise erreur") }
        #expect(actions == 0)
    }

    @Test("Une erreur d'outil revient au planificateur pour adaptation")
    func toolFailureFeedsBack() async throws {
        var calls = 0
        let agent = LocalMissionAgent(decide: { _, _, history in
            calls += 1
            if calls == 2 {
                #expect(history.contains { $0.contains("Échec réel") })
                return MissionDecision(action: .askUser, filename: "", content: "", explanation: "Où écrire ?")
            }
            return MissionDecision(action: .writeDocument, filename: "a.txt", content: "texte", explanation: "Écrire")
        }, judge: { _, _ in MissionJudgment(complete: false, evidence: "") })
        let result = try await agent.run(goal: "Test", io: .init(observe: { MissionObservation(files: [:], lastActionResult: "") }, execute: { _ in throw MissionAgentError.invalidFile }, record: { _ in }))
        guard case .needsInput = result else { Issue.record("Question attendue"); return }
        #expect(calls == 2)
    }

    @Test("Un chemin hors du dossier de mission est refusé")
    func traversalDenied() async {
        let runtime = DocumentMissionRuntime(directory: URL(fileURLWithPath: "/tmp/voice-action-agent-test-\(UUID())"))
        do {
            try await runtime.execute(MissionDecision(action: .writeDocument, filename: "../personnel.txt", content: "non", explanation: ""))
            Issue.record("Chemin dangereux accepté")
        } catch {}
    }
}
