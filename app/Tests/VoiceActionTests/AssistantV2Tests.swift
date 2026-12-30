import Foundation
import Testing
@testable import VoiceAction

/// MCP v2 (16/10) : scène compacte numérotée, geste unitaire « act » avec cible épinglée
/// et effet attendu vérifié, attente « wait_for ». Moteur simulé ; protocole réel.
@MainActor @Suite("Passerelle assistant v2 : scène compacte, act, effet attendu")
struct AssistantV2Tests {
    @MainActor final class Engine {
        var controls: [DesktopControl]
        var url = "https://mail.google.com/mail/u/0/#inbox"
        var started: [ApplicationCommand] = []
        var pinned: [(String, ApplicationControlReference)] = []
        var confirmations: [String] = []
        var endState = "completed"
        var afterAct: (() -> Void)?
        init(_ labels: [(String, String)]) {
            controls = labels.enumerated().map { i, item in
                var c = DesktopControl(id: i + 2, role: item.0, label: item.1, value: "", actions: ["AXPress"], editable: false, enabled: true)
                c.frame = CGRect(x: 20, y: 100 + i * 40, width: 160, height: 30); c.parentPath = [1]
                return c
            }
        }
        var scene: DesktopScene {
            var page = DesktopControl(id: 1, role: "AXWebArea", label: "Gmail", value: "", actions: [], editable: false, enabled: true, url: url)
            page.frame = CGRect(x: 0, y: 80, width: 1200, height: 800)
            return .init(revision: UUID(), bundleID: "com.google.Chrome", windowTitle: "Inbox - Gmail", controls: [page] + controls,
                         windowURL: url, windowFrame: CGRect(x: 0, y: 0, width: 1200, height: 900))
        }
        func adapter() -> AssistantEngineAdapter {
            .init(status: { .object([:]) }, canStart: { true }, observe: { _ in self.scene },
                  start: { _, commands, _, sink in
                      self.started += commands
                      self.afterAct?()
                      sink(.object(["state": .string(self.endState), "busy": .bool(false)]))
                  }, cancel: { _ in },
                  pin: { _, label, reference in self.pinned.append((label, reference)) },
                  confirmObserved: { evidence in self.confirmations.append(evidence); return true })
        }
    }
    private func request(_ method: String, _ params: [String: AssistantJSON]) -> AssistantRequest { .init(id: UUID().uuidString, method: method, params: .object(params)) }
    private func result(_ r: AssistantJSON) -> [String: AssistantJSON]? { r.object?["result"]?.object }
    private func code(_ r: AssistantJSON) -> String? { r.object?["error"]?.object?["code"]?.string }
    private func ready(_ engine: Engine) -> AssistantCoordinator {
        let c = AssistantCoordinator(adapter: engine.adapter()); c.activate(); return c
    }

    @Test("Session longue : les vieilles actions terminées sont oubliées, leur identifiant n'est jamais rejoué")
    func longSession() async throws {
        let engine = Engine([("AXLink", "Drafts")])
        let c = AssistantCoordinator(adapter: engine.adapter(), capacity: 20); c.activate()
        var first: String?
        for i in 0..<60 {
            let id = UUID().uuidString; if i == 0 { first = id }
            let r = await c.handle(request("instruct", ["session": .string(c.session), "request_id": .string(id), "text": .string("Clique sur Drafts"), "app": .string("chrome")]))
            #expect(result(r)?["state"]?.string == "completed", "action \(i)")
        }
        let replay = await c.handle(request("instruct", ["session": .string(c.session), "request_id": .string(first!), "text": .string("Clique sur Drafts"), "app": .string("chrome")]))
        #expect(code(replay) == "expired_request")
    }

    @Test("Lia, 28/11 : un refus porte un code de raison lisible par une machine")
    func refusalReasons() async {
        let engine = Engine([("AXLink", "Drafts")]), c = ready(engine)
        func say(_ text: String, app: String) async -> AssistantJSON {
            await c.handle(request("instruct", ["session": .string(c.session), "request_id": .string(UUID().uuidString), "text": .string(text), "app": .string(app)]))
        }
        #expect(result(await say("Dans Firefox, bla bla truc", app: "firefox"))?["reason"]?.string == "unsupported_grammar")
        #expect(result(await say("Envoie le message", app: "whatsapp"))?["reason"]?.string == "protected_action")
        #expect(result(await say("Ne clique pas sur Drafts", app: "chrome"))?["reason"]?.string == "negated")
        #expect(code(await say("Clique sur Envoyer", app: "chrome")) == "protected_action")
    }

