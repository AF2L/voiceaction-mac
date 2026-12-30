import Foundation
import Testing
@testable import VoiceAction

@Suite("Navigation réactive entre interfaces")
@MainActor
struct DesktopMissionTests {
    private func scene(_ app: String, _ id: Int, _ label: String) -> DesktopScene {
        .init(revision: UUID(), bundleID: app, windowTitle: "Test", controls: [
            .init(id: id, role: "AXButton", label: label, value: "", actions: ["AXPress"], editable: false, enabled: true)
        ])
    }

    @Test("Une référence ne survit ni à une nouvelle observation ni à son utilisation")
    func referencesExpire() throws {
        let lease = DesktopObservationLease()
        let old = lease.issue()
        let fresh = lease.issue()
        #expect(throws: DesktopRuntimeError.self) { try lease.consume(old) }
        try lease.consume(fresh)
        #expect(throws: DesktopRuntimeError.self) { try lease.consume(fresh) }
        let cancelled = lease.issue()
        lease.invalidate()
        #expect(throws: DesktopRuntimeError.self) { try lease.consume(cancelled) }
    }

    @Test("Après navigation, le prochain clic utilise le nouveau contrôle")
    func reactiveNavigation() async throws {
        var current = scene("test.browser", 1, "Ouvrir la fiche")
        var pressed: [Int] = []
        var trace: [DesktopMissionEvent] = []
        let agent = DesktopMissionAgent(decide: { _, observed, _ in
            let item = try #require(observed?.controls.first)
            return .init(explanation: item.label, action: item.id == 7 ? .finish : .press,
                         bundleID: "", controlID: item.id, text: "")
        }, judge: { _, observed in .init(complete: observed.controls.first?.id == 7, evidence: "Résultat visible") })
        let result = try await agent.run(goal: "Ouvrir la fiche puis son aperçu", io: .init(observe: { current }, execute: { action, snapshot in
            #expect(snapshot?.revision == current.revision)
            pressed.append(action.controlID)
            current = action.controlID == 1 ? scene("test.browser", 42, "Afficher aperçu") : scene("test.viewer", 7, "Aperçu prêt")
        }, record: { trace.append($0) }))
        guard case .completed = result else { Issue.record("Mission non terminée"); return }
        #expect(pressed == [1, 42])
        #expect(trace.last?.observation?.bundleID == "test.viewer")
    }

    @Test("Un changement imprévu de fenêtre force une nouvelle décision")
    func targetChangeIsReplanned() async throws {
        var current = scene("test.app", 1, "Ancien bouton")
        var decisions = 0
        let agent = DesktopMissionAgent(decide: { _, observed, history in
            decisions += 1
            if decisions == 2 {
                #expect(observed?.controls.first?.id == 9)
                #expect(history.contains { $0.contains("Relire et adapter") })
            }
            return .init(explanation: "Adapter", action: decisions == 1 ? .press : .askUser,
                         bundleID: "", controlID: 1, text: "")
        }, judge: { _, _ in .init(complete: false, evidence: "") })
        let result = try await agent.run(goal: "Test", io: .init(observe: { current }, execute: { _, _ in
            current = scene("test.app", 9, "Nouvelle fenêtre")
            throw DesktopRuntimeError.changedTarget
        }, record: { _ in }))
        guard case .needsInput = result else { Issue.record("Question attendue"); return }
        #expect(decisions == 2)
    }

    @Test("L'absence de permission ne déclenche aucune décision ni action")
    func permissionFailureIsExplicit() async {
        var calls = 0
        let agent = DesktopMissionAgent(decide: { _, _, _ in
            calls += 1
            return .init(explanation: "", action: .press, bundleID: "", controlID: 1, text: "")
        }, judge: { _, _ in .init(complete: true, evidence: "") })
        do {
            _ = try await agent.run(goal: "Test", io: .init(observe: { throw DesktopRuntimeError.permission }, execute: { _, _ in calls += 1 }, record: { _ in }))
            Issue.record("Permission ignorée")
        } catch { #expect(calls == 0) }
    }

    @Test("Une boucle sans changement est arrêtée")
    func unchangedLoopStops() async {
        let current = scene("test.app", 1, "Bouton sans effet")
        var actions = 0
        let agent = DesktopMissionAgent(decide: { _, _, _ in
            .init(explanation: "Presser", action: .press, bundleID: "", controlID: 1, text: "")
        }, judge: { _, _ in .init(complete: false, evidence: "") })
        do {
            _ = try await agent.run(goal: "Test", io: .init(observe: { current }, execute: { _, _ in actions += 1 }, record: { _ in }))
            Issue.record("Boucle infinie non arrêtée")
        } catch { #expect(actions == 2) }
    }

    @Test("Réouvrir l'app déjà active est refusé et expliqué au planificateur")
    func activeApplicationIsNotReopened() async throws {
        let current = scene("test.app", 1, "Continuer")
        var decisions = 0
        var executions = 0
        let agent = DesktopMissionAgent(decide: { _, _, history in
            decisions += 1
            if decisions == 2 {
                #expect(history.contains { $0.contains("déjà ouverte") })
                return .init(explanation: "Autre action nécessaire", action: .askUser, bundleID: "", controlID: 0, text: "")
            }
            return .init(explanation: "Ouvrir", action: .openApplication, bundleID: "test.app", controlID: 0, text: "")
        }, judge: { _, _ in .init(complete: false, evidence: "") })
        _ = try await agent.run(goal: "Continuer", io: .init(observe: { current }, execute: { _, _ in executions += 1 }, record: { _ in }))
        #expect(decisions == 2)
        #expect(executions == 0)
    }

    @Test("La preuve de calcul exclut les valeurs de l'historique")
    func calculatorEvidenceMustBeInDisplay() throws {
        let history = DesktopControl(id: 1, role: "AXStaticText", label: "", value: "703", actions: [], editable: false, enabled: true)
        var current = scene("com.apple.calculator", 1, "")
        current = .init(revision: current.revision, bundleID: current.bundleID, windowTitle: "Calculatrice", controls: [history])
        #expect(throws: MissionAgentError.self) { try CalculatorMission.display(current) }
        var display = history
        display.ancestors = ["StandardInputView"]
        let valid = DesktopScene(revision: UUID(), bundleID: current.bundleID, windowTitle: "Calculatrice", controls: [history, display])
        #expect(try CalculatorMission.display(valid) == "703")
        let ambiguous = DesktopScene(revision: UUID(), bundleID: current.bundleID, windowTitle: "Calculatrice", controls: [display, display])
        #expect(throws: MissionAgentError.self) { try CalculatorMission.display(ambiguous) }
    }

    @Test("Une virgule décimale ne devient jamais un entier dans la preuve")
    func decimalCannotMasqueradeAsInteger() {
        #expect(CalculatorMission.normalized("‎1,445‎") != "1445")
        #expect(CalculatorMission.normalized("‎−703‎") == "-703")
    }

    @Test("Des opérandes hors capacité sont refusés avant le calcul")
    func calculatorBounds() {
        #expect(throws: MissionAgentError.self) { try CalculatorIntent(supported: true, left: Int.max, operation: .multiply, right: Int.max).validated() }
        #expect(throws: MissionAgentError.self) { try CalculatorIntent(supported: false, left: 37, operation: .multiply, right: 19).validated() }
    }
}
