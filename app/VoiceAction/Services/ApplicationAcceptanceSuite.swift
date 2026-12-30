import Foundation

struct ApplicationAcceptanceReport: Codable {
    let date: Date
    let results: [VoiceAcceptanceResult]
}

@MainActor
enum ApplicationAcceptanceSuite {
    static func run(progress: @escaping (String) -> Void) async -> ApplicationAcceptanceReport {
        let fixture = LocalBrowserFixture()
        let driver = ApplicationMission()
        var results: [VoiceAcceptanceResult] = []
        defer { fixture.stop(); driver.cancel() }
        do {
            let address = try await fixture.start()
            for app in [SupportedApplication.chrome, .firefox, .safari] {
                let tasks: [(String, ApplicationOperation)] = [
                    ("Ouvrir \(app.name)", .open),
                    ("Naviguer dans \(app.name)", .navigate(address)),
                    ("Saisir et relire dans \(app.name)", .fill(label: "Brouillon", text: "VoiceAction : brouillon de test.")),
                    ("Cliquer et observer dans \(app.name)", .click("Afficher le résultat")),
                    ("Suivre un lien dans \(app.name)", .click("Ouvrir la suite")),
                    ("Revenir dans \(app.name)", .back),
                    ("Créer un onglet dans \(app.name)", .newTab)
                ]
                for (name, operation) in tasks {
                    if Task.isCancelled { return .init(date: Date(), results: results) }
                    progress(name)
                    do {
                        let proof = try await driver.run(.init(app: app, operation: operation), progress: progress)
                        if operation == .click("Afficher le résultat") {
                            try await verify(driver, app: app, failure: "Le résultat attendu du bouton n'est pas visible.") { observed in
                                observed.controls.contains { ($0.label + $0.value).contains("Résultat visible : action réussie") }
                            }
                        }
                        if operation == .click("Ouvrir la suite") {
                            try await verify(driver, app: app, failure: "Le lien n'a pas ouvert la page attendue.") { ApplicationTargetResolver.navigationProof($0, url: address.appendingPathComponent("next")) }
                        }
                        if operation == .back {
                            try await verify(driver, app: app, failure: "Le retour n'a pas retrouvé la page d'accueil.") { ApplicationTargetResolver.navigationProof($0, url: address) }
                        }
                        results.append(.init(name: name, passed: true, recognized: "Commande structurée (pas un essai micro)", evidence: proof.summary + "\n" + proof.facts.description))
                        progress("Réussi : " + name)
                    } catch {
                        results.append(.init(name: name, passed: false, recognized: "Commande structurée", evidence: error.localizedDescription))
                        progress("Échec : " + name + " — " + error.localizedDescription)
                    }
                }
                results += await descriptiveTargets(app: app, address: address.appendingPathComponent("targets"), progress: progress)
                results += await contextTargets(app: app, address: address.appendingPathComponent("targets"), progress: progress)
            }
        } catch { results.append(.init(name: "Page locale de test", passed: false, recognized: "", evidence: error.localizedDescription)) }
        for app in [SupportedApplication.telegram, .whatsapp, .yukkai, .chatGPT] {
            if Task.isCancelled { break }
            if app == .yukkai {
                do { try await driver.prepareYukkaiAcceptance(ownedTexts: YukkaiAcceptanceData.ownedTexts(), progress: progress) }
                catch { results.append(.init(name: "Yukkai : préparer les seules données de test", passed: false, recognized: "", evidence: error.localizedDescription)); continue }
            }
            let operations: [ApplicationOperation]
            switch app {
            case .telegram: operations = [.open, .search("VoiceAction verification"), .click("Main menu")]
            case .whatsapp: operations = [.open, .search("VoiceAction verification"), .click("Actus"), .click("Discussions")]
            case .chatGPT: operations = [.open, .selectMode("Chat"), .draft("VoiceAction : ceci est un brouillon de test, sans envoi.")]
            case .yukkai: operations = [.open, .click("Ajouter"), .draft("VoiceAction : brouillon local de test, sans envoi.")]
            default: operations = [.open]
            }
            for op in operations {
                let action: String
                switch op { case .open: action = "ouvrir"; case .search: action = "rechercher"; case .draft: action = "brouillon"; default: action = "cliquer" }
                let name = "\(app.name) : \(action)"
                progress(name)
                do {
                    // Le banc se relance dans les applications réelles : un
                    // brouillon antérieur peut avoir été modifié. Vérifier sa
                    // conservation plutôt qu'imposer un champ vide ou l'effacer.
                    if app == .chatGPT, case .draft(let requested) = op {
                        let before = try await driver.inspectionSnapshot(app)
                        let item = try ApplicationTargetResolver.input(before, purpose: "draft")
                        let existing = ApplicationMailResolver.draftText(item, scene: before)
                        if !existing.isEmpty && existing != requested {
                            do {
                                _ = try await driver.run(.init(app: app, operation: op), progress: progress)
                                throw ApplicationActionError.noEvidence("La saisie aurait dû conserver le brouillon existant.")
                            } catch ApplicationActionError.existingDraft { }
                            let reference = ApplicationControlReference(item)
                            try await verify(driver, app: app, failure: "Le brouillon existant a changé pendant le refus.") { after in
                                let matching = after.controls.filter { $0.textInput && reference.matches($0) }
                                return matching.count == 1 && ApplicationMailResolver.draftText(matching[0], scene: after) == existing
                            }
                            results.append(.init(name: "ChatGPT : conserver le brouillon existant", passed: true,
                                recognized: "Commande structurée (pas un essai micro)", evidence: "Saisie refusée ; brouillon existant relu à l'identique, sans envoi. Aucun contenu du brouillon archivé."))
                            progress("Réussi : conservation du brouillon ChatGPT existant")
                            continue
                        }
                    }
                    let proof = try await driver.run(.init(app: app, operation: op), progress: progress)
                    results.append(.init(name: name, passed: true, recognized: "Commande structurée", evidence: proof.summary))
                    progress("Réussi : " + name)
                } catch {
                    results.append(.init(name: name, passed: false, recognized: "Commande structurée", evidence: error.localizedDescription))
                    progress("Échec : " + name + " — " + error.localizedDescription)
                }
            }
        }
        return .init(date: Date(), results: results)
    }
    /// Consignes passées par le routage vocal (texte ici), puis preuves
    /// indépendantes de l'effet. Les refus doivent laisser le compteur intact.
    static func descriptiveTargets(app: SupportedApplication, address: URL, progress: @escaping (String) -> Void) async -> [VoiceAcceptanceResult] {
        let engine = ActionEngineStore(feedback: VoiceFeedbackService(output: { _ in }))
        let observer = ApplicationMission()
        defer { engine.cancel(); observer.cancel() }
        var results: [VoiceAcceptanceResult] = []
        let steps: [(String, String?, Bool)] = [
            ("va sur " + address.absoluteString, nil, true),
            ("clique sur le bouton Détails", "details", true),
            ("clique sur le deuxième lien", "lien2", true),
            ("clique sur le premier lien", "lien1", true),
            ("clique sur le bouton Continuer en bas à droite", "bas", true),
            ("clique sur continuer en bas à droite", "bas", true),
            ("cliquer sur le bouton en bas à droite Continuer", "bas", true),
            ("appuie sur le bouton en bas à droite « Continuer »", "bas", true),
            ("clique sur le bouton « Continuer » en bas à droite", "bas", true),
            ("clique sur Continuer qui est en bas à droite", "bas", true),
            ("clique sur le bouton en bas et à droite qui s'appelle Continuer", "bas", true),
            ("clique sur le premier bouton Continuer", "haut", true),
            ("clique sur le dernier bouton Continuer", "bas", true),
            ("clique sur le bouton Continuer", nil, false),
            ("clique sur le bouton bleu", nil, false),
            ("clique sur le bouton en bas à gauche", nil, false),
            ("peux-tu appuyer sur le bouton nommé Détails", "details", true),
            ("merci de cliquer sur le lien numéro deux", "lien2", true),
            ("active le bouton qui se trouve tout en bas à droite de la page", "bas", true),
            ("clic sur le premier bouton intitulé Continuer", "haut", true),
            ("ne clique pas sur le bouton Détails", nil, false),
            ("appuie sur le bouton bleu s'il te plaît", nil, false)
        ]
        var clicks = 0
        var last = "aucune"
        for (instruction, expected, accepted) in steps {
            if Task.isCancelled { break }
            let spoken = "Dans \(app.name), " + instruction
            let name = app.name + " : cible descriptive — " + instruction
            progress(name)
            engine.instruction = spoken
            await engine.resolveInstruction()
            do {
                if accepted {
                    guard engine.applicationSequenceReport?.state == "completed" else { throw ApplicationActionError.noEvidence(engine.applicationSequenceReport?.failure ?? "La consigne descriptive n'a pas terminé.") }
                    if let expected { clicks += 1; last = expected }
                } else {
                    if case .awaitingTarget = engine.phase { }
                    else if case .failed = engine.phase { }
                    else { throw ApplicationActionError.noEvidence("La demande ambiguë ou protégée n'a pas attendu une précision ou été refusée.") }
                    guard engine.applicationSequenceReport == nil || ["failed", "awaitingTarget"].contains(engine.applicationSequenceReport?.state ?? "") else { throw ApplicationActionError.noEvidence("Un clic non effectué a été présenté à tort comme incertain.") }
                }
                let expectedText = "Cible : \(last) ; clics : \(clicks)"
                try await verify(observer, app: app, failure: "Le compteur ou l'identité de la cible diffère après la consigne.") { scene in
                    scene.controls.contains { ($0.label + $0.value).contains(expectedText) }
                }
                results.append(.init(name: name, passed: true, recognized: spoken, evidence: accepted ? "Cible et compteur de clics relus : " + expectedText : "Refus attendu ; compteur inchangé : " + expectedText))
            } catch {
                results.append(.init(name: name, passed: false, recognized: spoken, evidence: error.localizedDescription))
                // Aucun scénario suivant ne peut réinterpréter un compteur faux.
                break
            }
        }
        return results
    }
    /// Dialogue entre tours, dans les vrais navigateurs ; aucune saisie au micro.
    static func contextTargets(app: SupportedApplication, address: URL, progress: @escaping (String) -> Void) async -> [VoiceAcceptanceResult] {
        let engine = ActionEngineStore(feedback: VoiceFeedbackService(output: { _ in }))
        let observer = ApplicationMission()
        defer { engine.cancel(); observer.cancel() }
        var results: [VoiceAcceptanceResult] = []
        let body = "Bonjour puis ouvre Telegram"
        // État, compteur, cible et champ sont vérifiés par un lecteur indépendant.
        let steps: [(String, String, Int, String, String?)] = [
            ("Dans \(app.name), va sur " + address.absoluteString + "?dialogue=1", "completed", 0, "aucune", nil),
            ("clique sur le bouton Continuer", "awaitingTarget", 0, "aucune", nil),
            ("Je valide", "awaitingTarget", 0, "aucune", nil),
            ("celui du bas", "completed", 1, "bas", nil),
            ("non, l'autre bouton", "completed", 2, "haut", nil),
            ("clique sur celui-ci", "completed", 3, "haut", nil),
            ("clique sur Détails puis clique sur le bouton Continuer puis clique sur Détails", "awaitingTarget", 4, "details", nil),
            ("le numéro deux", "completed", 6, "details", nil),
            ("clique sur le bouton Continuer", "awaitingTarget", 6, "details", nil),
            ("__change_page__", "external", 0, "aucune", nil),
            ("celui du bas", "failed", 0, "aucune", nil),
            ("clique sur celui-ci", "failed", 0, "aucune", nil),
            ("clique sur le bouton Continuer", "awaitingTarget", 0, "aucune", nil),
            ("Stop", "idle", 0, "aucune", nil),
            ("celui du bas", "failed", 0, "aucune", nil),
            ("Reprends", "awaitingTarget", 0, "aucune", nil),
            ("numéro un", "completed", 1, "haut", nil),
            ("clique sur le champ Nom", "awaitingTarget", 1, "haut", nil),
            ("celui de gauche", "completed", 1, "haut", "Champ : gauche ; texte :"),
            ("écris ici : « " + body + " »", "completed", 1, "haut", "Champ : gauche ; texte : " + body),
            ("écris dans ce champ : « Autre texte »", "failed", 1, "haut", "Champ : gauche ; texte : " + body),
            ("__change_page__", "external", 0, "aucune", nil),
            ("écris ici : « Ancienne référence »", "failed", 0, "aucune", "Champ : aucun ; texte :")
        ]
        var navigation = 0
        var previousReceipts: [ApplicationSequenceReceipt] = []
        for (instruction, state, count, target, field) in steps {
            if Task.isCancelled { break }
            let name = app.name + " : dialogue — " + (state == "external" ? "changement de page simulant une intervention" : instruction)
            progress(name)
            do {
                if state == "external" {
                    navigation += 1
                    _ = try await observer.run(.init(app: app, operation: .navigate(URL(string: address.absoluteString + "?changed=\(navigation)")!)), progress: progress)
                } else {
                    previousReceipts = engine.applicationSequenceReport?.receipts ?? []
                    engine.instruction = instruction; await engine.resolveInstruction()
                    switch state {
                    case "awaitingTarget":
                        guard case .awaitingTarget = engine.phase, engine.pendingApplicationQuestion != nil, !engine.desktopReviewPending else { throw ApplicationActionError.noEvidence("La précision n'est pas attendue sans geste.") }
                    case "failed": guard case .failed = engine.phase else { throw ApplicationActionError.noEvidence("La référence périmée ou la saisie risquée n'a pas été refusée.") }
                    case "idle": guard engine.phase == .idle, engine.pendingApplicationQuestion == nil else { throw ApplicationActionError.noEvidence("Stop n'a pas effacé la question.") }
                    default: guard engine.applicationSequenceReport?.state == "completed" else { throw ApplicationActionError.noEvidence("Le geste demandé n'est pas terminé : " + (engine.applicationSequenceReport?.failure ?? "aucun rapport")) }
                    }
                    if instruction == "le numéro deux" {
                        guard let after = engine.applicationSequenceReport, after.checkpoint == 3,
                              after.receipts.first?.timestamp == previousReceipts.first?.timestamp,
                              after.receipts.first?.proof == previousReceipts.first?.proof else { throw ApplicationActionError.noEvidence("Une étape prouvée a été répétée ou perdue.") }
                    }
                }
                let counter = "Cible : \(target) ; clics : \(count)"
                try await verify(observer, app: app, failure: "Le compteur, la cible ou le champ diffère du résultat demandé.") { scene in
                    scene.controls.contains { ($0.label + $0.value).contains(counter) }
                    && (field == nil || scene.controls.contains { ($0.label + $0.value).contains(field!) })
                }
                results.append(.init(name: name, passed: true, recognized: state == "external" ? "Intervention de test synthétique" : instruction,
                    evidence: "État \(state) ; \(counter)" + (field.map { "; " + $0 } ?? "") + "; aucune étape prouvée rejouée."))
            } catch {
                results.append(.init(name: name, passed: false, recognized: instruction, evidence: error.localizedDescription)); break
            }
        }
        return results
    }
    static func verify(_ driver: ApplicationMission, app: SupportedApplication, failure: String, predicate: (DesktopScene) -> Bool) async throws {
        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline {
            try Task.checkCancellation()
            do {
                if predicate(try await driver.inspectionSnapshot(app)) { return }
            } catch DesktopRuntimeError.changedTarget {
                // Après une navigation, l'activation du navigateur peut
                // terminer après son callback. Relire pendant le délai de
                // preuve, sans réactiver une app ni rejouer aucun geste.
            } catch DesktopRuntimeError.missingControl { }
            try await Task.sleep(for: .milliseconds(150))
        }
        throw ApplicationActionError.noEvidence(failure)
    }
    static func save(_ report: ApplicationAcceptanceReport) throws -> URL {
        let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("VoiceAction/Diagnostics")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let path = directory.appendingPathComponent("application-acceptance-latest.json")
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]; encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(report).write(to: path, options: .atomic)
        return path
    }
}
