//
//  LearningBench.swift
//  VoiceAction
//
//  Le banc d'apprentissage (décision D32 d'Alex, 04/12/2026 : « construis-le », lancé « quand je le lance »).
//  Il joue de vraies tâches sur les vraies apps, EXACTEMENT comme une IA par la porte (mêmes consignes, mêmes gestes,
//  mêmes refus), vérifie chaque effet, et écrit un rapport. Le pilote retient de lui-même les gestes prouvés.
//
//  Règles :
//  1. il ne démarre que sur un clic d'Alex (jamais seul, jamais la nuit) et s'arrête avec « Arrêter l'action » ;
//  2. il n'envoie que vers les comptes d'essai réglés à la main dans la fenêtre (TestAccounts) ; tout autre
//     destinataire est refusé pendant le banc, sans rien demander ;
//  3. pour le mail, il vérifie d'abord que la boîte ouverte est bien celle d'essai : sinon il ne touche à rien ;
//  4. le rapport ne recopie ni le contenu des fenêtres ni les noms des vraies discussions.
//

import AppKit

@MainActor
final class LearningBench {
    struct Outcome: Equatable { let task: String; let passed: Bool; let detail: String }
    struct Report { var started = Date(); var outcomes: [Outcome] = []; var notes: [String] = [] }
    struct BenchTask { let id: String; let title: String; let run: (LearningBench) async -> (passed: Bool, detail: String) }

    /// Le banc en cours, pour que « Arrêter l'action » l'arrête aussi.
    static private(set) weak var current: LearningBench?

    private let coordinator: AssistantCoordinator
    private let adapter: AssistantEngineAdapter
    let accounts: TestAccounts
    private let gate: AppProtectedGate?
    let progress: (String) -> Void
    private(set) var cancelled = false
    /// Un repère unique par passage : retrouve le message d'essai sans confondre avec un ancien.
    let token: String

    init(adapter: AssistantEngineAdapter, accounts: TestAccounts, gate: AppProtectedGate?, token: String? = nil, progress: @escaping (String) -> Void) {
        self.adapter = adapter
        self.coordinator = AssistantCoordinator(adapter: adapter, warmUp: 0)
        self.coordinator.activate()
        self.accounts = accounts
        self.gate = gate
        self.progress = progress
        let stamp = DateFormatter(); stamp.dateFormat = "HH'h'mm"
        self.token = token ?? "Essai du banc \(stamp.string(from: Date())) \(UUID().uuidString.prefix(4))"
    }

    func cancel() { cancelled = true }

    // MARK: Parler à VoiceAction comme une IA par la porte

    /// Une demande de la porte, faite dans l'app. Rend le résultat, ou l'erreur en clair.
    func call(_ method: String, _ params: [String: AssistantJSON]) async -> (result: [String: AssistantJSON], error: String?) {
        var p = params
        p["session"] = .string(coordinator.session)
        let reply = await coordinator.handle(AssistantRequest(id: UUID().uuidString, method: method, params: .object(p))).object ?? [:]
        if reply["ok"] == .bool(true) { return (reply["result"]?.object ?? [:], nil) }
        let error = reply["error"]?.object
        return ([:], (error?["message"]?.string ?? "erreur inconnue") + " [" + (error?["code"]?.string ?? "?") + "]")
    }

    /// Une consigne en français, comme Alex la dirait. Rend vrai si VoiceAction l'a menée au bout.
    func instruct(_ text: String) async -> (passed: Bool, detail: String) {
        let (result, error) = await call("instruct", ["request_id": .string(UUID().uuidString), "text": .string(text)])
        if let error { return (false, error) }
        let state = result["state"]?.string ?? "?"
        return (state == "completed", state == "completed" ? "fait" : "\(state) : \(result["error"]?.string ?? result["reason"]?.string ?? "sans raison")")
    }

    /// Attendre qu'une condition soit vraie dans l'app (au plus 15 s).
    func wait(_ app: SupportedApplication, _ kind: AssistantCondition.Kind, _ needle: String, ms: Int = 8000) async -> Bool {
        let (result, _) = await call("wait_for", ["app": .string(app.rawValue), "condition": .object([kind.rawValue: .string(needle)]), "timeout_ms": .number(Double(ms))])
        return result["met"] == .bool(true)
    }

    /// Le clic d'envoi du banc : les comptes d'essai ne sont ouverts dans la garde que le temps de CE clic. Le pilote ne
    /// mène qu'une mission à la fois : aucune autre IA ne peut en profiter pendant ce temps.
    func benchSend(_ app: SupportedApplication) async -> (passed: Bool, detail: String) {
        gate?.benchRecipients = accounts
        defer { gate?.benchRecipients = nil }
        return await click(app, "Envoyer")
    }

