import Foundation
import Testing
@testable import VoiceAction

/// Ne pas reproduire deux fois la même erreur, et mieux faire avec l'usage.
@MainActor
@Suite("Mémoire : erreurs non répétées, apprentissage étendu, fichier robuste")
struct MemoryLearningTests {
    func memory() -> ApplicationTargetMemory {
        .init(file: FileManager.default.temporaryDirectory.appendingPathComponent("voiceaction-memory-\(UUID()).json"))
    }
    func scene(_ labels: [String], path: String = "https://drive.google.com/drive/my-drive", role: String = "AXButton", url: String = "") -> DesktopScene {
        let frame = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let page = DesktopControl(id: 1, role: "AXWebArea", label: "Drive", value: "", actions: [], editable: false, enabled: true, url: path, frame: frame)
        let buttons = labels.enumerated().map { i, label in
            DesktopControl(id: i + 2, role: role, label: label, value: "", actions: ["AXPress"], editable: false, enabled: true, url: url,
                           frame: CGRect(x: 100, y: 100 + CGFloat(i) * 60, width: 200, height: 40), parentPath: [1])
        }
        return .init(revision: UUID(), bundleID: SupportedApplication.chrome.bundleID, windowTitle: "Drive", controls: [page] + buttons,
                     windowFrame: frame, windowIdentity: "window", documentIdentity: "document")
    }

    @Test("Une cible écartée n'est plus choisie pour la même demande, ni pour son équivalent anglais")
    func rejectedIsExcluded() throws {
        let store = memory(); defer { try? FileManager.default.removeItem(at: store.file) }
        let s = scene(["Nouveau groupe", "Nouveau message"])
        try store.recordTarget("nouveau", item: s.controls[1], scene: s, effect: nil, rejected: true)
        #expect(try store.exclusion("nouveau", item: s.controls[1], scene: s) != nil)
        #expect(try store.exclusion("new", item: s.controls[1], scene: s) != nil)
        #expect(try store.exclusion("nouveau", item: s.controls[2], scene: s) == nil)
        #expect(store.withoutExcluded("nouveau", [s.controls[1], s.controls[2]], scene: s).map(\.label) == ["Nouveau message"])
        #expect(try store.statistics().rejected == 1)
    }

    @Test("Cible devinée sans preuve : jamais recliquée ; nom exact : tolère un essai")
    func repeatedUncertaintyIsExcluded() throws {
        let store = memory(); defer { try? FileManager.default.removeItem(at: store.file) }
        let s = scene(["Date de modification", "Type"])
        // description : un seul clic sans preuve suffit (Drive réel, 17/10)
        try store.recordTarget("le petit triangle", item: s.controls[1], scene: s, effect: nil)
        #expect(try store.exclusion("le petit triangle", item: s.controls[1], scene: s) != nil)
        #expect(try store.exclusion("le petit triangle", item: s.controls[2], scene: s) == nil)
        // nom exact : deux clics sans preuve
        try store.recordTarget("type", item: s.controls[2], scene: s, effect: nil)
        #expect(try store.exclusion("type", item: s.controls[2], scene: s) == nil)
        try store.recordTarget("type", item: s.controls[2], scene: s, effect: nil)
        #expect(try store.exclusion("type", item: s.controls[2], scene: s) != nil)
        // une confirmation humaine réhabilite la cible
        try store.recordTarget("le petit triangle", item: s.controls[1], scene: s, effect: "human_confirmed")
        #expect(try store.exclusion("le petit triangle", item: s.controls[1], scene: s) == nil)
        #expect(try store.recallVerified("le petit triangle", scene: s)?.first?.label == "Date de modification")
    }

    @Test("Une cible déjà réussie reste permise malgré un essai incertain")
    func successTolerantToOneUncertainty() throws {
        let store = memory(); defer { try? FileManager.default.removeItem(at: store.file) }
        let s = scene(["Éléments récents"])
        try store.recordTarget("recent", item: s.controls[1], scene: s, effect: "selected")
        try store.recordTarget("recent", item: s.controls[1], scene: s, effect: nil)
        try store.recordTarget("recent", item: s.controls[1], scene: s, effect: nil)
        #expect(try store.exclusion("recent", item: s.controls[1], scene: s) == nil)
    }

