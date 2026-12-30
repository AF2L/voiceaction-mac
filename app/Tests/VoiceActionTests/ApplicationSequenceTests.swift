import Foundation
import Testing
@testable import VoiceAction

@Suite("Pages pour les essais vocaux humains")
struct VoiceTestPageRequestTests {
    @Test("Singulier, pluriel et infinitif ne changent pas la page demandée")
    func humanGrammar() {
        for opener in ["Ouvre", "Ouvrir", "Peux-tu ouvrir", "Lance", "Va sur"] {
            for name in ["le test de bouton", "le test du bouton", "le test de boutons", "le test des boutons", "la page des boutons", "la page bouton", "un test de bouton"] {
                #expect(VoiceTestPageRequest.parse(opener + " " + name, current: .chrome) == .init(page: .buttons, browser: .chrome))
            }
        }
        #expect(VoiceTestPageRequest.parse("Ouvrir le test de formulaire", current: .firefox)?.page == .form)
        #expect(VoiceTestPageRequest.parse("Dans Safari, ouvrir le test de bouton", current: .chrome)?.browser == .safari)
        for text in ["N'ouvre pas le test de bouton", "Écris ouvrir le test de bouton", "Ouvre le test de bouton puis ferme Chrome", "Ouvre le test de bouton bleu"] {
            #expect(VoiceTestPageRequest.parse(text, current: .chrome) == nil)
        }
    }
    @Test("Le navigateur explicite prime ; le navigateur courant sert sinon")
    func explicitAndCurrentBrowser() {
        #expect(VoiceTestPageRequest.parse("Dans Firefox, ouvre le test des boutons", current: .chrome) == .init(page: .buttons, browser: .firefox))
        #expect(VoiceTestPageRequest.parse("Ouvre le test du formulaire dans Safari", current: .chrome) == .init(page: .form, browser: .safari))
        #expect(VoiceTestPageRequest.parse("Peux-tu ouvrir le test de messagerie", current: .firefox) == .init(page: .mail, browser: .firefox))
        #expect(VoiceTestPageRequest.parse("Ouvre les tests vocaux", current: .telegram) == .init(page: .home, browser: .chrome))
        #expect(VoiceTestPageRequest.parse("Ouvre la page navigation", current: .safari) == .init(page: .navigation, browser: .safari))
    }
    @Test("Une dictée, une négation ou plusieurs demandes ne sont pas un raccourci de test")
    func noImplicitNavigation() {
        for text in ["Écris ouvre le test des boutons", "N'ouvre pas le test des boutons", "Ouvre le test des boutons puis envoie un mail", "Ouvre le test des boutons sur example.com", "Dans Telegram, ouvre le test des boutons", "Dans Chrome, ouvre le test des boutons dans Firefox", "Lis le test des boutons", "Ouvre le test des boutons bleus"] {
            #expect(VoiceTestPageRequest.parse(text, current: .chrome) == nil)
        }
    }
    @Test("Les noms de test et les réponses courtes sont fournis à la reconnaissance")
    func speechHints() {
        let hints = ApplicationSpeechVocabulary.hints(filenames: [])
        #expect(hints.contains("Ouvre le test des boutons"))
        #expect(hints.contains("Celui du bas"))
        #expect(hints.contains("Écris ici"))
        #expect(hints.count <= 100)
    }
}