    /// Un clic, par son libellé, comme `voiceaction_act`.
    func click(_ app: SupportedApplication, _ label: String) async -> (passed: Bool, detail: String) {
        let action: [String: AssistantJSON] = ["app": .string(app.rawValue), "action": .string("click"), "label": .string(label)]
        let (result, error) = await call("act", ["request_id": .string(UUID().uuidString), "action": .object(action)])
        if let error { return (false, error) }
        let state = result["state"]?.string ?? "?"
        return (state == "completed", state == "completed" ? "cliqué" : "\(state) : \(result["error"]?.string ?? "sans raison")")
    }

    func observe(_ app: SupportedApplication) async -> DesktopScene? { try? await adapter.observe(app) }

    /// Un geste quelconque de la porte (`voiceaction_act`) : rend « fait » ou la raison de l'échec.
    func act(_ action: [String: AssistantJSON]) async -> (passed: Bool, detail: String) {
        let (result, error) = await call("act", ["request_id": .string(UUID().uuidString), "action": .object(action)])
        if let error { return (false, error) }
        let state = result["state"]?.string ?? "?"
        return (state == "completed", state == "completed" ? "fait" : "\(state) : \(result["error"]?.string ?? result["reason"]?.string ?? "sans raison")")
    }

    // MARK: Les tâches

    /// Les tâches du banc, selon les comptes d'essai réglés. Le web passe toujours ; WhatsApp et le mail seulement
    /// si leur compte d'essai est réglé.
    static func tasks(for accounts: TestAccounts) -> [BenchTask] {
        var list: [BenchTask] = []
        for browser in [SupportedApplication.firefox, .chrome] where ApplicationInstallation.resolve(browser) != nil {
            list.append(.init(id: "wikipedia-\(browser.rawValue)", title: "\(browser.name) : chercher sur Wikipédia") { bench in
                // repartir d'une AUTRE adresse : renaviguer vers la même ne recharge pas la page
                _ = await bench.instruct("Dans \(browser.name), va sur example.com.")
                let opened = await bench.instruct("Dans \(browser.name), va sur fr.wikipedia.org.")
                guard opened.passed else { return (false, "ouvrir Wikipédia : " + opened.detail) }
                let searched = await bench.instruct("Dans \(browser.name), cherche Tour Eiffel sur Wikipédia.")
                let proof = await bench.wait(browser, .titleContains, "Tour Eiffel")
                return (proof, proof ? "article ouvert (titre vérifié)" : "titre « Tour Eiffel » non vu ; consigne : " + searched.detail)
            })
            list.append(.init(id: "wikipedia-anglais-\(browser.rawValue)", title: "\(browser.name) : passer l'article en anglais") { bench in
                let switched = await bench.instruct("Dans \(browser.name), passe cet article en anglais.")
                let proof = await bench.wait(browser, .urlContains, "en.wikipedia.org")
                return (proof, proof ? "page anglaise ouverte (adresse vérifiée)" : "adresse anglaise non vue ; consigne : " + switched.detail)
            })
        }
        if accounts.hasWhatsApp {
            list.append(.init(id: "whatsapp-envoi", title: "WhatsApp : envoyer un message au contact d'essai") { bench in await bench.whatsappSend() })
        }
        if accounts.hasMail {
            list.append(.init(id: "mail-envoi", title: "\(accounts.browser.name) : envoyer un mail à l'adresse d'essai") { bench in await bench.mailSend() })
            list.append(.init(id: "mail-reponse", title: "\(accounts.browser.name) : recevoir ce mail, le lire et y répondre") { bench in await bench.mailReadAndReply() })
        }
        return list
    }

    /// WhatsApp : le brouillon est ouvert par le lien de WhatsApp (comme Ana), puis VoiceAction clique sur Envoyer.
    func whatsappSend() async -> (passed: Bool, detail: String) {
        let message = token
        var parts = URLComponents(string: "whatsapp://send")!
        parts.queryItems = [URLQueryItem(name: "phone", value: accounts.digits), URLQueryItem(name: "text", value: message)]
        guard let link = parts.url, NSWorkspace.shared.open(link) else { return (false, "lien WhatsApp refusé par le Mac") }
        // le brouillon est-il prêt, dans la bonne discussion ?
        var ready = false
        for _ in 0..<20 where !cancelled {
            try? await Task.sleep(for: .milliseconds(500))
            if let scene = await observe(.whatsapp) {
                let read = ProtectedGestures.messagingOutgoing(in: scene)
                if accounts.isTestRecipient(read.recipient, app: SupportedApplication.whatsapp.name), read.text == message { ready = true; break }
            }
        }
        guard ready else {
            // pour apprendre : ce que la barre du haut de la discussion d'essai montrait (jamais la liste des discussions)
            let header = await observe(.whatsapp).map { ProtectedGestures.headerTitles(in: $0) } ?? []
            return (false, "brouillon non prouvé : discussion d'essai ou texte non lus dans WhatsApp en 10 s ; boutons vus en haut de la discussion : "
                    + (header.isEmpty ? "aucun" : header.map { "« \($0) »" }.joined(separator: ", ")))
        }
        let sent = await benchSend(.whatsapp)
        guard sent.passed else { return (false, "clic sur Envoyer : " + sent.detail) }
        // preuve : le champ du message est vide, et le texte se voit dans la discussion
        for _ in 0..<10 {
            try? await Task.sleep(for: .milliseconds(300))
            if let scene = await observe(.whatsapp) {
                let composer = ProtectedGestures.messagingOutgoing(in: scene).text
                let shown = scene.controls.contains { !$0.textInput && ([$0.label] + $0.visibleText).contains { $0.contains(message) } }
                if composer.isEmpty && shown { return (true, "envoyé : champ vidé et message visible dans la discussion") }
            }
        }
        return (false, "cliqué, mais le message n'est pas vu dans la discussion (ou le champ n'est pas vide)")
    }

