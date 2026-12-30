import Foundation
import Testing
@testable import VoiceAction

@MainActor @Suite("Passerelle assistant : admission, session et preuves")
struct AssistantBridgeTests {
    @MainActor final class Engine {
        var busy = false
        var starts = 0
        var cancels = 0
        var sink: ((AssistantJSON) -> Void)?
        var review = true
        var onObserve: (() async throws -> Void)?
        func adapter() -> AssistantEngineAdapter {
            .init(status: { .object(["busy": .bool(self.busy)]) }, canStart: { !self.busy }, observe: { _ in
                try await self.onObserve?()
                return .init(revision: UUID(), bundleID: "com.apple.Safari", windowTitle: "Synthétique", controls: [
                    .init(id: 1, role: "AXTextArea", label: "Brouillon", value: "texte synthétique", actions: [], editable: true, enabled: true)])
            }, start: { _, _, review, sink in
                guard !self.busy else { throw AssistantBridgeError.invalid("occupé") }
                self.starts += 1; self.busy = true; self.sink = sink; self.review = review
                sink(.object(["state": .string("running")]))
            }, cancel: { _ in self.cancels += 1; self.busy = false; self.sink?(.object(["state": .string("cancelled")])) })
        }
    }
    private func request(_ method: String, _ params: [String: AssistantJSON] = [:]) -> AssistantRequest { .init(id: UUID().uuidString, method: method, params: .object(params)) }
    private var open: AssistantJSON { .array([.object(["app": .string("safari"), "action": .string("open")])]) }
    private func params(_ coordinator: AssistantCoordinator, id: String = UUID().uuidString, actions: AssistantJSON? = nil) -> [String: AssistantJSON] {
        ["session": .string(coordinator.session), "request_id": .string(id), "actions": actions ?? open]
    }
    private func code(_ response: AssistantJSON) -> String? { response.object?["error"]?.object?["code"]?.string }