    @Test("Un lien appris vaut sur une page voisine du même site ; un bouton reste lié à sa page")
    func siteWideRecall() throws {
        let store = memory(); defer { try? FileManager.default.removeItem(at: store.file) }
        let link = "https://drive.google.com/drive/starred"
        let myDrive = scene(["Éléments suivis"], role: "AXLink", url: link)
        try store.recordTarget("starred", item: myDrive.controls[1], scene: myDrive, effect: "navigation")
        let recent = scene(["Éléments suivis"], path: "https://drive.google.com/drive/recent", role: "AXLink", url: link)
        #expect(try store.recallVerified("starred", scene: recent)?.first?.label == "Éléments suivis")
        // même nom, autre destination : pas le même lien
        let moved = scene(["Éléments suivis"], path: "https://drive.google.com/drive/recent", role: "AXLink", url: "https://drive.google.com/drive/elsewhere")
        #expect(try store.recallVerified("starred", scene: moved) == nil)
        #expect(try store.recallVerified("starred", scene: scene(["Éléments suivis"], path: "https://example.com/drive", role: "AXLink", url: link)) == nil)
        let button = scene(["Valider"])
        try store.recordTarget("valider", item: button.controls[1], scene: button, effect: "selected")
        #expect(try store.recallVerified("valider", scene: scene(["Valider"], path: "https://drive.google.com/drive/recent")) == nil)
    }

    @Test("Un geste appris en français est retrouvé quand on le demande en anglais")
    func crossLanguageRecall() throws {
        let store = memory(); defer { try? FileManager.default.removeItem(at: store.file) }
        let s = scene(["Brouillons"], path: "https://mail.google.com/mail/u/0/")
        try store.recordTarget("brouillons", item: s.controls[1], scene: s, effect: "navigation")
        #expect(try store.recallVerified("drafts", scene: s)?.first?.label == "Brouillons")
    }