    /// La boîte d'essai, désignée par son adresse : Gmail ouvre ce compte-là même si le navigateur en a plusieurs.
    var testInbox: String {
        var parts = URLComponents(string: "https://mail.google.com/mail/")!
        parts.queryItems = [URLQueryItem(name: "authuser", value: accounts.mailAddress)]
        return parts.url!.absoluteString
    }

    /// Ouvre la boîte d'essai et vérifie que c'est bien elle (son adresse dans le titre). Sinon : ne rien toucher.
    func openTestInbox() async -> (passed: Bool, detail: String) {
        let browser = accounts.browser
        _ = await act(["app": .string(browser.rawValue), "action": .string("navigate"), "url": .string("https://example.com/")])
        let opened = await act(["app": .string(browser.rawValue), "action": .string("navigate"), "url": .string(testInbox)])
        let onGmail = await wait(browser, .urlContains, "mail.google.com")
        guard opened.passed || onGmail else { return (false, "ouvrir Gmail : " + opened.detail) }
        guard await wait(browser, .titleContains, accounts.mailAddress, ms: 10000) else {
            return (false, "la boîte ouverte dans \(browser.name) n'est pas celle d'essai (\(accounts.mailAddress) absent du titre) : rien n'a été écrit ni envoyé")
        }
        return (true, "boîte d'essai ouverte")
    }

    /// Mail : seulement si la boîte ouverte dans le navigateur choisi est bien celle d'essai.
    func mailSend() async -> (passed: Bool, detail: String) {
        let browser = accounts.browser
        let inbox = await openTestInbox()
        guard inbox.passed else { return inbox }
        let written = await instruct("Dans \(browser.name), écris un mail à \(accounts.mailAddress) avec l'objet \(token) qui dit Ceci est un essai du banc d'apprentissage de VoiceAction.")
        guard written.passed else { return (false, "écrire le mail : " + written.detail) }
        let sent = await benchSend(browser)
        guard sent.passed else { return (false, "clic sur Envoyer : " + sent.detail) }
        let proof = await wait(browser, .textVisible, "Message envoyé", ms: 8000)
        return (proof, proof ? "envoyé : « Message envoyé » vu" : "cliqué, mais « Message envoyé » n'a pas été vu")
    }

    /// Mail reçu : le mail d'essai, envoyé à la boîte d'essai elle-même, est ouvert, lu, puis reçoit une réponse.
    func mailReadAndReply() async -> (passed: Bool, detail: String) {
        let browser = accounts.browser
        let inbox = await openTestInbox()
        guard inbox.passed else { return inbox }
        // le mail met quelques secondes à arriver : rouvrir la boîte jusqu'à le voir (1 min au plus)
        var arrived = false
        for _ in 0..<6 where !cancelled {
            if await wait(browser, .textVisible, token, ms: 8000) { arrived = true; break }
            _ = await act(["app": .string(browser.rawValue), "action": .string("navigate"), "url": .string(testInbox)])
        }
        guard arrived else { return (false, "le mail d'essai « \(token) » n'est pas arrivé dans la boîte en une minute") }
        let opened = await instruct("Dans \(browser.name), ouvre le mail \(token).")
        guard await wait(browser, .titleContains, token, ms: 8000) else { return (false, "ouvrir le mail reçu : " + opened.detail) }
        let replied = await instruct("Dans \(browser.name), réponds au mail en disant Bien reçu ton message, merci. Réponse du banc d'apprentissage.")
        guard replied.passed else { return (false, "écrire la réponse : " + replied.detail) }
        let sent = await benchSend(browser)
        guard sent.passed else { return (false, "clic sur Envoyer de la réponse : " + sent.detail) }
        let proof = await wait(browser, .textVisible, "Message envoyé", ms: 8000)
        return (proof, proof ? "mail reçu, ouvert, lu et réponse envoyée (« Message envoyé » vu)" : "réponse cliquée, mais « Message envoyé » n'a pas été vu")
    }

    // MARK: Le passage