    @Test("Lia, 28/11 : un délai dépassé dit quelle attente a expiré et quelle app était devant")
    @MainActor func timeoutReason() {
        let error = DesktopRuntimeError.expired("app cible au premier plan après activation", file: "VoiceAction/DesktopRuntime.swift", line: 172)
        let message = error.localizedDescription
        #expect(message.contains("attente : app cible au premier plan après activation"))
        #expect(message.contains("app au premier plan : "))
        #expect(message.contains("DesktopRuntime.swift:172"))
        #expect(AssistantCoordinator.reasonCode(message) == "timed_out")
        #expect(ApplicationMission.failureReason(error) == "DesktopRuntime.swift:172")
    }

    @Test("Lia, 28/11 : juste après le lancement, status dit « pas prêt » et instruct attend")
    func warmUp() async throws {
        let engine = Engine([("AXLink", "Drafts")])
        let c = AssistantCoordinator(adapter: engine.adapter(), warmUp: 1.0); c.activate()
        let early = await c.handle(request("status", [:]))
        #expect(result(early)?["ready"]?.bool == false)
        let start = Date()
        let r = await c.handle(request("instruct", ["session": .string(c.session), "request_id": .string(UUID().uuidString), "text": .string("Clique sur Drafts"), "app": .string("chrome")]))
        #expect(result(r)?["state"]?.string == "completed")
        #expect(Date().timeIntervalSince(start) >= 0.9)
        #expect(result(await c.handle(request("status", [:])))?["ready"]?.bool == true)
    }

    @Test("Solo ou avec Claude : mode du menu, ou choix à la voix pour une seule consigne")
    func pilotRouting() {
        #expect(PilotRouting.route("Ouvre Gmail", mode: .solo) == .solo("Ouvre Gmail"))
        #expect(PilotRouting.route("Ouvre Gmail", mode: .assistant) == .assistant("Ouvre Gmail"))
        #expect(PilotRouting.route("Avec Claude, remplis ce formulaire", mode: .solo) == .assistant("remplis ce formulaire"))
        #expect(PilotRouting.route("Avec Yukkai remplis le formulaire", mode: .solo) == .assistant("remplis le formulaire"))
        #expect(PilotRouting.route("With Claude, fill this form", mode: .solo) == .assistant("fill this form"))
        #expect(PilotRouting.route("Seul, ouvre Gmail", mode: .assistant) == .solo("ouvre Gmail"))
        #expect(PilotRouting.route("Tout seul : clique sur Brouillons", mode: .assistant) == .solo("clique sur Brouillons"))
        // « avec Claude » seul : confier la dernière consigne non traitée
        #expect(PilotRouting.route("Avec Claude", mode: .solo) == .assistant(""))
        #expect(PilotRouting.route("Prends le relais", mode: .solo) == .assistant(""))
        // jamais au milieu d'un nom ou d'un mot
        #expect(PilotRouting.route("Ouvre Yukkai", mode: .solo) == .solo("Ouvre Yukkai"))
        #expect(PilotRouting.route("Seulement Gmail", mode: .solo) == .solo("Seulement Gmail"))
    }

    @Test("Relais : la consigne confiée arrive à l'IA qui écoute, sa réponse est dite à voix haute")
    func relayToAssistant() async throws {
        let engine = Engine([("AXLink", "Drafts")])
        var spoken: [String] = []
        var adapter = engine.adapter(); adapter.speak = { spoken.append($0) }
        let c = AssistantCoordinator(adapter: adapter); c.activate()
        #expect(!c.isListening)
        // personne n'écoute : next_request rend null au bout du délai
        let empty = await c.handle(request("next_request", ["session": .string(c.session), "timeout_ms": .number(1000)]))
        #expect(result(empty)?["request"] == .null)
        #expect(c.isListening)   // a demandé il y a moins de 2 minutes
        c.relay("Remplis ce formulaire avec mes coordonnées", app: .chrome)
        let got = await c.handle(request("next_request", ["session": .string(c.session), "timeout_ms": .number(2000)]))
        let req = try #require(result(got)?["request"]?.object)
        #expect(req["text"]?.string == "Remplis ce formulaire avec mes coordonnées")
        #expect(req["app"]?.string == "chrome")
        let id = try #require(req["request_id"]?.string)
        let done = await c.handle(request("finish_request", ["session": .string(c.session), "request_id": .string(id), "summary": .string("Formulaire rempli, rien d'envoyé.")]))
        #expect(result(done)?["spoken"]?.bool == true)
        #expect(spoken == ["Formulaire rempli, rien d'envoyé."])
        // une seule réponse par consigne, jamais pour un identifiant inventé
        let again = await c.handle(request("finish_request", ["session": .string(c.session), "request_id": .string(id), "summary": .string("encore")]))
        #expect(code(again) == "unknown_request")
    }

