import Foundation

struct VoiceAcceptanceResult: Codable {
    let name: String
    let passed: Bool
    let recognized: String
    let evidence: String
}

struct VoiceAcceptanceReport: Codable {
    let date: Date
    let results: [VoiceAcceptanceResult]
    var passed: Bool { !results.isEmpty && results.allSatisfy(\.passed) }
}

/// Audios synthétiques → requête audio Apple en flux → vrai orchestrateur →
/// Finder / TextEdit → preuves observées. Aucun micro ni service cloud.
@MainActor
enum VoiceAcceptanceSuite {
    static func run(progress: @escaping (String) -> Void) async -> VoiceAcceptanceReport {
        let fixture = LocalBrowserFixture()
        var formAddress: URL?
        defer { fixture.stop() }
        var spokenFeedback: [String] = []
        let defaults = UserDefaults(suiteName: "VoiceAction.VoiceAcceptance")!
        let folder = DocumentFolderScope(defaults: defaults)
        folder.useDemo()
        let engine = ActionEngineStore(feedback: VoiceFeedbackService(output: { message in
            spokenFeedback.append(message)
            progress("Retour vocal vérifié : " + message)
        }), documentFolder: folder)
        engine.installPushToTalk()
        do { formAddress = try await fixture.start().appendingPathComponent("form") }
        catch { return .init(date: Date(), results: [.init(name: "Préparer la page vocale locale", passed: false, recognized: "", evidence: error.localizedDescription)]) }
        var results: [VoiceAcceptanceResult] = []
        let validated: () -> Bool = {
            !engine.desktopReviewPending && spokenFeedback.last?.contains("Résultat validé") == true
        }
        let steps: [(String, String, () -> Bool)] = [
            ("Validation sans résultat : explication", "validation", { spokenFeedback.last?.contains("Aucun résultat") == true }),
            ("Ouverture du planning et lecture dans TextEdit", "planning", { engine.desktopReviewPending && engine.instruction.lowercased().contains("planning") }),
            ("Validation du planning", "validation", validated),
            ("Sélection dans Finder puis pause", "pause-accessibilite", { engine.canValidateDesktopStep }),
            ("Arrêt à la voix pendant la pause", "stop", { engine.phase == .idle && engine.canResumeDesktop }),
            ("Reprise et lecture dans TextEdit", "reprise", { engine.desktopReviewPending }),
            ("Validation après reprise", "validation", validated),
            ("Fichier absent : demande de précision", "absent", { engine.pendingFileChoices != nil }),
            ("Réponse par le seul nom du fichier", "nom-planning", { engine.desktopReviewPending && engine.pendingFileChoices == nil }),
            ("Validation après précision", "validation", validated),
            ("Nouvelle ouverture après plusieurs tours", "planning", { engine.desktopReviewPending }),
            ("Nouvelle validation", "validation", validated),
            ("Chrome ouvert par consigne audio", "chrome", { engine.desktopReviewPending && spokenFeedback.last?.contains("Chrome ouverte") == true }),
            ("Firefox ouvert par consigne audio", "firefox", { engine.desktopReviewPending && spokenFeedback.last?.contains("Firefox ouverte") == true }),
            ("Telegram ouvert par consigne audio", "telegram", { engine.desktopReviewPending && spokenFeedback.last?.contains("Telegram ouverte") == true }),
            ("Recherche Telegram avec contexte hérité", "recherche-app", { engine.desktopReviewPending && spokenFeedback.last?.contains("Recherche saisi et relu dans Telegram") == true }),
            ("WhatsApp ouvert par consigne audio", "whatsapp", { engine.desktopReviewPending && spokenFeedback.last?.contains("WhatsApp ouverte") == true }),
            ("Recherche WhatsApp avec contexte hérité", "recherche-app", { engine.desktopReviewPending && spokenFeedback.last?.contains("Recherche saisi et relu dans WhatsApp") == true }),
            ("Yukkai ouvert par consigne audio", "yukkai", { engine.desktopReviewPending && spokenFeedback.last?.contains("Yukkai ouverte") == true }),
            ("Conversation vide Yukkai créée à la voix", "yukkai-ajouter", { engine.desktopReviewPending && spokenFeedback.last?.localizedCaseInsensitiveContains("Ajouter activé dans Yukkai") == true }),
            ("Brouillon Yukkai dicté et relu sans envoi", "yukkai-brouillon", { engine.desktopReviewPending && spokenFeedback.last?.contains("Brouillon saisi et relu dans Yukkai") == true }),
            ("ChatGPT ouvert par consigne audio", "chatgpt", { engine.desktopReviewPending && spokenFeedback.last?.contains("ChatGPT ouverte") == true }),
            ("Mode ChatGPT choisi et vérifié à la voix", "chatgpt-mode", { engine.desktopReviewPending && spokenFeedback.last?.contains("Mode Chat sélectionné et vérifié dans ChatGPT") == true }),
            ("Instruction rapide : aucun lancement partiel malgré une transcription incomplète", "long-chain", {
                (engine.desktopReviewPending && engine.applicationSequenceReport?.checkpoint == 8)
                    || (!engine.desktopReviewPending && engine.applicationSequenceReport == nil && { if case .failed(let reason) = engine.phase { return reason.contains("Aucune étape n'a été lancée") }; return false }())
            }),
            ("Huit actions enchaînées dans une seule consigne audio articulée", "long-chain-clear", { engine.desktopReviewPending && spokenFeedback.last?.contains("Mission terminée : 8/8 étapes vérifiées") == true }),
            ("Safari : case, choix et transfert de document dans une consigne audio", "form-documents", {
                guard let report = engine.applicationSequenceReport else { return false }
                return engine.desktopReviewPending && report.state == "completed" && report.checkpoint == 4
                    && report.receipts[2].proof.facts["source_filename"] == "Planning-Jarvis.txt"
                    && report.receipts[2].proof.facts["source_read_app"] == "com.apple.TextEdit"
            }),
            ("TextEdit vers Yukkai : quatre étapes dans une consigne audio", "native-document", {
                guard let report = engine.applicationSequenceReport else { return false }
                return engine.desktopReviewPending && report.state == "completed" && report.checkpoint == 4
                    && report.receipts[2].proof.facts["source_filename"] == "Planning-Jarvis.txt"
                    && report.receipts[2].proof.facts["app"] == SupportedApplication.yukkai.bundleID
            }),
            ("Coupure du micro à la voix", "micro-off", { !engine.handsFreeEnabled })
        ]
        for (index, step) in steps.enumerated() {
            let (name, resource, expected) = step
            progress("\(index + 1)/\(steps.count) — " + name)
            if resource == "yukkai-ajouter" || resource == "native-document" {
                do {
                    let setup = ApplicationMission()
                    defer { setup.cancel() }
                    try await setup.prepareYukkaiAcceptance(ownedTexts: YukkaiAcceptanceData.ownedTexts(), progress: progress)
                } catch {
                    results.append(.init(name: name, passed: false, recognized: "Préparation des seules données synthétiques", evidence: error.localizedDescription)); break
                }
            }
            if resource == "form-documents", let address = formAddress {
                progress("Préparer le formulaire vide dans Safari avant la consigne audio…")
                engine.instruction = "Ouvre Safari puis va sur \(address.absoluteString)"
                await engine.resolveInstruction()
                guard engine.applicationSequenceReport?.state == "completed" else {
                    results.append(.init(name: name, passed: false, recognized: "Préparation textuelle du formulaire", evidence: engine.applicationSequenceReport?.failure ?? "Navigation locale non vérifiée"))
                    break
                }
            }
            spokenFeedback.removeAll()
            guard let audio = Bundle.main.url(forResource: "acceptance-" + resource, withExtension: "aiff") else {
                results.append(.init(name: name, passed: false, recognized: "", evidence: "Audio absent"))
                break
            }
            await engine.replayVoiceClip(audio)
            let deadline = Date().addingTimeInterval((resource.hasPrefix("long-chain") || resource == "form-documents" || resource == "native-document") ? 80 : 22)
            var reached = false
            while Date() < deadline, !Task.isCancelled {
                if engine.voice.phase == .idle, !engine.phase.isBusy, expected() { reached = true; break }
                do { try await Task.sleep(for: .milliseconds(100)) } catch { break }
            }
            if reached, resource == "form-documents" || resource == "native-document" {
                do {
                    let observer = ApplicationMission()
                    defer { observer.cancel() }
                    let catalog = folder.catalog
                    let source = try await Task.detached { try ApplicationDocumentSource.capture(reference: "Planning Jarvis", catalog: catalog) }.value
                    let app: SupportedApplication = resource == "form-documents" ? .safari : .yukkai
                    try await ApplicationAcceptanceSuite.verify(observer, app: app, failure: "Le résultat du parcours audio diffère du document.") { scene in
                        guard let draft = try? ApplicationTargetResolver.input(scene, purpose: "draft"), draft.value == source.text else { return false }
                        if app == .yukkai { return true }
                        guard let check = try? ApplicationFormResolver.control("Relecture", roles: ["AXCheckBox"], scene: scene),
                              let priority = try? ApplicationFormResolver.control("Priorité", roles: ["AXPopUpButton", "AXComboBox"], scene: scene) else { return false }
                        return ApplicationFormResolver.checked(check) == true && ApplicationFormResolver.optionSelected("Urgent", control: priority)
                            && scene.controls.contains { ($0.label + $0.value).contains("Relecture : oui ; Priorité : Urgent ; Caractères : \(source.text.utf16.count)") }
                    }
                    if let report = engine.applicationSequenceReport {
                        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("VoiceAction/Diagnostics")
                        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]; encoder.dateEncodingStrategy = .iso8601
                        try encoder.encode(report).write(to: folder.appendingPathComponent("voice-" + resource + "-latest.json"), options: .atomic)
                    }
                } catch { reached = false; progress("Preuve audio refusée : " + error.localizedDescription) }
            }
            let recognized = engine.logLines.last(where: { $0.contains("Consigne reconnue") }) ?? "Aucune consigne reconnue"
            let evidence = engine.logLines.suffix(8).joined(separator: "\n")
            results.append(.init(name: name, passed: reached, recognized: recognized, evidence: evidence))
            progress((reached ? "Réussi : " : "Échec : ") + name)
            if !reached { break }
        }
        engine.cancel()
        await engine.stopVoiceListening()
        return .init(date: Date(), results: results)
    }

    static func save(_ report: VoiceAcceptanceReport) throws -> URL {
        let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("VoiceAction/Diagnostics", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("voice-acceptance-latest.json")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(report).write(to: url, options: .atomic)
        return url
    }
}