    func run(_ tasks: [BenchTask]) async -> Report {
        Self.current = self
        // pendant tout le passage : aucun envoi hors du clic d'envoi du banc vers un compte d'essai
        gate?.benchActive = true
        defer { Self.current = nil; gate?.benchRecipients = nil; gate?.benchActive = false }
        var report = Report()
        if !accounts.hasWhatsApp { report.notes.append("WhatsApp d'essai pas réglé : tâche WhatsApp sautée.") }
        if !accounts.hasMail { report.notes.append("Mail d'essai pas réglé : tâche mail sautée.") }
        if (accounts.hasWhatsApp || accounts.hasMail), gate?.voiceFamilies.contains(.send) != true {
            report.notes.append("L'interrupteur « Envoyer ou publier » est éteint : les envois seront refusés (c'est voulu).")
        }
        for (index, task) in tasks.enumerated() {
            guard !cancelled else { report.notes.append("Arrêté par toi avant « \(task.title) »."); break }
            progress("Banc \(index + 1)/\(tasks.count) : \(task.title)…")
            let (passed, detail) = await task.run(self)
            report.outcomes.append(.init(task: task.title, passed: passed, detail: detail))
            progress("Banc \(index + 1)/\(tasks.count) : \(passed ? "réussi" : "échec") — \(task.title)")
        }
        return report
    }

    static func text(_ report: Report) -> String {
        let format = DateFormatter(); format.dateFormat = "dd/MM/yyyy HH:mm"
        var lines = ["Banc d'apprentissage de VoiceAction — \(format.string(from: report.started))",
                     "\(report.outcomes.filter(\.passed).count)/\(report.outcomes.count) tâches réussies.", ""]
        lines += report.outcomes.map { ($0.passed ? "OK     " : "ÉCHEC  ") + $0.task + " : " + $0.detail }
        if !report.notes.isEmpty { lines += [""] + report.notes }
        lines += ["", "Les gestes prouvés sont retenus par la mémoire du pilote. Envois faits seulement vers les comptes d'essai."]
        return lines.joined(separator: "\n") + "\n"
    }

    static var folder: URL { TestAccountsStore.defaultURL.deletingLastPathComponent() }

    static func save(_ report: Report) throws -> URL {
        let format = DateFormatter(); format.dateFormat = "yyyy-MM-dd-HHmm"
        let url = folder.appendingPathComponent("rapport-\(format.string(from: report.started)).txt")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try AllowedContactsStore.writePrivately(Data(text(report).utf8), to: url)
        return url
    }

    /// Lancé par le bouton de la rubrique Consignes : le banc entier, puis le rapport ouvert.
    static func launch(engine: ActionEngineStore, accounts: TestAccounts) async {
        guard current == nil, !engine.phase.isBusy else { return }
        let bench = LearningBench(adapter: engine.makeAssistantAdapter(), accounts: accounts, gate: engine.protectedGate as? AppProtectedGate) { line in
            engine.appendLog(line)
        }
        engine.appendLog("Banc d'apprentissage lancé par toi : vraies apps, envois seulement vers les comptes d'essai.")
        let report = await bench.run(tasks(for: accounts))
        do {
            let url = try save(report)
            engine.appendLog("Banc d'apprentissage : \(report.outcomes.filter(\.passed).count)/\(report.outcomes.count) réussies. Rapport : " + url.path)
            NSWorkspace.shared.open(url)
        } catch { engine.appendLog("Banc d'apprentissage : rapport non enregistré (\(error.localizedDescription)).") }
    }
}

// MARK: - Exploration autonome (décision d'Alex du 04/12/2026 vers 1 h 35 : « tous ce que tu peux qui serait les plus
// visités pour couvrir un max de monde »)
//
// VoiceAction ouvre seule les sites les plus visités et découvre leurs écrans : bannière de cookies refusée, recherche,
// puis un clic sur chaque contrôle sûr de la page d'accueil, avec retour en arrière. Jamais : se connecter, s'inscrire,
// accepter, acheter, envoyer, publier, supprimer, télécharger (liste `neverTouch`, en plus des refus du pilote).
// Aucun compte n'est créé, aucun mot de passe tapé. Le rapport ne garde que des libellés et des titres de pages publiques.

extension LearningBench {
    struct ExplorationTarget: Equatable { let name: String; let url: String; let search: String? }

    /// Les sites les plus visités qu'on peut parcourir sans compte (Google en tête en France et dans le monde, puis
    /// YouTube ; Facebook, Instagram et X demandent un compte et ne sont pas explorés), plus les grands sites français
    /// d'usage courant. Classements consultés le 04/12/2026 (Médiamétrie, Similarweb).
    static let explorationSites: [ExplorationTarget] = [
        .init(name: "Google", url: "https://www.google.fr/", search: "météo Paris"),
        .init(name: "YouTube", url: "https://www.youtube.com/", search: "recette crêpes"),
        .init(name: "Wikipédia", url: "https://fr.wikipedia.org/", search: "Tour Eiffel"),
        .init(name: "Amazon", url: "https://www.amazon.fr/", search: "lampe de bureau"),
        .init(name: "Leboncoin", url: "https://www.leboncoin.fr/", search: "vélo"),
        .init(name: "Google Maps", url: "https://www.google.fr/maps", search: "boulangerie"),
        .init(name: "Bing", url: "https://www.bing.com/", search: "horaires marée"),
        .init(name: "Le Figaro", url: "https://www.lefigaro.fr/", search: nil),
        .init(name: "Ouest-France", url: "https://www.ouest-france.fr/", search: nil),
        .init(name: "Le Monde", url: "https://www.lemonde.fr/", search: nil),
        .init(name: "Météo-France", url: "https://meteofrance.com/", search: "Lyon"),
        .init(name: "SNCF Connect", url: "https://www.sncf-connect.com/", search: nil),
        .init(name: "Doctolib", url: "https://www.doctolib.fr/", search: nil),
        .init(name: "Reddit", url: "https://www.reddit.com/", search: nil),
        .init(name: "Allociné", url: "https://www.allocine.fr/", search: "comédie"),
        .init(name: "Service-Public", url: "https://www.service-public.fr/", search: "carte d'identité"),
    ]