    @Test("instruct : la consigne en texte, FR ou EN, passe par la même analyse et les mêmes refus que la voix")
    func instructText() async throws {
        let engine = Engine([("AXLink", "Drafts")]), c = ready(engine)
        func say(_ text: String, app: String? = "chrome") async -> AssistantJSON {
            var p: [String: AssistantJSON] = ["session": .string(c.session), "request_id": .string(UUID().uuidString), "text": .string(text)]
            if let app { p["app"] = .string(app) }
            return await c.handle(request("instruct", p))
        }
        let english = await say("Click on Drafts")
        #expect(result(english)?["state"]?.string == "completed")
        #expect(engine.started == [ApplicationCommand(app: .chrome, operation: .click("Drafts"))])
        #expect(result(english)?["translated"]?.string == "clique sur Drafts")
        _ = await say("Dans WhatsApp, recherche Basile", app: nil)
        #expect(engine.started.last == ApplicationCommand(app: .whatsapp, operation: .search("Basile")))
        // refus : envoi, validation, enseignement, question — sans aucun geste
        let count = engine.started.count
        #expect(result(await say("Envoie le message", app: "whatsapp"))?["state"]?.string == "refused")
        #expect(code(await say("Je valide")) == "human_only")
        #expect(code(await say("Reprends")) == "human_only")
        #expect(code(await say("Retiens ce bouton sous le nom favori")) == "human_only")
        // Alex, 01/12 : « tu peux … ? » est une demande polie (acceptée) ; « est-ce que tu peux … ? » reste une question
        #expect(code(await say("Est-ce que tu peux ouvrir Chrome ?")) == "not_an_instruction")
        #expect(code(await say("Quel mail est ouvert ?")) == "not_an_instruction")
        #expect(code(await say("bla bla bla", app: nil)) == "not_understood")
        #expect(result(await say("Stop"))?["state"]?.string == "cancelled")
        #expect(engine.started.count == count)
    }
    @Test("La scène compacte tient en quelques lignes numérotées, valeurs masquées")
    func compactScene() async {
        let engine = Engine([("AXLink", "Inbox"), ("AXLink", "Drafts"), ("AXTextField", "Search mail")])
        engine.controls[2] = DesktopControl(id: 4, role: "AXTextField", label: "Search mail", value: "secret", actions: [], editable: true, enabled: true, frame: engine.controls[2].frame, parentPath: [1])
        let coordinator = ready(engine)
        let r = result(await coordinator.handle(request("scene", ["session": .string(coordinator.session), "app": .string("chrome")])))
        let text = r?["text"]?.string ?? ""
        #expect(text.contains("#1 lien « Inbox »") && text.contains("#2 lien « Drafts »"))
        #expect(text.contains("page : mail.google.com/mail/u/0/#inbox"))
        #expect(text.contains("[rempli]") && !text.contains("secret"))
        #expect(r?["count"] == .number(3))
    }

    @Test("act #N épingle exactement la cible de la scène et renvoie ce qui a changé")
    func actPinsTarget() async throws {
        let engine = Engine([("AXLink", "Inbox"), ("AXLink", "Drafts")])
        let coordinator = ready(engine)
        _ = await coordinator.handle(request("scene", ["session": .string(coordinator.session), "app": .string("chrome")]))
        engine.afterAct = { engine.url = "https://mail.google.com/mail/u/0/#drafts"; engine.controls.append(DesktopControl(id: 9, role: "AXButton", label: "Discard drafts", value: "", actions: ["AXPress"], editable: false, enabled: true, frame: CGRect(x: 300, y: 120, width: 120, height: 30), parentPath: [1])) }
        let r = result(await coordinator.handle(request("act", ["session": .string(coordinator.session), "request_id": .string(UUID().uuidString),
            "action": .object(["app": .string("chrome"), "action": .string("click")]), "target": .string("#2")])))
        #expect(engine.pinned.map(\.0) == ["Drafts"])
        guard case .click(let label) = try #require(engine.started.first).operation else { Issue.record("clic attendu"); return }
        #expect(label == "Drafts")
        #expect(r?["state"]?.string == "completed")
        // l'adresse a changé (#inbox → #drafts) : la nouvelle scène complète, pas la liste des disparus
        #expect(r?["changes"]?.string?.hasPrefix("(nouvelle page)") == true && r?["changes"]?.string?.contains("Discard drafts") == true)
    }