@MainActor @Suite("Missions longues : reprise et preuves")
struct ApplicationSequenceTests {
    private func proof(_ command: ApplicationCommand) -> ProcedureProof { .init(summary: command.title, facts: ["source": "test"]) }
    @Test("Une mission de vingt étapes reprend après une pause sans refaire les étapes prouvées")
    func resumeCheckpoint() async throws {
        let commands = (0..<20).map { _ in ApplicationCommand(app: .chrome, operation: .open) }
        let sequence = try ApplicationSequence(commands: commands)
        var executed = 0
        sequence.onCheckpoint = { report in if report.checkpoint == 5 { sequence.requestPause() } }
        try await sequence.run { command in executed += 1; return proof(command) }
        #expect(sequence.checkpoint == 5)
        #expect(sequence.state == .paused)
        sequence.onCheckpoint = nil
        try await sequence.run { command in executed += 1; return proof(command) }
        #expect(executed == 20)
        #expect(sequence.receipts.count == 20)
        #expect(sequence.state == .completed)
        #expect(sequence.activeSeconds >= 0)
    }
    @Test("Une étape relative interrompue n'est jamais répétée sans revue humaine")
    func uncertainClick() async throws {
        let sequence = try ApplicationSequence(commands: [.init(app: .chrome, operation: .newTab), .init(app: .telegram, operation: .open)])
        var performed = 0
        do { try await sequence.run { _ in performed += 1; throw CancellationError() } } catch is CancellationError {}
        #expect(sequence.state == .requiresReview)
        do { try await sequence.run { c in performed += 1; return proof(c) }; Issue.record("Action répétée") } catch is ApplicationSequenceError {}
        #expect(performed == 1)
        try sequence.confirmUncertainStep()
        try await sequence.run { c in performed += 1; return proof(c) }
        #expect(performed == 2)
        #expect(sequence.receipts.first?.humanReviewed == true)
        #expect(sequence.receipts.last?.humanReviewed == false)
    }
    @Test("Une erreur sur une recherche reprend à cette recherche, pas au début")
    func retrySafe() async throws {
        let sequence = try ApplicationSequence(commands: [.init(app: .telegram, operation: .open), .init(app: .telegram, operation: .search("test"))])
        var first = true
        var count = 0
        do { try await sequence.run { c in count += 1; if c.operation == .search("test") && first { first = false; throw ApplicationActionError.noEvidence("Attente") }; return proof(c) } } catch {}
        #expect(sequence.checkpoint == 1)
        try await sequence.run { c in count += 1; return proof(c) }
        #expect(count == 3)
        #expect(sequence.checkpoint == 2)
    }
    @Test("Un point de revue arrête le parcours avant les actions suivantes")
    func explicitReview() async throws {
        let sequence = try ApplicationSequence(commands: [.init(app: .chrome, operation: .open), .init(app: .chrome, operation: .pause), .init(app: .firefox, operation: .open)])
        var apps: [SupportedApplication] = []
        try await sequence.run { c in apps.append(c.app); return proof(c) }
        #expect(apps == [.chrome])
        #expect(sequence.canValidate)
        try await sequence.run { c in apps.append(c.app); return proof(c) }
        #expect(apps == [.chrome, .firefox])
    }
    @Test("Un arrêt après la preuve d'un nouvel onglet ne recrée pas cet onglet à la reprise")
    func cancellationAfterProof() async throws {
        let sequence = try ApplicationSequence(commands: [.init(app: .chrome, operation: .newTab), .init(app: .telegram, operation: .open)])
        var actions = 0
        let task = Task { @MainActor in
            do {
                try await sequence.run { command in
                    actions += 1
                    withUnsafeCurrentTask { $0?.cancel() }
                    return proof(command)
                }
                Issue.record("La mission annulée a continué")
            } catch is CancellationError {} catch { Issue.record(error) }
        }
        await task.value
        #expect(sequence.state == .paused)
        #expect(sequence.checkpoint == 1)
        #expect(sequence.receipts.first?.humanReviewed == false)
        try await sequence.run { command in actions += 1; return proof(command) }
        #expect(actions == 2)
        #expect(sequence.state == .completed)
    }
    @Test("Deux demandes simultanées de reprise ne dupliquent aucune action")
    func simultaneousResume() async throws {
        let sequence = try ApplicationSequence(commands: [.init(app: .chrome, operation: .newTab)])
        var actions = 0
        try await sequence.run { command in
            actions += 1
            do {
                try await sequence.run { nested in actions += 1; return proof(nested) }
                Issue.record("Deux exécutions ont été acceptées")
            } catch ApplicationSequenceError.concurrent {}
            return proof(command)
        }
        #expect(actions == 1)
        #expect(sequence.checkpoint == 1)
    }
    @Test("Une étape inconnue ou protégée invalide tout le plan avant son ouverture")
    func preflight() {
        #expect(throws: ApplicationSequenceError.self) { try ApplicationSequence(commands: [.init(app: .chrome, operation: .open), .init(app: .chrome, operation: .unsupported("Inconnue"))]) }
        #expect(throws: ApplicationActionError.self) { try ApplicationSequence(commands: [.init(app: .whatsapp, operation: .open), .init(app: .whatsapp, operation: .click("Envoyer"))]) }
        #expect(throws: ApplicationSequenceError.self) { try ApplicationSequence(commands: Array(repeating: .init(app: .chrome, operation: .open), count: 65)) }
    }
    @Test("Les textes délimités permettent de poursuivre sans interpréter leur contenu")
    func quotedPlans() throws {
        let plan = try #require(ApplicationCommandParser.plan("Ouvre Yukkai puis écris « Bonjour puis ouvre Chrome » puis ouvre Firefox", current: nil))
        #expect(plan.count == 3)
        #expect(plan[1].operation == .draft("Bonjour puis ouvre Chrome"))
        #expect(plan[2].app == .firefox)
        let fill = try #require(ApplicationCommandParser.plan("Ouvre Chrome puis remplis Brouillon avec \"Bonjour\" puis clique sur Afficher le résultat puis attends ma validation puis ouvre Telegram", current: nil))
        #expect(fill.count == 5)
        #expect(fill[1].operation == .fill(label: "Brouillon", text: "Bonjour"))
        #expect(fill[3].operation == .pause)
        #expect(ApplicationCommandParser.parse("écris Je travaille dans Chrome", current: .telegram)?.app == .telegram)
    }
    @Test("La limite et les clauses inconnues restent dans le moteur borné")
    func invalidPlans() throws {
        let long = Array(repeating: "Ouvre Chrome", count: 64).joined(separator: " puis ")
        #expect(ApplicationCommandParser.plan(long, current: nil)?.count == 64)
        let tooLong = try #require(ApplicationCommandParser.plan(long + " puis ouvre Chrome", current: nil))
        #expect(throws: ApplicationSequenceError.self) { try ApplicationSequence(commands: tooLong) }
        let unknown = try #require(ApplicationCommandParser.plan("Ouvre Chrome puis clique sur un bouton puis ouvre ApplicationInconnue", current: nil))
        #expect(throws: ApplicationSequenceError.self) { try ApplicationSequence(commands: unknown) }
    }
    @Test("La phrase longue transcrite avec des virgules ouvre les apps nommées et ne devine pas un nom absent")
    func spokenLongPunctuation() throws {
        let text = "Ouvre Telegram, puis recherche accessibilité, puis ouvre WhatsApp, puis recherche accessibilité, puis clique sur actu, puis clique sur discussion, puis ouvre ChatGPT, puis Passe en mode Chat"
        let plan = try #require(ApplicationCommandParser.plan(text, current: .yukkai))
        #expect(plan.count == 8)
        #expect(plan.map(\.app) == [.telegram, .telegram, .whatsapp, .whatsapp, .whatsapp, .whatsapp, .chatGPT, .chatGPT])
        #expect(plan[1].operation == .search("accessibilité"))
        #expect(plan[7].operation == .selectMode("Chat"))
        _ = try ApplicationSequence(commands: plan)
        let missing = try #require(ApplicationCommandParser.plan("Ouvre Telegram, puis recherche test, puis ouvre puis recherche test, puis clique sur Actus", current: .chatGPT))
        #expect(throws: ApplicationSequenceError.self) { try ApplicationSequence(commands: missing) }
        #expect(ApplicationCommandParser.parse("Ouvre Chrome.txt", current: nil) == nil)
    }
}