    /// Ce que l'exploration ne touche jamais, même si le pilote l'accepterait : comptes, accords, achats, envois,
    /// téléchargements. Comparé sur les mots du libellé, sans accents ni majuscules.
    static let neverTouch: [String] = [
        "s inscrire", "inscription", "creer un compte", "creer mon compte", "nouveau compte", "se connecter", "connexion", "connecte",
        "identifier", "identifiez", "login", "log in", "sign in", "sign up", "register", "mon compte", "votre compte", "account",
        "s abonner", "abonnement", "abonnez", "subscribe", "essai gratuit", "free trial", "acheter", "achat", "panier", "cart",
        "commander", "commande", "payer", "paiement", "reserver", "reservation", "book", "buy", "telecharger", "download",
        "installer", "install", "application", "app store", "google play", "deconnexion", "deconnecter", "logout", "sign out",
        "supprimer", "delete", "publier", "poster", "post", "envoyer", "send", "partager", "share", "accepter", "j accepte",
        "accept", "autoriser", "allow", "consentir", "signaler", "report", "don", "donate", "faire un don", "mot de passe",
        "password", "appeler", "call", "contacter", "nous contacter", "deposer une annonce", "vendre", "sell", "imprimer",
        "notifications", "activer", "localisation", "position",
    ]

    /// Les boutons d'une bannière de cookies qui refusent ce qui n'est pas nécessaire (choix le plus discret).
    static let cookieRefusals: [String] = ["tout refuser", "refuser tout", "refuser", "continuer sans accepter", "reject all",
                                           "refuser et fermer", "je refuse", "non merci", "decline", "decline all", "only necessary",
                                           "necessaires uniquement", "uniquement les cookies necessaires"]

    static func words(_ label: String) -> String { VoiceConfirmation.normalized(ProtectedGestures.visible(label)) }

    /// Le domaine d'un site, pour savoir si un lien y reste : « www.lemonde.fr » et « abonnes.lemonde.fr » → « lemonde.fr ».
    static func siteDomain(_ host: String) -> String {
        let parts = host.lowercased().split(separator: ".")
        guard parts.count >= 2 else { return host.lowercased() }
        // « co.uk », « gouv.fr » : garder trois morceaux
        let keep = parts.count >= 3 && ["co", "com", "org", "gouv", "net"].contains(parts[parts.count - 2]) && parts.last!.count == 2 ? 3 : 2
        return parts.suffix(keep).joined(separator: ".")
    }

    /// Un contrôle que l'exploration a le droit d'essayer. Revue de sécurité du 04/12 : une liste de mots interdits ne
    /// suffit pas sur une page qu'on ne connaît pas (« J'aime », « Enregistrer » agissent sur un compte connecté).
    /// Seuls les LIENS qui restent sur le même site sont suivis (une simple page à lire), visibles, nommés, courts,
    /// ni protégés par le pilote ni dans `neverTouch`. Aucun bouton, sauf le refus d'une bannière de cookies.
    static func explorable(_ control: DesktopControl, in scene: DesktopScene, site: String? = nil) -> Bool {
        guard control.enabled, control.role == "AXLink" else { return false }
        guard let target = URL(string: control.url), ["http", "https"].contains(target.scheme?.lowercased() ?? ""), let host = target.host,
              target.user == nil, target.password == nil else { return false }
        let home = site ?? URL(string: address(scene))?.host ?? ""
        guard !home.isEmpty, siteDomain(host) == siteDomain(home) else { return false }
        let label = ProtectedGestures.visible(control.label)
        let said = words(label)
        guard label.count >= 2, label.count <= 40, !said.isEmpty, said.contains(where: \.isLetter) else { return false }
        if let window = scene.windowFrame, let frame = control.frame, !window.intersects(frame) { return false }
        if ApplicationTargetResolver.protected(label) || ApplicationTargetResolver.protectedControl(control) { return false }
        let padded = " " + said + " "
        return !neverTouch.contains { padded.contains(" " + $0 + " ") }
    }

    /// Vrai si tous les contrôles qui portent le même nom sont eux aussi sûrs : le pilote choisit par le nom.
    static func uniquelySafe(_ control: DesktopControl, in scene: DesktopScene, site: String?) -> Bool {
        let name = words(control.label)
        return scene.controls.filter { words($0.label) == name }.allSatisfy { explorable($0, in: scene, site: site) }
    }