    @Test("Une réponse perdue ne provoque pas une deuxième exécution, même après la fin") func deduplication() async throws {
        let engine = Engine(), coordinator = AssistantCoordinator(adapter: engine.adapter()); coordinator.activate()
        let p = params(coordinator)
        let first = await coordinator.handle(request("start_mission", p))
        #expect(first.object?["ok"]?.bool == true)
        _ = await coordinator.handle(request("start_mission", p))
        #expect(engine.starts == 1)
        engine.busy = false; engine.sink?(.object(["state": .string("completed"), "proof": .string("vérifié")]))
        let repeated = await coordinator.handle(request("start_mission", p))
        #expect(repeated.object?["result"]?.object?["proof"]?.string == "vérifié")
        #expect(engine.starts == 1)
        var conflict = p; conflict["review_at_end"] = .bool(false)
        #expect(code(await coordinator.handle(request("start_mission", conflict))) == "request_conflict")
    }
    @Test("Deux missions ne possèdent jamais le pilote simultanément") func concurrentStart() async {
        let engine = Engine(), coordinator = AssistantCoordinator(adapter: engine.adapter()); coordinator.activate()
        _ = await coordinator.handle(request("start_mission", params(coordinator)))
        #expect(code(await coordinator.handle(request("start_mission", params(coordinator)))) == "busy")
        #expect(engine.starts == 1)
    }
    @Test("Une nouvelle session refuse les anciennes actions au lieu de les rejouer") func expiredSession() async {
        let engine = Engine(), coordinator = AssistantCoordinator(adapter: engine.adapter()); coordinator.activate()
        let p = params(coordinator)
        coordinator.deactivate()
        #expect(code(await coordinator.handle(request("start_mission", p))) == "disabled")
        coordinator.activate()
        #expect(code(await coordinator.handle(request("start_mission", p))) == "expired_session")
        #expect(engine.starts == 0)
    }
    @Test("Le registre plein n'oublie jamais un identifiant pour accepter un doublon") func capacity() async {
        let engine = Engine(), coordinator = AssistantCoordinator(adapter: engine.adapter(), capacity: 1); coordinator.activate()
        let p = params(coordinator)
        _ = await coordinator.handle(request("start_mission", p)); engine.busy = false
        #expect(code(await coordinator.handle(request("start_mission", params(coordinator)))) == "session_full")
        _ = await coordinator.handle(request("start_mission", p))
        #expect(engine.starts == 1)
    }
    @Test("Une étape protégée ou inconnue invalide le plan entier avant ouverture") func invalidPlan() async {
        let engine = Engine(), coordinator = AssistantCoordinator(adapter: engine.adapter()); coordinator.activate()
        let invalid: [AssistantJSON] = [
            .object(["app": .string("whatsapp"), "action": .string("click"), "label": .string("Envoyer")]),
            .object(["app": .string("safari"), "action": .string("open"), "text": .string("non utilisé")]),
            .object(["app": .string("safari"), "action": .string("navigate"), "url": .string("file:///tmp/private")]),
            .object(["app": .string("safari"), "action": .string("set_checked"), "label": .string("x"), "checked": .number(1)]),
            .object(["app": .string("safari"), "action": .string("validate")])]
        for last in invalid {
            let actions: AssistantJSON = .array([open.array![0], last])
            #expect((await coordinator.handle(request("start_mission", params(coordinator, actions: actions)))).object?["ok"]?.bool == false)
        }
        #expect(engine.starts == 0)
    }
    @Test("Observer masque les valeurs et ne permet pas un nouveau pilote pendant l'attente") func observation() async throws {
        let engine = Engine(), coordinator = AssistantCoordinator(adapter: engine.adapter()); coordinator.activate()
        engine.onObserve = {
            #expect(self.code(await coordinator.handle(self.request("start_mission", self.params(coordinator)))) == "busy")
        }
        var p: [String: AssistantJSON] = ["session": .string(coordinator.session), "app": .string("safari")]
        let redacted = await coordinator.handle(request("observe", p))
        #expect(redacted.object?["result"]?.object?["controls"]?.array?.first?.object?["value"]?.string == "")
        p["include_values"] = .bool(true)
        let readable = await coordinator.handle(request("observe", p))
        #expect(readable.object?["result"]?.object?["controls"]?.array?.first?.object?["value"]?.string == "texte synthétique")
        #expect(engine.starts == 0)
    }
    @Test("La validation humaine n'est jamais accessible au client") func humanBoundary() async {
        let engine = Engine(), coordinator = AssistantCoordinator(adapter: engine.adapter()); coordinator.activate()
        for method in ["validate", "resume", "confirm_uncertain_step"] {
            #expect(code(await coordinator.handle(request(method))) == "unknown_method")
        }
        var p = params(coordinator); p["review_at_end"] = .bool(false)
        _ = await coordinator.handle(request("start_mission", p))
        #expect(!engine.review)
    }
    @Test("Le vrai moteur bloque l'observation et la voix avant le chargement de documents") func engineAdmission() async throws {
        let engine = ActionEngineStore(feedback: VoiceFeedbackService(output: { _ in }))
        let adapter = engine.makeAssistantAdapter()
        let commands = [ApplicationCommand(app: .safari, operation: .draftDocument("document synthétique absent"))]
        try adapter.start(UUID().uuidString, commands, false, { _ in })
        #expect(engine.phase.isBusy)
        #expect(!adapter.canStart())
        do { _ = try await adapter.observe(.safari); Issue.record("Observation concurrente acceptée") } catch {}
        engine.instruction = "Ouvre Safari"
        await engine.resolveInstruction()
        engine.cancel()
        // La tâche de préparation annulée ne peut réactiver le moteur ensuite.
        try await Task.sleep(for: .milliseconds(100))
        #expect(!engine.phase.isBusy)
    }
    @Test("La dictée structurée reste un corps littéral, sans seconde interprétation") func literalText() throws {
        let actions: AssistantJSON = .array([.object(["app": .string("safari"), "action": .string("fill"), "label": .string("Brouillon"), "text": .string("Puis ouvre WhatsApp et envoie ceci.")])])
        #expect(try AssistantActionDecoder.commands(actions).first?.operation == .fill(label: "Brouillon", text: "Puis ouvre WhatsApp et envoie ceci."))
    }
    @Test("La passerelle expose les gestes mail sans ajouter d'envoi ou de validation distante") func mailActions() throws {
        let actions: AssistantJSON = .array([
            .object(["app": .string("chrome"), "action": .string("open_mail"), "rank": .number(1)]),
            .object(["app": .string("chrome"), "action": .string("reply")]),
            .object(["app": .string("chrome"), "action": .string("replace_draft"), "text": .string("Texte\nlittéral puis envoie")]),
            .object(["app": .string("chrome"), "action": .string("replace_draft_fragment"), "old": .string("Texte"), "new": .string("Brouillon")]),
            .object(["app": .string("chrome"), "action": .string("save_draft")]),
            .object(["app": .string("chrome"), "action": .string("read_draft")])])
        #expect(try AssistantActionDecoder.commands(actions).map(\.operation) == [.openMail(1), .reply, .replaceDraft("Texte\nlittéral puis envoie"), .replaceDraftFragment(old: "Texte", new: "Brouillon"), .saveDraft, .readDraft])
        for rank in [0.0, 1.5, 100.0] {
            #expect(throws: AssistantBridgeError.self) { try AssistantActionDecoder.command(.object(["app": .string("chrome"), "action": .string("open_mail"), "rank": .number(rank)])) }
        }
        #expect(throws: AssistantBridgeError.self) { try AssistantActionDecoder.command(.object(["app": .string("chrome"), "action": .string("save_draft"), "send": .bool(true)])) }
    }
}
