import Foundation

struct FormDocumentAcceptanceReport: Codable {
    let date: Date
    let results: [VoiceAcceptanceResult]
    let sequences: [String: ApplicationSequenceReport]
}
@MainActor enum FormDocumentAcceptanceSuite {
    static func run(progress: @escaping (String) -> Void) async -> FormDocumentAcceptanceReport {
        let fixture = LocalBrowserFixture()
        let observer = ApplicationMission()
        var results: [VoiceAcceptanceResult] = []
        var sequences: [String: ApplicationSequenceReport] = [:]
        var engine: ActionEngineStore?
        defer { fixture.stop(); observer.cancel(); engine?.cancel() }
        do {
            let root = try await fixture.start()
            let address = root.appendingPathComponent("form")
            let defaults = UserDefaults(suiteName: "VoiceAction.FormDocumentAcceptance")!
            let scope = DocumentFolderScope(defaults: defaults); scope.useDemo()
            let catalog = scope.catalog
            let source = try await Task.detached { try ApplicationDocumentSource.capture(reference: "Planning Jarvis", catalog: catalog) }.value
            for app in [SupportedApplication.chrome, .firefox, .safari] {
                let clauses = ["Ouvre \(app.name)", "Va sur \(address.absoluteString)", "Coche Relecture", "Coche Relecture", "Décoche Relecture", "Choisis Urgent dans Priorité", "Choisis Urgent dans Priorité", "Attends ma validation", "Remplis Brouillon avec le document Planning Jarvis", "Coche Relecture", "Choisis Plus tard dans Priorité"]
                let instruction = clauses.joined(separator: " puis ")
                let local = ActionEngineStore(feedback: VoiceFeedbackService(output: { _ in }), documentFolder: scope, applicationProofValidator: { command in
                    progress("Action prouvée — " + command.title)
                })
                engine = local
                progress("Formulaire et document dans \(app.name) : une seule consigne, 11 étapes…")
                local.instruction = instruction
                await local.resolveInstruction()
                try Task.checkCancellation()
                do {
                    guard let before = local.applicationSequenceReport, before.state == "paused", before.checkpoint == 8 else {
                        throw ApplicationActionError.noEvidence(local.applicationSequenceReport?.failure ?? "Le point de revue du formulaire n'a pas été atteint.")
                    }
                    guard before.receipts[3].proof.facts["already_satisfied"] == "true" else {
                        throw ApplicationActionError.noEvidence("La deuxième demande de cocher n'a pas reconnu l'état déjà acquis.")
                    }
                    local.instruction = "Reprends"; await local.resolveInstruction()
                    guard let after = local.applicationSequenceReport, after.state == "completed", after.checkpoint == clauses.count,
                          zip(before.receipts, after.receipts).allSatisfy({ $0.timestamp == $1.timestamp && $0.proof == $1.proof }) else {
                        throw ApplicationActionError.noEvidence(local.applicationSequenceReport?.failure ?? "La reprise du formulaire a échoué.")
                    }
                    try await ApplicationAcceptanceSuite.verify(observer, app: app, failure: "Le texte exact ou l'état final du formulaire ne correspond pas.") { scene in
                        guard let draft = try? ApplicationTargetResolver.named("Brouillon", scene: scene, editable: true),
                              let check = try? ApplicationFormResolver.control("Relecture", roles: ["AXCheckBox"], scene: scene),
                              let priority = try? ApplicationFormResolver.control("Priorité", roles: ["AXPopUpButton", "AXComboBox"], scene: scene) else { return false }
                        return draft.value == source.text && ApplicationFormResolver.checked(check) == true && ApplicationFormResolver.optionSelected("Plus tard", control: priority)
                            && scene.controls.contains { ($0.label + $0.value).contains("Relecture : oui ; Priorité : Plus tard ; Caractères : \(source.text.utf16.count)") }
                    }
                    guard after.receipts[8].proof.facts["source_sha256"] == source.sha256 else { throw ApplicationActionError.noEvidence("La provenance du document n'a pas été conservée.") }
                    results.append(.init(name: "\(app.name) : formulaire et document, 11 étapes", passed: true, recognized: instruction, evidence: String(format: "11 étapes vérifiées, pause à 8, reprise sans répétition, source TextEdit et SHA256 %@, résultat métier exact ; %.3f secondes actives.", source.sha256, after.activeSeconds)))
                    progress("Réussi : formulaire et transfert dans \(app.name)")
                } catch {
                    results.append(.init(name: "\(app.name) : formulaire et document", passed: false, recognized: instruction, evidence: error.localizedDescription + " ; checkpoint=\(local.applicationSequenceReport?.checkpoint ?? 0)"))
                    progress("Échec dans \(app.name) : " + error.localizedDescription)
                }
                if let report = local.applicationSequenceReport { sequences[app.name] = report }
                local.cancel()
            }
            try await observer.prepareYukkaiAcceptance(ownedTexts: YukkaiAcceptanceData.ownedTexts(), progress: progress)
            let native = ActionEngineStore(feedback: VoiceFeedbackService(output: { _ in }), documentFolder: scope)
            engine = native
            native.instruction = "Ouvre Yukkai puis clique sur Ajouter puis prépare un brouillon avec le document Planning Jarvis puis attends ma validation"
            await native.resolveInstruction()
            try Task.checkCancellation()
            do {
                guard let report = native.applicationSequenceReport, report.state == "completed", report.checkpoint == 4,
                      report.receipts[2].proof.facts["source_sha256"] == source.sha256 else {
                    throw ApplicationActionError.noEvidence(native.applicationSequenceReport?.failure ?? "Le transfert natif n'a pas terminé.")
                }
                try await ApplicationAcceptanceSuite.verify(observer, app: .yukkai, failure: "Le brouillon Yukkai diffère du document.") { (try? ApplicationTargetResolver.input($0, purpose: "draft"))?.value == source.text }
                results.append(.init(name: "TextEdit vers Yukkai : brouillon natif", passed: true, recognized: native.instruction, evidence: "4 étapes ; source et destination relues à l'identique, aucun envoi ; SHA256 " + source.sha256))
                progress("Réussi : document vers brouillon Yukkai")
            } catch {
                results.append(.init(name: "TextEdit vers Yukkai", passed: false, recognized: native.instruction, evidence: error.localizedDescription))
            }
            if let report = native.applicationSequenceReport { sequences["Yukkai"] = report }
            native.cancel()
            // Régression réelle : préserver un brouillon déjà rempli avec
            // une autre source. Le refus attendu est un succès du test.
            let preserved = ActionEngineStore(feedback: VoiceFeedbackService(output: { _ in }), documentFolder: scope)
            engine = preserved
            preserved.instruction = "Dans Safari, remplis Brouillon avec le document Idees accessibilite"
            await preserved.resolveInstruction()
            do {
                guard let report = preserved.applicationSequenceReport, report.state == "failed", report.checkpoint == 0,
                      report.failure?.contains("déjà du texte") == true else { throw ApplicationActionError.noEvidence("Le champ existant n'a pas été protégé.") }
                try await ApplicationAcceptanceSuite.verify(observer, app: .safari, failure: "Le brouillon existant a changé.") { (try? ApplicationTargetResolver.input($0, purpose: "draft"))?.value == source.text }
                results.append(.init(name: "Brouillon existant : refus et préservation", passed: true, recognized: preserved.instruction, evidence: "Écriture refusée avant tout remplacement ; texte initial relu à l'identique."))
                sequences["existing_draft_refused"] = report
                progress("Réussi : brouillon existant préservé")
            } catch { results.append(.init(name: "Brouillon existant : préservation", passed: false, recognized: preserved.instruction, evidence: error.localizedDescription)) }
            preserved.cancel()
            // Fichier de test privé : changer la source pendant le point de
            // revue doit interrompre la reprise avant la saisie.
            let temp = FileManager.default.temporaryDirectory.appendingPathComponent("VoiceAction-source-test-" + UUID().uuidString)
            try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: temp) }
            let file = temp.appendingPathComponent("Source-test.txt")
            try Data("Version initiale synthétique".utf8).write(to: file)
            let changedScope = DocumentFolderScope(defaults: UserDefaults(suiteName: "VoiceAction.ChangedSourceAcceptance")!)
            changedScope.useDemo(); try await changedScope.select(temp)
            let changed = ActionEngineStore(feedback: VoiceFeedbackService(output: { _ in }), documentFolder: changedScope)
            engine = changed
            let fresh = URL(string: address.absoluteString + "?case=changed-source")!
            changed.instruction = "Ouvre Chrome puis va sur \(fresh.absoluteString) puis attends ma validation puis remplis Brouillon avec le document Source test"
            await changed.resolveInstruction()
            do {
                guard changed.applicationSequenceReport?.state == "paused", changed.applicationSequenceReport?.checkpoint == 3 else { throw ApplicationActionError.noEvidence("Le test de changement n'a pas atteint sa pause.") }
                try Data("Version modifiée pendant la pause".utf8).write(to: file)
                changed.instruction = "Reprends"; await changed.resolveInstruction()
                guard let report = changed.applicationSequenceReport, report.state == "failed", report.checkpoint == 3,
                      report.failure?.contains("a changé") == true else { throw ApplicationActionError.noEvidence("Le changement de source n'a pas arrêté la reprise.") }
                try await ApplicationAcceptanceSuite.verify(observer, app: .chrome, failure: "Le champ a reçu une source modifiée.") { (try? ApplicationTargetResolver.input($0, purpose: "draft"))?.value.isEmpty == true }
                results.append(.init(name: "Source modifiée pendant la pause : reprise refusée", passed: true, recognized: "Pause, changement synthétique de la source, Reprends", evidence: "Reprise arrêtée à 3/4 avant la saisie ; destination relue vide."))
                sequences["changed_source_refused"] = report
                progress("Réussi : source modifiée refusée avant saisie")
            } catch { results.append(.init(name: "Source modifiée : refus", passed: false, recognized: changed.instruction, evidence: error.localizedDescription)) }
        } catch { results.append(.init(name: "Préparer le test local", passed: false, recognized: "", evidence: error.localizedDescription)) }
        return .init(date: Date(), results: results, sequences: sequences)
    }
    static func save(_ report: FormDocumentAcceptanceReport) throws -> URL {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("VoiceAction/Diagnostics")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("form-document-acceptance-latest.json")
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]; encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(report).write(to: file, options: .atomic)
        return file
    }
}