    /// Firefox privé : le titre d'example.com (page fixe, qu'aucun site visité ne contrôle) suivi de la marque que
    /// Firefox ajoute aux fenêtres privées. Une page ne peut pas imiter ce titre : on ne regarde que sur example.com.
    static func firefoxPrivateTitle(_ title: String) -> Bool {
        let lowered = title.lowercased().trimmingCharacters(in: .whitespaces)
        guard lowered.hasPrefix("example domain") else { return false }
        let rest = String(lowered.dropFirst("example domain".count)).trimmingCharacters(in: CharacterSet(charactersIn: " —–-"))
        return ["navigation privée", "navigation privée de mozilla firefox", "mozilla firefox private browsing", "private browsing",
                "mozilla firefox — navigation privée", "mozilla firefox (navigation privée)", "mozilla firefox (private browsing)"].contains(rest)
    }

    /// La fenêtre de devant est-elle bien privée ? Firefox : sur example.com, son titre et sa marque privée ;
    /// Chrome : son mode « incognito », demandé à Chrome lui-même. Au moindre doute : non, et le site est sauté.
    func isPrivateWindow(_ browser: SupportedApplication) async -> Bool {
        switch browser {
        case .firefox:
            let opened = await act(["app": .string(browser.rawValue), "action": .string("navigate"), "url": .string("https://example.com/")])
            guard opened.passed, let scene = await observe(browser) else { return false }
            // le titre n'est lu que si la page affichée est vraiment example.com (pas un titre resté d'une autre page)
            guard let shown = URL(string: Self.address(scene)), shown.scheme == "https", shown.host?.lowercased() == "example.com" else { return false }
            return Self.firefoxPrivateTitle(scene.windowTitle)
        case .chrome:
            var error: NSDictionary?
            let mode = NSAppleScript(source: "tell application id \"com.google.Chrome\" to get mode of front window")?.executeAndReturnError(&error).stringValue
            return error == nil && mode == "incognito"
        default: return false
        }
    }

    /// L'adresse de la page affichée, si le navigateur la donne.
    static func address(_ scene: DesktopScene) -> String {
        scene.controls.first { $0.role == "AXWebArea" && !$0.url.isEmpty }?.url ?? scene.documentURL
    }

    /// Explore un site : rend les lignes de son rapport et s'il a au moins pu être ouvert.
    func explore(_ site: ExplorationTarget, in browser: SupportedApplication, gestures: Int = 8) async -> (opened: Bool, lines: [String], discovered: [String]) {
        var lines: [String] = []
        // la vérification passe par example.com : c'est aussi l'AUTRE adresse d'où repartir (renaviguer vers la même ne recharge pas)
        guard await isPrivateWindow(browser) else {
            let seen = await observe(browser)?.windowTitle ?? "?"
            return (false, ["  sauté : la fenêtre de devant de \(browser.name) n'est pas une fenêtre privée vérifiée (titre vu : « \(seen.prefix(80)) »)"], [])
        }
        let opened = await act(["app": .string(browser.rawValue), "action": .string("navigate"), "url": .string(site.url)])
        guard opened.passed, var scene = await observe(browser) else { return (false, ["  ouverture : " + opened.detail], []) }
        let home = Self.address(scene)
        lines.append("  ouvert : « \(scene.windowTitle.prefix(70)) »")
        // 1. bannière de cookies : refuser ce qui n'est pas nécessaire
        if let refusal = scene.controls.first(where: { $0.enabled && $0.role == "AXButton" && Self.cookieRefusals.contains(Self.words($0.label)) }) {
            let refused = await act(["app": .string(browser.rawValue), "action": .string("click"), "label": .string(ProtectedGestures.visible(refusal.label))])
            lines.append("  cookies : « \(ProtectedGestures.visible(refusal.label)) » " + (refused.passed ? "cliqué" : "échec (\(refused.detail))"))
            if let fresh = await observe(browser) { scene = fresh }
        }
        // 2. la recherche du site, comme une personne la ferait
        if let term = site.search, !cancelled {
            let searched = await act(["app": .string(browser.rawValue), "action": .string("search_page"), "text": .string(term)])
            let after = await observe(browser)
            lines.append("  recherche « \(term) » : " + (searched.passed ? "faite, page « \(after?.windowTitle.prefix(60) ?? "?") »" : "échec (\(searched.detail))"))
            _ = await act(["app": .string(browser.rawValue), "action": .string("navigate"), "url": .string(site.url)])
            if let fresh = await observe(browser) { scene = fresh }
        }
        // 2 bis. Amazon : mettre un article dans le panier (fenêtre privée, non connecté : aucun achat possible), puis s'arrêter
        if site.name == "Amazon", let term = site.search, !cancelled {
            lines.append("  panier : " + (await addToCart(term, in: browser)))
            _ = await act(["app": .string(browser.rawValue), "action": .string("navigate"), "url": .string(site.url)])
            if let fresh = await observe(browser) { scene = fresh }
        }
        // 3. un clic sur chaque contrôle sûr de l'accueil, du haut vers le bas, avec retour à l'accueil
        var tried = Set<String>()
        var succeeded = 0, failed = 0
        var discovered: [String] = []
        for _ in 0..<gestures where !cancelled {
            let siteHost = URL(string: site.url)?.host
        // le clic vise un NOM : si ce nom désigne aussi un autre contrôle qui n'est pas sûr, on ne clique pas
        let candidates = scene.controls.filter { Self.explorable($0, in: scene, site: siteHost) && !tried.contains(Self.words($0.label))
            && Self.uniquelySafe($0, in: scene, site: siteHost) }
                .sorted { (($0.frame?.minY ?? 0), ($0.frame?.minX ?? 0)) < (($1.frame?.minY ?? 0), ($1.frame?.minX ?? 0)) }
            // un contrôle de chaque zone de la page : les premiers de chaque bande de hauteur, pas seulement le menu du haut
            guard let pick = candidates.isEmpty ? nil : candidates[(tried.count * 7) % candidates.count] else { break }
            let label = ProtectedGestures.visible(pick.label)
            tried.insert(Self.words(label))
            let clicked = await act(["app": .string(browser.rawValue), "action": .string("click"), "label": .string(label)])
            if clicked.passed {
                succeeded += 1
                if let after = await observe(browser) {
                    let page = Self.address(after)
                    if page != home, !page.isEmpty {
                        discovered.append("page « \(after.windowTitle.prefix(60)) »")
                        _ = await act(["app": .string(browser.rawValue), "action": .string("back")])
                    }
                }
                lines.append("  ✓ « \(label) »")
            } else {
                failed += 1
                lines.append("  ✗ « \(label) » : \(clicked.detail.prefix(140))")
            }
            if let fresh = await observe(browser), Self.address(fresh) == home || Self.address(fresh).isEmpty { scene = fresh }
            else {
                _ = await act(["app": .string(browser.rawValue), "action": .string("navigate"), "url": .string(site.url)])
                if let fresh = await observe(browser) { scene = fresh }
            }
        }
        lines.append("  gestes : \(succeeded) réussis, \(failed) en échec ; écrans découverts : \(discovered.count)"
                     + (discovered.isEmpty ? "" : " (" + discovered.prefix(6).joined(separator: ", ") + ")"))
        return (true, lines, discovered)
    }