    @Test("Un fichier de mémoire abîmé est mis de côté, jamais bloquant ni effacé")
    func corruptedFileQuarantined() throws {
        let store = memory(); defer { try? FileManager.default.removeItem(at: store.file) }
        try FileManager.default.createDirectory(at: store.file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("{ pas du json".utf8).write(to: store.file)
        let s = scene(["Accueil"])
        try store.recordTarget("accueil", item: s.controls[1], scene: s, effect: "selected")
        #expect(try store.statistics().learned == 1)
        let aside = try #require(store.quarantined)
        #expect(String(decoding: try Data(contentsOf: aside), as: UTF8.self) == "{ pas du json")
        try? FileManager.default.removeItem(at: aside)
    }

    @Test("Une cause d'échec qui revient est signalée, sans contenu de consigne")
    func recurringFailures() throws {
        let store = memory(); defer { try? FileManager.default.removeItem(at: store.file) }
        let command = ApplicationCommand(app: .telegram, operation: .click("Basile secret"))
        for _ in 0..<3 { try store.recordAction(command, status: "failed", reason: "ApplicationMission.swift:789") }
        try store.recordAction(command, status: "failed", reason: "DesktopRuntime.swift:12")
        let top = try store.recurringFailures()
        #expect(top == [.init(reason: "ApplicationMission.swift:789", bundle: SupportedApplication.telegram.bundleID, count: 3)])
        #expect(!String(decoding: try Data(contentsOf: store.file), as: UTF8.self).contains("Basile"))
    }

    @Test("La cause d'un échec garde la phrase du garde-fou, jamais les noms cités")
    func failureReasonIsContentFree() {
        let reason = ApplicationMission.failureReason(ApplicationActionError.notExecuted("La cible « Basile Lambert » a changé de place pendant le chargement ; aucun clic."))
        #expect(reason.hasPrefix("ApplicationActionError.notExecuted — La cible … a changé de place"))
        #expect(!reason.contains("Basile"))
        #expect(ApplicationMission.failureReason(DesktopRuntimeError.changed()).contains(".swift:"))
    }
    @Test("Premier plan repris seulement à l'app de l'IA, pour la même fenêtre au même cadre")
    func regainForegroundRules() {
        let chrome = SupportedApplication.chrome.bundleID, claude = "com.anthropic.claudefordesktop"
        func decide(controllers: Set<String> = DesktopRuntime.knownControllers, front: String? = claude, frontIsOriginal: Bool = false,
                    original: String? = chrome, expected: String = chrome, window: Bool = true, frame: Bool = true) -> Bool {
            DesktopRuntime.shouldRegain(controllers: controllers, frontBundle: front, frontIsOriginal: frontIsOriginal,
                                        originalBundle: original, expectedBundle: expected, sameWindow: window, sameFrame: frame)
        }
        #expect(decide())                                    // Claude est passé devant Chrome pendant le geste
        #expect(!decide(controllers: []))                    // consigne vocale : l'humain décide
        #expect(!decide(front: "com.apple.mail"))            // un humain a ouvert une autre app
        #expect(!decide(frontIsOriginal: true))              // déjà devant
        #expect(!decide(original: SupportedApplication.firefox.bundleID)) // la fenêtre observée n'est pas l'app visée
        #expect(!decide(window: false))                      // autre fenêtre
        #expect(!decide(frame: false))                       // fenêtre déplacée ou redimensionnée
        #expect(!decide(front: claude, expected: claude))    // piloter l'app de l'IA elle-même
    }
    @Test("Un clic sur une radio du Web est prouvé par sa valeur 0 → 1")
    func radioClickProof() {
        func scene(_ value: String) -> DesktopScene {
            .init(revision: UUID(), bundleID: SupportedApplication.chrome.bundleID, windowTitle: "Form", controls: [
                DesktopControl(id: 2, role: "AXRadioButton", label: "Large", value: value, actions: ["AXPress"], editable: false, enabled: true)])
        }
        let before = scene("0"), after = scene("1")
        #expect(ApplicationClickLearningEvidence.prove(item: before.controls[0], before: before, after: after) == "selected")
        #expect(ApplicationClickLearningEvidence.prove(item: before.controls[0], before: before, after: before) == nil)
    }
    @Test("Banc de Lia : un bouton qui ne change que le titre de la page prouve son effet ; un compteur non")
    func titleChangeProof() {
        func scene(_ title: String, url: String = "http://127.0.0.1:8098/") -> DesktopScene {
            var page = DesktopControl(id: 1, role: "AXWebArea", label: title, value: "", actions: [], editable: false, enabled: true, url: url)
            page.frame = CGRect(x: 0, y: 0, width: 800, height: 600)
            var button = DesktopControl(id: 2, role: "AXButton", label: "Bouton neutre", value: "", actions: ["AXPress"], editable: false, enabled: true)
            button.parentPath = [1]
            return .init(revision: UUID(), bundleID: SupportedApplication.chrome.bundleID, windowTitle: title + " - Google Chrome", controls: [page, button])
        }
        let before = scene("Banc des refus"), after = scene("CLIQUÉ Neutre — Banc des refus")
        #expect(ApplicationClickLearningEvidence.prove(item: before.controls[1], before: before, after: after) == "title_changed")
        #expect(ApplicationClickLearningEvidence.prove(item: before.controls[1], before: scene("Inbox (3)"), after: scene("Inbox (4)")) == nil)
        #expect(ApplicationClickLearningEvidence.prove(item: before.controls[1], before: before, after: scene("Autre", url: "http://127.0.0.1:8098/autre")) == nil)
    }
    @Test("Ana, 02/12 : le bouton du lecteur qui change de nom à la même place prouve le clic (Pause → Lire)")
    func toggledButtonProof() {
        func scene(_ label: String, x: Double = 100, url: String = "https://www.youtube.com/watch?v=essai", time: String = "0:12") -> DesktopScene {
            var page = DesktopControl(id: 1, role: "AXWebArea", label: "Vidéo d'essai - YouTube", value: "", actions: [], editable: false, enabled: true, url: url)
            page.frame = CGRect(x: 0, y: 0, width: 1200, height: 800)
            var button = DesktopControl(id: 2, role: "AXButton", label: label, value: "", actions: ["AXPress"], editable: false, enabled: true)
            button.frame = CGRect(x: x, y: 700, width: 48, height: 48); button.parentPath = [1]
            var clock = DesktopControl(id: 3, role: "AXStaticText", label: time, value: "", actions: [], editable: false, enabled: true)
            clock.frame = CGRect(x: 200, y: 700, width: 60, height: 20); clock.parentPath = [1]
            return .init(revision: UUID(), bundleID: SupportedApplication.firefox.bundleID, windowTitle: "Vidéo d'essai - YouTube", controls: [page, button, clock])
        }
        let before = scene("Pause Raccourci clavier k"), pause = before.controls[1]
        #expect(ApplicationClickLearningEvidence.prove(item: pause, before: before, after: scene("Lire Raccourci clavier k", time: "0:13")) == "toggled")
        // la vidéo continue (l'heure avance) mais le bouton n'a pas changé : pas de preuve
        #expect(ApplicationClickLearningEvidence.prove(item: pause, before: before, after: scene("Pause Raccourci clavier k", time: "0:14")) == nil)
        // un autre bouton ailleurs, ou une autre page : pas cette preuve
        #expect(ApplicationClickLearningEvidence.prove(item: pause, before: before, after: scene("Lire Raccourci clavier k", x: 400)) == nil)
        #expect(ApplicationClickLearningEvidence.prove(item: pause, before: before, after: scene("Lire Raccourci clavier k", url: "https://www.youtube.com/watch?v=autre")) != "toggled")
    }
    @Test("Preuves Gmail : dialogue sans rôle de dialogue, bouton qui devient son contraire")
    func gmailProofs() {
        func c(_ id: Int, _ role: String, _ label: String) -> DesktopControl {
            DesktopControl(id: id, role: role, label: label, value: "", actions: ["AXPress"], editable: false, enabled: true)
        }
        func scene(_ cs: [DesktopControl]) -> DesktopScene { .init(revision: UUID(), bundleID: SupportedApplication.chrome.bundleID, windowTitle: "Gmail", controls: cs) }
        let create = c(1, "AXButton", "Create new label")
        #expect(ApplicationClickLearningEvidence.prove(item: create, before: scene([create]), after: scene([create, c(2, "AXHeading", "New label"), c(3, "AXButton", "Cancel")])) == "dialog_opened")
        let more = c(4, "AXButton", "More labels")
        #expect(ApplicationClickLearningEvidence.prove(item: more, before: scene([more]), after: scene([c(5, "AXButton", "Less labels")])) == "expanded")
        #expect(ApplicationClickLearningEvidence.prove(item: more, before: scene([more]), after: scene([more])) == nil)
    }
    @Test("Le pilote refuse de refaire seul un clic déjà écarté, et l'explique")
    func missionDoesNotRepeat() async throws {
        let store = memory(); defer { try? FileManager.default.removeItem(at: store.file) }
        let s = scene(["Accueil"])
        try store.recordTarget("accueil", item: s.controls[1], scene: s, effect: nil, rejected: true)
        var clicks = 0
        let mission = ApplicationMission(sceneProvider: { _ in s }, controlActivator: { _, _ in clicks += 1 }, targetMemory: store)
        do {
            _ = try await mission.run(.init(app: .chrome, operation: .click("Accueil")), progress: { _ in })
            Issue.record("le clic écarté a été refait")
        } catch {
            #expect(error.localizedDescription.contains("je ne le refais pas seul"))
        }
        #expect(clicks == 0)
        // l'humain peut lever l'exclusion
        #expect(try store.forget("accueil", scene: s))
        _ = try? await mission.run(.init(app: .chrome, operation: .click("Accueil")), progress: { _ in })
        #expect(clicks == 1)
    }
}
