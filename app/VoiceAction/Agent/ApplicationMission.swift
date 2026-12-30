import AppKit
import PeekabooAutomationKit

@MainActor
final class ApplicationMission {
    private let runtime = DesktopRuntime(allowedBundleIDs: ApplicationInstallation.allowedBundles)
    private(set) var current: SupportedApplication?
    let dialogue = ApplicationDialogue()
    var onContextInvalidated: ((String) -> Void)?
    private var activationMonitor: ApplicationActivationMonitor?
    private let sceneProvider: ((SupportedApplication) async throws -> DesktopScene)?
    private let controlActivator: ((DesktopControl, DesktopScene) async throws -> Void)?
    private let fieldFocuser: ((DesktopControl, DesktopScene) async throws -> Void)?
    private let textWriter: ((String, DesktopControl, DesktopScene) async throws -> Void)?
    private let targetMemory: ApplicationTargetMemory
    private var lastClick: (request: String, item: DesktopControl, scene: DesktopScene, pressed: Bool, rejected: Bool)?
    var visualEffectVerifier: ((String, DesktopControl, DesktopScene, DesktopScene) async throws -> Bool)?
    var memorySummary: String {
        guard var text = try? targetMemory.statistics().summary else { return "Mémoire : lecture impossible ; aucune connaissance utilisée." }
        if let aside = targetMemory.quarantined { text += " · ancien fichier illisible mis de côté : \(aside.lastPathComponent)" }
        if let top = try? targetMemory.recurringFailures().first {
            let app = SupportedApplication.allCases.first { $0.bundleID == top.bundle }?.name ?? top.bundle
            text += " · échec récurrent : \(top.reason) ×\(top.count) (\(app))"
        }
        return text
    }
    /// Cause d'un échec sans contenu : garde-fou (fichier:ligne) ou nature de l'erreur.
    static func failureReason(_ error: Error) -> String {
        let text = error.localizedDescription
        if let r = text.range(of: #"[A-Za-z]+\.swift:\d+"#, options: .regularExpression) { return String(text[r]) }
        // première phrase du message, sans les noms cités ni les nombres (aucun contenu personnel)
        var sentence = text.replacingOccurrences(of: #"«[^»]*»|“[^”]*”|"[^"]*"|\d+"#, with: "…", options: .regularExpression)
        if let end = sentence.firstIndex(where: { ".;:!?".contains($0) }) { sentence = String(sentence[..<end]) }
        sentence = String(sentence.trimmingCharacters(in: .whitespaces).prefix(70))
        if let label = Mirror(reflecting: error).children.first?.label { return String(describing: type(of: error)) + "." + label + (sentence.isEmpty ? "" : " — " + sentence) }
        return String(describing: type(of: error)) + "." + String(describing: error).prefix(40)
    }
    var onPerception: ((DesktopScene, PeekabooAutomationKit.OCRTextResult) -> Void)?
    private(set) var visibleSpeechNames: [String] = []
    private var perceivedCapture: ScreenCapture?
    /// 11/12 : les yeux du cerveau d'Ana ; remplaçables par un essai (sinon : le vrai, sur 127.0.0.1:8191)
    var brainVision: BrainVision?
    /// 11/12 (D41) : chercher et joindre un document ; remplaçables par un essai.
    var attachmentFinder: AttachmentFinder?
    var fileAttacher: ((URL, DesktopControl, DesktopScene) async throws -> Void)?
    /// Les documents joints au message en cours : leur nom est lu à voix haute avant l'envoi (D31, D41), dans CETTE fenêtre.
    var attachedFiles: [String] = []
    var attachedWindow: String?
    /// Le montant dit à Alex et accepté ; relu juste avant le clic (relecture à froid du 11/12).
    private var approvedPayment: Decimal?
    /// Une capture donnée par un essai (le vrai pilote capture l'écran lui-même : perceivedCapture).
    var brainVisionCapture: ScreenCapture?
    /// Dernière navigation : l'attente « nom pas encore affiché » ne vaut que juste après.
    private var lastNavigation: Date?
    /// Cible désignée par une IA (« #12 » d'une scène compacte) : consommée au prochain clic
    /// de ce nom dans cette app. Le contrôle doit être retrouvé IDENTIQUE (rôle, nom,
    /// identifiant, cadre), sinon refus — jamais un voisin.
    private var pinned: (app: SupportedApplication, label: String, reference: ApplicationControlReference)?
    func pin(_ app: SupportedApplication, label: String, reference: ApplicationControlReference) { pinned = (app, label, reference) }
    var onLocalVisualSelection: ((String,LocalVisualTargetSelector.Selection) -> Void)?
    var onQwenVisualSelection: ((QwenVisualTargetSelector.Measurement) -> Void)?
    private let qwen: QwenVisualTargetSelector
    /// Injecté uniquement par le banc synthétique autorisé, jamais par défaut.
    var visualSelector: ((String, DesktopScene, ScreenCapture) async throws -> Int?)?
    init(sceneProvider: ((SupportedApplication) async throws -> DesktopScene)? = nil,
         controlActivator: ((DesktopControl, DesktopScene) async throws -> Void)? = nil,
         fieldFocuser: ((DesktopControl, DesktopScene) async throws -> Void)? = nil,
         textWriter: ((String, DesktopControl, DesktopScene) async throws -> Void)? = nil,
         targetMemory: ApplicationTargetMemory? = nil,
         qwen: QwenVisualTargetSelector? = nil) {
        self.sceneProvider = sceneProvider; self.controlActivator = controlActivator
        self.fieldFocuser = fieldFocuser; self.textWriter = textWriter
        // Les contrôles simulés des tests ne polluent jamais la mémoire humaine.
        // « --memoire-essais » (lancement d'essais, Lia 28/11) : mémoire à part, vide à chaque lancement
        // et effacée à la fermeture ; la vraie mémoire n'est ni lue ni polluée par les essais.
        self.targetMemory = targetMemory ?? ApplicationTargetMemory(temporary: sceneProvider != nil || CommandLine.arguments.contains("--memoire-essais"))
        self.qwen=qwen ?? QwenVisualTargetSelector()
        if sceneProvider == nil {
            activationMonitor = ApplicationActivationMonitor(center: NSWorkspace.shared.notificationCenter) { [weak self] bundle in
                guard let self, bundle != Bundle.main.bundleIdentifier else { return }
                // l'app de l'IA qui pilote passe devant : ce n'est pas un changement de contexte humain
                if self.assistantDriven && DesktopRuntime.knownControllers.contains(bundle) { return }
                let anchors = [self.dialogue.question?.command.app, self.dialogue.referenceApp, self.dialogue.fieldApp].compactMap { $0 }
                guard !anchors.isEmpty, anchors.contains(where: { self.effectiveBundle($0) != bundle }) else { return }
                self.dialogue.clear()
                self.onContextInvalidated?("Une autre application est devenue active. Redonne ta consigne en nommant la cible.")
            }
        }
    }
    func cancel() { runtime.cancel(); dialogue.clear(); perceivedCapture = nil; visibleSpeechNames = []; lastClick = nil }
    func reviewLastClick(accepted: Bool) throws -> ProcedureProof {
        guard let lastClick, lastClick.pressed else { throw ApplicationActionError.notExecuted("Aucun clic exécuté récent n'attend cet apprentissage.") }
        try targetMemory.recordTarget(lastClick.request, item: lastClick.item, scene: lastClick.scene,
                                    effect: accepted ? "human_confirmed" : nil, rejected: !accepted)
        updateSpeechNames(lastClick.scene)
        return .init(summary: accepted ? "Le geste confirmé est appris et sera retrouvé sur une observation fraîche." : "Cette association est écartée de la mémoire ; elle ne sera pas rejouée comme un geste appris.",
                     facts: ["effect": accepted ? "memory_human_confirmed" : "memory_rejected"])
    }
    func rememberName(_ request: ApplicationMemoryRequest) async throws -> ProcedureProof {
        guard let app = dialogue.referenceApp ?? current else { throw ApplicationActionError.notExecuted("Désigne d'abord un contrôle dans une application.") }
        let scene: DesktopScene
        // Oublier un nom ne pilote aucun contrôle : une lecture de la page
        // suffit, même quand le panneau est au premier plan. Apprendre reste
        // lié au contrôle choisi et à son contexte strict.
        if case .forget = request { scene = try await inspectionSnapshot(app) }
        else if let anchor = dialogue.referenceAnchor { scene = try await contextScene(app, anchor: anchor) }
        else { scene = try await snapshot(app) }
        switch request {
        case .learn(let name):
            let item = try dialogue.teachingTarget(in: scene)
            try targetMemory.learn(name, item: item, scene: scene)
            updateSpeechNames(scene)
            return .init(summary: "Nom « \(name) » mémorisé localement pour ce contrôle dans \(app.name). Tu peux dire clique sur \(name).", facts: ["effect": "semantic_name_saved", "cloud_tokens": "0"])
        case .forget(let name):
            let removed = try targetMemory.forget(name, scene: scene)
            updateSpeechNames(scene)
            return .init(summary: removed ? "Nom « \(name) » oublié pour cette page et cette application." : "Aucun nom « \(name) » mémorisé ici.", facts: ["effect": "semantic_name_removed", "cloud_tokens": "0"])
        }
    }
    private func clickCandidates(_ label: String, scene: DesktopScene) throws -> [DesktopControl] {
        // un nom enseigné par l'humain prime ; il ne passe pas par l'exclusion
        if let learned = try targetMemory.recall(label, scene: scene) { return learned }
        // 18/10 : un nom vraiment présent à l'écran passe avant la mémoire — sinon une erreur
        // apprise (« Principale » → Main menu) se répète avec assurance
        if ApplicationControlDescription.parse(label) == nil,
           let direct = try? ApplicationTargetResolver.namedCandidates(label, scene: scene, exactOnly: true), direct.count == 1 {
            return direct
        }
        if let learned = try targetMemory.recallVerified(label, scene: scene) { return learned }
        let found: [DesktopControl]
        if let current, let candidates = ApplicationConversationTarget.candidates(label, app: current, scene: scene) { found = candidates }
        else { found = try ApplicationTargetResolver.clickCandidates(label, scene: scene) }
        // Ne pas reproduire une erreur : une cible déjà écartée pour cette demande est retirée.
        let kept = targetMemory.withoutExcluded(label, found, scene: scene)
        if kept.isEmpty, let first = found.first, let ex = try targetMemory.exclusion(label, item: first, scene: scene) {
            throw ApplicationActionError.clarification(Self.excludedMessage(label, first, ex))
        }
        return kept
    }
    static func excludedMessage(_ label: String, _ item: DesktopControl, _ ex: ApplicationTargetMemory.Experience) -> String {
        let why = ex.failures > 0 ? "a été écarté" : "n'a donné aucun effet prouvé (\(ex.uncertain ?? 0) fois)"
        return "Pour « \(label) », « \(item.label) » \(why) ici : je ne le refais pas seul. Donne un nom plus précis, ou dis « oublie la cible \(label) » pour que je réessaie."
    }
    private func recoverVisibleText(_ scene: DesktopScene) async throws -> DesktopScene {
        // Une page web peut bouger pendant l'OCR : 3 lectures avant d'abandonner (16/10, Drive).
        var current = scene
        for attempt in 1...3 {
            do { return try await recoverVisibleTextOnce(current) }
            catch ApplicationActionError.notExecuted(let why) where attempt < 3 && why.contains("pendant sa lecture visuelle") {
                current = try await reobserve(current)
            }
        }
        return try await recoverVisibleTextOnce(current)
    }
    private func recoverVisibleTextOnce(_ scene: DesktopScene) async throws -> DesktopScene {
        let scene = try await settledPerception(scene)
        let anchor = try ApplicationPerceptionAnchor(scene)
        let info = try await captureInfo(scene)
        let capture = try await ScreenCaptureService().captureFrontmostWindow(matching: info)
        let pixels = try await ApplicationPerception().read(capture, scene: scene)
        onPerception?(scene, pixels)
        let fresh = try await reobserve(scene)
        guard anchor.matches(fresh) else { throw ApplicationActionError.notExecuted("La page a changé pendant sa lecture visuelle. Redonne ta consigne.") }
        perceivedCapture = capture
        let enriched = ApplicationPerception.enrich(fresh, result: pixels)
        updateSpeechNames(enriched)
        return enriched
    }
    /// Un menu peut annoncer son expansion avant d'avoir dessiné son contenu.
    /// Attendre une courte stabilité des contrôles avant de photographier.
    /// Même site (schéma + hôte) : une redirection interne, pas une autre page.
    nonisolated static func sameSite(_ a: String?, _ b: String?) -> Bool {
        guard let a = a.flatMap(URL.init(string:)), let b = b.flatMap(URL.init(string:)),
              let ha = a.host?.lowercased(), let hb = b.host?.lowercased() else { return false }
        return ha == hb && a.scheme?.lowercased() == b.scheme?.lowercased()
    }

    /// Refus « la cible a changé » levé avant tout envoi d'événement : rejouable sans risque.
    static func retryablePress(_ error: Error) -> Bool {
        if case DesktopRuntimeError.changedTarget = error { return true }
        if case ApplicationActionError.notExecuted(let why) = error {
            return why.contains("a changé") || why.contains("relire l'interface")
        }
        return false
    }
    private func settledPerception(_ scene: DesktopScene) async throws -> DesktopScene {
        // Navigateur : une page qui vient de s'ouvrir (Drive, Gmail) charge plusieurs secondes.
        let budget = [SupportedApplication.chrome.bundleID, SupportedApplication.firefox.bundleID, SupportedApplication.safari.bundleID].contains(scene.bundleID) ? 5.0 : 1.8
        let deadline = Date().addingTimeInterval(budget), start = Date()
        let window = scene.windowIdentity
        var page = ApplicationContextAnchor.primaryPage(scene)?.url
        var current = scene, stableSince = Date()
        while Date() < deadline {
            try await Task.sleep(for: .milliseconds(125))
            let fresh = try await reobserve(current)
            let freshPage = ApplicationContextAnchor.primaryPage(fresh)?.url
            guard fresh.windowIdentity == window, fresh.bundleID == scene.bundleID,
                  fresh.windowFrame == scene.windowFrame,
                  freshPage == page || Self.sameSite(page, freshPage) else {
                throw ApplicationActionError.notExecuted("La fenêtre ou la page a changé pendant sa stabilisation. Redonne la consigne.")
            }
            // 16/10 : Gmail passe de mail.google.com à …/mail/u/0/#inbox pendant son chargement.
            // Même site, même fenêtre : c'est la page qui finit de s'ouvrir → repartir à zéro.
            if freshPage != page { page = freshPage; stableSince = Date() }
            if !(try ApplicationPerceptionAnchor(current)).matches(fresh) { stableSince = Date() }
            current = fresh
            if Date().timeIntervalSince(start) >= 0.375, Date().timeIntervalSince(stableSince) >= 0.25 { return current }
        }
        throw ApplicationActionError.notExecuted("Les contrôles continuent de changer. Attends la fin du chargement puis redonne la consigne.")
    }
    private func updateSpeechNames(_ scene: DesktopScene) {
        visibleSpeechNames = ((try? targetMemory.speechNames(in: scene)) ?? []) + scene.controls.filter { c in
            c.enabled && ["AXButton", "AXMenuButton", "AXLink", "AXTab", "AXPopUpButton"].contains(c.role)
                && c.frame.map { scene.windowFrame?.contains(CGPoint(x:$0.midX,y:$0.midY)) == true } == true
        }.flatMap { $0.visibleText.isEmpty ? [$0.label] : $0.visibleText }.filter { !$0.isEmpty && $0.count <= 70 }
    }
    private func contextScene(_ app: SupportedApplication, anchor: ApplicationContextAnchor) async throws -> DesktopScene {
        do {
            if sceneProvider == nil, NSWorkspace.shared.frontmostApplication?.bundleIdentifier == Bundle.main.bundleIdentifier {
                try await runtime.activateContextWindow(anchor.window)
            }
            return try await snapshot(app)
        }
        catch { dialogue.clear(); throw ApplicationActionError.notExecuted("La fenêtre de travail n'est plus active. Redonne ta consigne en nommant l'application.") }
    }
    func answerTarget(_ text: String) async throws -> Bool {
        guard let q = dialogue.question else { return false }
        return try dialogue.answer(text, scene: await contextScene(q.command.app, anchor: q.anchor))
    }
    func referenceCommand(_ request: ApplicationReferenceRequest) async throws -> ApplicationCommand {
        let anchor: ApplicationContextAnchor?, app: SupportedApplication?
        if case .fill = request { anchor = dialogue.fieldAnchor; app = dialogue.fieldApp }
        else { anchor = dialogue.referenceAnchor; app = dialogue.referenceApp }
        guard let anchor, let app else { throw ApplicationActionError.notExecuted("Aucune cible récente ne correspond. Nomme le contrôle ou le champ.") }
        return try dialogue.reference(request, scene: await contextScene(app, anchor: anchor))
    }
    func snapshot(_ app: SupportedApplication) async throws -> DesktopScene {
        let scene = try await observe(app)
        if app == .chatGPT && effectiveBundle(app) == SupportedApplication.chrome.bundleID && !isChatGPTPage(scene) {
            throw ApplicationActionError.clarification("La fenêtre Chrome active n'est pas la page ChatGPT. Ouvre ChatGPT avant de l'observer.")
        }
        return scene
    }
    /// Lecture indépendante des preuves, même si le panneau de contrôle a
    /// repris le premier plan. Les gestes conservent leurs gardes de premier plan.
    func inspectionSnapshot(_ app: SupportedApplication) async throws -> DesktopScene {
        if sceneProvider != nil { return try await snapshot(app) }
        return try runtime.observe(bundleID: effectiveBundle(app))
    }

    func run(_ command: ApplicationCommand, progress: @escaping (String) -> Void) async throws -> ProcedureProof {
        lastClick = nil
        do {
            let proof = try await perform(command, progress: progress)
            do { try targetMemory.recordAction(command, status: "verified") }
            catch { progress("Le geste est vérifié, mais la mémoire n'a pas pu être enregistrée : " + error.localizedDescription) }
            progress(memorySummary)
            return proof
        } catch {
            progress("Diagnostic du geste : " + error.localizedDescription)
            if let lastClick, lastClick.pressed { try? targetMemory.recordTarget(lastClick.request, item: lastClick.item, scene: lastClick.scene, effect: nil, rejected: lastClick.rejected) }
            try? targetMemory.recordAction(command, status: "failed", reason: Self.failureReason(error))
            progress(memorySummary)
            throw error
        }
    }
    private func perform(_ command: ApplicationCommand, progress: @escaping (String) -> Void) async throws -> ProcedureProof {
        // contrôle de sécurité du 11/12 : un « oui » gardé ne survit qu'à un nouvel essai du MÊME clic
        if case .click = command.operation {} else { unusedYes = nil; approvedPayment = nil }
        defer { perceivedCapture = nil }
        let app = command.app
        if case .unsupported(let reason) = command.operation { throw ApplicationActionError.clarification(reason) }
        // D31 : dans une messagerie, un retour à la ligne tapé peut envoyer le message sans passer par le clic gardé
        if assistantDriven, [.whatsapp, .telegram].contains(app), let typed = Self.typedText(command.operation),
           typed.contains(where: { $0 == "\n" || $0 == "\r" || $0 == "\u{2028}" || $0 == "\u{2029}" }) {
            throw ApplicationActionError.notExecuted("Dans \(app.name), un retour à la ligne pourrait envoyer le message sans ton accord : écris-le sur une seule ligne. Rien n'a été tapé.")
        }
        if case .close = command.operation {
            try await runtime.closeApplication(effectiveBundle(app))
            if current == app { current = nil }
            return .init(summary: "\(app.name) fermée.", facts: ["app": effectiveBundle(app), "state": "terminated"])
        }
        progress("Ouvrir et observer \(app.name)…")
        let bundleID = effectiveBundle(app)
        if sceneProvider == nil {
            guard ApplicationInstallation.resolve(app) != nil else { throw ApplicationActionError.notExecuted("L'application Mac \(app.name) n'est pas installée. Aucune page Web ouverte à sa place.") }
            try await runtime.openApplication(bundleID)
        }
        var initial = try await observe(app)
        if app == .firefox && ApplicationTargetResolver.firefoxDefaultPrompt(initial) {
            progress("Fermer le rappel Firefox avec Plus tard…")
            let later = try ApplicationTargetResolver.named("Plus tard", scene: initial)
            try await runtime.press(controlID: later.id, in: initial)
            initial = try await waitFor(app, description: "Le rappel Firefox n'a pas laissé apparaître sa navigation.") {
                !ApplicationTargetResolver.firefoxDefaultPrompt($0) && $0.controls.contains { $0.textInput }
            }
        }
        current = app
        updateSpeechNames(initial)
        switch command.operation {
        case .open:
            return .init(summary: "\(app.name) ouverte ; fenêtre « \(initial.windowTitle) » observée.", facts: ["app": effectiveBundle(app), "window": initial.windowTitle])
        case .navigate(let url):
            guard app.browser else { throw ApplicationActionError.clarification("La navigation par adresse est disponible dans Chrome, Firefox et Safari.") }
            // une adresse d'ajout au panier (« /cart/add?id=… ») est une étape d'achat comme le bouton (relecture du 06/12)
            try await confirmPurchaseIfNeeded([url.absoluteString], app: app, progress: progress)
            lastNavigation = Date()
            let previousPage = ApplicationContextAnchor.primaryPage(initial)?.url
            let previousDocument = initial.documentIdentity
            let arrived: (DesktopScene) -> Bool = {
                ApplicationTargetResolver.navigationProof($0, url: url)
                    || ApplicationTargetResolver.homeRedirectProof($0, url: url, previous: previousPage, previousDocument: previousDocument)
            }
            let sent = !ApplicationTargetResolver.navigationProof(initial, url: url)
            if sent { try await runtime.openURL(url, bundleID: app.bundleID) }
            do {
                let description = "La page n'a pas pu être vérifiée dans \(app.name)."
                do { _ = try await waitFor(app, description: description, timeout: 3) { arrived($0) } }
                catch ApplicationActionError.noEvidence {
                    // L'adresse exacte n'est pas venue en 3 s. Si notre navigation a amené une AUTRE page du même site,
                    // c'est une redirection du site : arrivé, en disant où.
                    if sent, let seen = try? await observe(app),
                       let landed = ApplicationTargetResolver.sameSiteRedirect(seen, url: url, previous: previousPage, previousDocument: previousDocument) {
                        return .init(summary: "Page \(landed.host ?? "") ouverte dans \(app.name) ; le site a renvoyé vers \(landed.path.isEmpty ? "/" : landed.path).",
                                     facts: ["app": effectiveBundle(app), "url": landed.absoluteString, "requested_url": url.absoluteString, "redirected": "true"])
                    }
                    // 28/11, mesuré : Chrome lancé à froid charge la page AVANT que VoiceAction active son
                    // accessibilité, et ne l'expose alors jamais (rien en 45 s) ; un rechargement l'expose en
                    // ~2 s. Seulement quand AUCUNE page n'est exposée, juste après NOTRE navigation : recharger
                    // une fois l'onglet (⌘R), puis vérifier l'adresse comme avant.
                    if let seen = try? await observe(app), !seen.controls.contains(where: { $0.role == "AXWebArea" }) {
                        progress("\(app.name) n'expose pas encore la page ; rechargement de l'onglet…")
                        try runtime.key(15, flags: .maskCommand, in: seen)
                    }
                    _ = try await waitFor(app, description: description) { arrived($0) }
                }
            }
            catch ApplicationActionError.noEvidence(let why) {
                // Dire CE QUI a été vu (hôte + chemin, sans paramètres) au lieu d'un refus muet.
                let seen = (try? await observe(app)).flatMap { ApplicationContextAnchor.primaryPage($0)?.url }
                let shown = seen.flatMap(URL.init(string:)).map { "\($0.host ?? "?")\($0.path)" } ?? "aucune page principale unique exposée"
                throw ApplicationActionError.noEvidence(why + " [attendu \(url.host ?? "")\(url.path), vu \(shown)]")
            }
            return .init(summary: "Page \(url.host ?? "") ouverte et adresse vérifiée dans \(app.name).", facts: ["app": effectiveBundle(app), "url": url.absoluteString])
        case .searchPage(let query):
            guard app.browser else { throw ApplicationActionError.clarification("La recherche dans la page est disponible dans un navigateur.") }
            // pas de repli silencieux sur Google : « cherche jazz sur YouTube » ne doit pas finir ailleurs en disant « fait »
            guard let field = ApplicationTargetResolver.pageSearchField(initial) else {
                throw ApplicationActionError.notExecuted("Je ne trouve pas de champ de recherche dans cette page. Aucune recherche lancée ; ouvre d'abord le site, ou dis seulement « recherche \(query) » pour chercher sur le Web.")
            }
            let beforeURL = ApplicationContextAnchor.primaryPage(initial)?.url ?? "", beforeTitle = initial.windowTitle
            // Le champ de recherche d'un site s'agrandit ou ouvre des suggestions dès qu'il prend le focus : son cadre
            // change. Le retrouver par ce qu'il est (LE champ de recherche de la page, même nom), pas par son cadre.
            progress("Recherche « \(query) » dans le champ « \(field.label.prefix(40)) » de la page…")
            var scene = initial, item = field
            for attempt in 0..<3 {
                do { try await runtime.enterText(query, controlID: item.id, in: scene, replaceExisting: true); break }
                catch DesktopRuntimeError.changedTarget {
                    guard attempt < 2 else { throw DesktopRuntimeError.changedTarget }
                    try await Task.sleep(for: .milliseconds(250))
                    scene = try await observe(app)
                    // Wikipédia remplace son champ par un autre (autre rôle) dès qu'il prend le focus : reprendre LE champ
                    // de recherche de la page tel qu'il est maintenant, sur la même page.
                    guard let again = ApplicationTargetResolver.pageSearchField(scene),
                          ApplicationContextAnchor.primaryPage(scene)?.url == beforeURL else {
                        throw ApplicationActionError.notExecuted("Le champ de recherche de la page a disparu avant la saisie. Aucune recherche lancée.")
                    }
                    item = again
                }
            }
            let ready = try await waitFor(app, description: "Le texte de la recherche n'a pas pu être relu dans le champ de la page.") { live in
                ApplicationTargetResolver.pageSearchField(live)?.value == query
            }
            // Le champ bouge encore (il s'élargit, ses suggestions s'ouvrent) : valider sur une lecture stable, 4 essais.
            var submitScene = ready
            for attempt in 0..<4 {
                guard let live = ApplicationTargetResolver.pageSearchField(submitScene), live.value == query else { throw DesktopRuntimeError.changed() }
                do { try await runtime.submitSearch(controlID: live.id, in: submitScene); break }
                catch DesktopRuntimeError.changedTarget {
                    guard attempt < 3 else { throw DesktopRuntimeError.changedTarget }
                    try await Task.sleep(for: .milliseconds(350))
                    submitScene = try await observe(app)
                }
            }
            let after = try await waitFor(app, description: "La recherche a été lancée dans la page, mais ni l'adresse ni le titre n'ont changé.", timeout: 8) {
                (ApplicationContextAnchor.primaryPage($0)?.url ?? beforeURL) != beforeURL || $0.windowTitle != beforeTitle
            }
            return .init(summary: "Recherche « \(query) » lancée dans le champ de recherche de la page ; page changée (\(after.windowTitle.prefix(60))).",
                         facts: ["app": effectiveBundle(app), "effect": "page_search_submitted", "title": String(after.windowTitle.prefix(120)),
                                 "url": ApplicationContextAnchor.primaryPage(after)?.url ?? ""])
        case .search(let query) where app.browser:
            var components = URLComponents(string: "https://www.google.com/search")!
            components.queryItems = [.init(name: "q", value: query)]
            return try await run(.init(app: app, operation: .navigate(components.url!)), progress: progress)
        case .search(let query):
            var scene = initial
            if app == .telegram && ApplicationTargetResolver.telegramMenuVisible(scene) {
                try runtime.key(53, in: scene)
                scene = try await waitFor(app, description: "Le menu Telegram empêche encore la recherche.") { !ApplicationTargetResolver.telegramMenuVisible($0) }
            }
            if app == .whatsapp {
                try runtime.key(3, flags: .maskCommand, in: scene)
                scene = try await observe(app)
            }
            var item: DesktopControl
            do { item = try ApplicationTargetResolver.input(scene, purpose: "search") }
            catch {
                // WhatsApp affiche d'abord une étiquette, ⌘F ouvre le vrai champ.
                guard app == .whatsapp else { throw error }
                try runtime.key(3, flags: .maskCommand, in: scene)
                scene = try await waitFor(app, description: "Le champ de recherche WhatsApp n'est pas exposé.") { (try? ApplicationTargetResolver.input($0, purpose: "search")) != nil }
                item = try ApplicationTargetResolver.input(scene, purpose: "search")
            }
            var proof = try await write(query, item: item, scene: scene, app: app, purpose: "Recherche", progress: progress)
            // dire ce que la recherche montre : n résultats visibles, ou « aucun résultat » affiché par l'app
            try? await Task.sleep(for: .milliseconds(700))
            if let after = try? await observe(app) {
                let found = ApplicationTargetResolver.searchResults(query, scene: after)
                var facts = proof.facts
                facts["results_visible"] = String(found.visible)
                facts["no_results_shown"] = String(found.noneShown)
                let note = found.noneShown ? " L'app affiche « aucun résultat »." : found.visible == 0 ? " Aucun résultat visible portant « \(query) »." : " \(found.visible) résultat(s) visible(s) portant « \(query) »."
                proof = .init(summary: proof.summary + note, facts: facts)
            }
            return proof
        case .openMail(let rank) where ApplicationMailResolver.gmailURL(initial) != nil:
            return try await openMailRow(app, initial: initial, progress: progress) { scene in
                let rows = try ApplicationMailResolver.inboxRows(scene)
                guard rank <= rows.count else { throw ApplicationActionError.clarification("Je vois seulement \(rows.count) mails dans la liste. Aucun clic effectué.") }
                return (rows[rank - 1], rank == 1 ? " (le plus récent)" : " (numéro \(rank) de la liste)")
            }
        case .openMailNamed(let name):
            guard app.browser, ApplicationMailResolver.gmailURL(initial) != nil else {
                throw ApplicationActionError.notExecuted("Ouvrir un mail par son nom marche dans Gmail. Ouvre d'abord Gmail : dans \(app.name), va sur Gmail.")
            }
            return try await openMailRow(app, initial: initial, progress: progress) { scene in
                let found = try ApplicationMailResolver.row(named: name, scene: scene)
                return (found.row, (found.count > 1 ? " (le plus récent des \(found.count) mails de « \(name) »)" : "")
                        + (found.offscreen ? " (il était plus bas dans la liste, hors de l'écran)" : ""))
            }
        case .openUnreadMail(let rank):
            guard app.browser, ApplicationMailResolver.gmailURL(initial) != nil else {
                throw ApplicationActionError.notExecuted("Ouvrir un mail non lu marche dans Gmail. Ouvre d'abord Gmail : dans \(app.name), va sur Gmail.")
            }
            return try await openMailRow(app, initial: initial, progress: progress) { scene in
                (try ApplicationMailResolver.unreadRow(rank, scene: scene), rank == 1 ? " (premier non lu)" : " (non lu numéro \(rank))")
            }
        case .replyWith(let text):
            guard app.browser else { throw ApplicationActionError.clarification("Répondre à un mail est disponible dans Gmail, dans un navigateur.") }
            // pas de mail ouvert ou pas de bouton Répondre : refus net, rien n'a été fait
            if (try? ApplicationMailResolver.replyEditor(initial)) == nil, (try? ApplicationMailResolver.replyButton(initial)) == nil {
                throw ApplicationActionError.notExecuted("Je ne vois pas de mail ouvert avec un bouton Répondre. Ouvre d'abord le mail, par exemple : ouvre le mail de Google Agenda.")
            }
            _ = try await perform(.init(app: app, operation: .reply), progress: progress)
            let proof = try await perform(.init(app: app, operation: .draft(text)), progress: progress)
            return .init(summary: "Réponse préparée en brouillon, non envoyée. " + proof.summary, facts: proof.facts.merging(["effect": "reply_draft_written"]) { _, new in new })
        case .compose(let to, let subject, let body):
            return try await compose(app, initial: initial, to: to, subject: subject, body: body, progress: progress)
        case .openMail(let rank):
            guard app.browser else { throw DesktopRuntimeError.unsupported }
            do { _ = try ApplicationMailResolver.message(rank, scene: initial) }
            catch {
                let rows = initial.controls.filter { $0.role == "AXRow" }
                let visible = rows.filter { row in row.frame.map { initial.windowFrame?.contains($0) == true } == true }
                progress("Perception réception : \(initial.controls.count) contrôles, \(rows.count) lignes, \(visible.count) dans la fenêtre ; Gmail réception=\(ApplicationMailResolver.gmailInbox(initial)). \(error.localizedDescription)")
                if let row = rows.first {
                    let descendants = initial.controls.filter { $0.parentPath?.contains(row.id) == true }
                    let roles = Dictionary(grouping: descendants, by: \.role).map { "\($0.key)=\($0.value.count)" }.sorted().joined(separator: ", ")
                    progress("Structure de la ligne sans contenu : \(roles).")
                    for link in descendants.filter({ $0.role == "AXLink" }) {
                        let texts = initial.controls.filter { $0.role == "AXStaticText" && $0.parentPath?.last == link.id }
                        progress("Lien : \(texts.count) textes directs ; tailles=\(texts.map { $0.value.count }) ; identifiables=\(texts.map { ApplicationTargetResolver.normalized($0.value).isEmpty ? 0 : 1 }).")
                    }
                }
                let roles = Dictionary(grouping: initial.controls, by: \.role).map { "\($0.key)=\($0.value.count)" }.sorted().joined(separator: ", ")
                progress("Structure globale sans contenu : \(roles).")
            }
            let ready: DesktopScene
            do {
                ready = try await waitFor(app, description: "Je ne vois pas une liste de réception unique avec ce rang de message identifiable. Aucun clic effectué ; ouvre la boîte de réception ou précise le message.") { (try? ApplicationMailResolver.message(rank, scene: $0)) != nil }
            } catch is CancellationError { throw CancellationError() }
            catch { throw ApplicationActionError.notExecuted(error.localizedDescription) }
            let item = try ApplicationMailResolver.message(rank, scene: ready)
            let identity = ApplicationMailResolver.identity(item, scene: ready)
            try await runtime.press(controlID: item.id, in: ready)
            _ = try await waitFor(app, description: "Le clic a été tenté, mais l'identité du message ouvert n'est pas prouvée.") { ApplicationMailResolver.opened($0, message: item, identity: identity) }
            return .init(summary: "Message visible numéro \(rank) ouvert ; identité et bouton Répondre vérifiés.", facts: ["app": bundleID, "rank": String(rank), "effect": "message_identity_verified"])
        case .reply:
            guard app.browser else { throw ApplicationActionError.clarification("Le geste Répondre est disponible dans les navigateurs.") }
            var alreadyVisible = false
            if (try? ApplicationMailResolver.replyEditor(initial)) != nil { alreadyVisible = true }
            else {
                let button = try ApplicationMailResolver.replyButton(initial)
                try await runtime.press(controlID: button.id, in: initial)
            }
            _ = try await waitFor(app, description: "Le bouton Répondre a été activé, mais son éditeur n'est pas lisible.") { (try? ApplicationMailResolver.replyEditor($0)) != nil }
            return .init(summary: "Éditeur de réponse observé dans \(app.name).", facts: ["app": bundleID, "effect": "reply_editor_visible", "already_satisfied": String(alreadyVisible)])
        case .readDraft:
            let item = try ApplicationTargetResolver.input(initial, purpose: "draft")
            let text = ApplicationMailResolver.draftText(item, scene: initial)
            guard !text.isEmpty, text.count <= 4000 else { throw ApplicationActionError.clarification("Le brouillon est vide ou trop long pour cette relecture.") }
            return .init(summary: "Voici le brouillon : " + text, facts: ["app": bundleID, "effect": "draft_read", "characters": String(text.count)])
        case .saveDraft:
            guard app.browser, let subject = ApplicationMailResolver.gmailSubject(initial),
                  let originalURL = ApplicationMailResolver.gmailURL(initial) else {
                throw ApplicationActionError.clarification("La vérification de sauvegarde est disponible dans une conversation Gmail ouverte.")
            }
            let editor = try ApplicationMailResolver.replyEditor(initial)
            let text = ApplicationMailResolver.draftText(editor, scene: initial)
            guard !text.isEmpty, text.count <= 4000 else { throw ApplicationActionError.clarification("Le brouillon doit être non vide et contenir au maximum 4 000 caractères.") }
            let backNames = ["retour au dossier boite de reception", "back to inbox"]
            let back = initial.controls.filter { $0.enabled && $0.role == "AXButton" && backNames.contains(ApplicationTargetResolver.normalized($0.label)) }
            guard back.count == 1 else { throw ApplicationActionError.clarification("Je ne vois pas un retour unique à la réception Gmail.") }
            // L'apparition du texte n'est pas la fin de la sauvegarde différée.
            // Laisser Gmail traiter l'entrée, puis réobserver la même fenêtre.
            try await Task.sleep(for: .seconds(2))
            let saveReady = try await reobserve(initial)
            guard (try? ApplicationMailResolver.replyEditor(saveReady))?.value == editor.value else { throw DesktopRuntimeError.changed() }
            let liveBack = saveReady.controls.filter { $0.enabled && $0.role == "AXButton" && backNames.contains(ApplicationTargetResolver.normalized($0.label)) }
            guard liveBack.count == 1 else { throw DesktopRuntimeError.changed() }
            progress("Retour à la réception pour constater le brouillon…")
            try await runtime.press(controlID: liveBack[0].id, in: saveReady)
            let inbox = try await waitFor(app, description: "Gmail n'a pas affiché la conversation marquée Brouillon.") { (try? ApplicationMailResolver.savedMessage(subject: subject, scene: $0)) != nil }
            try runtime.key(15, flags: .maskCommand, in: inbox)
            // L'actualisation est envoyée une seule fois, sans accepter de
            // dialogue de perte de données. Toute incertitude interrompt le geste.
            try await Task.sleep(for: .milliseconds(500))
            let refreshed = try await waitFor(app, description: "La conversation Brouillon n'est pas retrouvée après actualisation.") { (try? ApplicationMailResolver.savedMessage(subject: subject, scene: $0)) != nil }
            let target = try ApplicationMailResolver.savedMessage(subject: subject, scene: refreshed)
            try await runtime.press(controlID: target.id, in: refreshed)
            _ = try await waitFor(app, description: "Le texte ou la conversation a changé après réouverture. La sauvegarde n'est pas confirmée.") {
                ApplicationMailResolver.gmailURL($0) == originalURL && ApplicationMailResolver.gmailSubject($0) == subject
                    && (try? ApplicationMailResolver.replyEditor($0))?.value == editor.value
            }
            return .init(summary: "Brouillon Gmail conservé après actualisation et réouverture ; texte relu à l'identique. Aucun envoi.", facts: ["app": bundleID, "effect": "draft_reopened_after_reload", "characters": String(text.count)])
        case .replaceDraft(let text):
            let item = try ApplicationTargetResolver.input(initial, purpose: "draft")
            return try await write(text, item: item, scene: initial, app: app, purpose: "Correction", progress: progress, expectedExisting: item.value)
        case .replaceDraftFragment(let old, let new):
            let item = try ApplicationTargetResolver.input(initial, purpose: "draft")
            let text = try ApplicationDraftCorrection.replacing(old, with: new, in: ApplicationMailResolver.draftText(item, scene: initial))
            return try await write(text, item: item, scene: initial, app: app, purpose: "Correction", progress: progress, expectedExisting: item.value)
        case .draft(let text):
            let scene: DesktopScene
            if app == .chatGPT {
                scene = try await waitFor(app, description: "L'éditeur ChatGPT n'est pas prêt ou demande une connexion.") {
                    $0.controls.contains { $0.role == "AXTextArea" && $0.textInput }
                        && (try? ApplicationTargetResolver.input($0, purpose: "draft")) != nil
                }
            } else { scene = initial }
            let item = try ApplicationTargetResolver.input(scene, purpose: "draft")
            return try await write(text, item: item, scene: scene, app: app, purpose: "Brouillon", progress: progress)
        case .fill(let label, let text):
            if ApplicationTargetResolver.protected(label) { throw ApplicationActionError.protectedAction }
            // D41 : un paiement se fait avec des données déjà enregistrées ou tapées par l'utilisateur : Ana ne tape jamais
            // une carte, un code ou un mot de passe, ni un numéro qui en a l'air
            if assistantDriven, TestIdentity.forbiddenField(label) || TestIdentity.looksLikeCard(text) {
                throw ApplicationActionError.guarded("Carte, code ou mot de passe : c'est à toi de le taper. Rien n'a été écrit.")
            }
            // champ désigné par son numéro dans la scène : visé exactement, même si un autre champ porte le même nom
            let fillPin = pinned.flatMap { $0.app == app && $0.label == label ? $0.reference : nil }
            pinned = nil
            if let fillPin {
                let same = Self.pinnedMatches(fillPin, label: label, in: initial).filter(\.textInput)
                guard same.count == 1 else { throw ApplicationActionError.notExecuted("Le champ désigné « \(label) » a bougé ou disparu depuis la scène ; rien n'est écrit. Relis la scène.") }
                return try await write(text, item: same[0], scene: initial, app: app, purpose: "Texte", progress: progress)
            }
            let candidates = try ApplicationTargetResolver.namedCandidates(label, scene: initial, editable: true)
            let item: DesktopControl
            if let chosen = try dialogue.consume(command, candidates: candidates, scene: initial) { item = chosen }
            else if candidates.count > 1 { try dialogue.ask(command, candidates: candidates, scene: initial) }
            else { item = try ApplicationTargetResolver.named(label, scene: initial, editable: true) }
            return try await write(text, item: item, scene: initial, app: app, purpose: "Texte", progress: progress)
        case .selectMode(let label):
            guard app == .chatGPT, ["Chat", "Work"].contains(label) else { throw DesktopRuntimeError.unsupported }
            var scene = try await waitFor(app, description: "Le sélecteur de mode ChatGPT n'est pas prêt.") { (try? ApplicationTargetResolver.named(label, scene: $0)) != nil }
            let selected: (DesktopControl) -> Bool = { $0.selected || ["1", "true", "on"].contains($0.value.lowercased()) }
            for attempt in 0..<3 {
                let item = try ApplicationTargetResolver.named(label, scene: scene)
                if selected(item) { break }
                do { try await runtime.press(controlID: item.id, in: scene); break }
                catch DesktopRuntimeError.changedTarget {
                    guard attempt < 2 else { throw DesktopRuntimeError.changed() }
                    try await Task.sleep(for: .milliseconds(150))
                    // L'animation peut déplacer le contrôle ; garder l'identité
                    // de la fenêtre et du processus, puis refaire le ciblage.
                    scene = try await reobserve(scene, allowLayoutChange: true)
                    progress("Sélecteur de mode relu dans la même fenêtre après changement de disposition.")
                }
            }
            _ = try await waitFor(app, description: "Le mode \(label) n'a pas pu être vérifié.") { observed in
                guard let mode = try? ApplicationTargetResolver.named(label, scene: observed) else { return false }
                return selected(mode)
            }
            return .init(summary: "Mode \(label) sélectionné et vérifié dans ChatGPT.", facts: ["app": effectiveBundle(app), "mode": label, "state": "selected"])
        case .attach(let said):
            // D41 (11/12) : joindre un document au message ouvert. Trouvé dans les dossiers personnels (jamais système, caché ou
            // secret) ; plusieurs candidats : on les nomme, on n'en choisit aucun. Collé dans le champ du message (jamais la
            // touche Entrée, qui enverrait) ; prouvé quand son nom apparaît dans la fenêtre. Rien n'est envoyé.
            let finder = attachmentFinder ?? AttachmentFinder()
            let url: URL
            switch finder.find(said) {
            case .none:
                throw ApplicationActionError.notExecuted("Je ne trouve pas de fichier « \(said.prefix(60)) » dans tes dossiers (Documents, Téléchargements, Bureau, Images…). Rien n'a été joint.")
            case .several(let urls):
                throw ApplicationActionError.clarification("J'ai trouvé plusieurs fichiers : \(urls.map(\.lastPathComponent).joined(separator: ", ")). Lequel ? Redis-le avec son nom.")
            case .one(let found): url = found
            }
            // contrôle de sécurité du 11/12 : coller un fichier dans une page la lui donne. Seulement une messagerie connue
            // (WhatsApp, Telegram, ou Gmail, Outlook… dans un navigateur) ; et, quand c'est Ana qui le demande, le nom du
            // fichier et le lieu dits à voix haute, puis le « oui » d'Alex
            let host = Self.cartURLs(initial).compactMap { URL(string: $0)?.host?.lowercased() }.first ?? ""
            guard AttachmentFinder.messagingPlace(app: app, host: host) else {
                throw ApplicationActionError.guarded("Je ne joins un document que dans une messagerie (WhatsApp, Telegram, Gmail, Outlook…), pas sur cette page. Rien n'a été joint.")
            }
            if assistantDriven {
                let place = app.browser ? "\(app.name), sur \(host)" : app.name
                progress("Pièce jointe demandée par l'IA : je te dis le fichier et j'attends ton « oui ».")
                guard await protectedGate.confirmByVoice("Ana veut joindre le fichier « \(url.lastPathComponent) » dans \(place). Tu es d'accord ? Dis oui pour le joindre.",
                                                         what: "Pièce jointe") else {
                    throw ApplicationActionError.guarded(protectedGate.voiceRefusal ?? "Je n'ai pas entendu ton « oui » : rien n'a été joint.")
                }
            }
            let current = try await observe(app)
            let field = try ApplicationTargetResolver.input(current, purpose: "draft")
            progress("Joindre « \(url.lastPathComponent) » au message dans \(app.name)…")
            // la preuve : le nom du fichier apparaît une fois de PLUS qu'avant le collage (pas un ancien message)
            let stem = ApplicationTargetResolver.normalized(url.deletingPathExtension().lastPathComponent)
            func mentions(_ scene: DesktopScene) -> Int {
                scene.controls.filter { c in ([c.label, c.value, c.help] + c.visibleText).contains { ApplicationTargetResolver.normalized($0).contains(stem) } }.count
            }
            let before = mentions(current)
            if let fileAttacher { try await fileAttacher(url, field, current) }
            else {
                try await runtime.pasteFile(url, controlID: field.id, in: current) { [weak self] in
                    guard let self, let s = try? await self.observe(app) else { return false }
                    return mentions(s) > before
                }
            }
            let seen = try? await waitFor(app, description: "", timeout: 5) { mentions($0) > before }
            guard seen != nil else {
                throw ApplicationActionError.noEvidence("J'ai collé « \(url.lastPathComponent) » dans le message, mais je ne vois pas la pièce jointe dans \(app.name). Regarde à l'écran ; rien n'a été envoyé.")
            }
            if attachedWindow != current.windowIdentity { attachedFiles = [] }
            attachedFiles.append(url.lastPathComponent)
            attachedWindow = current.windowIdentity
            return .init(summary: "« \(url.lastPathComponent) » joint au message dans \(app.name). Rien n'a été envoyé.",
                         facts: ["app": effectiveBundle(app), "effect": "attached", "file": url.lastPathComponent])
        case .fillIdentity:
            // D40 : les champs reconnus et VIDES d'un formulaire, avec l'identité d'essai ; jamais carte, code, mot de passe ;
            // aucun bouton pressé (rien n'est envoyé)
            guard app.browser else { throw ApplicationActionError.clarification("Le formulaire d'essai se remplit dans un navigateur.") }
            let identity = TestIdentity.load()
            if let problem = identity.problem { throw ApplicationActionError.guarded(problem) }
            var scene = initial
            var filled: [String] = [], full: [String] = [], used = Set<String>()
            // contrôle de sécurité du 11/12 : seulement des champs VISIBLES dans la page (jamais un champ caché, piège à robots)
            guard let page = PopupCloser.page(initial), let pageFrame = page.frame else {
                throw ApplicationActionError.notExecuted("Je ne vois pas de page web devant : rien n'a été écrit.")
            }
            // relecture à froid du 11/12 : jamais une page de compte ou de réglages (qui enregistre seule) ; une page de commande
            guard TestIdentity.checkoutPage(page.url) else {
                throw ApplicationActionError.notExecuted("Ce n'est pas une page de commande (livraison, coordonnées) : je ne remplis rien ici.")
            }
            let fields = initial.controls.filter { c in
                guard c.enabled, c.textInput, c.role != "AXStaticText", let f = c.frame, f.width >= 20, f.height >= 10 else { return false }
                return pageFrame.contains(CGPoint(x: f.midX, y: f.midY)) && (initial.windowFrame.map { $0.contains(CGPoint(x: f.midX, y: f.midY)) } ?? true)
            }
                .sorted { ($0.frame?.minY ?? 0, $0.frame?.minX ?? 0) < ($1.frame?.minY ?? 0, $1.frame?.minX ?? 0) }
            for field in fields {
                let names = [field.label, field.help, field.identifier].filter { !$0.isEmpty }
                guard let name = names.first, !names.contains(where: { ApplicationTargetResolver.protected($0) || TestIdentity.forbiddenField($0) }),
                      let match = names.lazy.compactMap({ identity.value(forField: $0) }).first, !used.contains(match.key) else { continue }
                guard field.value.trimmingCharacters(in: .whitespaces).isEmpty else { full.append(name); continue }
                guard let live = Self.sameControl(field, in: scene) else { continue }
                _ = try await write(match.value, item: live, scene: scene, app: app, purpose: "Formulaire d'essai (\(name))", progress: progress)
                filled.append(name); used.insert(match.key)
                scene = try await observe(app)
            }
            guard !filled.isEmpty else {
                throw ApplicationActionError.notExecuted(full.isEmpty
                    ? "Je ne vois aucun champ que je sache remplir (nom, prénom, e-mail, téléphone, adresse, code postal, ville). Rien n'a été écrit."
                    : "Les champs que je connais sont déjà remplis (\(full.prefix(4).joined(separator: ", "))) : je ne les remplace pas.")
            }
            return .init(summary: "Formulaire rempli avec l'identité d'essai dans \(app.name) : \(filled.joined(separator: ", ")). Rien n'a été envoyé.",
                         facts: ["app": effectiveBundle(app), "effect": "form_filled", "filled": filled.joined(separator: " | ")])
        case .openItem(let name):
            // Drive : dossiers et fichiers sont des cellules sans clic standard ; double-clic au pointeur
            let found = ApplicationTargetResolver.itemCandidates(name, scene: initial)
            guard found.count == 1, var item = found.first else {
                throw ApplicationActionError.clarification(found.isEmpty
                    ? "Je ne vois pas de dossier ni de fichier « \(name) » à l'écran. Fais-le défiler ou dis son nom exact."
                    : "Plusieurs éléments commencent par « \(name) » (\(found.prefix(3).map(\.label).joined(separator: " ; "))). Précise lequel.")
            }
            guard !ApplicationTargetResolver.protected(item.label) else { throw ApplicationActionError.protectedAction }
            progress("Élément trouvé : \(item.label.prefix(60)) ; double-clic…")
            // 17/10 (Firefox) : un titre qui change parce que la page finit de charger n'est PAS une
            // ouverture. Preuve exigée : l'adresse change, ou le titre prend le nom de l'élément.
            let shortName = ApplicationTargetResolver.normalized(String(item.label.split(separator: " ").first ?? ""))
            let beforeURLs = pageURLs(initial)
            if try await confirmPurchaseIfNeeded(purchaseLabels(item, name), app: app, progress: progress) {  // le contrôle réellement visé
                (initial, item) = try await freshAfterHuman(app, item, waitedOn: initial)
            }
            try await runtime.doubleClick(controlID: item.id, in: initial)
            let final = try await waitFor(app, description: "Le double-clic sur « \(name) » n'a ouvert ni nouvelle adresse ni page à son nom. Il n'est pas déclaré réussi.") {
                self.pageURLs($0) != beforeURLs || (!shortName.isEmpty && ApplicationTargetResolver.normalized($0.windowTitle).contains(shortName))
            }
            return .init(summary: "« \(item.label.prefix(50)) » ouvert dans \(app.name) ; nouvelle page : \(final.windowTitle.prefix(60)).",
                         facts: ["app": effectiveBundle(app), "control": String(item.label.prefix(80)), "effect": "item_opened"])
        case .click(let label):
            // un « oui » donné (geste protégé ou étape d'achat) vaut pour UN clic : jamais de second clic au pointeur après
            // lui (relecture à froid du 06/12 : un site lent aurait ajouté l'article deux fois)
            var agreed = false
            // un envoi validé : le message qui doit quitter le champ (sa preuve, audit des parcours du 07/12)
            var messageToLeave: String?
            // D30 : un clic protégé dont la famille est allumée n'est plus refusé d'emblée ; il attendra l'accord de l'humain
            // une fois le vrai contrôle trouvé. Garde fermée ou mission d'une IA : refusé, comme avant.
            let awaitsAgreement = ProtectedGestures.decide(label: label, enabled: openProtectedFamilies).families != nil
            // D40 : « Supprimer » ou « Passer commande » peut être une étape de PANIER ; décidé sur le vrai contrôle et l'adresse
            let maybeCart = GuardRules.cartStepLabel(label)
            guard !ApplicationTargetResolver.protected(label) || awaitsAgreement || maybeCart else { throw ApplicationActionError.notExecuted(ApplicationActionError.protectedAction.localizedDescription) }
            // Alex, 01/12 : « clique sur Google Agenda » dans la réception Gmail cochait la case de la ligne (elle porte
            // tout le texte de la ligne). Un nom qui désigne un mail, sans bouton ni lien portant exactement ce nom,
            // ouvre ce mail.
            if app.browser, ApplicationMailResolver.gmailInbox(initial),
               (try? ApplicationMailResolver.row(named: label, scene: initial)) != nil,
               !initial.controls.contains(where: { ["AXButton", "AXLink", "AXRadioButton", "AXTab"].contains($0.role) && ApplicationTargetResolver.normalized($0.label) == ApplicationTargetResolver.normalized(label) }) {
                return try await perform(.init(app: app, operation: .openMailNamed(label)), progress: progress)
            }
            let pin = pinned.flatMap { $0.app == app && $0.label == label ? $0.reference : nil }
            pinned = nil
            // 11/12 (Alex : « fermer les pop-up qui peuvent gêner ») : bannière de cookies refusée, puis un dialogue de la page
            // qui cache la cible fermé, avant de chercher la cible ; jamais quand la cible est DANS le dialogue
            if app.browser, pin == nil, PopupCloser.closeNames.contains(PopupCloser.words(label)) == false {
                initial = try await clearPopups(app, initial, wanted: label, progress: progress)
            }
            // Permanent perception: every real click reads the actual window.
            // Exact names stay fast; an unrecognized visual intent then uses
            // the local grounding model, never a private cloud screenshot.
            // Cible épinglée : déjà identifiée sur l'écran réel → ni OCR ni IA visuelle.
            if pin == nil, sceneProvider == nil, visualSelector == nil {
                guard ScreenCaptureService.isScreenRecordingAuthorized() else { throw ApplicationActionError.notExecuted("La vision permanente a besoin de l'autorisation Enregistrement d'écran pour voir le contrôle demandé.") }
                progress("Voir les contrôles de la fenêtre…")
                initial = try await recoverVisibleText(initial)
            }
            // « menu principal », « le menu principal », « main menu » : même geste dédié
            if app == .telegram && ApplicationTargetResolver.isMainMenu(label) {
                return try await openTelegramMenu(initial, progress: progress)
            }
            var visualID: Int?
            if let pin {
                let same = Self.pinnedMatches(pin, label: label, in: initial)
                guard same.count == 1 else {
                    throw ApplicationActionError.notExecuted("La cible désignée « \(label) » a bougé ou disparu depuis la scène ; aucun clic. Relis la scène.")
                }
                visualID = same[0].id
                progress("Cible désignée retrouvée à l'identique : \(label).")
            }
            var qwenMeasurement: QwenVisualTargetSelector.Measurement?
            var humanChose = false
            var memoryHit = (try targetMemory.recallVerified(label, scene: initial))?.count == 1
            var needsVisualProof = false
            if memoryHit { progress("Mémoire : geste appris retrouvé dans cette page ; vérifier puis cliquer…") }
            qwen.onMeasurement = { m in
                if let data = try? JSONEncoder().encode(m) { progress("Mesure Qwen : " + String(decoding: data, as: UTF8.self)) }
            }
            defer { qwen.onMeasurement = nil }
            if pin == nil,sceneProvider == nil,visualSelector == nil,qwen.access.permits(initial),let capture=perceivedCapture {
                // An identical visible name remains a human choice. Qwen must
                // not erase that question or override the user's fresh answer.
                let learned = try targetMemory.recall(label, scene: initial) ?? targetMemory.recallVerified(label, scene: initial)
                let named=learned ?? (try? clickCandidates(label,scene:initial)) ?? []
                if let chosen=try dialogue.consume(command,candidates:named,scene:initial) {
                    visualID=chosen.id;humanChose=true
                    progress("Cible précisée par toi ; vérifier puis cliquer…")
                } else if let learned,learned.count == 1 {
                    visualID=learned[0].id
                    memoryHit = true
                    progress("Mémoire : geste appris retrouvé dans cette page ; vérifier puis cliquer…")
                } else if named.count == 1 {
                    // 17/10 au micro : « Clique sur type » avec un bouton « Type » à l'écran partait à
                    // l'IA visuelle, qui choisissait le champ de recherche. Un nom unique à l'écran suffit.
                    visualID=named[0].id
                    progress("Nom trouvé à l'écran : \(named[0].label) ; vérifier puis cliquer…")
                } else if named.count > 1,ApplicationMailResolver.equivalentReply(label,candidates:named,scene:initial) == nil {
                    try dialogue.ask(command,candidates:named,scene:initial)
                }
                if visualID == nil {
                progress("Comprendre le contrôle demandé avec Qwen…")
                let anchor=try ApplicationPerceptionAnchor(initial)
                guard let selection=try await qwen.select(label,scene:initial,capture:capture,memoryHints:targetMemory.hints(for:label,scene:initial)) else {
                    throw ApplicationActionError.notExecuted("Qwen ne distingue pas une cible unique. Précise son nom, sa couleur ou sa position ; aucun clic.")
                }
                let reference=ApplicationControlReference(selection.control)
                initial=try await reobserve(initial)
                guard anchor.matches(initial) else { throw ApplicationActionError.notExecuted("La fenêtre a changé pendant l'analyse Qwen. Aucun clic.") }
                let matching=QwenVisualTargetSelector.eligible(initial,instruction:label).filter {
                    reference.matches($0) && $0.value == selection.control.value && $0.actions == selection.control.actions
                }
                guard matching.count == 1 else { throw DesktopRuntimeError.changed() }
                visualID=matching[0].id;qwenMeasurement=selection.measurement;needsVisualProof=true
                onQwenVisualSelection?(selection.measurement)
                progress("Qwen a désigné : \(matching[0].label). Vérifier puis cliquer…")
                }
            }
            if pin == nil, let visualSelector {
                let anchor = try ApplicationPerceptionAnchor(initial)
                let capture = try await ScreenCaptureService().captureFrontmostWindow(matching: await captureInfo(initial))
                guard let selected = try await visualSelector(label, initial, capture),
                      let original = initial.controls.first(where: { $0.id == selected }) else {
                    throw ApplicationActionError.notExecuted("L'IA visuelle demande une précision ; aucun clic effectué.")
                }
                initial = try await reobserve(initial)
                // Les numéros de parcours changent lorsqu'un frère est ajouté.
                // Retrouver la même cible sémantique au même cadre, sans rejouer
                // un numéro appartenant à l'ancienne observation.
                let reference = ApplicationControlReference(original)
                let matching = OpenRouterVisualTargetSelector.eligible(initial).filter {
                    reference.matches($0) && $0.value == original.value && $0.selected == original.selected && $0.actions == original.actions
                }
                guard anchor.matches(initial), matching.count == 1 else {
                    throw ApplicationActionError.notExecuted("La cible a changé pendant l'analyse ; aucun clic effectué.")
                }
                visualID = matching[0].id
                needsVisualProof = true
            }
            var item: DesktopControl
            do {
                if app == .yukkai && ApplicationTargetResolver.isYukkaiAdd(label) { item = try ApplicationTargetResolver.yukkaiNewChat(initial) }
                else {
                    var candidates = try visualID.map { id in initial.controls.filter { $0.id == id } } ?? clickCandidates(label, scene: initial)
                    var suggested = false
                    // Un rang peut atteindre un bouton dont AX ne donne
                    // qu'un identifiant interne. Lire son texte avant le geste,
                    // notamment pour reconnaître un bouton d'envoi masqué par AX.
                    if sceneProvider == nil, candidates.contains(where: { item in
                        let name = ApplicationTargetResolver.normalized(item.label)
                        return item.visibleText.isEmpty && (name.isEmpty || name.hasPrefix("internal ") || ["button", "bouton", "axbutton"].contains(name))
                    }) {
                        guard ScreenCaptureService.isScreenRecordingAuthorized() else {
                            throw ApplicationActionError.notExecuted("Ce contrôle n'expose pas son texte. L'autorisation Enregistrement d'écran est nécessaire pour le vérifier avant le clic.")
                        }
                        initial = try await recoverVisibleText(initial)
                        candidates = try clickCandidates(label, scene: initial)
                        guard !candidates.isEmpty, candidates.allSatisfy({ !$0.visibleText.isEmpty }) else {
                            throw ApplicationActionError.notExecuted("Le texte de ce contrôle n'est pas lisible. Aucun clic effectué.")
                        }
                    }
                    // 16/10 (Gmail « Brouillons ») : juste après une navigation, la page peut encore
                    // afficher son écran de chargement — immobile, donc « stable ». Attendre que le
                    // nom demandé apparaisse (≤ 6 s) avant de suggérer ou de recourir à l'IA visuelle.
                    // seulement dans les 15 s qui suivent une navigation : une page chargée depuis
                    // longtemps n'affichera pas le nom en attendant (22:35 : 6 s perdues)
                    if candidates.isEmpty, sceneProvider == nil, app.browser,
                       let lastNavigation, Date().timeIntervalSince(lastNavigation) < 15 {
                        progress("« \(label) » pas encore affiché ; attendre le chargement de la page…")
                        let deadline = Date().addingTimeInterval(6)
                        while candidates.isEmpty, Date() < deadline {
                            try await Task.sleep(for: .milliseconds(400))
                            initial = try await reobserve(initial, allowLayoutChange: true)
                            // pendant le chargement, « pas de page principale unique » n'est pas un refus
                            candidates = (try? clickCandidates(label, scene: initial)) ?? []
                        }
                        if !candidates.isEmpty { initial = try await settledPerception(initial); candidates = try clickCandidates(label, scene: initial) }
                    }
                    // 18/10 (Drive) : juste après une navigation, une cible trouvée seulement par nom partiel
                    // peut être la mauvaise — « Augmenter l'espace de stockage » s'affiche avant « Espace de
                    // stockage ». Relire une fois, une seconde plus tard, avant de cliquer.
                    if visualID == nil, !candidates.isEmpty, sceneProvider == nil, app.browser,
                       let lastNavigation, Date().timeIntervalSince(lastNavigation) < 15,
                       ((try? ApplicationTargetResolver.namedCandidates(label, scene: initial, exactOnly: true)) ?? []).isEmpty {
                        // jusqu'à 3 s, tant que seul un libellé lointain (beaucoup de mots en plus) correspond
                        let wanted = ApplicationTargetResolver.normalized(label).split(separator: " ").count
                        let far = { (cs: [DesktopControl]) in cs.allSatisfy { ApplicationTargetResolver.normalized($0.label).split(separator: " ").count > wanted + 2 } }
                        let deadline = Date().addingTimeInterval(far(candidates) ? 3 : 1.2)
                        var lastRead = initial.revision
                        repeat {
                            try await Task.sleep(for: .milliseconds(600))
                            let later = try await reobserve(initial, allowLayoutChange: true)
                            lastRead = later.revision
                            if let again = try? clickCandidates(label, scene: later), !again.isEmpty { initial = later; candidates = again }
                        } while far(candidates) && Date() < deadline
                        // la dernière lecture a annulé celle qu'on garde (une lecture vaut pour un seul geste) : une de plus
                        if lastRead != initial.revision {
                            initial = try await reobserve(initial, allowLayoutChange: true)
                            candidates = (try? clickCandidates(label, scene: initial)) ?? []
                        }
                    }
                    if candidates.isEmpty {
                        candidates = ApplicationNameSuggestion.candidates(label, scene: initial)
                        suggested = !candidates.isEmpty
                    }
                    if candidates.isEmpty, sceneProvider == nil, visualSelector != nil, ScreenCaptureService.isScreenRecordingAuthorized() {
                        progress("Le nom n'est pas exposé par l'application. Lire son texte visible sur ce Mac…")
                        initial = try await recoverVisibleText(initial)
                        candidates = try clickCandidates(label, scene: initial)
                        if candidates.isEmpty {
                            candidates = ApplicationNameSuggestion.candidates(label, scene: initial)
                            suggested = !candidates.isEmpty
                        }
                    }
                    // 11/12 : les yeux du cerveau d'Ana (le 35B, joint par son relais) avant l'ancienne vision locale
                    if candidates.isEmpty, sceneProvider == nil || brainVision != nil, let earlier = perceivedCapture ?? brainVisionCapture,
                       let capture = await freshCapture(initial, earlier: earlier) {
                        progress("Montrer la fenêtre au cerveau d'Ana…")
                        let anchor = try ApplicationPerceptionAnchor(initial)
                        if let seen = try? await (brainVision ?? BrainVision()).select(label, scene: initial, capture: capture) {
                            let reference = ApplicationControlReference(seen)
                            initial = try await (sceneProvider == nil ? reobserve(initial) : observe(app))
                            guard anchor.matches(initial) else { throw ApplicationActionError.notExecuted("La fenêtre a changé pendant que le cerveau regardait l'image ; aucun clic effectué.") }
                            candidates = initial.controls.filter { reference.matches($0) && $0.value == seen.value && $0.actions == seen.actions }
                            if candidates.count == 1 {
                                needsVisualProof = true
                                progress("Vu par le cerveau d'Ana : « \(candidates[0].label.isEmpty ? candidates[0].help : candidates[0].label) ».")
                            } else { candidates = [] }
                        }
                    }
                    if candidates.isEmpty, sceneProvider == nil, visualSelector == nil, let capture = perceivedCapture {
                        progress("Interpréter l'image avec le modèle visuel local…")
                        let anchor = try ApplicationPerceptionAnchor(initial)
                        let selected: LocalVisualTargetSelector.Selection
                        do { selected = try await LocalVisualTargetSelector().select(label,scene:initial,capture:capture) }
                        catch where (error as NSError).domain == NSURLErrorDomain {
                            // l'ancienne vision locale est éteinte (essai d'une semaine) : dire ce qui se passe, en clair
                            throw ApplicationActionError.notExecuted("Je ne vois pas « \(label.prefix(60)) » dans \(app.name) (ni le cerveau d'Ana ni la vision d'appoint ne l'ont trouvé). Relis la scène ou donne le nom exact ; aucun clic.")
                        }
                        onLocalVisualSelection?(label,selected)
                        needsVisualProof = true
                        let reference = ApplicationControlReference(selected.control)
                        initial = try await reobserve(initial)
                        guard anchor.matches(initial) else { throw ApplicationActionError.notExecuted("La fenêtre a changé pendant l'analyse de l'image ; aucun clic effectué.") }
                        candidates = LocalVisualTargetSelector.eligible(initial,request:label).filter { reference.matches($0) && $0.value == selected.control.value && $0.actions == selected.control.actions }
                        guard candidates.count == 1 else { throw DesktopRuntimeError.changed() }
                        progress("Cible visuelle retrouvée : \(candidates[0].label).")
                    }
                    if let chosen = try dialogue.consume(command, candidates: candidates, scene: initial) { item = chosen }
                    else if let equivalent = ApplicationMailResolver.equivalentReply(label, candidates: candidates, scene: initial) { item = equivalent }
                    else if suggested { try dialogue.ask(command, candidates: candidates, scene: initial, suggestion: true) }
                    // banc réel du 09/12 : « clique sur Grégoire » après une recherche WhatsApp hésitait entre le contact
                    // « Gregoire Lambert » et un message qui le citait ; le SEUL nom qui commence par ce qui est dit gagne
                    else if candidates.count > 1, let lead = Self.leadingName(label, candidates) { item = lead }
                    else if candidates.count > 1 { try dialogue.ask(command, candidates: candidates, scene: initial) }
                    else if let only = candidates.first { item = only }
                    else { throw ApplicationActionError.notExecuted("Aucun contrôle visible ne correspond. Donne son nom ou son rang, par exemple clique sur le troisième bouton.") }
                }
                let cartStep = GuardRules.paymentFieldsVisible(initial) ? nil : GuardRules.cartStep(purchaseLabels(item, label), urls: Self.cartURLs(initial))
                if let step = cartStep {
                    // D40 : une étape de panier (retirer un article, aller au formulaire) attend TOUJOURS le « oui » d'Alex à voix
                    // haute, que l'ordre vienne d'une IA ou de lui (contrôle de sécurité du 11/12 : jamais moins gardé qu'avant)
                    do {
                        if yesStillValid(Self.yesKey(app, item: item, scene: initial)) {
                            progress("Ton « oui » de tout à l'heure vaut encore pour ce geste, qui n'a pas encore été fait.")
                        } else {
                            progress("Étape du panier : j'attends ton « oui » à voix haute.")
                            guard await protectedGate.confirmByVoice(GuardRules.cartQuestion(step, app: app.name), what: "Étape du panier") else {
                                throw ApplicationActionError.guarded(protectedGate.voiceRefusal ?? "Je n'ai pas entendu ton « oui » : rien n'a été fait dans le panier.")
                            }
                            unusedYes = (Self.yesKey(app, item: item, scene: initial), Date())
                        }
                        agreed = true
                        (initial, item) = try await freshAfterHuman(app, item, waitedOn: initial)
                        guard !GuardRules.paymentFieldsVisible(initial), GuardRules.cartStep(purchaseLabels(item, label), urls: Self.cartURLs(initial)) != nil else {
                            throw ApplicationActionError.guarded("La page a changé après ton accord : ce n'est plus le panier. Rien n'a été fait.")
                        }
                    }
                } else if maybeCart, !awaitsAgreement, ApplicationTargetResolver.protected(label) {
                    // la forme d'un bouton de panier, mais pas sur une page de panier : refusé, comme avant
                    throw ApplicationActionError.notExecuted(ApplicationActionError.protectedAction.localizedDescription)
                } else if ApplicationTargetResolver.protectedControl(item) || awaitsAgreement {
                    // le clic se fait sur la lecture faite APRÈS l'accord (premier vrai envoi du 07/12 : la relecture de la
                    // fenêtre annulait l'ancienne, et le clic sur l'ancienne était refusé : « Cette observation a expiré »)
                    (initial, item) = try await clearProtectedClick(item, label: label, app: app, scene: initial, progress: progress)
                    agreed = true
                    let leaving = ProtectedGestures.outgoing(in: initial, app: app).text
                    if !leaving.isEmpty { messageToLeave = leaving }
                }
                if try await confirmPurchaseIfNeeded(purchaseLabels(item, label), app: app, progress: progress,
                                                      reuseKey: Self.yesKey(app, item: item, scene: initial)) {
                    agreed = true
                    (initial, item) = try await freshAfterHuman(app, item, waitedOn: initial)
                }
                // même règle pour une cible choisie par l'IA visuelle ; un choix de l'humain ou d'une IA
                // qui désigne #N passe (c'est une décision explicite, pas une répétition)
                if pin == nil, !humanChose, let ex = try targetMemory.exclusion(label, item: item, scene: initial) {
                    throw ApplicationActionError.clarification(Self.excludedMessage(label, item, ex))
                }
            } catch ApplicationActionError.targetChoice(let q) { throw ApplicationActionError.targetChoice(q) }
            catch ApplicationActionError.guarded(let why) { throw ApplicationActionError.guarded(why) }
            catch { throw ApplicationActionError.notExecuted(error.localizedDescription) }
            if item.textInput {
                if let fieldFocuser { try await fieldFocuser(item, initial) } else { try await runtime.focus(controlID: item.id, in: initial) }
                let final = try await waitFor(app, description: "Le focus du champ n’est pas confirmé.") { scene in scene.controls.contains { ApplicationControlReference(item).matches($0) && scene.focusedControlID == $0.id } }
                dialogue.remember(item, app: app, scene: final)
                return .init(summary: "Champ \(item.label) ciblé et focus vérifié. Aucune saisie.", facts: ["app": bundleID, "effect": "field_focused"])
            }
            // WhatsApp : l'onglet latéral déjà ouvert affiche déjà son en-tête
            let whatsappOpen = item.identifier.hasPrefix("SidebarButton_") && initial.controls.contains {
                $0.role == "AXHeading" && ApplicationTargetResolver.normalized($0.label) == ApplicationTargetResolver.normalized(item.label).split(separator: " ").prefix(1).joined()
            }
            if (["AXRadioButton", "AXTab"].contains(item.role) && item.selected) || whatsappOpen {
                return .init(summary: "« \(item.label) » est déjà sélectionné dans \(app.name) ; aucun clic nécessaire.",
                             facts: ["app": effectiveBundle(app), "control": item.label, "effect": "already_selected", "already_satisfied": "true"])
            }
            lastClick = (label, item, initial, false, false)
            if app == .yukkai, ApplicationTargetResolver.isYukkaiAdd(label),
               ApplicationTargetResolver.isYukkaiNewChat(item) {
                // Cette vue SwiftUI peut accepter AXPress sans créer le chat.
                // Un seul clic après hit-test système sur le contrôle frais ; aucun
                // second clic automatique susceptible de créer deux chats.
                var opened = initial
                let alreadyVisible = ApplicationTargetResolver.yukkaiNewChatView(initial)
                if !alreadyVisible {
                    try await runtime.press(controlID: item.id, in: initial, forcePointer: true, foregroundPointer: true)
                    lastClick?.pressed = true
                    opened = try await waitFor(app, description: "Yukkai n'a pas exposé sa vue Nouvelle conversation.", predicate: ApplicationTargetResolver.yukkaiNewChatView)
                }
                let empty = ApplicationTargetResolver.yukkaiEmptyDraft(opened)
                try targetMemory.recordTarget(label, item: item, scene: initial, effect: "new_chat_view")
                return .init(summary: "\(label) activé dans Yukkai ; vue Nouvelle conversation observée ; " + (empty ? "champ de brouillon vide vérifié." : "brouillon existant conservé."),
                             facts: ["app": effectiveBundle(app), "control": item.label, "effect": "new_chat_view_visible", "draft_empty": String(empty), "already_satisfied": String(alreadyVisible)])
            }
            var before = ApplicationTargetResolver.fingerprint(initial)
            if let controlActivator { try checkApprovedPayment(initial, item); try await controlActivator(item, initial) }
            else {
                // Un refus de garde-fou arrive TOUJOURS avant l'envoi du clic. Si la page a
                // bougé (chargement, survol), réobserver et retrouver la MÊME cible (rôle, nom,
                // identifiant, cadre), unique — jamais une voisine. 3 essais au plus (16/10).
                // Banc d'Ana, 01/12 : un lien chargé mais plus bas que l'écran (résultat de recherche) arrêtait le clic
                // (« macOS renvoie AXGroup ») et finissait en pause. L'amener d'abord à l'écran, puis retrouver LE
                // même contrôle (rôle et nom, unique) ; sinon refus net, aucun clic.
                if let frame = item.frame, let window = initial.windowFrame, !window.contains(CGPoint(x: frame.midX, y: frame.midY)),
                   item.actions.contains("AXScrollToVisible") {
                    progress("« \(item.label.prefix(40)) » est hors de l'écran : je l'amène à l'écran…")
                    try runtime.scrollToVisible(controlID: item.id, in: initial)
                    try await Task.sleep(for: .milliseconds(600))
                    let fresh = try await settledPerception(try await reobserve(initial, allowLayoutChange: true))
                    let same = fresh.controls.filter { $0.enabled && $0.role == item.role && $0.label == item.label && $0.identifier == item.identifier }
                    guard same.count == 1, let w = fresh.windowFrame, let f = same[0].frame, w.contains(CGPoint(x: f.midX, y: f.midY)) else {
                        throw ApplicationActionError.notExecuted("« \(item.label.prefix(60)) » est plus bas que l'écran et je n'ai pas pu l'y amener. Aucun clic ; fais défiler puis redemande.")
                    }
                    initial = fresh; item = same[0]
                    lastClick = (label, item, initial, false, false)
                } else if sceneProvider == nil, let frame = item.frame, let window = initial.windowFrame, !window.contains(CGPoint(x: frame.midX, y: frame.midY)) {
                    // Vague d'achats du 11/12 (Decathlon) : « Ajouter au panier » sous le bas de la fenêtre, sans « amener à
                    // l'écran » ; le clic était refusé APRÈS le « oui » d'Alex. Faire défiler la page (Page suivante ou
                    // précédente) jusqu'à voir LE même contrôle, unique ; six pages au plus ; sinon refus net, aucun clic.
                    let down = frame.midY > window.midY
                    var found: DesktopControl?
                    for _ in 0..<6 {
                        let live = try await reobserve(initial, allowLayoutChange: true)
                        try runtime.key(down ? 121 : 116, in: live)
                        try await Task.sleep(for: .milliseconds(450))
                        let fresh = try await settledPerception(try await reobserve(live, allowLayoutChange: true))
                        let same = fresh.controls.filter { $0.enabled && $0.role == item.role && $0.label == item.label && $0.identifier == item.identifier }
                        initial = fresh
                        guard same.count == 1, let f = same[0].frame, let w = fresh.windowFrame else { continue }
                        if w.contains(CGPoint(x: f.midX, y: f.midY)) { found = same[0]; break }
                    }
                    guard let found else {
                        throw ApplicationActionError.notExecuted("« \(item.label.prefix(60)) » est hors de l'écran et je n'ai pas pu l'y amener en faisant défiler la page. Aucun clic.")
                    }
                    if let approved = approvedPayment, GuardRules.paymentAmount(initial, button: found) != approved {
                        throw ApplicationActionError.guarded("Le montant a changé pendant que j'amenais le bouton à l'écran : rien n'a été payé.")
                    }
                    progress("« \(item.label.prefix(40)) » amené à l'écran en faisant défiler la page.")
                    item = found
                    lastClick = (label, item, initial, false, false)
                }
                for attempt in 1...3 {
                    do {
                        try checkApprovedPayment(initial, item)   // contrôle de sécurité du 11/12 : juste avant CHAQUE appui
                        before = ApplicationTargetResolver.fingerprint(initial)   // état AVANT ce clic
                        try await runtime.press(controlID: item.id, in: initial, requireVisibleHit: true); break
                    }
                    catch where attempt < 3 && Self.retryablePress(error) {
                        progress("La page a bougé avant le clic ; nouvelle lecture (\(attempt)/2)…")
                        try await Task.sleep(for: .milliseconds(250))
                        let fresh = try await settledPerception(try await reobserve(initial))
                        let reference = ApplicationControlReference(item)
                        let same = fresh.controls.filter { reference.matches($0) }
                        guard same.count == 1 else {
                            throw ApplicationActionError.notExecuted("La cible « \(item.label) » a changé de place pendant le chargement ; aucun clic. Redonne la consigne.")
                        }
                        initial = fresh; item = same[0]
                    }
                    // le test au point de clic a refusé : rien n'a été cliqué → échec net, pas de pause humaine
                    catch let stopped as DesktopHitApproximation { throw ApplicationActionError.notExecuted(stopped.message) }
                }
            }
            lastClick?.pressed = true
            unusedYes = nil   // le clic est parti : le « oui » est consommé
            approvedPayment = nil
            // Actualiser / Refresh : aucun effet visible n'est attendu ; le clic suffit
            let refreshLike = ["actualiser", "refresh", "reload", "recharger"].contains(ApplicationTargetResolver.normalized(item.label))
            // 18/10 (Gmail) : les onglets Promotions / Social acceptent le clic d'accessibilité sans
            // rien faire. Si RIEN n'a changé en 2 s, un seul vrai clic au pointeur sur la MÊME cible.
            if Self.pointerRetryAllowed(realRuntime: controlActivator == nil && sceneProvider == nil, refreshLike: refreshLike, agreed: agreed) {
                let moved = try? await waitFor(app, description: "", timeout: 2) { ApplicationTargetResolver.fingerprint($0) != before }
                if moved == nil {
                    let fresh = try await reobserve(initial)
                    let same = fresh.controls.filter { ApplicationControlReference(item).matches($0) }
                    if same.count == 1 {
                        progress("Le clic d'accessibilité n'a rien changé ; un vrai clic au pointeur…")
                        try await runtime.press(controlID: same[0].id, in: fresh, forcePointer: true, foregroundPointer: true, requireVisibleHit: true, retryAfterNoEffect: true)
                        initial = fresh; item = same[0]
                    }
                }
            }
            let gmailReply = ApplicationMailResolver.gmailSubject(initial) != nil
                && ["repondre", "reply"].contains(ApplicationTargetResolver.normalized(item.label))
            let newConversation = ApplicationConversationTarget.intent(label) != nil && [.chatGPT,.claude,.yukkai].contains(app)
            let final = try await waitFor(app, description: messageToLeave == nil
                    ? "Le clic a été tenté, mais son effet n'est pas observable. Je ne le déclare pas réussi."
                    : "Le clic sur « Envoyer » a été fait, mais le message n'a pas quitté le champ : regarde dans \(app.name) s'il est parti.") {
                // un envoi : la preuve est le message qui quitte son champ, dans la même fenêtre (avant, seul un bouton changé
                // à la même place comptait : un vrai envoi pouvait finir « incertain », et Ana dire « rien n'est parti »)
                if let leaving = messageToLeave {
                    return $0.windowIdentity == initial.windowIdentity && ProtectedGestures.outgoing(in: $0, app: app).text != leaving
                }
                if refreshLike { return true }
                if gmailReply { return (try? ApplicationMailResolver.replyEditor($0)) != nil }
                if newConversation { return ApplicationConversationTarget.emptyNewView($0) }
                if self.sceneProvider == nil, !self.qwen.access.permits(initial), !needsVisualProof {
                    return ApplicationClickLearningEvidence.prove(item: item, before: initial, after: $0) != nil
                }
                return ApplicationTargetResolver.fingerprint($0) != before
            }
            var learningProof = ApplicationClickLearningEvidence.prove(item: item, before: initial, after: final)
            if refreshLike && learningProof == nil { learningProof = "refresh_pressed" }
            if messageToLeave != nil { learningProof = "message_sent" }
            if gmailReply { learningProof = "reply_editor" }
            if newConversation { learningProof = "new_chat_view" }
            if let visualEffectVerifier {
                if try await visualEffectVerifier(label, item, initial, final) { learningProof = "visual_verified" }
                else { lastClick?.rejected = true; throw ApplicationActionError.noEvidence("Le clic a été tenté, mais la cible ou l'effet ne correspond pas à la consigne. Aucun geste appris.") }
            } else if (learningProof == nil || needsVisualProof), sceneProvider == nil, qwen.access.permits(initial), let beforeCapture = perceivedCapture {
                progress("Vérifier visuellement le résultat demandé avant de l'apprendre…")
                let visibleResult = try await settledPerception(final)
                let afterCapture = try await ScreenCaptureService().captureFrontmostWindow(matching: await captureInfo(visibleResult))
                let afterAnchor = try ApplicationVisualEffectAnchor(before: initial, after: visibleResult, item: item)
                guard try await qwen.verifyEffect(label, control: item, before: initial, after: visibleResult, beforeCapture: beforeCapture, afterCapture: afterCapture) else {
                    lastClick?.rejected = true
                    throw ApplicationActionError.noEvidence("Le clic a été tenté, mais Qwen ne confirme pas le bon contrôle et son effet. Aucun geste appris.")
                }
                let fresh = try await reobserve(visibleResult)
                guard afterAnchor.matches(fresh) else { throw ApplicationActionError.noEvidence("L'écran a changé pendant la vérification ; aucun geste appris.") }
                learningProof = "visual_verified"
            }
            if (learningProof == nil || (needsVisualProof && learningProof != "visual_verified")), sceneProvider == nil {
                throw ApplicationActionError.noEvidence("Le clic a été tenté ; un changement d'interface ne prouve pas le résultat demandé. La mémoire attend une preuve ou ta confirmation.")
            }
            do { try targetMemory.recordTarget(label, item: item, scene: initial, effect: learningProof) }
            catch { progress("Résultat vérifié ; apprentissage non enregistré : " + error.localizedDescription) }
            updateSpeechNames(final)
            dialogue.remember(item, app: app, scene: final)
            var facts=["app":effectiveBundle(app),"control":item.label,"effect":"interface_changed"]
            facts["memory_hit"] = String(memoryHit)
            facts["learning_proof"] = learningProof ?? "generic_change_unlearned"
            if let m=qwenMeasurement {
                facts["vision_model"]=m.model;facts["vision_seconds"]=String(m.seconds)
                if let n=m.inputTokens { facts["vision_input_tokens"]=String(n) }
                if let n=m.outputTokens { facts["vision_output_tokens"]=String(n) }
                if let n=m.costUSD { facts["vision_cost_usd"]=String(n) }
            }
            if messageToLeave != nil {
                facts["effect"] = "message_sent"
                return .init(summary: "Message envoyé dans \(app.name) : il a quitté le champ, après ton « oui ».", facts: facts)
            }
            return .init(summary: "\(label) activé dans \(app.name) ; changement d'interface observé.", facts:facts)
        case .newTab:
            guard app.browser else { throw ApplicationActionError.clarification("Les onglets sont disponibles dans Chrome, Firefox et Safari.") }
            let count = tabCount(initial)
            try runtime.key(17, flags: .maskCommand, in: initial)
            _ = try await waitFor(app, description: "L'ouverture de l'onglet n'a pas été vérifiée.") { self.tabCount($0) > count }
            return .init(summary: "Nouvel onglet observé dans \(app.name).", facts: ["app": effectiveBundle(app), "effect": "tab_count_increased"])
        case .back:
            guard app.browser else { throw ApplicationActionError.clarification("Le retour de page est disponible dans Chrome, Firefox et Safari.") }
            let names = ["retour", "page precedente", "back", "revenir"]
            let candidates = initial.controls.filter { names.contains(ApplicationTargetResolver.normalized($0.label)) && $0.enabled }
            // rien n'est tenté : un refus net (banc réel du 09/12 : un onglet neuf finissait en « vérifie à l'écran »)
            guard candidates.count == 1, let item = candidates.first else { throw ApplicationActionError.notExecuted("Il n'y a pas de page précédente dans cet onglet : je ne suis pas revenue en arrière.") }
            try await runtime.press(controlID: item.id, in: initial)
            _ = try await waitFor(app, description: "Le retour à la page précédente n'a pas été vérifié.") { $0.windowURL != initial.windowURL || $0.documentURL != initial.documentURL || self.pageURLs($0) != self.pageURLs(initial) }
            return .init(summary: "Retour à la page précédente observé dans \(app.name).", facts: ["app": effectiveBundle(app), "effect": "page_changed"])
        case .closePopup:
            // 11/12 : « ferme la pop-up », « refuse les cookies » : bannière de cookies refusée, ou fenêtre de la page
            // (newsletter, promotion) fermée par SON bouton ; sinon Échap. « Échap » et « ferme le menu » restent Échap (.dismiss).
            guard app.browser, initial.sheetOpen == false, let closer = PopupCloser.target(initial, asked: true) else {
                return try await perform(.init(app: app, operation: .dismiss), progress: progress)
            }
            do {
                if let controlActivator { try await controlActivator(closer, initial) } else { try await runtime.pressAXOnly(controlID: closer.id, in: initial) }
                guard await PopupCloser.confirm(closer, after: initial, observe: { try await self.observe(app) }) else {
                    throw ApplicationActionError.noEvidence("« \(closer.label.isEmpty ? closer.help : closer.label) » pressé dans \(app.name), mais la fenêtre est toujours là.")
                }
                return .init(summary: "Fenêtre de la page fermée dans \(app.name) (« \(closer.label.isEmpty ? closer.help : closer.label) »).",
                             facts: ["app": effectiveBundle(app), "effect": "popup_closed"])
            }
        case .dismiss:
            // Bug d'Ana, 06/12 : une feuille « Enregistrer sous » ou « Ouvrir » ne reçoit pas Échap (son panneau est servi par
            // un autre programme) et bloquait l'app. Feuille ouverte, sans menu ouvert dedans : appuyer sur SON Annuler (appui
            // seul, jamais de clic de secours), puis relire qu'elle a disparu. Sans Annuler lisible : Échap, comme avant.
            if let cancel = SheetCloser.target(initial) {
                if let controlActivator { try await controlActivator(cancel, initial) } else { try await runtime.pressAXOnly(controlID: cancel.id, in: initial) }
                switch await SheetCloser.confirm(after: initial, observe: { try await self.observe(app) }) {
                case .closed(let stillOpen):
                    return .init(summary: stillOpen ? "Feuille du dessus refermée dans \(app.name) (« \(cancel.label) ») ; une autre feuille reste ouverte."
                                                    : "Feuille refermée dans \(app.name) (« \(cancel.label) »), sans rien enregistrer ni ouvrir.",
                                 facts: ["app": effectiveBundle(app), "effect": "sheet_closed", "sheet_open": stillOpen ? "true" : "false"])
                case .appWithoutWindow:
                    return .init(summary: "Feuille refermée dans \(app.name) (« \(cancel.label) ») ; l'app n'a plus de fenêtre ouverte.",
                                 facts: ["app": effectiveBundle(app), "effect": "sheet_closed", "sheet_open": "false"])
                case .stillOpen:
                    throw ApplicationActionError.noEvidence("« \(cancel.label) » pressé dans \(app.name), mais la feuille est toujours ouverte.")
                }
            }
            // Échap seulement : referme un menu, une bulle ou un panneau sans rien choisir. Rien d'ouvert : rien à fermer.
            let before = ApplicationTargetResolver.fingerprint(initial)
            // 2e passage réel, 04/12 : dans WhatsApp, un Échap de trop referme la discussion ouverte. Champ du message
            // visible et aucun menu ouvert : rien à fermer, Échap n'est pas envoyé.
            if app == .whatsapp, Self.nothingToDismiss(initial) {
                return .init(summary: "Rien à fermer dans WhatsApp : aucun menu ni bulle ouvert ; Échap n'est pas envoyé.",
                             facts: ["app": effectiveBundle(app), "effect": "nothing_to_close"])
            }
            if let keyPresser { try await keyPresser(53) } else { try runtime.key(53, in: try await observe(app)) }
            let closed = (try? await waitFor(app, description: "", timeout: 1.5) { ApplicationTargetResolver.fingerprint($0) != before }) != nil
            if initial.sheetOpen, !SheetCloser.menuOpen(initial), !closed {
                throw ApplicationActionError.noEvidence("Une feuille est ouverte dans \(app.name) : aucun bouton Annuler lisible, et Échap ne l'a pas refermée.")
            }
            return .init(summary: closed ? "Menu ou bulle refermé dans \(app.name) (Échap)." : "Échap envoyé dans \(app.name) ; rien ne s'est refermé (aucun menu ouvert).",
                         facts: ["app": effectiveBundle(app), "effect": closed ? "dismissed" : "nothing_to_close"])
        case .scrollDown, .scrollUp:
            let before = ApplicationTargetResolver.scrollFingerprint(initial)
            let down = command.operation == .scrollDown
            // Banc d'Ana, 01/12 : la touche Page suivante n'atteint pas la page quand le focus est ailleurs (Chrome après
            // une navigation). D'abord par l'accessibilité (un élément plus bas amené à l'écran) ; sinon la touche ; si rien ne
            // change encore, le dire comme un fait, sans pause humaine et sans prétendre avoir montré du nouveau.
            // Sans touche ni pointeur : demander au navigateur d'amener à l'écran un élément situé une page plus loin.
            var moved = false
            if sceneProvider == nil, let window = initial.windowFrame {
                let wanted = down ? window.maxY + window.height * 0.6 : window.minY - window.height * 0.6
                let beyond = initial.controls.filter { c in
                    guard c.actions.contains("AXScrollToVisible"), let f = c.frame, f.height > 1, f.width > 1 else { return false }
                    return down ? f.minY >= window.maxY : f.maxY <= window.minY
                }
                if let target = beyond.min(by: { abs(($0.frame?.midY ?? 0) - wanted) < abs(($1.frame?.midY ?? 0) - wanted) }),
                   (try? runtime.scrollToVisible(controlID: target.id, in: initial)) != nil {
                    moved = (try? await waitFor(app, description: "", timeout: 2) { ApplicationTargetResolver.scrollFingerprint($0) != before }) != nil
                }
            }
            if !moved {
                let live = sceneProvider == nil ? try await observe(app) : initial
                try runtime.key(down ? 121 : 116, in: live)
                moved = (try? await waitFor(app, description: "", timeout: 2) { ApplicationTargetResolver.scrollFingerprint($0) != before }) != nil
            }
            guard moved else {
                return .init(summary: "Défilement envoyé dans \(app.name), mais rien de nouveau n'est lisible : soit la page est au bout, soit elle n'a pas défilé.",
                             facts: ["app": effectiveBundle(app), "effect": "no_visible_change"])
            }
            return .init(summary: "Défilement effectué ; changement du contenu visible observé dans \(app.name).", facts: ["app": effectiveBundle(app), "effect": "visible_content_changed"])
        case .setChecked(let label, let checked):
            // 17/10 (httpbin) : un bouton radio (« Large ») se coche comme une case ; Chrome
            // donne son état dans la valeur (0/1). Une radio ne se décoche pas : on en choisit une autre.
            let roles: Set<String> = checked ? ["AXCheckBox", "AXRadioButton"] : ["AXCheckBox"]
            if !checked, (try? ApplicationFormResolver.control(label, roles: ["AXRadioButton"], scene: initial)) != nil {
                throw ApplicationActionError.clarification("« \(label) » est un choix unique : il ne se décoche pas. Coche une autre option.")
            }
            var scene = try await waitFor(app, description: "La case \(label) n'expose pas encore un état lisible.") { scene in
                guard let item = try? ApplicationFormResolver.control(label, roles: roles, scene: scene) else { return false }
                return ApplicationFormResolver.checked(item) != nil
            }
            var item = try ApplicationFormResolver.control(label, roles: roles, scene: scene)
            guard let state = ApplicationFormResolver.checked(item) else { throw ApplicationActionError.noEvidence("L'état de cette case est indéterminé.") }
            if state != checked {
                if try await confirmPurchaseIfNeeded(purchaseLabels(item, label), app: app, progress: progress) {  // le contrôle réellement visé
                    (scene, item) = try await freshAfterHuman(app, item, waitedOn: scene)
                }
                try await runtime.press(controlID: item.id, in: scene)
            }
            _ = try await waitFor(app, description: "L'état demandé de la case n'a pas été vérifié.") { scene in
                guard let item = try? ApplicationFormResolver.control(label, roles: roles, scene: scene) else { return false }
                return ApplicationFormResolver.checked(item) == checked
            }
            return .init(summary: "Case \(label) \(checked ? "cochée" : "décochée") et relue dans \(app.name).", facts: ["app": bundleID, "control": label, "checked": String(checked), "already_satisfied": String(state == checked)])
        case .choose(let option, let field):
            var chosen = option
            var popup = try ApplicationFormResolver.control(field, roles: ["AXPopUpButton", "AXComboBox"], scene: initial)
            guard !ApplicationTargetResolver.protected(popup.label), !ApplicationTargetResolver.protected(option) else { throw ApplicationActionError.protectedAction }
            if !ApplicationFormResolver.optionSelected(option, control: popup) {
                let agreed = try await confirmPurchaseIfNeeded(purchaseLabels(popup, option, field), app: app, progress: progress)
                if agreed { (initial, popup) = try await freshAfterHuman(app, popup, waitedOn: initial) }
                try await runtime.press(controlID: popup.id, in: initial)
                var menu = try await waitFor(app, description: "Les choix de ce menu ne sont pas lisibles.") { scene in
                    (try? ApplicationFormResolver.control(option, roles: ["AXMenuItem", "AXRadioButton"], scene: scene)) != nil
                }
                var choice = try ApplicationFormResolver.control(option, roles: ["AXMenuItem", "AXRadioButton"], scene: menu)
                guard !ApplicationTargetResolver.protected(choice.label) else { throw ApplicationActionError.protectedAction }
                if !agreed, try await confirmPurchaseIfNeeded(purchaseLabels(choice), app: app, progress: progress) {  // le choix réellement visé
                    (menu, choice) = try await freshAfterHuman(app, choice, waitedOn: menu)
                }
                try await runtime.press(controlID: choice.id, in: menu)
                chosen = choice.label                       // relire le VRAI nom choisi (« Prix : Ordre croissant »)
            }
            _ = try await waitFor(app, description: "Le choix demandé n'a pas été relu.") { scene in
                guard let item = try? ApplicationFormResolver.control(field, roles: ["AXPopUpButton", "AXComboBox"], scene: scene) else { return false }
                return ApplicationFormResolver.optionSelected(chosen, control: item)
            }
            return .init(summary: "\(chosen) choisi dans \(field) et relu.", facts: ["app": bundleID, "control": field, "option": chosen, "effect": "option_verified"])
        case .draftDocument, .fillDocument: throw ApplicationActionError.clarification("Le document doit être préparé par le moteur de mission.")
        case .close, .pause, .unsupported: throw DesktopRuntimeError.unsupported
        }
    }
    /// Préparation des seuls autotests. Cette méthode n'est jamais appelée
    /// par l'exécuteur des consignes : un brouillon personnel reste intact.
    func prepareYukkaiAcceptance(ownedTexts: Set<String>, progress: @escaping (String) -> Void) async throws {
        _ = try await run(.init(app: .yukkai, operation: .click("Ajouter")), progress: progress)
        let scene = try await observe(.yukkai)
        guard ApplicationTargetResolver.yukkaiNewChatView(scene) else { throw DesktopRuntimeError.changed() }
        let editor = try ApplicationTargetResolver.input(scene, purpose: "draft")
        if editor.value.isEmpty { return }
        guard ownedTexts.contains(editor.value) else { throw ApplicationActionError.existingDraft }
        try runtime.clearAcceptanceText(controlID: editor.id, in: scene, expected: editor.value)
        _ = try await waitFor(.yukkai, description: "Le brouillon de test n'a pas pu être remis à vide.", predicate: ApplicationTargetResolver.yukkaiEmptyDraft)
        progress("Préparation : ancien texte synthétique reconnu exactement ; champ relu vide. Aucun autre brouillon remplacé.")
    }

    private func openTelegramMenu(_ initial: DesktopScene, progress: @escaping (String) -> Void) async throws -> ProcedureProof {
        var scene = initial
        if !ApplicationTargetResolver.telegramMenuVisible(scene) {
            let control = try ApplicationTargetResolver.named("Main menu", scene: scene)
            try await runtime.press(controlID: control.id, in: scene)
            for _ in 0..<4 {
                try await Task.sleep(for: .milliseconds(150))
                scene = try await reobserve(scene)
                if ApplicationTargetResolver.telegramMenuVisible(scene) { break }
            }
            if !ApplicationTargetResolver.telegramMenuVisible(scene) {
                progress("Réessayer l'ouverture du menu Telegram…")
                let fresh = try ApplicationTargetResolver.named("Main menu", scene: scene)
                try await runtime.press(controlID: fresh.id, in: scene, forcePointer: true, foregroundPointer: true)
                scene = try await waitFor(.telegram, description: "Le menu Telegram n'a pas pu être observé.", predicate: ApplicationTargetResolver.telegramMenuVisible)
            }
        }
        guard ApplicationTargetResolver.telegramMenuVisible(scene) else { throw ApplicationActionError.noEvidence("Menu Telegram non observé.") }
        return .init(summary: "Menu Telegram ouvert ; Messages enregistrés et Paramètres observés.", facts: ["app": scene.bundleID, "effect": "main_menu_visible"])
    }

    /// Alex, 01/12 : « prépare un brouillon pour X qui dit … ». Nouveau message Gmail rempli et relu ; Gmail le garde en
    /// brouillon. Le bouton Envoyer n'est jamais pressé (envoi bloqué tant que la validation Face ID n'existe pas).
    private func compose(_ app: SupportedApplication, initial: DesktopScene, to: String, subject: String, body: String,
                         progress: @escaping (String) -> Void) async throws -> ProcedureProof {
        // avant tout geste : un refus net (rien n'a été fait), pas une pause « effet incertain »
        guard app.browser, ApplicationMailResolver.gmailURL(initial) != nil else {
            throw ApplicationActionError.notExecuted("Préparer un nouveau message marche dans Gmail. Ouvre d'abord Gmail : dans \(app.name), va sur Gmail.")
        }
        var scene = initial
        if (try? ApplicationMailResolver.composeFields(scene)) == nil {
            let button: DesktopControl
            do { button = try ApplicationMailResolver.composeButton(scene) }
            catch { throw ApplicationActionError.notExecuted(error.localizedDescription) }
            progress("Ouvrir un nouveau message Gmail…")
            try await runtime.press(controlID: button.id, in: scene)
            scene = try await waitFor(app, description: "Gmail n'a pas ouvert la fenêtre Nouveau message.") { (try? ApplicationMailResolver.composeFields($0)) != nil }
        }
        var fields = try ApplicationMailResolver.composeFields(scene)
        guard let recipient = fields.to else { throw ApplicationActionError.notExecuted("Je ne trouve pas le champ du destinataire dans le nouveau message.") }
        guard ApplicationMailResolver.draftText(fields.body, scene: scene).isEmpty else { throw ApplicationActionError.existingDraft }
        // Le destinataire : saisi dans le champ actif, puis prouvé plus bas par son étiquette dans le message
        // (Gmail ouvre une liste de suggestions qui prend le focus : le champ lui-même n'est plus relisible).
        progress("Destinataire dans \(app.name)…")
        try await runtime.enterText(to, controlID: recipient.id, in: scene)
        // Le vrai curseur avance avec Tab, comme au clavier : Tab valide l'adresse (ou le premier contact proposé),
        // puis passe à l'objet, puis au corps. Tab n'envoie rien. Un focus posé par l'accessibilité seule ne
        // suffisait pas dans Chrome : le collage n'arrivait nulle part.
        // Avancer jusqu'à l'objet : la ligne des destinataires se replie et le message ne bouge plus.
        scene = try await tabToComposeField(app) { $0.subject ?? $0.body }
        if !subject.isEmpty, let field = try ApplicationMailResolver.composeFields(scene, needsRecipient: false).subject {
            _ = try await write(subject, item: field, scene: scene, app: app, purpose: "Objet", progress: progress)
            scene = try await waitFor(app, description: "Le corps du nouveau message n'est plus visible.") { (try? ApplicationMailResolver.composeFields($0, needsRecipient: false)) != nil }
        }
        fields = try ApplicationMailResolver.composeFields(scene, needsRecipient: false)
        _ = try await write(body, item: fields.body, scene: scene, app: app, purpose: "Brouillon", progress: progress)
        _ = try await waitFor(app, description: "Le texte est saisi, mais le destinataire n'est plus visible dans le nouveau message.") { live in
            guard ApplicationMailResolver.recipientShown(to, scene: live), let f = try? ApplicationMailResolver.composeFields(live, needsRecipient: false) else { return false }
            return ApplicationMailResolver.textMatches(f.body, expected: body, scene: live)
        }
        let address = to.contains("@")
        return .init(summary: "Brouillon prêt dans Gmail pour \(to)\(subject.isEmpty ? "" : ", objet « \(subject) »") ; texte relu. Rien n'est envoyé : Gmail le garde dans les brouillons."
                        + (address ? "" : " Le destinataire n'est pas une adresse : vérifie-le avant tout envoi."),
                     facts: ["app": effectiveBundle(app), "effect": "compose_draft_written", "recipient": to, "characters": String(body.count)])
    }
    /// Amener le curseur sur un champ du nouveau message avec Tab (4 au plus) ; rend la scène où ce champ a le focus.
    private func tabToComposeField(_ app: SupportedApplication, pick: (ApplicationMailResolver.Compose) -> DesktopControl?) async throws -> DesktopScene {
        for attempt in 0..<5 {
            try await Task.sleep(for: .milliseconds(450))
            let live = try await observe(app)
            if let fields = try? ApplicationMailResolver.composeFields(live, needsRecipient: false), let target = pick(fields),
               live.focusedControlID == target.id { return live }
            guard attempt < 4 else { break }
            try runtime.key(48, in: live)
        }
        throw ApplicationActionError.noEvidence("Je n'ai pas pu placer le curseur dans le nouveau message. Le brouillon n'est pas déclaré prêt.")
    }
    /// Ouvrir un mail de la liste Gmail par le lien de son sujet ; preuve : adresse du message et liste disparue.
    private func openMailRow(_ app: SupportedApplication, initial: DesktopScene, progress: @escaping (String) -> Void,
                             choose: @escaping (DesktopScene) throws -> (DesktopControl, String)) async throws -> ProcedureProof {
        let ready: DesktopScene
        do {
            ready = try await waitFor(app, description: "Je ne vois pas la liste de réception Gmail. Aucun clic effectué ; ouvre la boîte de réception.") { (try? ApplicationMailResolver.inboxRows($0)) != nil }
        } catch is CancellationError { throw CancellationError() }
        catch { throw ApplicationActionError.notExecuted(error.localizedDescription) }
        let row: DesktopControl, note: String, link: DesktopControl
        do {
            (row, note) = try choose(ready)
            link = try ApplicationMailResolver.subjectLink(in: row, scene: ready)
        } catch { throw ApplicationActionError.notExecuted(error.localizedDescription) }
        let subject = ApplicationMailResolver.linkSubject(link)
        progress("Ouvrir le mail « \(subject.prefix(60)) »…")
        try await runtime.press(controlID: link.id, in: ready)
        let opened = try await waitFor(app, description: "Le lien du sujet a été activé, mais Gmail n'a pas affiché ce mail. Aucune case n'a été cochée.") {
            ApplicationMailResolver.conversationOpened($0, row: row)
        }
        return .init(summary: "Mail « \(subject.prefix(80)) » ouvert\(note) ; Gmail affiche le message.",
                     facts: ["app": effectiveBundle(app), "effect": "mail_opened", "subject": String(subject.prefix(120)),
                             "url": ApplicationMailResolver.gmailURL(opened)?.absoluteString ?? ""])
    }
    private func write(_ text: String, item: DesktopControl, scene: DesktopScene, app: SupportedApplication, purpose: String, progress: @escaping (String) -> Void, expectedExisting: String? = nil) async throws -> ProcedureProof {
        guard !text.isEmpty, text.count <= 4000 else { throw ApplicationActionError.clarification("Le texte doit contenir entre 1 et 4 000 caractères.") }
        // relecture à froid du 11/12 : quel que soit le chemin (brouillon, réponse, recherche, liste d'actions), Ana ne tape jamais
        // une carte, un code ou un mot de passe : jugé sur le champ RÉELLEMENT visé et sur le texte
        if assistantDriven, TestIdentity.forbiddenField([item.label, item.help, item.identifier].joined(separator: " ")) || TestIdentity.looksLikeCard(text) {
            throw ApplicationActionError.guarded("Carte, code ou mot de passe : c'est à toi de le taper. Rien n'a été écrit.")
        }
        progress("\(purpose) dans \(app.name) ; vérifier la saisie…")
        var liveScene = scene
        var liveItem = item
        // Le champ contient déjà exactement ce texte (même réponse redemandée) : rien à retaper, on relit seulement.
        let alreadyThere = expectedExisting == nil && textWriter == nil && purpose != "Recherche"
            && ApplicationMailResolver.textMatches(item, expected: text, scene: scene)
        for attempt in 0..<3 where !alreadyThere {
            do {
                if let textWriter {
                    guard liveItem.value.isEmpty || liveItem.value == text || purpose == "Recherche" || expectedExisting != nil else { throw ApplicationActionError.existingDraft }
                    try await textWriter(text, liveItem, liveScene)
                } else { try await runtime.enterText(text, controlID: liveItem.id, in: liveScene, replaceExisting: purpose == "Recherche" || expectedExisting != nil, expectedExisting: expectedExisting) }
                break
            } catch DesktopRuntimeError.changedTarget {
                guard attempt < 2 else { throw DesktopRuntimeError.changedTarget }  // garde la raison déjà notée
                try Task.checkCancellation()
                try await Task.sleep(for: .milliseconds(150))
                // Le champ peut être reconstruit à la prise de focus. La
                // fenêtre et le processus d'origine doivent toujours être là.
                liveScene = try await reobserve(liveScene)
                let candidates = liveScene.controls.filter { $0.textInput && ApplicationControlReference(item).matches($0) }
                guard candidates.count == 1, let fresh = candidates.first else { throw DesktopRuntimeError.changed() }
                if let expectedExisting, fresh.value != expectedExisting && fresh.value != text { throw DesktopRuntimeError.changed() }
                liveItem = fresh
                progress("Champ relu après prise de focus ; aucune frappe dans une autre fenêtre.")
            }
        }
        let final = try await waitFor(app, description: "La saisie n'a pas pu être relue. Elle n'est pas déclarée réussie.") { newScene in
            Self.writtenField(liveItem, text: text, in: newScene) != nil
        }
        dialogue.remember(item, app: app, scene: final)
        return .init(summary: "\(purpose) saisi et relu dans \(app.name). Aucun envoi effectué.", facts: ["app": effectiveBundle(app), "control": item.label, "characters": String(text.count), "effect": "text_verified", "input_method": ApplicationMailResolver.requiresNativeInput(item, scene: scene) ? "native_paste" : "accessibility_or_keyboard"])
    }
    /// Le champ où le texte a été écrit, relu. D'abord le même exactement ; s'il a seulement bougé (exploration de
    /// WhatsApp, 04/12 : la recherche se réorganise en montrant ses résultats), le SEUL champ de même rôle, même nom
    /// et même identifiant ; sinon le SEUL champ qui contient exactement ce texte. Deux candidats ou aucun : rien.
    static func writtenField(_ item: DesktopControl, text: String, in scene: DesktopScene) -> DesktopControl? {
        let holds: (DesktopControl) -> Bool = { ApplicationMailResolver.textMatches($0, expected: text, scene: scene) }
        let exact = scene.controls.filter { $0.textInput && ApplicationControlReference(item).matches($0) }
        if exact.count == 1 { return holds(exact[0]) ? exact[0] : nil }
        if !exact.isEmpty { return nil }
        let moved = scene.controls.filter { $0.textInput && $0.enabled && $0.role == item.role && $0.label == item.label && $0.identifier == item.identifier }
        if moved.count == 1 { return holds(moved[0]) ? moved[0] : nil }
        if !moved.isEmpty { return nil }
        let holding = scene.controls.filter { $0.textInput && $0.enabled && holds($0) }
        return holding.count == 1 ? holding[0] : nil
    }

    /// Relire la même fenêtre ; si l'IA qui pilote a repris le premier plan, réactiver d'abord la fenêtre d'origine.
    /// Relecture à froid du 11/12 : les yeux regardent une image prise MAINTENANT (la lecture a pu être refaite pendant
    /// l'attente du chargement) ; sans nouvelle image, pas de vision. Un essai donne la sienne.
    private func freshCapture(_ scene: DesktopScene, earlier: ScreenCapture) async -> ScreenCapture? {
        guard sceneProvider == nil else { return earlier }
        guard let info = try? await captureInfo(scene) else { return nil }
        return try? await ScreenCaptureService().captureFrontmostWindow(matching: info)
    }

    /// Dégage la page avant un geste : refuse une bannière de cookies ; ferme un dialogue de la page seulement si la cible
    /// demandée n'est pas visible (ou est derrière lui). Rend la lecture après fermeture (ou la même, si rien n'a été fait).
    /// Au plus trois fenêtres de suite (une bannière, puis une promotion, puis une newsletter).
    private func clearPopups(_ app: SupportedApplication, _ scene: DesktopScene, wanted: String, progress: @escaping (String) -> Void) async throws -> DesktopScene {
        var current = scene
        for _ in 0..<3 {
            var closer = PopupCloser.isAccept(wanted) ? nil : PopupCloser.cookieRefusal(current)
            if closer == nil, let page = PopupCloser.page(current), let dialog = PopupCloser.dialogs(current, page: page).last {
                let found = (try? clickCandidates(wanted, scene: current)) ?? []
                if found.isEmpty || found.allSatisfy({ !PopupCloser.inside($0, dialog) }) { closer = PopupCloser.target(current) }
            }
            guard let closer else { return current }
            let name = closer.label.isEmpty ? closer.help : closer.label
            if let controlActivator { try await controlActivator(closer, current) } else { try await runtime.pressAXOnly(controlID: closer.id, in: current) }
            guard await PopupCloser.confirm(closer, after: current, observe: { try await self.observe(app) }) else {
                progress("« \(name) » pressé, mais la fenêtre de la page est toujours là.")
                return try await observe(app)
            }
            progress("Fenêtre gênante fermée dans \(app.name) : « \(name) ».")
            current = try await observe(app)
        }
        return current
    }

    private func reobserve(_ scene: DesktopScene, allowLayoutChange: Bool = false) async throws -> DesktopScene {
        if await runtime.regainForeground(expectedBundle: scene.bundleID) { onForegroundRegained?() }
        return try runtime.reobserveSameWindow(scene, allowLayoutChange: allowLayoutChange)
    }
    /// Missions confiées par une IA (MCP) : reprendre le premier plan à l'app pilote, jamais à un humain.
    /// La garde des gestes protégés (D30). Celle de départ refuse tout : le pilote se comporte comme avant.
    var protectedGate: ProtectedGestureGate = ClosedProtectedGate()
    /// Les familles allumées pour la mission en cours. Quand c'est une IA qui pilote : seulement celles que l'humain
    /// accepte de valider à la voix (D31), sinon aucune.
    var openProtectedFamilies: Set<ProtectedFamily> { assistantDriven ? protectedGate.voiceFamilies : protectedGate.enabledFamilies }

    /// D37 : une étape d'achat (« Ajouter au panier ») demandée par une IA attend le « oui » d'Alex à la voix, quel que
    /// soit le geste qui la fait (clic, ouvrir, cocher, choisir) ; payer reste toujours refusé. Alex lui-même décide seul.
    /// Après une attente de la décision d'Alex (son « oui » à la voix, son empreinte) : relire la fenêtre et retrouver
    /// EXACTEMENT le même contrôle, puis agir sur cette lecture-là (premier vrai envoi du 07/12 : une lecture vaut pour un
    /// seul geste ; et pendant l'attente, la fenêtre a pu changer). Pas le même contrôle, ou une autre fenêtre : rien.
    private func freshAfterHuman(_ app: SupportedApplication, _ item: DesktopControl, waitedOn scene: DesktopScene) async throws -> (DesktopScene, DesktopControl) {
        let fresh = try await observe(app)
        guard fresh.windowIdentity == scene.windowIdentity, let control = Self.sameControl(item, in: fresh) else {
            throw ApplicationActionError.guarded("La fenêtre a changé pendant que je t'attendais : ce n'est plus ce que tu as validé. Rien n'a été fait.")
        }
        return (fresh, control)
    }

    /// Le même contrôle dans une nouvelle lecture : un seul qui lui corresponde (rôle, nom, place), sinon aucun.
    /// Parmi plusieurs contrôles qui portent le nom dit, le seul dont le nom COMMENCE par lui (« Grégoire » → « Gregoire
    /// Lambert », pas « Vous : … Grégoire … ») ; nil s'il n'y en a pas exactement un (alors VoiceAction demande lequel).
    nonisolated static func leadingName(_ label: String, _ candidates: [DesktopControl]) -> DesktopControl? {
        let want = ApplicationTargetResolver.normalized(label).trimmingCharacters(in: .whitespaces)
        guard !want.isEmpty else { return nil }
        let leading = candidates.filter { c in
            let name = ApplicationTargetResolver.normalized(c.visibleText.first ?? c.label).trimmingCharacters(in: .whitespaces)
            return name == want || name.hasPrefix(want + " ") || name.hasPrefix(want + ",")
        }
        return leading.count == 1 ? leading[0] : nil
    }

    static func sameControl(_ item: DesktopControl, in scene: DesktopScene) -> DesktopControl? {
        let same = scene.controls.filter { ApplicationControlReference(item).matches($0) }
        return same.count == 1 ? same[0] : nil
    }

    /// Un second clic au pointeur (le clic d'accessibilité n'a rien changé en 2 s) : jamais après un « oui » donné pour ce
    /// geste, qui ne vaut que pour UN clic ; jamais pour « Actualiser » ; jamais avec un pilote d'essai.
    static func pointerRetryAllowed(realRuntime: Bool, refreshLike: Bool, agreed: Bool) -> Bool {
        realRuntime && !refreshLike && !agreed
    }

    /// Tout ce qui nomme un contrôle (nom, texte visible, identifiant), puis les noms demandés.
    private func purchaseLabels(_ item: DesktopControl, _ asked: String...) -> [String] {
        [item.label, item.visibleText.joined(separator: " "), item.identifier] + asked
    }

    /// Vérifiée sur le libellé du contrôle RÉELLEMENT visé, juste avant le geste (revue de sécurité du 06/12 : un nom
    /// demandé anodin pouvait viser « Ajouter au panier »). Rend vrai quand le « oui » a été demandé et entendu.
    @discardableResult
    private func confirmPurchaseIfNeeded(_ labels: [String], app: SupportedApplication, progress: @escaping (String) -> Void,
                                         reuseKey: String? = nil) async throws -> Bool {
        guard assistantDriven, let label = labels.first(where: { !$0.isEmpty && GuardRules.isPurchaseStep($0) }) else { return false }
        if let reuseKey, yesStillValid(reuseKey) {
            progress("Ton « oui » de tout à l'heure vaut encore pour ce geste, qui n'a pas encore été fait.")
            return true
        }
        progress("Étape d'achat demandée par l'IA : j'attends ton « oui » à voix haute.")
        guard await protectedGate.confirmByVoice(GuardRules.purchaseQuestion(label, app: app.name), what: "Étape d'achat") else {
            throw ApplicationActionError.guarded(protectedGate.voiceRefusal ?? "Je n'ai pas entendu ton « oui » : rien n'a été ajouté au panier.")
        }
        // contrôle de sécurité du 11/12 : seul un CLIC peut réutiliser ce « oui », sur le même bouton de la même page
        unusedYes = reuseKey.map { ($0, Date()) }
        return true
    }

    /// Vague d'achats du 11/12 : le « oui » d'Alex était redemandé pour le même article (le geste avait échoué AVANT le clic,
    /// puis Ana réessayait). Un « oui » vaut UN clic : tant que ce clic n'a pas eu lieu, il vaut encore 90 s pour le même
    /// geste dans la même app ; il est effacé dès qu'un clic part.
    private var unusedYes: (key: String, at: Date)?
    /// Contrôle de sécurité du 11/12 : le « oui » est lié à l'app, à la PAGE (son adresse, ou la fenêtre) et au CONTRÔLE (rôle,
    /// nom, identifiant) ; une autre page, un autre bouton, ou toute autre commande entre-temps l'effacent.
    static func yesKey(_ app: SupportedApplication, item: DesktopControl, scene: DesktopScene) -> String {
        let page = cartURLs(scene).first(where: { !$0.isEmpty }) ?? (scene.windowIdentity ?? scene.windowTitle)
        let frame = item.frame.map { "\(Int($0.minX)),\(Int($0.minY)),\(Int($0.width)),\(Int($0.height))" } ?? ""
        return [app.bundleID, page, item.role, ApplicationTargetResolver.normalized(item.label), item.identifier, frame,
                (item.parentPath ?? []).map(String.init).joined(separator: "."), item.ancestors.joined(separator: ".")].joined(separator: "|")
    }
    /// Le montant accepté par Alex, relu sur la lecture qui sert au clic ; sinon rien n'est cliqué.
    private func checkApprovedPayment(_ scene: DesktopScene, _ item: DesktopControl) throws {
        guard let approved = approvedPayment else { return }
        guard GuardRules.paymentAmount(scene, button: item) == approved else {
            approvedPayment = nil
            throw ApplicationActionError.guarded("Le montant a changé depuis ton accord : ce n'est plus ce que tu as validé. Rien n'a été payé.")
        }
    }

    private func yesStillValid(_ key: String) -> Bool {
        guard let u = unusedYes, u.key == key, Date().timeIntervalSince(u.at) < 90 else { return false }
        return true
    }

    /// Un clic protégé n'est fait qu'après l'accord de l'humain pour ce geste précis, si sa famille est allumée.
    /// Sinon il est refusé, comme avant.
    /// Rend la lecture de la fenêtre faite APRÈS l'accord, et le même bouton dans cette lecture : c'est sur elle que se
    /// fait le clic (une lecture vaut pour un seul geste, et la nouvelle annule l'ancienne).
    private func clearProtectedClick(_ item: DesktopControl, label: String, app: SupportedApplication, scene: DesktopScene,
                                     progress: @escaping (String) -> Void) async throws -> (DesktopScene, DesktopControl) {
        let open = openProtectedFamilies
        var families = Set<ProtectedFamily>()
        for decision in [ProtectedGestures.decide(control: item, enabled: open), ProtectedGestures.decide(label: label, enabled: open)] {
            switch decision {
            case .free: continue
            case .refused: throw ApplicationActionError.protectedAction
            case .needsHuman(let found): families.formUnion(found)
            }
        }
        guard !families.isEmpty else { throw ApplicationActionError.protectedAction }
        let outgoing = ProtectedGestures.outgoing(in: scene, app: app)
        // on ne demande pas de valider ce qu'on ne peut pas montrer
        if !families.isDisjoint(with: [.send, .share]), outgoing.recipient.isEmpty, outgoing.text.isEmpty {
            throw ApplicationActionError.guarded("Je ne lis ni destinataire ni texte dans cette fenêtre : je ne te demande pas de valider ce que tu ne peux pas voir. Rien n'a été fait.")
        }
        // D31 : quand c'est une IA qui demande, l'humain n'a que sa voix pour juger : il doit entendre à qui et quoi
        if assistantDriven, !families.isDisjoint(with: [.send, .share]), outgoing.recipient.isEmpty || outgoing.text.isEmpty {
            throw ApplicationActionError.guarded("Je ne lis pas \(outgoing.recipient.isEmpty ? "à qui part le message" : "le texte du message") dans \(app.name) : je ne te demande pas de valider à l'aveugle. Rien n'a été envoyé.")
        }
        // D41 : le nom des documents joints fait partie de ce qui est lu à voix haute avant l'envoi
        let files = attachedWindow == scene.windowIdentity ? attachedFiles : []
        let joined = families.contains(.send) && !files.isEmpty ? " — pièce jointe : " + files.joined(separator: ", ") : ""
        let request = ProtectedGestureRequest(families: families, app: app.name, window: String(scene.windowTitle.prefix(120)),
                                              control: String(item.label.prefix(120)), recipient: outgoing.recipient, text: outgoing.text + joined)
        // contrôle de sécurité du 11/12 : un geste qui mêle un geste lourd (payer, donner un accès, supprimer) à un envoi, un
        // partage ou un appel est refusé : chaque question ne porte que sur un seul genre de geste
        let heavy = !families.isDisjoint(with: [.pay, .access, .delete])
        // relecture à froid du 11/12 : « Supprimer » dans la fenêtre « Supprimer mon compte » est une suppression de compte
        let context = [item.label, label, item.identifier, scene.windowTitle, Self.cartURLs(scene).joined(separator: " ")].joined(separator: " ")
        if families.contains(.delete), ProtectedGestures.accountDeletion(context) {
            throw ApplicationActionError.protectedAction
        }
        if assistantDriven, heavy, !families.isDisjoint(with: [.send, .share, .call]) {
            throw ApplicationActionError.guarded("Ce bouton mêle deux gestes protégés (par exemple payer et envoyer) : je ne le fais pas. Rien n'a été fait.")
        }
        if assistantDriven, families.isDisjoint(with: [.send, .share, .call]) {
            // D41 (11/12) : supprimer, payer, donner un accès, demandés par Ana : la question dite en entier (ce qui est touché,
            // le montant pour un paiement), puis le « oui » ; empreinte en plus si Alex l'a réglé (« accord renforcé »)
            let (question, amount) = try Self.heavyQuestion(families, item: item, label: label, app: app, scene: scene)
            approvedPayment = amount
            progress("Geste protégé demandé par l'IA : je te le dis à voix haute et j'attends ton « oui ».")
            guard await protectedGate.confirmByVoice(question, what: "Geste protégé (\(families.map(\.title).sorted().joined(separator: ", ")))") else {
                throw ApplicationActionError.guarded(protectedGate.voiceRefusal ?? "Je n'ai pas entendu ton « oui » : rien n'a été fait.")
            }
            let permanent = families.contains(.delete) && ProtectedGestures.permanentDeletion(context)
            if StrongConsent.enabled(), !families.isDisjoint(with: [.pay, .access]) || permanent {
                progress("Accord renforcé : pose ton doigt sur le capteur.")
                guard await protectedGate.authorize(request) else {
                    throw ApplicationActionError.guarded("L'empreinte n'a pas été donnée : rien n'a été fait.")
                }
            }
        } else if assistantDriven {
            progress("Geste protégé demandé par l'IA : je te lis le message et j'attends ton « oui » à voix haute.")
            guard await protectedGate.authorizeByVoice(request) else {
                throw ApplicationActionError.guarded(protectedGate.voiceRefusal ?? "Je n'ai pas entendu ton « oui » : rien n'a été envoyé.")
            }
        } else {
            // relecture à froid du 11/12 : le plafond vaut aussi quand c'est Alex qui clique (montant lisible au-dessus : refusé)
            if families.contains(.pay), let amount = GuardRules.paymentAmount(scene, button: item), amount > Decimal(GuardRules.PaymentCeiling.euros()) {
                throw ApplicationActionError.guarded("Le paiement de \(GuardRules.euros(amount)) dépasse ton plafond de \(GuardRules.PaymentCeiling.euros()) € (réglable dans Envois). Rien n'a été payé.")
            }
            progress("Geste protégé : j'attends ton accord pour « \(item.label.prefix(40)) » dans \(app.name).")
            guard await protectedGate.authorize(request) else {
                throw ApplicationActionError.guarded("Tu n'as pas donné ton accord pour « \(item.label.prefix(40)) » : rien n'a été fait.")
            }
        }
        // pendant que l'humain lisait, la fenêtre ne doit pas avoir changé : même bouton, même destinataire, même texte
        let fresh = try await observe(app)
        let still = ProtectedGestures.outgoing(in: fresh, app: app)
        guard fresh.windowIdentity == scene.windowIdentity, still.recipient == outgoing.recipient, still.text == outgoing.text,
              let control = Self.sameControl(item, in: fresh) else {
            throw ApplicationActionError.guarded("La fenêtre a changé après ton accord : ce n'est plus ce que tu as validé. Rien n'a été fait.")
        }
        // relecture à froid du 11/12 : le montant relu APRÈS le « oui » doit être exactement celui qui a été dit
        if let approved = approvedPayment, GuardRules.paymentAmount(fresh, button: control) != approved {
            approvedPayment = nil
            throw ApplicationActionError.guarded("Le montant a changé après ton accord : ce n'est plus ce que tu as validé. Rien n'a été payé.")
        }
        if families.contains(.send) { attachedFiles = []; attachedWindow = nil }   // les pièces jointes partent avec ce message
        progress("Accord donné pour « \(item.label.prefix(40)) ».")
        return (fresh, control)
    }

    /// D41 : la question dite à Alex pour un geste lourd. Un paiement sans montant lisible, ou au-dessus du plafond, est
    /// refusé sans question (jamais un « oui » sur un montant inconnu).
    static func heavyQuestion(_ families: Set<ProtectedFamily>, item: DesktopControl, label: String, app: SupportedApplication,
                              scene: DesktopScene) throws -> (String, Decimal?) {
        let button = String((item.label.isEmpty ? label : item.label).prefix(80))
        if families.contains(.pay) {
            guard let amount = GuardRules.paymentAmount(scene, button: item) else {
                throw ApplicationActionError.guarded("Je ne lis pas le montant à payer sur la page : je ne te demande pas de valider à l'aveugle. Rien n'a été payé.")
            }
            let ceiling = GuardRules.PaymentCeiling.euros()
            guard ceiling > 0, amount <= Decimal(ceiling) else {
                throw ApplicationActionError.guarded("Le paiement de \(GuardRules.euros(amount)) dépasse ton plafond de \(ceiling) € (réglable dans Envois). Rien n'a été payé.")
            }
            return ("Dans \(app.name), Ana veut PAYER \(GuardRules.euros(amount)) avec « \(button) ». C'est un vrai paiement. Tu es d'accord ? Dis oui pour payer.", amount)
        }
        let window = String(scene.windowTitle.prefix(60))
        if families.contains(.access) {
            return ("Dans \(app.name), Ana veut donner un accès : « \(button) », dans la fenêtre « \(window) ». Tu es d'accord ? Dis oui pour autoriser.", nil)
        }
        let permanent = ProtectedGestures.permanentDeletion([item.label, label, item.identifier, scene.windowTitle].joined(separator: " "))
        return (permanent
            ? "Dans \(app.name), Ana veut SUPPRIMER POUR DE BON avec « \(button) », dans « \(window) » : on ne pourra pas revenir en arrière. Tu es d'accord ? Dis oui pour supprimer."
            : "Dans \(app.name), Ana veut supprimer avec « \(button) », dans « \(window) ». Tu es d'accord ? Dis oui pour supprimer.", nil)
    }

    /// Le texte qu'une opération tape, s'il y en a un.
    static func typedText(_ operation: ApplicationOperation) -> String? {
        switch operation {
        case .draft(let text), .replaceDraft(let text), .replyWith(let text), .search(let text), .searchPage(let text): text
        case .fill(_, let text): text
        case .replaceDraftFragment(_, let new): new
        case .compose(let to, let subject, let body): to + subject + body
        default: nil
        }
    }

    /// La cible désignée par son numéro : la même exactement ; sinon, si elle a seulement bougé (exploration de WhatsApp,
    /// 04/12 : « Précédent » « a bougé » juste après la scène), le SEUL contrôle actif de même rôle et de même nom exact.
    /// Deux candidats ou aucun : rien.
    static func pinnedMatches(_ pin: ApplicationControlReference, label: String, in scene: DesktopScene) -> [DesktopControl] {
        let exact = scene.controls.filter { pin.matches($0) }
        if !exact.isEmpty { return exact }
        return scene.controls.filter { $0.enabled && $0.role == pin.role && $0.label == label }
    }

    /// WhatsApp : le champ du message est visible et aucun élément de menu n'est ouvert.
    static func nothingToDismiss(_ scene: DesktopScene) -> Bool {
        let composer = scene.controls.contains { $0.enabled && $0.role == "AXTextArea" }
        let menu = scene.controls.contains { $0.role == "AXMenuItem" && !$0.ancestors.contains("AXMenuBar") }
        return composer && !menu
    }

    /// Envoi d'une touche, remplaçable dans les tests (pas de vraie fenêtre).
    var keyPresser: ((CGKeyCode) async throws -> Void)?

    var assistantDriven = false {
        didSet { runtime.controllerBundles = assistantDriven ? DesktopRuntime.knownControllers : [] }
    }
    var onForegroundRegained: (() -> Void)?
    private func captureInfo(_ scene: DesktopScene) async throws -> FrontmostAppInfo {
        if await runtime.regainForeground(expectedBundle: scene.bundleID) { onForegroundRegained?() }
        return try runtime.captureInfo(in: scene)
    }
    private func observe(_ app: SupportedApplication) async throws -> DesktopScene {
        if let sceneProvider { return try await sceneProvider(app) }
        if await runtime.regainForeground(expectedBundle: effectiveBundle(app)) { onForegroundRegained?() }
        var regained = 0
        for _ in 0..<40 {
            try Task.checkCancellation()
            do {
                let scene = try runtime.observe()
                guard scene.bundleID == effectiveBundle(app) else { throw DesktopRuntimeError.changed() }
                return scene
            } catch DesktopRuntimeError.missingControl { try await Task.sleep(for: .milliseconds(100)) }
            catch DesktopRuntimeError.outsideScope where assistantDriven && regained < 3 {
                // Lia, 28/11 : juste après son lancement, VoiceAction lui-même passait devant pendant une
                // recherche WhatsApp. Pendant une mission de l'IA, rendre la fenêtre d'origine (mêmes règles
                // que regainForeground : app pilote ou VoiceAction devant, même fenêtre au même cadre).
                regained += 1
                if await runtime.regainForeground(expectedBundle: effectiveBundle(app)) { onForegroundRegained?() }
                try await Task.sleep(for: .milliseconds(250))
            }
        }
        throw DesktopRuntimeError.expired("fenêtre active de l'app lisible (4 s)")
    }
    private func waitFor(_ app: SupportedApplication, description: String, timeout: Double = 10, predicate: (DesktopScene) -> Bool) async throws -> DesktopScene {
        let deadline = Date().addingTimeInterval(timeout)
        for _ in 0..<50 {
            try Task.checkCancellation()
            if Date() >= deadline { break }
            let scene = try await observe(app)
            // Le rappel peut arriver APRÈS la première observation d'ouverture.
            // Ne cliquer que Plus tard dans le dialogue interne identifié.
            if app == .firefox, ApplicationTargetResolver.firefoxDefaultPrompt(scene) {
                let later = try ApplicationTargetResolver.named("Plus tard", scene: scene)
                try await runtime.press(controlID: later.id, in: scene)
                try await Task.sleep(for: .milliseconds(150))
                continue
            }
            if predicate(scene) { return scene }
            try await Task.sleep(for: .milliseconds(150))
        }
        throw ApplicationActionError.noEvidence(description)
    }
    private func tabCount(_ scene: DesktopScene) -> Int {
        scene.controls.filter { $0.role == "AXTab" || $0.subrole == "AXTabButton" || ($0.role == "AXRadioButton" && $0.ancestors.contains { $0.localizedCaseInsensitiveContains("tab") }) }.count
    }
    private func effectiveBundle(_ app: SupportedApplication) -> String {
        sceneProvider != nil ? app.bundleID : ApplicationInstallation.resolve(app) ?? app.bundleID
    }
    private func isChatGPTPage(_ scene: DesktopScene) -> Bool {
        (pageURLs(scene) + [scene.windowURL, scene.documentURL]).contains { URL(string: $0)?.host == "chatgpt.com" }
    }
    /// D40 : l'adresse de la page principale (pas d'un cadre intégré), puis celles de la fenêtre.
    /// Seulement la page principale quand il y en a une (un cadre intégré ou l'adresse de la fenêtre ne comptent pas).
    static func cartURLs(_ scene: DesktopScene) -> [String] {
        if let page = ApplicationContextAnchor.primaryPage(scene) { return [page.url] }
        return [scene.documentURL, scene.windowURL]
    }
    private func pageURLs(_ scene: DesktopScene) -> [String] { scene.controls.filter { $0.role == "AXWebArea" }.map(\.url) }
}

/// Le centre délivre sur la file principale ; le jeton est libéré sans garder le pilote vivant.
private final class ApplicationActivationMonitor: @unchecked Sendable {
    private let center: NotificationCenter
    private let token: NSObjectProtocol
    init(center: NotificationCenter, handler: @escaping @MainActor (String) -> Void) {
        self.center = center
        token = center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { notification in
            guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            MainActor.assumeIsolated {
                // Les lectures AX peuvent retarder une notification sur la
                // file principale. Un ancien événement n'est pas l'app active.
                guard NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier else { return }
                handler(app.bundleIdentifier ?? "")
            }
        }
    }
    deinit { center.removeObserver(token) }
}
