import Foundation

@MainActor enum MailApplicationAcceptanceSuite {
    static func run(progress: @escaping (String) -> Void) async -> FormDocumentAcceptanceReport {
        let fixture = LocalBrowserFixture()
        let observer = ApplicationMission()
        var engine: ActionEngineStore?
        var results: [VoiceAcceptanceResult] = []
        var sequences: [String: ApplicationSequenceReport] = [:]
        defer { fixture.stop(); observer.cancel(); engine?.cancel() }
        do {
            let root = try await fixture.start()
            for app in [SupportedApplication.chrome, .firefox, .safari] {
                let local = ActionEngineStore(feedback: VoiceFeedbackService(output: { _ in }))
                engine = local
                let address = root.appendingPathComponent("mail")
                let steps: [(String, String)] = [
                    ("Ouvre \(app.name) puis va sur \(address.absoluteString)", "ouvrir la réception"),
                    ("Ouvre le premier mail", "ouvrir le premier message"),
                    ("Réponds au mail", "ouvrir la réponse"),
                    ("Écris « Bonjour Lina, à demain. »", "dicter le brouillon"),
                    ("Remplace « demain » par « vendredi »", "corriger un passage"),
                    ("Relis le brouillon", "relire le résultat"),
                    ("Remplace le brouillon par « Je compare Telegram et Chrome puis envoie le mail. »", "remplacer explicitement sans exécuter le texte"),
                    ("Relis le brouillon", "relire le remplacement")
                ]
                var failed = false
                for (instruction, name) in steps {
                    try Task.checkCancellation()
                    progress("\(app.name) : \(name)…")
                    local.instruction = instruction
                    await local.resolveInstruction()
                    do {
                        guard let report = local.applicationSequenceReport, report.state == "completed" else { throw ApplicationActionError.noEvidence(local.applicationSequenceReport?.failure ?? "Commande non terminée.") }
                        if name == "ouvrir le premier message" {
                            try await ApplicationAcceptanceSuite.verify(observer, app: app, failure: "Ce n'est pas le message de Lina.") { $0.windowTitle.contains("Rendez-vous de Lina") && (try? ApplicationMailResolver.replyButton($0)) != nil }
                        }
                        if name == "corriger un passage" || name == "relire le résultat" {
                            try await ApplicationAcceptanceSuite.verify(observer, app: app, failure: "Correction du passage différente.") { (try? ApplicationMailResolver.replyEditor($0))?.value == "Bonjour Lina, à vendredi." }
                        }
                        if name == "relire le remplacement" {
                            try await ApplicationAcceptanceSuite.verify(observer, app: app, failure: "Remplacement différent ou dictée interprétée.") { (try? ApplicationMailResolver.replyEditor($0))?.value == "Je compare Telegram et Chrome puis envoie le mail." }
                            guard report.receipts.last?.proof.summary.contains("Je compare Telegram et Chrome puis envoie le mail.") == true else { throw ApplicationActionError.noEvidence("La relecture n'a pas restitué le texte exact.") }
                        }
                        results.append(.init(name: app.name + " : " + name, passed: true, recognized: instruction, evidence: report.receipts.last?.proof.summary ?? ""))
                        sequences[app.name + " : " + name] = report
                    } catch {
                        results.append(.init(name: app.name + " : " + name, passed: false, recognized: instruction, evidence: error.localizedDescription))
                        failed = true; break
                    }
                }
                if !failed {
                    for (instruction, expectedFailure) in [
                        ("Écris Ne remplace pas ce brouillon", "déjà du texte"),
                        ("Remplace « absent » par « présent »", "ne retrouve pas"),
                        ("Envoie le mail", "s'arrête avant l'envoi")
                    ] {
                        progress("\(app.name) : vérifier le refus — \(instruction)…")
                        local.instruction = instruction; await local.resolveInstruction()
                        do {
                            // Les refus de prévalidation peuvent précéder la création d'un rapport.
                            guard case .failed(let reason) = local.phase else { throw ApplicationActionError.noEvidence("La commande à refuser n'est pas en échec.") }
                            let failure = local.applicationSequenceReport?.failure ?? reason
                            guard failure.contains(expectedFailure) else { throw ApplicationActionError.noEvidence("Refus attendu non observé : " + failure) }
                            try await ApplicationAcceptanceSuite.verify(observer, app: app, failure: "Le brouillon a changé malgré le refus.") { (try? ApplicationMailResolver.replyEditor($0))?.value == "Je compare Telegram et Chrome puis envoie le mail." }
                            results.append(.init(name: app.name + " : refus de « " + instruction + " »", passed: true, recognized: instruction, evidence: "Refus attendu et brouillon initial relu à l'identique ; aucun envoi."))
                        } catch { results.append(.init(name: app.name + " : refus de « " + instruction + " »", passed: false, recognized: instruction, evidence: error.localizedDescription)) }
                    }
                }
                local.cancel()
                // Une seule consigne longue avec pause et correction après reprise.
                let chained = ActionEngineStore(feedback: VoiceFeedbackService(output: { _ in }))
                engine = chained
                let fresh = address.absoluteString + "?chain=1"
                let instruction = "Ouvre \(app.name) puis va sur \(fresh) puis ouvre le deuxième mail puis réponds au mail puis écris « Bonjour Marc, à demain. » puis attends ma validation puis remplace « demain » par « lundi » puis relis le brouillon"
                chained.instruction = instruction; await chained.resolveInstruction()
                do {
                    guard let before = chained.applicationSequenceReport, before.state == "paused", before.checkpoint == 6 else { throw ApplicationActionError.noEvidence(chained.applicationSequenceReport?.failure ?? "Pause non atteinte.") }
                    chained.instruction = "Reprends"; await chained.resolveInstruction()
                    guard let after = chained.applicationSequenceReport, after.state == "completed", after.checkpoint == 8,
                          zip(before.receipts, after.receipts).allSatisfy({ $0.proof == $1.proof && $0.timestamp == $1.timestamp }) else { throw ApplicationActionError.noEvidence(chained.applicationSequenceReport?.failure ?? "Reprise ou conservation des preuves échouée.") }
                    try await ApplicationAcceptanceSuite.verify(observer, app: app, failure: "Mauvais message ou correction finale.") { $0.windowTitle.contains("Projet de Marc") && (try? ApplicationMailResolver.replyEditor($0))?.value == "Bonjour Marc, à lundi." }
                    results.append(.init(name: app.name + " : huit étapes, deuxième mail et reprise", passed: true, recognized: instruction, evidence: "8/8 étapes, pause à 6, correction après reprise, message de Marc et texte exact relus ; aucune étape prouvée répétée."))
                    sequences[app.name + " : chaîne"] = after
                } catch { results.append(.init(name: app.name + " : huit étapes et reprise", passed: false, recognized: instruction, evidence: error.localizedDescription)) }
                chained.cancel()
            }
            // Quatre consignes audio synthétiques passent par le vrai flux
            // Speech Apple et le même routage que les commandes au micro.
            var feedback: [String] = []
            let vocal = ActionEngineStore(feedback: VoiceFeedbackService(output: { feedback.append($0) }))
            engine = vocal
            vocal.instruction = "Ouvre Chrome puis va sur " + root.appendingPathComponent("mail").absoluteString + "?audio=1"
            await vocal.resolveInstruction()
            guard vocal.applicationSequenceReport?.state == "completed" else { throw ApplicationActionError.noEvidence("La préparation du parcours audio a échoué.") }
            for (resource, expected) in [("mail-open", "identité et bouton Répondre vérifiés"), ("mail-reply", "Éditeur de réponse observé"), ("mail-correct", "Correction saisi et relu"), ("mail-read", "Voici le brouillon : Bonjour Lina, à vendredi.")] {
                if resource == "mail-correct" {
                    vocal.instruction = "Écris Bonjour Lina, à demain."; await vocal.resolveInstruction()
                    guard vocal.applicationSequenceReport?.state == "completed" else { throw ApplicationActionError.noEvidence("Le brouillon vocal de test n'a pas été préparé.") }
                }
                feedback.removeAll()
                progress("Audio synthétique : " + resource + "…")
                guard let audio = Bundle.main.url(forResource: "acceptance-" + resource, withExtension: "aiff") else { throw ApplicationActionError.noEvidence("Audio embarqué absent : " + resource) }
                await vocal.replayVoiceClip(audio)
                let deadline = Date().addingTimeInterval(25)
                var reached = false
                while Date() < deadline, !Task.isCancelled {
                    if vocal.voice.phase == .idle, !vocal.phase.isBusy, feedback.contains(where: { $0.contains(expected) }) { reached = true; break }
                    try await Task.sleep(for: .milliseconds(100))
                }
                let recognized = vocal.logLines.last(where: { $0.contains("Consigne reconnue") }) ?? "Aucune consigne reconnue"
                if reached, resource == "mail-correct" || resource == "mail-read" {
                    do { try await ApplicationAcceptanceSuite.verify(observer, app: .chrome, failure: "Le texte après correction vocale diffère.") { (try? ApplicationMailResolver.replyEditor($0))?.value == "Bonjour Lina, à vendredi." } }
                    catch { reached = false }
                }
                results.append(.init(name: "Audio synthétique : " + resource, passed: reached, recognized: recognized, evidence: feedback.joined(separator: "\n") + " ; fichier audio en flux local, aucun essai au micro humain."))
                if !reached { break }
            }
            vocal.cancel(); await vocal.stopVoiceListening()
        } catch { results.append(.init(name: "Préparer la messagerie synthétique", passed: false, recognized: "", evidence: error.localizedDescription)) }
        return .init(date: Date(), results: results, sequences: sequences)
    }
    static func save(_ report: FormDocumentAcceptanceReport) throws -> URL {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("VoiceAction/Diagnostics")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("mail-application-acceptance-latest.json")
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]; encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(report).write(to: file, options: .atomic)
        return file
    }
}
