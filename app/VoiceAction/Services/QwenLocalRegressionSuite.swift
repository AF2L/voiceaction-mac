import AppKit

/// Exercises the final driver fixes with a disabled cloud client. This is
/// deliberately reported separately from live Qwen and human microphone tests.
@MainActor enum QwenLocalRegressionSuite {
    static func run(progress:@escaping(String)->Void) async throws -> QwenAcceptanceSuite.Report {
        let fixture=LocalBrowserFixture(),root=try await fixture.start()
        let access=QwenVisionAccess(maxCalls:0,maxUSD:0)
        let client=QwenVisualTargetSelector(access:access,key:{nil})
        let memoryFile=FileManager.default.temporaryDirectory.appendingPathComponent("qwen-local-names-"+UUID().uuidString+".json")
        let memory=ApplicationTargetMemory(file:memoryFile)
        let driver=ApplicationMission(targetMemory:memory,qwen:client),observer=ApplicationMission()
        var steps:[QwenAcceptanceSuite.Step]=[]
        defer { fixture.stop();driver.cancel();observer.cancel();try? FileManager.default.removeItem(at:memoryFile) }
        func save() throws {
            let encoder=JSONEncoder();encoder.outputFormatting=[.prettyPrinted,.sortedKeys];encoder.dateEncodingStrategy = .iso8601
            try FileManager.default.createDirectory(at:QwenAcceptanceSuite.directory,withIntermediateDirectories:true)
            try encoder.encode(QwenAcceptanceSuite.Report(date:Date(),steps:steps,measurements:[],budget:access.ledger)).write(to:QwenAcceptanceSuite.directory.appendingPathComponent("qwen-local-regressions.json"),options:.atomic)
        }
        func step(_ app:SupportedApplication,_ title:String,_ operation:ApplicationOperation,check:@escaping(DesktopScene)->Bool) async {
            let started=Date();progress(app.name+" : "+title)
            do {
                if case .navigate = operation {} else {
                    guard let p=ApplicationContextAnchor.primaryPage(try await observer.inspectionSnapshot(app)),URL(string:p.url)?.port == root.port,URL(string:p.url)?.host == "127.0.0.1" else { throw DesktopRuntimeError.outsideScope }
                }
                _=try await driver.run(.init(app:app,operation:operation),progress:progress)
                try await ApplicationAcceptanceSuite.verify(observer,app:app,failure:"Le résultat attendu n'est pas relu.",predicate:check)
                steps.append(.init(app:app.name,request:title,passed:true,seconds:Date().timeIntervalSince(started),evidence:"Contrôles réels, données synthétiques ; zéro appel cloud."))
            } catch { steps.append(.init(app:app.name,request:title,passed:false,seconds:Date().timeIntervalSince(started),evidence:error.localizedDescription)) }
            try? save()
        }
        for app in [SupportedApplication.safari,.chrome,.firefox] {
            let url=root.appendingPathComponent("reply-targets")
            await step(app,"Ouvrir la réponse fictive",.navigate(url)) { ApplicationTargetResolver.navigationProof($0,url:url) }
            await step(app,"Répondre en bas",.click("le bouton Répondre en bas de la page")) { $0.controls.contains {($0.label+$0.value).contains("Réponse : bas ; clics : 1")} }
            await step(app,"Écrire le brouillon",.draft("Bonjour Alex, réponse fictive.")) { (try? ApplicationTargetResolver.input($0,purpose:"draft"))?.value == "Bonjour Alex, réponse fictive." }
            await step(app,"Corriger fictive en vérifiée",.replaceDraftFragment(old:"fictive",new:"vérifiée")) { (try? ApplicationTargetResolver.input($0,purpose:"draft"))?.value == "Bonjour Alex, réponse vérifiée." }
            await step(app,"Relire le texte corrigé",.readDraft) { (try? ApplicationTargetResolver.input($0,purpose:"draft"))?.value == "Bonjour Alex, réponse vérifiée." }
        }
        // Exercise the Qwen-integrated clarification path in a real browser,
        // with an impossible network budget. Human choice must consume zero
        // model calls and remain bound to this exact owned page.
        let targets=root.appendingPathComponent("targets")
        await step(.chrome,"Préparer deux boutons Continuer",.navigate(targets)) { ApplicationTargetResolver.navigationProof($0,url:targets) }
        access.authorize(.fixture(root,nativeBundle:nil))
        let choiceCommand=ApplicationCommand(app:.chrome,operation:.click("le bouton Continuer"))
        var choiceStart=Date();progress("Chrome : question de cible avec Qwen intégré, budget réseau zéro")
        do {
            _=try await driver.run(choiceCommand,progress:progress)
            steps.append(.init(app:"Chrome",request:"Deux boutons : demander avant de cliquer",passed:false,seconds:Date().timeIntervalSince(choiceStart),evidence:"Un clic a été tenté malgré deux noms identiques."))
        } catch ApplicationActionError.targetChoice(let question) {
            let scene=try await observer.inspectionSnapshot(.chrome)
            let unchanged=scene.controls.contains {($0.label+$0.value).contains("Cible : aucune ; clics : 0")}
            steps.append(.init(app:"Chrome",request:"Deux boutons : demander avant de cliquer",passed:question.options.count == 2 && unchanged && access.ledger.calls == 0,seconds:Date().timeIntervalSince(choiceStart),evidence:"Question réelle, deux choix ; compteur inchangé ; zéro appel Qwen."))
        } catch {
            steps.append(.init(app:"Chrome",request:"Deux boutons : demander avant de cliquer",passed:false,seconds:Date().timeIntervalSince(choiceStart),evidence:error.localizedDescription))
        }
        try? save();choiceStart=Date()
        do {
            guard try await driver.answerTarget("Celui du bas") else { throw DesktopRuntimeError.missingControl }
            _=try await driver.run(choiceCommand,progress:progress)
            try await ApplicationAcceptanceSuite.verify(observer,app:.chrome,failure:"Le choix du bas n'est pas vérifié.") { scene in
                scene.controls.contains {($0.label+$0.value).contains("Cible : bas ; clics : 1")}
            }
            steps.append(.init(app:"Chrome",request:"Celui du bas : reprendre sans appel IA",passed:access.ledger.calls == 0,seconds:Date().timeIntervalSince(choiceStart),evidence:"Un seul clic réel, bouton du bas ; aucun appel Qwen."))
        } catch {
            steps.append(.init(app:"Chrome",request:"Celui du bas : reprendre sans appel IA",passed:false,seconds:Date().timeIntervalSince(choiceStart),evidence:error.localizedDescription))
        }
        let memoryScene=try await observer.inspectionSnapshot(.chrome)
        try memory.learn("Repère Qwen local",item:ApplicationTargetResolver.named("Détails",scene:memoryScene),scene:memoryScene)
        await step(.chrome,"Retrouver un nom appris, Qwen intégré sans réseau",.click("Repère Qwen local")) {
            $0.controls.contains {($0.label+$0.value).contains("Cible : details ; clics : 2")}
        }
        access.revoke();try? save()
        // navigate() deliberately keeps an already-open address. A separate
        // case must actually create an empty document, just like the voice
        // testing session's fresh UUID for each user-requested opening.
        var audioPage=URLComponents(url:root.appendingPathComponent("reply-targets"),resolvingAgainstBaseURL:false)!
        audioPage.queryItems=[.init(name:"case",value:"local-audio-"+UUID().uuidString)]
        let url=audioPage.url!
        await step(.chrome,"Préparer la dictée audio",.navigate(url)) { ApplicationTargetResolver.navigationProof($0,url:url) }
        await step(.chrome,"Ouvrir un éditeur vide",.click("le petit bouton Répondre en haut")) { (try? ApplicationMailResolver.replyEditor($0))?.value.isEmpty == true }
        let voice=ActionEngineStore(feedback:VoiceFeedbackService(output:{_ in}),applicationMission:driver)
        defer { voice.cancel() }
        let audio=try requireAudio();let started=Date();progress("Apple ASR réel : dictée fidèle à la transcription")
        await voice.replayVoiceClip(audio)
        let deadline=Date().addingTimeInterval(15)
        while Date()<deadline,!Task.isCancelled {
            if voice.voice.phase == .idle,!voice.phase.isBusy,voice.applicationSequenceReport?.state == "completed" { break }
            if voice.voice.phase == .idle,case .failed = voice.phase { break }
            try await Task.sleep(for:.milliseconds(100))
        }
        await voice.stopVoiceListening()
        let scene=try? await observer.inspectionSnapshot(.chrome),actual=scene.flatMap {try? ApplicationTargetResolver.input($0,purpose:"draft")}?.value
        var faithful=false
        if case .draft(let expected)?=ApplicationCommandParser.parse(voice.instruction,current:.chrome)?.operation { faithful=actual == expected }
        steps.append(.init(app:"Audio synthétique + Chrome réel",request:"Dicter et vérifier les mots transcrits",passed:faithful && voice.applicationSequenceReport?.state == "completed",seconds:Date().timeIntervalSince(started),evidence:"ASR : \(voice.instruction) ; texte relu : \(actual ?? "absent") ; aucun micro humain."))
        try? save()
        let runtime=DesktopRuntime(allowedBundleIDs:[QwenAcceptanceSuite.nativeBundle]);defer { runtime.cancel() }
        let nativeStart=Date();progress("Atelier Mac : contrôle Ajouter au centre, à droite de Atom")
        do {
            try await runtime.openApplication(QwenAcceptanceSuite.nativeBundle)
            let scene=try runtime.observe(),button=try ApplicationTargetResolver.named("Ajouter",scene:scene)
            guard QwenVisualTargetSelector.eligible(scene,instruction:"le plus à droite de Atom").contains(where:{$0.id == button.id}) else { throw DesktopRuntimeError.missingControl }
            let previous=scene.controls.compactMap { Int(($0.label+$0.value).components(separatedBy:"clics : ").last?.trimmingCharacters(in:.whitespacesAndNewlines) ?? "") }.max() ?? 0
            try await runtime.press(controlID:button.id,in:scene,requireVisibleHit:true)
            let after=try runtime.observe()
            let correct=after.controls.contains {($0.label+$0.value).contains("Résultat : plus ; clics : \(previous+1)")}
            steps.append(.init(app:"Atelier Mac natif",request:"Ajouter reste admissible à droite de Atom",passed:correct,seconds:Date().timeIntervalSince(nativeStart),evidence:"Filtre Qwen corrigé et clic AX réel ; localisation par nom, aucun appel IA."))
        } catch { steps.append(.init(app:"Atelier Mac natif",request:"Clic Ajouter",passed:false,seconds:Date().timeIntervalSince(nativeStart),evidence:error.localizedDescription)) }
        try? save()
        return QwenAcceptanceSuite.Report(date:Date(),steps:steps,measurements:[],budget:access.ledger)
    }
    private static func requireAudio() throws -> URL {
        guard let url=Bundle.main.url(forResource:"acceptance-qwen-dicter",withExtension:"aiff") else { throw ProcedureError.missingProof("Fichier audio") }
        return url
    }
}