    @Test("act #N choisit l'option d'une liste ou coche une case par son numéro (banc du 13/12 : « Trier par » d'Amazon)")
    func actChooseAndCheckByNumber() async throws {
        let engine = Engine([("AXPopUpButton", "Trier par:"), ("AXCheckBox", "4K"), ("AXLink", "Panier")])
        engine.controls[0] = DesktopControl(id: 2, role: "AXPopUpButton", label: "Trier par:", value: "Mis en avant", actions: ["AXPress"],
                                            editable: false, enabled: true, frame: engine.controls[0].frame, parentPath: [1])
        let coordinator = ready(engine)
        let scene = result(await coordinator.handle(request("scene", ["session": .string(coordinator.session), "app": .string("chrome")])))
        #expect(scene?["text"]?.string?.contains("#1 liste « Trier par: » = « Mis en avant »") == true)
        let premiere = scene?["entries"]?.array?.first?.object?["states"]?.array?.compactMap(\.string) ?? []
        #expect(premiere.contains("choisi : Mis en avant"))
        func act(_ action: [String: AssistantJSON], _ target: String) async -> AssistantJSON {
            await coordinator.handle(request("act", ["session": .string(coordinator.session), "request_id": .string(UUID().uuidString),
                "action": .object(["app": .string("chrome")].merging(action) { a, _ in a }), "target": .string(target)]))
        }
        let chosen = result(await act(["action": .string("choose"), "option": .string("Prix : Ordre croissant")], "#1"))
        #expect(chosen?["state"]?.string == "completed")
        #expect(engine.started.last == ApplicationCommand(app: .chrome, operation: .choose(option: "Prix : Ordre croissant", field: "Trier par:")))
        #expect(engine.pinned.last?.0 == "Trier par:")
        _ = await act(["action": .string("set_checked"), "checked": .bool(true)], "#2")
        #expect(engine.started.last == ApplicationCommand(app: .chrome, operation: .setChecked(label: "4K", checked: true)))
        // refus avant tout geste : choisir dans un lien, cocher une liste, ou donner le numéro ET le nom
        let count = engine.started.count
        #expect(code(await act(["action": .string("choose"), "option": .string("x")], "#3")) == "invalid_request")
        #expect(code(await act(["action": .string("set_checked"), "checked": .bool(true)], "#1")) == "invalid_request")
        #expect(code(await act(["action": .string("choose"), "option": .string("x"), "field": .string("Trier par:")], "#1")) == "invalid_request")
        #expect(engine.started.count == count)
    }

    @Test("Un effet attendu faux avant et vrai après lève l'incertitude ; jamais s'il était déjà vrai")
    func expectedEffectProof() async {
        let engine = Engine([("AXLink", "Drafts")]); engine.endState = "requiresReview"
        let coordinator = ready(engine)
        engine.afterAct = { engine.url = "https://mail.google.com/mail/u/0/#drafts" }
        let act: [String: AssistantJSON] = ["session": .string(coordinator.session), "request_id": .string(UUID().uuidString),
            "action": .object(["app": .string("chrome"), "action": .string("click"), "label": .string("Drafts")]),
            "expect": .object(["url_contains": .string("#drafts")]), "timeout_ms": .number(600)]
        let r = result(await coordinator.handle(request("act", act)))
        #expect(r?["expect"]?.object?["met"] == .bool(true))
        #expect(r?["expect"]?.object?["resolved_uncertainty"] == .bool(true))
        #expect(engine.confirmations.count == 1)

        // déjà vrai avant le geste : ne prouve rien
        var again = act; again["request_id"] = .string(UUID().uuidString)
        let r2 = result(await coordinator.handle(request("act", again)))
        #expect(r2?["expect"]?.object?["already_true_before"] == .bool(true))
        #expect(r2?["expect"]?.object?["resolved_uncertainty"] == nil)
        #expect(engine.confirmations.count == 1)
    }

    @Test("Cible inconnue ou action protégée : refus avant tout geste")
    func refusals() async {
        let engine = Engine([("AXButton", "Envoyer")])
        let coordinator = ready(engine)
        let base: [String: AssistantJSON] = ["session": .string(coordinator.session), "action": .object(["app": .string("chrome"), "action": .string("click")])]
        var unknown = base; unknown["request_id"] = .string(UUID().uuidString); unknown["target"] = .string("#1")
        #expect(code(await coordinator.handle(request("act", unknown))) == "unknown_target")   // aucune scène lue
        _ = await coordinator.handle(request("scene", ["session": .string(coordinator.session), "app": .string("chrome")]))
        var send = base; send["request_id"] = .string(UUID().uuidString); send["target"] = .string("#1")
        #expect((await coordinator.handle(request("act", send))).object?["ok"]?.bool == false)
        #expect(engine.started.isEmpty && engine.pinned.isEmpty)
    }

