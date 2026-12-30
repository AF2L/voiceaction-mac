import Foundation
import AppKit
import Testing
import PeekabooAutomationKit
@testable import VoiceAction

@Suite("Perception existante et mémoire enseignée") @MainActor
struct PerceptionAndMemoryTests {
    func scene(label: String = "internal-action", x: CGFloat = -700, path: String = "https://example.com/work", duplicate: Bool = false) -> DesktopScene {
        let frame = CGRect(x: x, y: -300, width: 1000, height: 600)
        let page = DesktopControl(id: 1, role: "AXWebArea", label: "Test", value: "", actions: [], editable: false, enabled: true, url: path, frame: frame)
        let button = DesktopControl(id: 2, role: "AXButton", label: label, value: "", actions: ["AXPress"], editable: false, enabled: true, identifier: "confirm-action", frame: CGRect(x: x + 100, y: -180, width: 250, height: 60), parentPath: [1])
        var controls = [page, button]
        if duplicate { var other = button; other = DesktopControl(id: 3, role: other.role, label: other.label, value: "", actions: other.actions, editable: false, enabled: true, identifier: other.identifier, frame: other.frame, parentPath: [1]); controls.append(other) }
        return .init(revision: UUID(), bundleID: SupportedApplication.chrome.bundleID, windowTitle: "Test", controls: controls,
            windowFrame: frame, windowIdentity: "window", documentIdentity: "document")
    }
    func pixels(confidence: Float = 0.98, complete: Bool = true) -> OCRTextResult {
        .init(observations: [.init(text: "Valider la lecture", confidence: confidence,
            boundingBox: CGRect(x: 0.12, y: 0.72, width: 0.20, height: 0.05))], imageSize: CGSize(width: 2000, height: 1200), isComplete: complete)
    }
    func memory() -> ApplicationTargetMemory {
        .init(file: FileManager.default.temporaryDirectory.appendingPathComponent("voiceaction-memory-\(UUID()).json"))
    }
    @Test("Apprentissage automatique : persistance, déplacement, rejet puis correction explicite")
    func automaticPersistence() throws {
        let store = memory(), source = scene(label: "Accueil")
        defer { try? FileManager.default.removeItem(at: store.file) }
        try store.recordTarget("Mon accueil", item: source.controls[1], scene: source, effect: "selected")
        let restarted = ApplicationTargetMemory(file: store.file)
        #expect(try restarted.statistics().learned == 1)
        #expect(try restarted.recallVerified("Mon accueil", scene: scene(label: "Accueil", x: 500))?.first?.id == 2)
        #expect(try restarted.recallVerified("le bouton Mon accueil", scene: scene(label: "Accueil", x: 500))?.first?.id == 2)
        #expect(try restarted.recallVerified("le lien Mon accueil", scene: scene(label: "Accueil", x: 500)) == nil)
        try restarted.recordTarget("Mon accueil", item: source.controls[1], scene: source, effect: nil, rejected: true)
        #expect(try restarted.recallVerified("Mon accueil", scene: source) == nil)
        #expect(try restarted.hints(for: "Mon accueil", scene: source).contains("rejected_do_not_repeat"))
        try restarted.recordTarget("Mon accueil", item: source.controls[1], scene: source, effect: "human_confirmed")
        #expect(try restarted.recallVerified("Mon accueil", scene: source)?.first?.id == 2)
        #expect(try restarted.statistics().learned == 1)
        try restarted.recordTarget("Mon accueil", item: source.controls[1], scene: source, effect: nil)
        #expect(try restarted.statistics().learned == 0)
        #expect(try restarted.hints(for: "Mon accueil", scene: source).contains("unconfirmed"))
    }
    @Test("Une variation générique et un apprentissage sans preuve ne créent aucun rappel fiable")
    func uncertainIsNotLearned() throws {
        let store = memory(), source = scene(label: "Photos")
        defer { try? FileManager.default.removeItem(at: store.file) }
        try store.recordTarget("Le triangle Drive", item: source.controls[1], scene: source, effect: "interface_changed")
        #expect(try store.statistics().learned == 0)
        #expect(try store.recallVerified("Le triangle Drive", scene: source) == nil)
        #expect(try store.hints(for: "Le triangle Drive", scene: source).contains("unconfirmed"))
        #expect(ApplicationClickLearningEvidence.prove(item: source.controls[1], before: source, after: source) == nil)
        var selected = source.controls[1]; selected.selected = true
        var after = source
        after = .init(revision: UUID(), bundleID: source.bundleID, windowTitle: source.windowTitle, controls: [source.controls[0], selected], windowFrame: source.windowFrame, windowIdentity: source.windowIdentity, documentIdentity: source.documentIdentity)
        #expect(ApplicationClickLearningEvidence.prove(item: source.controls[1], before: source, after: after) == "selected")
    }
    @Test("Une expérience absente, ambiguë, hors position ou sur une autre page ne force aucun clic")
    func automaticBoundaries() throws {
        let store = memory(), source = scene(label: "Accueil")
        defer { try? FileManager.default.removeItem(at: store.file) }
        try store.recordTarget("Mon accueil", item: source.controls[1], scene: source, effect: "selected")
        #expect(try store.recallVerified("Mon accueil", scene: scene(label: "Accueil", duplicate: true)) == nil)
        #expect(try store.recallVerified("Mon accueil", scene: scene(label: "Envoyer")) == nil)
        #expect(try store.recallVerified("Mon accueil", scene: scene(label: "Accueil", path: "https://example.com/other")) == nil)
        try store.recordTarget("Mon accueil en bas à droite", item: source.controls[1], scene: source, effect: "selected")
        #expect(try store.recallVerified("Mon accueil en bas à droite", scene: source) == nil)
        var link = source.controls[1]
        link = .init(id: 2, role: "AXLink", label: "Accueil", value: "", actions: ["AXPress"], editable: false, enabled: true, identifier: link.identifier, url: "https://example.com/home", frame: link.frame, parentPath: [1])
        let linked = DesktopScene(revision: UUID(), bundleID: source.bundleID, windowTitle: source.windowTitle, controls: [source.controls[0], link], windowFrame: source.windowFrame, windowIdentity: source.windowIdentity, documentIdentity: source.documentIdentity)
        try store.recordTarget("Retour accueil", item: link, scene: linked, effect: "navigation")
        var changed = link; changed.url = "https://example.com/other"
        let altered = DesktopScene(revision: UUID(), bundleID: linked.bundleID, windowTitle: linked.windowTitle, controls: [linked.controls[0], changed], windowFrame: linked.windowFrame, windowIdentity: linked.windowIdentity, documentIdentity: linked.documentIdentity)
        #expect(try store.recallVerified("Retour accueil", scene: linked)?.first?.id == 2)
        #expect(try store.recallVerified("Retour accueil", scene: altered) == nil)
    }
    @Test("Migration v1 : les noms restent présents ; l'audit ne contient ni dictée ni coordonnées")
    func migrateAndAudit() throws {
        let store = memory(), source = scene()
        defer { try? FileManager.default.removeItem(at: store.file) }
        try store.learn("Ancien nom", item: source.controls[1], scene: source)
        var legacy = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: store.file)) as? [String: Any])
        legacy["version"] = 1; legacy.removeValue(forKey: "experiences"); legacy.removeValue(forKey: "events")
        try JSONSerialization.data(withJSONObject: legacy).write(to: store.file)
        let migrated = ApplicationTargetMemory(file: store.file)
        try migrated.recordAction(.init(app: .chrome, operation: .draft("Texte privé à ne pas mémoriser")), status: "verified")
        try migrated.recordTarget("Ma cible", item: source.controls[1], scene: source, effect: "selected")
        #expect(try migrated.recall("Ancien nom", scene: source)?.first?.id == 2)
        let text = try String(contentsOf: store.file, encoding: .utf8)
        #expect(!text.contains("Texte privé") && !text.contains("frame") && !text.contains("value") && !text.contains("-700"))
        #expect(try migrated.statistics().aliases == 1 && migrated.statistics().learned == 1 && migrated.statistics().events == 1)
    }
    @Test("Le pilote apprend un effet précis et retrouve la cible après recréation sans enseignement")
    func automaticMissionRoute() async throws {
        let store = memory()
        defer { try? FileManager.default.removeItem(at: store.file) }
        var selected = false, clicks = 0
        func observed() -> DesktopScene {
            let base = scene(label: "Accueil")
            var item = base.controls[1]; item.selected = selected
            return .init(revision: UUID(), bundleID: base.bundleID, windowTitle: base.windowTitle, controls: [base.controls[0], item], windowFrame: base.windowFrame, windowIdentity: base.windowIdentity, documentIdentity: base.documentIdentity)
        }
        let first = ApplicationMission(sceneProvider: { _ in observed() }, controlActivator: { _, _ in selected = true; clicks += 1 }, targetMemory: store)
        _ = try await first.run(.init(app: .chrome, operation: .click("Accueil")), progress: { _ in })
        #expect(try store.statistics().learned == 1)
        selected = false
        let restarted = ApplicationMission(sceneProvider: { _ in observed() }, controlActivator: { _, _ in selected = true; clicks += 1 }, targetMemory: ApplicationTargetMemory(file: store.file))
        _ = try await restarted.run(.init(app: .chrome, operation: .click("Accueil")), progress: { _ in })
        #expect(clicks == 2)
        #expect(try store.statistics().learned == 1)
    }
    @Test("Une preuve visuelle négative bloque l'apprentissage malgré une interface changée")
    func visualRejectionIsNotLearned() async throws {
        let store = memory()
        defer { try? FileManager.default.removeItem(at: store.file) }
        var clicked = false
        func observed() -> DesktopScene {
            let base = scene(label: "Drive")
            let counter = DesktopControl(id: 3, role: "AXStaticText", label: "Compteur", value: clicked ? "1" : "0", actions: [], editable: false, enabled: true, parentPath: [1])
            return .init(revision: UUID(), bundleID: base.bundleID, windowTitle: base.windowTitle, controls: base.controls + [counter], windowFrame: base.windowFrame, windowIdentity: base.windowIdentity, documentIdentity: base.documentIdentity)
        }
        let pilot = ApplicationMission(sceneProvider: { _ in observed() }, controlActivator: { _, _ in clicked = true }, targetMemory: store)
        pilot.visualEffectVerifier = { _, _, _, _ in false }
        await #expect(throws: (any Error).self) { try await pilot.run(.init(app: .chrome, operation: .click("Drive")), progress: { _ in }) }
        #expect(clicked)
        #expect(try store.statistics().learned == 0)
        #expect(try store.statistics().rejected == 1)
        _ = try pilot.reviewLastClick(accepted: true)
        #expect(try store.statistics().learned == 1)
        _ = try pilot.reviewLastClick(accepted: false)
        #expect(try store.statistics().learned == 0)
        pilot.cancel()
        #expect(throws: (any Error).self) { try pilot.reviewLastClick(accepted: true) }
    }
    @Test("Le retour humain n'est ni une dictée ni une permission de choisir un bouton ambigu")
    func feedbackVocabulary() {
        #expect(ApplicationMemoryFeedback.parse("C'est le bon bouton") == true)
        #expect(ApplicationMemoryFeedback.parse("Ce n'est pas le bon bouton") == false)
        #expect(ApplicationMemoryFeedback.parse("Écris c'est le bon bouton") == nil)
        #expect(ApplicationMemoryFeedback.parse("Je valide") == nil)
    }
    @Test("La preuve visuelle tolère le chargement annexe, mais pas la disparition de son menu ou une autre page")
    func visualEffectContinuity() throws {
        let before = scene(label: "Options")
        let menu = DesktopControl(id: 8, role: "AXMenuItem", label: "Français", value: "", actions: ["AXPress"], editable: false, enabled: true, frame: CGRect(x: -500, y: -100, width: 90, height: 30), parentPath: [1])
        func snapshot(_ controls: [DesktopControl], page: String = "https://example.com/work", window: String = "window") -> DesktopScene {
            var web = before.controls[0]; web.url = page
            return .init(revision: UUID(), bundleID: before.bundleID, windowTitle: before.windowTitle, controls: [web] + controls,
                         windowFrame: before.windowFrame, windowIdentity: window, documentIdentity: before.documentIdentity)
        }
        let after = snapshot([before.controls[1], menu]), anchor = try ApplicationVisualEffectAnchor(before: before, after: after, item: before.controls[1])
        let loaded = DesktopControl(id: 9, role: "AXStaticText", label: "Liste chargée", value: "42", actions: [], editable: false, enabled: true, parentPath: [1])
        #expect(anchor.matches(snapshot([before.controls[1], menu, loaded])))
        #expect(!anchor.matches(snapshot([before.controls[1], loaded])))
        #expect(!anchor.matches(snapshot([before.controls[1], menu], page: "https://example.com/other")))
        #expect(!anchor.matches(snapshot([before.controls[1], menu], window: "another")))
        var selected = before.controls[1]; selected.selected = true
        let selectedAnchor = try ApplicationVisualEffectAnchor(before: before, after: snapshot([selected]), item: before.controls[1])
        #expect(selectedAnchor.matches(snapshot([selected, loaded])))
        #expect(!selectedAnchor.matches(snapshot([before.controls[1], loaded])))
    }
    @Test("La ligne sélectionnée prouve son lien, mais pas une autre ligne ni une sélection déjà présente")
    func selectedAncestor() {
        let base = scene(label: "Accueil")
        let row = DesktopControl(id: 3, role: "AXRow", label: "Accueil", value: "", actions: [], editable: false, enabled: true, parentPath: [1])
        var link = base.controls[1]; link.parentPath = [1, 3]
        func snapshot(selected: Bool, parent: Int = 3) -> DesktopScene {
            var currentRow = row; currentRow.selected = selected
            var currentLink = link; currentLink.parentPath = [1, parent]
            return .init(revision: UUID(), bundleID: base.bundleID, windowTitle: base.windowTitle, controls: [base.controls[0], currentLink, currentRow], windowFrame: base.windowFrame, windowIdentity: base.windowIdentity, documentIdentity: base.documentIdentity)
        }
        #expect(ApplicationClickLearningEvidence.prove(item: link, before: snapshot(selected: false), after: snapshot(selected: true)) == "selected")
        #expect(ApplicationClickLearningEvidence.prove(item: link, before: snapshot(selected: false), after: snapshot(selected: true, parent: 99)) == nil)
        #expect(ApplicationClickLearningEvidence.prove(item: link, before: snapshot(selected: true), after: snapshot(selected: true)) == nil)
    }
    @Test("WhatsApp : l'en-tête de l'onglet est une preuve ciblée ; le bouton appris reste rappelable")
    func nativeHeading() throws {
        let base = scene(label: "Actus"), store = memory()
        defer { try? FileManager.default.removeItem(at: store.file) }
        var item = base.controls[1]; item = .init(id: 2, role: "AXStaticText", label: "Actus", value: "", actions: [], editable: false, enabled: true, identifier: "SidebarButton_Updates", frame: item.frame)
        func native(_ label: String, app: SupportedApplication = .whatsapp) -> DesktopScene {
            let heading = DesktopControl(id: 3, role: "AXHeading", label: label, value: "", actions: [], editable: false, enabled: true)
            return .init(revision: UUID(), bundleID: app.bundleID, windowTitle: "WhatsApp", controls: [item, heading], windowFrame: base.windowFrame, windowIdentity: base.windowIdentity)
        }
        #expect(ApplicationClickLearningEvidence.prove(item: item, before: native("Discussions"), after: native("Actus")) == "native_heading")
        #expect(ApplicationClickLearningEvidence.prove(item: item, before: native("Actus"), after: native("Actus")) == nil)
        #expect(ApplicationClickLearningEvidence.prove(item: item, before: native("Discussions", app: .telegram), after: native("Actus", app: .telegram)) == nil)
        try store.recordTarget("Actus", item: item, scene: native("Discussions"), effect: "native_heading")
        #expect(try store.recallVerified("le bouton Actus", scene: native("Discussions"))?.first?.id == item.id)
    }
    @Test("OCR : retrouver le texte visible malgré un mauvais libellé AX, sur écran à origine négative")
    func visibleLabel() throws {
        let before = scene()
        #expect(try ApplicationTargetResolver.clickCandidates("Valider la lecture", scene: before).isEmpty)
        let after = ApplicationPerception.enrich(before, result: pixels())
        let item = try ApplicationTargetResolver.clickTarget("Valider la lecture", scene: after)
        #expect(item.id == 2 && item.label == "internal-action")
        #expect(item.frame == before.controls[1].frame)
        #expect(after.revision == before.revision)
    }
    @Test("La perception tolère un compteur annexe mais refuse un bouton déplacé, une saisie ou un nouveau menu")
    func perceptionContinuity() throws {
        let original = scene(label: "Continuer"), anchor = try ApplicationPerceptionAnchor(original)
        let counter = DesktopControl(id: 4, role: "AXStaticText", label: "Horloge", value: "12:00", actions: [], editable: false, enabled: true, frame: CGRect(x: -500, y: -100, width: 90, height: 30), parentPath: [1])
        func updated(_ controls: [DesktopControl], page: String = "https://example.com/work", window: String = "window") -> DesktopScene {
            var web = original.controls[0]; web.url = page
            return .init(revision: UUID(), bundleID: original.bundleID, windowTitle: original.windowTitle, controls: [web] + controls, windowFrame: original.windowFrame, windowIdentity: window, documentIdentity: original.documentIdentity)
        }
        #expect(anchor.matches(updated([original.controls[1], counter])))
        var moved = original.controls[1]; moved.frame = moved.frame?.offsetBy(dx: 10, dy: 0)
        #expect(!anchor.matches(updated([moved, counter])))
        var menu = original.controls[1]; menu = .init(id: 8, role: "AXMenuItem", label: "Choix", value: "", actions: ["AXPress"], editable: false, enabled: true, frame: menu.frame, parentPath: [1])
        #expect(!anchor.matches(updated([original.controls[1], menu])))
        let renamed = scene(label: "Supprimer").controls[1]
        #expect(!anchor.matches(updated([renamed])))
        #expect(!anchor.matches(updated([original.controls[1]], page: "https://example.com/other")))
        #expect(!anchor.matches(updated([original.controls[1]], window: "different")))
        let input = DesktopControl(id: 9, role: "AXTextField", label: "Recherche", value: "", actions: [], editable: true, enabled: true, frame: original.controls[1].frame, parentPath: [1])
        let editorAnchor = try ApplicationPerceptionAnchor(updated([input]))
        let edited = DesktopControl(id: input.id, role: input.role, label: input.label, value: "changed", actions: input.actions, editable: input.editable, enabled: input.enabled, frame: input.frame, parentPath: input.parentPath)
        #expect(!editorAnchor.matches(updated([edited])))
    }
    @Test("Vraie reconnaissance Apple Vision sur les pixels français d'un bouton synthétique")
    func appleVisionPixels() async throws {
        let image = NSImage(size: CGSize(width: 1000, height: 600), flipped: false) { _ in
            NSColor.white.setFill(); NSRect(x: 0, y: 0, width: 1000, height: 600).fill()
            ("Valider la lecture" as NSString).draw(at: CGPoint(x: 120, y: 450),
                withAttributes: [.font: NSFont.systemFont(ofSize: 22), .foregroundColor: NSColor.black])
            return true
        }
        let cg = try #require(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let png = try #require(NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]))
        let capture = ScreenCapture(png: png, pixelWidth: cg.width, pixelHeight: cg.height, originX: -700, originY: -300, scale: 1)
        let source = scene()
        let read = try await ApplicationPerception().read(capture, scene: source)
        let enriched = ApplicationPerception.enrich(source, result: read)
        #expect(try ApplicationTargetResolver.clickTarget("Valider la lecture", scene: enriched).id == 2)
    }
    @Test("OCR incertain, incomplet et texte superposé : aucun nouveau candidat")
    func weakPixels() throws {
        for pair in [(scene(), pixels(confidence: 0.40)), (scene(), pixels(complete: false)), (scene(duplicate: true), pixels())] {
            #expect(try ApplicationTargetResolver.clickCandidates("Valider la lecture", scene: ApplicationPerception.enrich(pair.0, result: pair.1)).isEmpty)
        }
    }
    @Test("Une faute propose le bouton, sans jamais choisir sa cible automatiquement")
    func spelling() throws {
        let source = scene(label: "Continuer")
        let proposals = ApplicationNameSuggestion.candidates("Continué", scene: source)
        #expect(proposals.map(\.id) == [2])
        let dialogue = ApplicationDialogue(), command = ApplicationCommand(app: .chrome, operation: .click("Continué"))
        do { try dialogue.ask(command, candidates: proposals, scene: source, suggestion: true) }
        catch ApplicationActionError.targetChoice(let question) { #expect(question.options.count == 1) }
        #expect(try dialogue.answer("Je valide", scene: source) == false)
        #expect(try dialogue.answer("numéro un", scene: source))
        #expect(try dialogue.consume(command, candidates: proposals, scene: source)?.id == 2)
    }
    @Test("Les suggestions ne contournent ni rang, ni position, ni action protégée")
    func constrainedSuggestion() {
        #expect(ApplicationNameSuggestion.candidates("le deuxième bouton Continué", scene: scene(label: "Continuer")).isEmpty)
        #expect(ApplicationNameSuggestion.candidates("Continuer en bas à droite", scene: scene(label: "Continuer")).isEmpty)
        #expect(ApplicationNameSuggestion.candidates("Envoyé", scene: scene(label: "Envoyer")).isEmpty)
        #expect(ApplicationNameSuggestion.candidates("OK", scene: scene(label: "Ok")).isEmpty)
    }
    @Test("Mémoire : persiste après recréation et suit le contrôle déplacé, sans coordonnées ni texte de champ")
    func persistence() throws {
        let store = memory(), source = scene()
        defer { try? FileManager.default.removeItem(at: store.file) }
        try store.learn("Mon prochain geste", item: source.controls[1], scene: source)
        let restarted = ApplicationTargetMemory(file: store.file), moved = scene(x: 500)
        let recalled = try #require(restarted.recall("mon prochain geste", scene: moved)?.first)
        #expect(recalled.frame == moved.controls[1].frame)
        let json = try String(contentsOf: store.file, encoding: .utf8)
        #expect(!json.contains("frame") && !json.contains("value") && !json.contains("-700"))
        let attrs = try FileManager.default.attributesOfItem(atPath: store.file.path)
        #expect((attrs[.posixPermissions] as? NSNumber)?.intValue == 0o600)
        #expect(try restarted.forget("Mon prochain geste", scene: moved))
        #expect(try restarted.recall("Mon prochain geste", scene: moved) == nil)
    }
    @Test("Mémoire : autre page, autre app, doublon et changement de contrôle ne rejouent jamais un geste")
    func boundaries() throws {
        let store = memory(), source = scene()
        defer { try? FileManager.default.removeItem(at: store.file) }
        try store.learn("Mon bouton", item: source.controls[1], scene: source)
        #expect(try store.recall("Mon bouton", scene: scene(path: "https://example.com/other")) == nil)
        var otherApp = source
        otherApp = .init(revision: UUID(), bundleID: SupportedApplication.firefox.bundleID, windowTitle: source.windowTitle, controls: source.controls, windowFrame: source.windowFrame, windowIdentity: "other", documentIdentity: "other")
        #expect(try store.recall("Mon bouton", scene: otherApp) == nil)
        #expect(throws: (any Error).self) { try store.recall("Mon bouton", scene: scene(duplicate: true)) }
        #expect(throws: (any Error).self) { try store.recall("Mon bouton", scene: scene(label: "Envoyer")) }
        #expect(throws: (any Error).self) { try store.learn("Autre bouton", item: source.controls[1], scene: scene(duplicate: true)) }
    }
    @Test("Enseignement : noms protégés refusés ; une mémoire corrompue n'est jamais utilisée")
    func invalidLearning() throws {
        let store = memory(), source = scene()
        defer { try? FileManager.default.removeItem(at: store.file) }
        #expect(throws: (any Error).self) { try store.learn("envoyer", item: source.controls[1], scene: source) }
        try Data("broken".utf8).write(to: store.file)
        // 17/10 : mise de côté (jamais effacée) ; rien de corrompu n'est rappelé
        #expect(try store.recall("Mon bouton", scene: source) == nil)
        #expect(store.quarantined != nil)
        if let aside = store.quarantined { try? FileManager.default.removeItem(at: aside) }
    }
    @Test("L'enseignement reste une commande humaine, aucune dictée ni négation n'est réinterprétée")
    func vocabulary() {
        #expect(ApplicationMemoryRequest.parse("Retiens ce bouton sous le nom « Mon prochain geste »") == .learn("Mon prochain geste"))
        #expect(ApplicationMemoryRequest.parse("Mémorise ce lien comme Article préféré") == .learn("Article préféré"))
        #expect(ApplicationMemoryRequest.parse("Oublie le nom Mon prochain geste") == .forget("Mon prochain geste"))
        #expect(ApplicationMemoryRequest.parse("Écris retiens ce bouton sous le nom projet") == nil)
        #expect(ApplicationMemoryRequest.parse("Ne retiens pas ce bouton sous le nom projet") == nil)
    }
    @Test("Fenêtre Telegram : le bord système d'un point correspond au cadre AX")
    func systemWindowBorder() {
        #expect(DesktopWindowGeometry.matches(CGRect(x: 0, y: 33, width: 877, height: 724), CGRect(x: -1, y: 32, width: 879, height: 726)))
        #expect(!DesktopWindowGeometry.matches(CGRect(x: 0, y: 33, width: 877, height: 724), CGRect(x: -3, y: 32, width: 879, height: 726)))
        #expect(!DesktopWindowGeometry.matches(CGRect(x: 0, y: 33, width: 877, height: 724), CGRect(x: -1, y: 32, width: 890, height: 726)))
        // banc du 13/12 : deux fenêtres de Chrome au même cadre → celle de devant (la première de la liste du WindowServer)
        func fenetre(_ numero: Int, pid: Int32, _ r: CGRect, couche: Int = 0) -> [String: Any] {
            [kCGWindowNumber as String: NSNumber(value: numero), kCGWindowOwnerPID as String: NSNumber(value: pid),
             kCGWindowLayer as String: NSNumber(value: couche), kCGWindowBounds as String: r.dictionaryRepresentation as NSDictionary]
        }
        let cadre = CGRect(x: 0, y: 33, width: 1470, height: 956)
        let liste = [fenetre(9, pid: 7, cadre, couche: 25), fenetre(5, pid: 42, cadre), fenetre(3, pid: 7, CGRect(x: 0, y: 0, width: 10, height: 10)),
                     fenetre(11, pid: 7, cadre), fenetre(12, pid: 7, cadre)]
        #expect(DesktopWindowGeometry.frontmostMatch(liste, pid: 7, frame: cadre) == 11)
        #expect(DesktopWindowGeometry.frontmostMatch(liste, pid: 8, frame: cadre) == nil)
        #expect(DesktopWindowGeometry.frontmostMatch(liste, pid: 7, frame: CGRect(x: 500, y: 500, width: 10, height: 10)) == nil)
    }
    @Test("Lien étalé sous sa carte (Leboncoin, 13/12) : accepté seulement s'il couvre exactement la carte, au point visé")
    @MainActor func stretchedLinkCovers() {
        let carte = CGRect(x: 8, y: -700, width: 300, height: 220)
        let point = CGPoint(x: carte.midX, y: carte.midY)
        #expect(DesktopRuntime.stretchedLinkCovers(link: carte, card: carte, point: point))
        #expect(DesktopRuntime.stretchedLinkCovers(link: carte.insetBy(dx: 1, dy: 1), card: carte, point: point))
        // un petit lien dans une grande carte (un bouton « favori », un titre) : refusé
        #expect(!DesktopRuntime.stretchedLinkCovers(link: CGRect(x: 8, y: -700, width: 40, height: 20), card: carte, point: CGPoint(x: 20, y: -690)))
        // un lien plus grand que sa carte (posé sur toute la page) : refusé
        #expect(!DesktopRuntime.stretchedLinkCovers(link: carte.insetBy(dx: -50, dy: -50), card: carte, point: point))
        // le point hors de la carte, ou un lien vide : refusé
        #expect(!DesktopRuntime.stretchedLinkCovers(link: carte, card: carte, point: CGPoint(x: 500, y: 0)))
        #expect(!DesktopRuntime.stretchedLinkCovers(link: CGRect(x: 8, y: -700, width: 0, height: 220), card: CGRect(x: 8, y: -700, width: 0, height: 220), point: CGPoint(x: 8, y: -600)))
    }
    @Test("Consignes enseignement, rappel et oubli passent par le pilote complet sans clic supplémentaire")
    func voiceCommandMemoryRoute() async throws {
        let store = memory()
        defer { try? FileManager.default.removeItem(at: store.file) }
        var clicks = 0
        func observed() -> DesktopScene {
            let base = scene()
            let status = DesktopControl(id: 3, role: "AXStaticText", label: "Compteur", value: String(clicks), actions: [], editable: false, enabled: true, parentPath: [1])
            return .init(revision: UUID(), bundleID: base.bundleID, windowTitle: base.windowTitle,
                controls: base.controls + [status], windowFrame: base.windowFrame,
                windowIdentity: base.windowIdentity, documentIdentity: base.documentIdentity)
        }
        func makeEngine() -> ActionEngineStore {
            let mission = ApplicationMission(sceneProvider: { _ in observed() },
                controlActivator: { item, _ in #expect(item.id == 2); clicks += 1 }, targetMemory: ApplicationTargetMemory(file: store.file))
            return ActionEngineStore(feedback: VoiceFeedbackService(output: { _ in }), applicationMission: mission)
        }
        var engine = makeEngine()
        engine.instruction = "Dans Chrome, clique sur internal-action"
        await engine.resolveInstruction()
        #expect(clicks == 1)
        engine.instruction = "Retiens ce bouton sous le nom Mon prochain geste"
        await engine.resolveInstruction()
        guard case .completed = engine.phase else { Issue.record("Nom non enregistré"); return }
        #expect(clicks == 1)
        engine.cancel(); engine = makeEngine()
        engine.instruction = "Dans Chrome, clique sur Mon prochain geste"
        await engine.resolveInstruction()
        #expect(clicks == 2)
        engine.instruction = "Oublie le nom Mon prochain geste"
        await engine.resolveInstruction()
        guard case .completed = engine.phase else { Issue.record("Nom non oublié"); return }
        #expect(clicks == 2)
        #expect(try store.recall("Mon prochain geste", scene: observed()) == nil)
        engine.cancel()
    }
}