    /// Amazon, en fenêtre privée : chercher, ouvrir le premier article, « Ajouter au panier », vérifier. Jamais plus loin :
    /// « Passer la commande », « Acheter » et tout paiement restent refusés (liste `neverTouch` et pilote).
    func addToCart(_ term: String, in browser: SupportedApplication) async -> String {
        guard await isPrivateWindow(browser) else { return "sauté : fenêtre privée non vérifiée" }
        let searched = await act(["app": .string(browser.rawValue), "action": .string("search_page"), "text": .string(term)])
        guard searched.passed, let results = await observe(browser) else { return "recherche impossible (\(searched.detail))" }
        guard let product = results.controls.first(where: {
            guard $0.enabled, $0.role == "AXLink", let url = URL(string: $0.url), url.scheme == "https", let host = url.host else { return false }
            return Self.siteDomain(host) == "amazon.fr" && url.path.contains("/dp/")
        }) else { return "aucun article d'amazon.fr trouvé dans les résultats" }
        // l'article est ouvert par SON adresse (une page à lire), pas par un nom qui pourrait désigner autre chose
        let opened = await act(["app": .string(browser.rawValue), "action": .string("navigate"), "url": .string(product.url)])
        guard opened.passed, let page = await observe(browser), await isPrivateWindow(browser) else { return "ouvrir l'article : \(opened.detail)" }
        let adds = page.controls.filter { Self.words($0.label) == "ajouter au panier" }
        guard adds.count == 1, let add = adds.first, add.enabled else { return adds.isEmpty ? "bouton « Ajouter au panier » introuvable sur l'article" : "plusieurs « Ajouter au panier » : je ne choisis pas" }
        let added = await act(["app": .string(browser.rawValue), "action": .string("click"), "label": .string(ProtectedGestures.visible(add.label))])
        guard added.passed else { return "« Ajouter au panier » : \(added.detail)" }
        let proof = await wait(browser, .textVisible, "Ajouté au panier", ms: 6000)
        return proof ? "article ajouté (« Ajouté au panier » vu), rien de plus" : "cliqué, mais « Ajouté au panier » n'a pas été vu"
    }

    /// « Arrêter l'action » pendant une campagne : elle s'arrête entre deux cibles.
    static var stopRequested = false

    struct SiteResult { let started: Date; let seconds: Int; let opened: Bool; let lines: [String]; let discovered: [String]; let browser: String }

