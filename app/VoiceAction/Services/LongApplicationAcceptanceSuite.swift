import Foundation

struct LongApplicationAcceptanceReport: Codable {
    let date: Date
    let instruction: String
    let inputMode: String
    let passed: Bool
    let checkpointAtPause: Int
    let reviewCheckpoints: [Int]
    let resumedWithoutRepeating: Bool
    let sequence: ApplicationSequenceReport?
    let failure: String?
}
@MainActor enum LongApplicationAcceptanceSuite {
    static func clauses(address: URL) -> [String] {
        let form = address.appendingPathComponent("form")
        var clauses: [String] = []
        for app in [SupportedApplication.chrome, .firefox, .safari] {
            clauses += [
                "Ouvre \(app.name)", "Va sur \(address.absoluteString)", "Remplis Brouillon avec « Texte \(app.name) de vérification »",
                "Clique sur Afficher le résultat", "Clique sur Ouvrir la suite", "Reviens en arrière", "Ouvre un nouvel onglet",
                "Va sur \(form.absoluteString)", "Coche Relecture", "Coche Relecture", "Décoche Relecture",
                "Choisis Urgent dans Priorité", "Choisis Urgent dans Priorité", "Attends ma validation",
                "Remplis Brouillon avec le document Planning Jarvis", "Coche Relecture", "Choisis Plus tard dans Priorité"
            ]
        }
        clauses += ["Ouvre Telegram", "Recherche VoiceAction verification", "Clique sur Main menu",
                    "Ouvre WhatsApp", "Recherche VoiceAction verification", "Clique sur Actus", "Clique sur Discussions",
                    "Ouvre Yukkai", "Clique sur Ajouter", "Prépare un brouillon avec le document Planning Jarvis",
                    "Ouvre ChatGPT", "Passe en mode Chat", "Attends ma validation"]
        return clauses
    }
    static func run(progress: @escaping (String) -> Void) async -> LongApplicationAcceptanceReport {
        let fixture = LocalBrowserFixture()
        let observer = ApplicationMission()
        var instruction = ""
        var checkpoints: [Int] = []
        var engine: ActionEngineStore?
        defer { fixture.stop(); observer.cancel(); engine?.cancel() }
        do {
            let address = try await fixture.start()
            let scope = DocumentFolderScope(defaults: UserDefaults(suiteName: "VoiceAction.LongApplicationAcceptance")!)
            scope.useDemo()
            let catalog = scope.catalog
            let source = try await Task.detached { try ApplicationDocumentSource.capture(reference: "Planning Jarvis", catalog: catalog) }.value
            try await observer.prepareYukkaiAcceptance(ownedTexts: YukkaiAcceptanceData.ownedTexts(), progress: progress)
            let steps = clauses(address: address)
            guard steps.count == 64 else { throw ProcedureError.invalidPlan }
            instruction = steps.joined(separator: " puis ")
            let local = ActionEngineStore(feedback: VoiceFeedbackService(output: { _ in }), documentFolder: scope, applicationProofValidator: { command in
                if command.app.browser {
                    if command.operation == .click("Afficher le résultat") {
                        try await ApplicationAcceptanceSuite.verify(observer, app: command.app, failure: "Le bouton n'a pas produit le résultat attendu.") {
                            $0.controls.contains { ($0.label + $0.value).contains("Résultat visible : action réussie") }
                        }
                    }
                    if command.operation == .click("Ouvrir la suite") {
                        try await ApplicationAcceptanceSuite.verify(observer, app: command.app, failure: "Le lien n'a pas atteint la bonne page.") { ApplicationTargetResolver.navigationProof($0, url: address.appendingPathComponent("next")) }
                    }
                    if command.operation == .back {
                        try await ApplicationAcceptanceSuite.verify(observer, app: command.app, failure: "Le retour n'a pas retrouvé l'accueil.") { ApplicationTargetResolver.navigationProof($0, url: address) }
                    }
                    if command.operation == .choose(option: "Plus tard", field: "Priorité") {
                        try await ApplicationAcceptanceSuite.verify(observer, app: command.app, failure: "L'état final du formulaire ne correspond pas à la mission.") { scene in
                            guard let draft = try? ApplicationTargetResolver.input(scene, purpose: "draft"), draft.value == source.text,
                                  let check = try? ApplicationFormResolver.control("Relecture", roles: ["AXCheckBox"], scene: scene), ApplicationFormResolver.checked(check) == true else { return false }
                            return scene.controls.contains { ($0.label + $0.value).contains("Relecture : oui ; Priorité : Plus tard ; Caractères : \(source.text.utf16.count)") }
                        }
                    }
                }
                if command.app == .yukkai && command.operation.documentReference != nil {
                    try await ApplicationAcceptanceSuite.verify(observer, app: .yukkai, failure: "Le document transféré vers Yukkai diffère de la source.") { (try? ApplicationTargetResolver.input($0, purpose: "draft"))?.value == source.text }
                }
                progress("Action prouvée — " + command.title)
            })
            engine = local
            local.instruction = instruction
            progress("Une seule consigne : 64 étapes dans les sept applications…")
            await local.resolveInstruction()
            for expected in [14, 31, 48] {
                try Task.checkCancellation()
                guard let before = local.applicationSequenceReport, before.state == "paused", before.checkpoint == expected else {
                    throw ApplicationActionError.noEvidence(local.applicationSequenceReport?.failure ?? "Le point de revue \(expected) n'a pas été atteint.")
                }
                checkpoints.append(before.checkpoint)
                progress("Point de revue \(expected)/64 atteint. Reprise automatique du test…")
                local.instruction = "Reprends"; await local.resolveInstruction()
                guard let after = local.applicationSequenceReport,
                      zip(before.receipts, after.receipts).allSatisfy({ $0.index == $1.index && $0.timestamp == $1.timestamp && $0.proof == $1.proof }) else {
                    throw ApplicationActionError.noEvidence("Les preuves précédant la reprise ont changé.")
                }
            }
            try Task.checkCancellation()
            guard let after = local.applicationSequenceReport, after.state == "completed", after.checkpoint == 64,
                  after.receipts.count == 64, Set(after.receipts.map(\.index)).count == 64 else {
                throw ApplicationActionError.noEvidence(local.applicationSequenceReport?.failure ?? "La mission n'a pas terminé les 64 étapes.")
            }
            for index in [14, 31, 48, 60] {
                guard after.receipts[index].proof.facts["source_sha256"] == source.sha256 else { throw ApplicationActionError.noEvidence("La provenance d'un transfert n'a pas été conservée.") }
            }
            progress(String(format: "64/64 étapes réussies en %.1f secondes actives ; trois reprises sans répétition.", after.activeSeconds))
            return .init(date: Date(), instruction: instruction, inputMode: "Consigne textuelle unique ; trois revues et reprises simulées par le test", passed: true,
                         checkpointAtPause: checkpoints.first ?? 0, reviewCheckpoints: checkpoints, resumedWithoutRepeating: true, sequence: after, failure: nil)
        } catch {
            return .init(date: Date(), instruction: instruction, inputMode: "Consigne textuelle unique ; trois revues et reprises simulées par le test", passed: false,
                         checkpointAtPause: checkpoints.first ?? 0, reviewCheckpoints: checkpoints, resumedWithoutRepeating: false, sequence: engine?.applicationSequenceReport, failure: error.localizedDescription)
        }
    }
    static func save(_ report: LongApplicationAcceptanceReport) throws -> URL {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("VoiceAction/Diagnostics")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("long-application-acceptance-latest.json")
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]; encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(report).write(to: url, options: .atomic)
        return url
    }
}