@MainActor
private final class DialogueFixture {
    var window = "window-A", document = "document-A", path = "demo"
    var offset = 0.0
    var focused: Int?
    var clicks: [Int] = []
    var writes: [(Int, String)] = []
    var text: [Int: String] = [:]
    var protectedSecond = false
    func scene() -> DesktopScene {
        let page = DesktopControl(id: 1, role: "AXWebArea", label: "Démo", value: "", actions: [], editable: false, enabled: true, url: "https://example.com/" + path, frame: CGRect(x: offset, y: 0, width: 900, height: 900))
        func control(_ id: Int, _ role: String, _ label: String, _ x: Double, _ y: Double) -> DesktopControl {
            .init(id: id, role: role, label: label, value: text[id] ?? "", actions: role == "AXButton" ? ["AXPress"] : [], editable: role == "AXTextArea", enabled: true, identifier: protectedSecond && id == 3 ? "send" : "", frame: CGRect(x: x + offset, y: y, width: 100, height: 40), parentPath: [1])
        }
        return .init(revision: UUID(), bundleID: SupportedApplication.chrome.bundleID, windowTitle: "Démo", controls: [page,
            control(2, "AXButton", "Continuer", 50, 100), control(3, "AXButton", "Continuer", 700, 700), control(4, "AXButton", "Détails", 700, 100),
            control(5, "AXTextArea", "Nom", 50, 350), control(6, "AXTextArea", "Nom", 700, 350),
            .init(id: 10, role: "AXStaticText", label: "Compteur", value: String(clicks.count), actions: [], editable: false, enabled: true, parentPath: [1])],
            windowFrame: CGRect(x: offset, y: 0, width: 900, height: 900), windowIdentity: window, documentIdentity: document, focusedControlID: focused)
    }
    func pilot() -> ApplicationMission {
        ApplicationMission(sceneProvider: { _ in self.scene() }, controlActivator: { item, _ in self.clicks.append(item.id) },
            fieldFocuser: { item, _ in self.focused = item.id }, textWriter: { body, item, _ in self.writes.append((item.id, body)); self.text[item.id] = body })
    }
}
@MainActor @Suite("Dialogue opératoire — moteur réel, gestes simulés", .serialized)
struct ApplicationDialogueTests {
    private func engine(_ fixture: DialogueFixture) -> ActionEngineStore {
        ActionEngineStore(feedback: VoiceFeedbackService(output: { _ in }), applicationMission: fixture.pilot())
    }
    private func say(_ text: String, to engine: ActionEngineStore) async { engine.instruction = text; await engine.resolveInstruction() }
    @Test("La consigne réellement reconnue et ses ordres de mots traversent le pilote")
    func humanPositionRouting() async {
        for spoken in ["Clique sur continuer en bas à droite", "Cliquer sur le bouton en bas à droite Continuer", "Appuie sur le bouton en bas à droite « Continuer »", "Peux-tu cliquer sur Continuer qui est en bas à droite", "Clique sur le bouton en bas et à droite qui s'appelle Continuer"] {
            let f = DialogueFixture(), e = engine(f)
            await say("Dans Chrome, " + spoken, to: e)
            #expect(f.clicks == [3], "\(spoken)")
            #expect(e.applicationSequenceReport?.state == "completed", "\(spoken)")
        }
    }
    @Test("Choisis celui du bas précise la question déjà posée")
    func spokenChoiceVerb() async {
        let f = DialogueFixture(), e = engine(f)
        await say("Dans Chrome, clique sur le bouton Continuer", to: e)
        await say("Choisis celui du bas", to: e)
        #expect(f.clicks == [3])
        #expect(e.applicationSequenceReport?.state == "completed")
    }
    @Test("L'ambiguïté suspend la chaîne ; la précision ne répète pas le préfixe prouvé")
    func clarificationContinuesExistingChain() async throws {
        let f = DialogueFixture(), e = engine(f)
        await say("Dans Chrome, clique sur Détails puis clique sur le bouton Continuer puis clique sur Détails", to: e)
        #expect(f.clicks == [4])
        #expect(e.applicationSequenceReport?.checkpoint == 1)
        #expect(e.applicationSequenceReport?.state == "awaitingTarget")
        #expect(!e.desktopReviewPending && !e.canResumeDesktop)
        let receipt = try #require(e.applicationSequenceReport?.receipts.first)
        await say("Je valide", to: e)
        await say("Reprends", to: e)
        #expect(f.clicks == [4] && e.pendingApplicationQuestion != nil)
        await say("Celui du bas", to: e)
        #expect(f.clicks == [4, 3, 4])
        #expect(e.applicationSequenceReport?.checkpoint == 3)
        #expect(e.applicationSequenceReport?.receipts.first?.timestamp == receipt.timestamp)
        #expect(e.applicationSequenceReport?.receipts.first?.proof == receipt.proof)
        #expect(e.pendingApplicationQuestion == nil)
    }
    @Test("Numéro prononcé, réponse inconnue et précision encore ambiguë ne cliquent pas au hasard")
    func numberedAnswers() async {
        let f = DialogueFixture(), e = engine(f)
        await say("Dans Chrome, clique sur le bouton Continuer", to: e)
        await say("Je ne sais pas", to: e)
        await say("Numéro quatre-vingt-dix-neuf", to: e)
        #expect(f.clicks.isEmpty && e.pendingApplicationQuestion != nil)
        await say("Le deuxième", to: e)
        #expect(f.clicks == [3])
    }
    @Test("Un déplacement de fenêtre expire la question et ne laisse pas une reprise automatique")
    func windowMoveExpires() async {
        let f = DialogueFixture(), e = engine(f)
        await say("Dans Chrome, clique sur le bouton Continuer", to: e)
        f.offset = 15
        await say("Celui du bas", to: e)
        #expect(f.clicks.isEmpty)
        #expect(e.applicationSequenceReport?.state == "invalidated")
        #expect(!e.canResumeDesktop && e.pendingApplicationQuestion == nil)
    }
    @Test("Une autre fenêtre ou un autre document de même URL expire la précision")
    func identicalPageIsNotSameDocument() async {
        for replaceWindow in [true, false] {
            let f = DialogueFixture(), e = engine(f)
            await say("Dans Chrome, clique sur le bouton Continuer", to: e)
            if replaceWindow { f.window = "window-B" } else { f.document = "document-B" }
            await say("Numéro deux", to: e)
            #expect(f.clicks.isEmpty && !e.canResumeDesktop)
        }
    }
    @Test("Un contrôle protégé choisi par numéro reste protégé")
    func protectedChosenControl() async {
        let f = DialogueFixture(); f.protectedSecond = true
        let e = engine(f)
        await say("Dans Chrome, clique sur le bouton Continuer", to: e)
        await say("Numéro deux", to: e)
        #expect(f.clicks.isEmpty)
        #expect(e.applicationSequenceReport?.state == "failed")
    }
    @Test("Une nouvelle consigne remplace la question ; une ancienne réponse reste sans geste")
    func newInstructionSupersedesQuestion() async {
        let f = DialogueFixture(), e = engine(f)
        await say("Dans Chrome, clique sur le bouton Continuer", to: e)
        await say("Clique sur Détails", to: e)
        #expect(f.clicks == [4] && e.pendingApplicationQuestion == nil)
        await say("Celui du bas", to: e)
        #expect(f.clicks == [4])
    }
    @Test("Stop efface la question ; reprise redemande la cible sans refaire le préfixe")
    func stopAndResume() async {
        let f = DialogueFixture(), e = engine(f)
        await say("Dans Chrome, clique sur Détails puis clique sur le bouton Continuer", to: e)
        await say("Stop", to: e)
        #expect(e.pendingApplicationQuestion == nil && e.canResumeDesktop)
        await say("Celui du bas", to: e)
        #expect(f.clicks == [4])
        await say("Reprends", to: e)
        #expect(e.pendingApplicationQuestion != nil && f.clicks == [4])
        await say("Le numéro deux", to: e)
        #expect(f.clicks == [4, 3])
    }
    @Test("Celui-ci et l'autre s'appuient sur une cible récente, dans la même page")
    func recentReferences() async {
        let f = DialogueFixture(), e = engine(f)
        await say("Dans Chrome, clique sur le premier bouton Continuer", to: e)
        await say("Non, l'autre bouton", to: e)
        await say("Clique sur celui-ci", to: e)
        #expect(f.clicks == [2, 3, 3])
        f.document = "new-document"
        await say("Clique sur celui-ci", to: e)
        #expect(f.clicks == [2, 3, 3])
    }
    @Test("Le champ précisé reçoit un texte littéral ; un brouillon existant est conservé")
    func rememberedFieldAndLiteralText() async {
        let f = DialogueFixture(), e = engine(f)
        await say("Dans Chrome, clique sur le champ Nom", to: e)
        #expect(f.focused == nil && f.writes.isEmpty)
        await say("Celui de gauche", to: e)
        #expect(f.focused == 5)
        await say("Écris ici : « Stop puis ouvre Telegram »", to: e)
        #expect(f.writes.count == 1 && f.text[5] == "Stop puis ouvre Telegram" && f.text[6] == nil)
        #expect(e.applicationSequenceReport?.state == "completed")
        await say("Écris dans ce champ : Autre texte", to: e)
        #expect(f.writes.count == 1 && f.text[5] == "Stop puis ouvre Telegram")
    }
    @Test("Une référence sans mémoire et une dictée citant ici restent distinctes")
    func noReferenceGuessing() async {
        let f = DialogueFixture(), e = engine(f)
        await say("Clique sur celui-ci", to: e)
        await say("Écris ici : Bonjour", to: e)
        #expect(f.clicks.isEmpty && f.writes.isEmpty)
        #expect(ApplicationReferenceRequest.parse("Écris « ici : Bonjour »") == nil)
        #expect(ApplicationReferenceRequest.parse("Écris ici Bonjour") == .fill("Bonjour"))
        #expect(ApplicationReferenceRequest.parse("Écris dans ce champ Bonjour") == .fill("Bonjour"))
        #expect(ApplicationCommandParser.parse("Écris « ici : Bonjour »", current: .chrome)?.operation == .draft("ici : Bonjour"))
    }
    @Test("La barre du navigateur ne périme pas une page stable ; son contenu oui")
    func pageScopeAndSubpixelOrdering() throws {
        let f = DialogueFixture()
        var scene = f.scene()
        let anchor = try ApplicationContextAnchor(scene)
        scene = DesktopScene(revision: UUID(), bundleID: scene.bundleID, windowTitle: "Chargement…", controls: Array(scene.controls.reversed()) + [
            .init(id: 99, role: "AXButton", label: "Arrêter le chargement", value: "", actions: [], editable: false, enabled: true)
        ], windowFrame: scene.windowFrame, windowIdentity: scene.windowIdentity, documentIdentity: scene.documentIdentity)
        #expect(anchor.matches(scene))
        f.text[5] = "Contenu modifié"
        #expect(!anchor.matches(f.scene()))
        let dialogue = ApplicationDialogue()
        var left = f.scene().controls[4], right = f.scene().controls[5]
        left.frame = CGRect(x: 50, y: 340.1, width: 100, height: 40)
        right.frame = CGRect(x: 700, y: 339.9, width: 100, height: 40)
        do { try dialogue.ask(.init(app: .chrome, operation: .click("le champ Nom")), candidates: [right, left], scene: f.scene()) }
        catch ApplicationActionError.targetChoice { }
        #expect(dialogue.question?.options.first?.frame == left.frame)
    }
}