    @Test("wait_for rend la main dès que la condition est vraie, ou à l'échéance")
    func waitFor() async {
        let engine = Engine([("AXLink", "Inbox")])
        let coordinator = ready(engine)
        let yes = result(await coordinator.handle(request("wait_for", ["session": .string(coordinator.session), "app": .string("chrome"),
            "condition": .object(["control_visible": .string("inbox")]), "timeout_ms": .number(500)])))
        #expect(yes?["met"] == .bool(true))
        let no = result(await coordinator.handle(request("wait_for", ["session": .string(coordinator.session), "app": .string("chrome"),
            "condition": .object(["title_contains": .string("Drive")]), "timeout_ms": .number(300)])))
        #expect(no?["met"] == .bool(false))
        #expect(code(await coordinator.handle(request("wait_for", ["session": .string(coordinator.session), "app": .string("chrome"),
            "condition": .object(["url_contains": .string("a"), "title_contains": .string("b")])]))) == "invalid_request")
    }

    @Test("Deux contrôles de même nom sont distingués par leur position")
    func duplicatesGetPosition() {
        let engine = Engine([("AXButton", "Continuer"), ("AXButton", "Continuer")])
        engine.controls[1].frame = CGRect(x: 1000, y: 800, width: 120, height: 30)
        let compact = CompactScene.build(engine.scene, app: .chrome)
        #expect(compact.entries.map(\.line) == ["#1 bouton « Continuer » (haut gauche)", "#2 bouton « Continuer » (bas droite)"])
    }
}

@MainActor @Test("Les boutons de fenêtre ne polluent pas la scène")
func windowChromeIsHidden() {
    var close = DesktopControl(id: 2, role: "AXButton", label: "AXCloseButton", value: "", actions: ["AXPress"], editable: false, enabled: true)
    close.subrole = "AXCloseButton"; close.frame = CGRect(x: 5, y: 5, width: 14, height: 14)
    var zoom = DesktopControl(id: 3, role: "AXButton", label: "ce bouton peut également agrandir", value: "", actions: ["AXPress"], editable: false, enabled: true)
    zoom.subrole = "AXZoomButton"; zoom.frame = CGRect(x: 45, y: 5, width: 14, height: 14)
    var reload = DesktopControl(id: 4, role: "AXButton", label: "Actualiser", value: "", actions: ["AXPress"], editable: false, enabled: true)
    reload.frame = CGRect(x: 90, y: 40, width: 30, height: 30)
    let scene = DesktopScene(revision: UUID(), bundleID: "com.google.Chrome", windowTitle: "Nouvel onglet", controls: [close, zoom, reload], windowFrame: CGRect(x: 0, y: 0, width: 800, height: 600))
    #expect(CompactScene.build(scene, app: .chrome).entries.map(\.line) == ["#1 bouton « Actualiser »"])
}

@MainActor @Test("Même page : seules les lignes ajoutées ou retirées sont renvoyées")
func samePageDiffIsSmall() {
    let engine = AssistantV2Tests.Engine([("AXLink", "Inbox"), ("AXLink", "Drafts")])
    let before = CompactScene.build(engine.scene, app: .chrome)
    engine.controls.append(DesktopControl(id: 9, role: "AXButton", label: "Discard drafts", value: "", actions: ["AXPress"], editable: false, enabled: true, frame: CGRect(x: 300, y: 300, width: 120, height: 30), parentPath: [1]))
    let after = CompactScene.build(engine.scene, app: .chrome)
    #expect(after.changes(since: before) == "+ #3 bouton « Discard drafts »")
    #expect(before.changes(since: before) == "(aucun changement visible)")
}

@Test("control_visible trouve « Éléments récents » pour « Récents » ou « Recent », jamais un mot partiel")
func controlNameMatching() {
    #expect(AssistantCondition.nameMatches("elements recents", "recents"))
    #expect(AssistantCondition.nameMatches("elements recents", "recent"))
    #expect(AssistantCondition.nameMatches("drafts", "brouillons"))
    #expect(!AssistantCondition.nameMatches("recentrer la carte", "recent"))
    // Drive : « Mon\u{00A0}Drive Réduit » doit répondre à « Mon Drive »
    #expect(AssistantCondition.nameMatches(CompactScene.norm("Mon\u{00A0}Drive Réduit"), CompactScene.norm("Mon Drive")))
}