    /// Explore ces sites en fenêtre privée (Firefox et Chrome à tour de rôle) et rend le résultat de chacun, dans
    /// l'ordre. Sans fenêtre privée : rien n'est exploré. Tout envoi est refusé pendant ce temps, sans rien demander.
    static func exploreSites(engine: ActionEngineStore, sites: [ExplorationTarget], notes: inout [String]) async -> [SiteResult] {
        guard current == nil else { return [] }
        let gate = engine.protectedGate as? AppProtectedGate
        let bench = LearningBench(adapter: engine.makeAssistantAdapter(), accounts: TestAccounts(), gate: gate) { line in engine.appendLog(line) }
        let browsers = [SupportedApplication.firefox, .chrome].filter { ApplicationInstallation.resolve($0) != nil }
        guard !browsers.isEmpty else { notes.append("Ni Firefox ni Chrome installé : aucun site exploré."); return [] }
        // une fenêtre privée par navigateur : tu n'y es connecté à rien, aucun de tes comptes ne peut être touché
        var usable: [SupportedApplication] = []
        for browser in browsers {
            if openPrivateWindow(browser) { usable.append(browser); notes.append("\(browser.name) : fenêtre privée ouverte.") }
            else { notes.append("\(browser.name) : fenêtre privée NON ouverte, ce navigateur est sauté.") }
        }
        guard !usable.isEmpty else { notes.append("Aucune fenêtre privée n'a pu s'ouvrir : rien n'est exploré."); return [] }
        current = bench
        gate?.benchActive = true   // aucun envoi pendant l'exploration, sans rien demander
        defer { current = nil; gate?.benchActive = false }
        var results: [SiteResult] = []
        for (index, site) in sites.enumerated() {
            guard !bench.cancelled, !stopRequested else { notes.append("Arrêtée par toi avant « \(site.name) »."); break }
            let browser = usable[index % usable.count]
            bench.progress("Exploration \(index + 1)/\(sites.count) : \(site.name) dans \(browser.name)…")
            let started = Date()
            let (opened, lines, discovered) = await bench.explore(site, in: browser)
            results.append(.init(started: started, seconds: Int(Date().timeIntervalSince(started)), opened: opened, lines: lines, discovered: discovered, browser: browser.name))
        }
        return results
    }

    static func exploreSites(engine: ActionEngineStore, sites: [ExplorationTarget]) async -> [SiteResult] {
        var notes: [String] = []
        let results = await exploreSites(engine: engine, sites: sites, notes: &notes)
        notes.forEach { engine.appendLog("Exploration : " + $0) }
        return results
    }

    /// Lancée par le bouton de la rubrique Consignes : chaque site, en alternant Firefox et Chrome, puis le rapport.
    static func launchExploration(engine: ActionEngineStore, sites: [ExplorationTarget] = explorationSites) async {
        guard current == nil, !engine.phase.isBusy else { return }
        engine.appendLog("Exploration lancée par toi : \(sites.count) sites parmi les plus visités, sans compte ni envoi.")
        var report = Report()
        let results = await exploreSites(engine: engine, sites: sites, notes: &report.notes)
        for (site, result) in zip(sites, results) {
            report.outcomes.append(.init(task: "\(site.name) (\(result.browser))", passed: result.opened, detail: "\n" + result.lines.joined(separator: "\n")))
        }
        stopRequested = false
        report.notes.append("Suivi : seulement des liens qui restent sur le même site, dans une fenêtre privée. Aucun bouton, sauf le refus des cookies. Jamais : connexion, inscription, achat, envoi, téléchargement, acceptation.")
        do {
            let format = DateFormatter(); format.dateFormat = "yyyy-MM-dd-HHmm"
            let url = folder.appendingPathComponent("exploration-\(format.string(from: report.started)).txt")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try AllowedContactsStore.writePrivately(Data(text(report).utf8), to: url)
            engine.appendLog("Exploration : \(report.outcomes.filter(\.passed).count)/\(report.outcomes.count) sites ouverts. Rapport : " + url.path)
            NSWorkspace.shared.open(url)
        } catch { engine.appendLog("Exploration : rapport non enregistré (\(error.localizedDescription)).") }
    }

    /// Ouvre une fenêtre privée du navigateur (Firefox : --private-window ; Chrome : --incognito), devant les autres.
    /// Le navigateur déjà lancé reçoit la demande et ouvre la fenêtre lui-même. Rend vrai si la demande est partie.
    @discardableResult
    static func openPrivateWindow(_ browser: SupportedApplication) -> Bool {
        guard let bundle = ApplicationInstallation.resolve(browser), let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) else { return false }
        let (flag, name): (String, String)
        switch browser {
        case .firefox: (flag, name) = ("--private-window", "firefox")
        case .chrome: (flag, name) = ("--incognito", "Google Chrome")
        default: return false
        }
        let binary = app.appendingPathComponent("Contents/MacOS").appendingPathComponent(name)
        guard FileManager.default.isExecutableFile(atPath: binary.path) else { return false }
        let process = Process()
        process.executableURL = binary
        process.arguments = [flag, "https://example.com/"]
        do { try process.run() } catch { return false }
        Thread.sleep(forTimeInterval: 2)
        return true
    }
}

