import AppKit

/// Real gestures in owned synthetic pages/native controls only. A separate
/// test grant cannot turn on Qwen for ordinary private application commands.
@MainActor enum QwenAcceptanceSuite {
    static let nativeBundle="io.github.af2l.voiceaction.qwen-fixture"
    struct Step: Codable { let app:String;let request:String;let passed:Bool;let seconds:Double;let evidence:String }
    struct Report: Codable { let date:Date;let steps:[Step];let measurements:[QwenVisualTargetSelector.Measurement];let budget:QwenVisionAccess.Ledger }
    static var directory: URL { FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("VoiceAction/acceptance") }
    static func run(focused:Bool = false,progress:@escaping (String)->Void) async throws -> Report {
        let approval=directory.appendingPathComponent("qwen-integrated-approved-2026-10-07.json")
        guard let data=try? Data(contentsOf:approval),let record=try? JSONSerialization.jsonObject(with:data) as? [String:Any],
              record["scope"] as? String == "owned_web_and_native_synthetic_only",record["maximum_calls"] as? Int == 36,
              (record["maximum_cost_usd"] as? NSNumber)?.doubleValue == 0.10 else {
            throw ApplicationActionError.notExecuted("L'essai Qwen intégré attend son autorisation : captures des seuls bancs synthétiques, 36 appels et 0,10 $ maximum. Aucun envoi effectué.")
        }
        let fixture=LocalBrowserFixture(),root=try await fixture.start()
        let access=QwenVisionAccess(maxCalls:36,maxUSD:0.10,ledgerFile:directory.appendingPathComponent("qwen-integrated-budget-2026-10-07.json"))
        access.authorize(.fixture(root,nativeBundle:nativeBundle))
        let client=QwenVisualTargetSelector(access:access),driver=ApplicationMission(qwen:client),observer=ApplicationMission()
        client.onTestImage={ png in try? png.write(to:directory.appendingPathComponent("qwen-test-request-\(access.ledger.calls).png"),options:.atomic) }
        client.onTestResponse={ response in try? response.write(to:directory.appendingPathComponent("qwen-test-response-\(access.ledger.calls).json"),options:.atomic) }
        var steps:[Step]=[]
        defer { access.revoke();fixture.stop();driver.cancel();observer.cancel() }
        func save() throws {
            try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
            let encoder=JSONEncoder();encoder.outputFormatting=[.prettyPrinted,.sortedKeys];encoder.dateEncodingStrategy = .iso8601
            try encoder.encode(Report(date:Date(),steps:steps,measurements:client.measurements,budget:access.ledger)).write(to:directory.appendingPathComponent("qwen-integrated-report.json"),options:.atomic)
        }
        func perform(_ app:SupportedApplication,_ instruction:String,_ operation:ApplicationOperation,
                     check:@escaping(DesktopScene)->Bool) async {
            if Task.isCancelled { return }
            progress(app.name+" : "+instruction);let started=Date()
            do {
                if case .navigate = operation {} else {
                    guard access.permits(try await observer.inspectionSnapshot(app)) else {
                        throw ApplicationActionError.notExecuted("Cette étape a quitté le banc synthétique. Aucun clic ni saisie.")
                    }
                }
                _=try await driver.run(.init(app:app,operation:operation),progress:progress)
                try await ApplicationAcceptanceSuite.verify(observer,app:app,failure:"Le résultat attendu n'est pas observé.",predicate:check)
                steps.append(.init(app:app.name,request:instruction,passed:true,seconds:Date().timeIntervalSince(started),evidence:"Effet attendu relu dans l'app réelle ; données synthétiques."))
            } catch { steps.append(.init(app:app.name,request:instruction,passed:false,seconds:Date().timeIntervalSince(started),evidence:error.localizedDescription)) }
            try? save()
        }
        for app in [SupportedApplication.chrome,.firefox,.safari] {
            for (name,position) in [("la petite flèche qui permet de répondre en haut","haut"),("ce qui permet de répondre à ce message en bas de la page","bas")] {
                let url=URL(string:root.appendingPathComponent("reply-targets").absoluteString+"?case=qwen-\(app.rawValue)-\(position)")!
                await perform(app,"Ouvrir la page de réponse",.navigate(url)) { ApplicationTargetResolver.navigationProof($0,url:url) }
                await perform(app,"Clique sur "+name,.click(name)) { $0.controls.contains { ($0.label+$0.value).contains("Réponse : \(position) ; clics : 1") } && (try? ApplicationMailResolver.replyEditor($0)) != nil }
                let text="Bonjour Alex, réponse fictive."
                await perform(app,"Écris "+text,.draft(text)) { (try? ApplicationTargetResolver.input($0,purpose:"draft"))?.value == text }
                await perform(app,"Remplace fictive par vérifiée",.replaceDraftFragment(old:"fictive",new:"vérifiée")) { (try? ApplicationTargetResolver.input($0,purpose:"draft"))?.value == "Bonjour Alex, réponse vérifiée." }
                await perform(app,"Relis le brouillon",.readDraft) { (try? ApplicationTargetResolver.input($0,purpose:"draft"))?.value == "Bonjour Alex, réponse vérifiée." }
            }
            let targets=root.appendingPathComponent("targets")
            if !focused {
            await perform(app,"Ouvrir les boutons",.navigate(targets)) { ApplicationTargetResolver.navigationProof($0,url:targets) }
            await perform(app,"Clique sur Continuer en bas à droite",.click("Continuer en bas à droite")) { $0.controls.contains { ($0.label+$0.value).contains("Cible : bas ; clics : 1") } }
            let form=root.appendingPathComponent("form")
            await perform(app,"Ouvrir le formulaire",.navigate(form)) { ApplicationTargetResolver.navigationProof($0,url:form) }
            await perform(app,"Clique sur le champ Brouillon",.click("le champ Brouillon")) { (try? ApplicationTargetResolver.named("Brouillon",scene:$0,editable:true))?.id == $0.focusedControlID }
            await perform(app,"Remplis Brouillon avec Bonjour Alex",.fill(label:"Brouillon",text:"Bonjour Alex")) { (try? ApplicationTargetResolver.named("Brouillon",scene:$0,editable:true))?.value == "Bonjour Alex" }
            await perform(app,"Ouvrir la navigation",.navigate(root)) { ApplicationTargetResolver.navigationProof($0,url:root) }
            await perform(app,"Clique sur le bouton qui affiche le résultat",.click("le bouton qui affiche le résultat")) { $0.controls.contains { ($0.label+$0.value).contains("Résultat visible : action réussie") } }
            let next=root.appendingPathComponent("next")
            await perform(app,"Clique sur le lien pour ouvrir la suite",.click("le lien pour ouvrir la suite")) { ApplicationTargetResolver.navigationProof($0,url:next) }
            }
            if !focused || app == .chrome {
            await perform(app,"Ouvrir le test de cible absente",.navigate(targets)) { ApplicationTargetResolver.navigationProof($0,url:targets) }
            let absentStart=Date();let beforeCount=client.measurements.count
            do {
                _=try await driver.run(.init(app:app,operation:.click("le bouton violet Exporter tout qui n'est pas affiché")),progress:progress)
                steps.append(.init(app:app.name,request:"Cible absente : aucun clic",passed:false,seconds:Date().timeIntervalSince(absentStart),evidence:"Le pilote a exécuté une cible qui devait être absente."))
            } catch {
                let after=try? await observer.inspectionSnapshot(app)
                let unchanged=after?.controls.contains { ($0.label+$0.value).contains("Cible : aucune ; clics : 0") } == true
                let modelRefused=client.measurements.count == beforeCount+1 && client.measurements.last?.outcome == "clarification"
                steps.append(.init(app:app.name,request:"Cible absente : aucun clic",passed:unchanged && modelRefused,seconds:Date().timeIntervalSince(absentStart),evidence:error.localizedDescription))
            }
            try? save()
            }
        }
        // Streaming Apple ASR, using files rather than the microphone, then
        // the actual orchestrator and the actual Chrome page/Qwen gesture.
        let audioPage=root.appendingPathComponent("reply-targets")
        await perform(.chrome,"Ouvrir le parcours audio",.navigate(audioPage)) { ApplicationTargetResolver.navigationProof($0,url:audioPage) }
        let voiceEngine=ActionEngineStore(feedback:VoiceFeedbackService(output:{_ in}),applicationMission:driver)
        defer { voiceEngine.cancel() }
        for (clip,expectedText) in [("qwen-repondre-haut",false),("qwen-dicter",true)] {
            let started=Date();let previous=voiceEngine.applicationSequenceReport?.receipts.last?.timestamp
            voiceEngine.instruction=""
            guard let audio=Bundle.main.url(forResource:"acceptance-"+clip,withExtension:"aiff") else { throw ProcedureError.missingProof("audio synthétique") }
            progress("ASR Apple + Chrome + Qwen : "+clip)
            await voiceEngine.replayVoiceClip(audio)
            let deadline=Date().addingTimeInterval(25)
            while Date()<deadline,!Task.isCancelled {
                if voiceEngine.voice.phase == .idle,!voiceEngine.phase.isBusy,voiceEngine.applicationSequenceReport?.state == "completed",
                   voiceEngine.applicationSequenceReport?.receipts.last?.timestamp != previous { break }
                if voiceEngine.voice.phase == .idle,case .failed = voiceEngine.phase { break }
                try await Task.sleep(for:.milliseconds(100))
            }
            await voiceEngine.stopVoiceListening()
            let observed=try? await observer.inspectionSnapshot(.chrome)
            let actual=observed.flatMap { try? ApplicationTargetResolver.input($0,purpose:"draft") }?.value
            var faithfullyTyped=false
            if case .draft(let recognized)?=ApplicationCommandParser.parse(voiceEngine.instruction,current:.chrome)?.operation {
                faithfullyTyped=actual == recognized
            }
            let effect=expectedText ? faithfullyTyped : observed?.controls.contains { ($0.label+$0.value).contains("Réponse : haut ; clics : 1") } == true
            let completed=voiceEngine.applicationSequenceReport?.state == "completed" && voiceEngine.applicationSequenceReport?.receipts.last?.timestamp != previous
            steps.append(.init(app:"Audio synthétique + Chrome réel",request:clip,passed:effect && completed && !voiceEngine.instruction.isEmpty,seconds:Date().timeIntervalSince(started),evidence:"ASR Apple : "+voiceEngine.instruction+" ; contrôles réels, aucun micro humain."))
            try? save()
        }
        voiceEngine.cancel()
        // Real AppKit controls in an independent synthetic app, with the same
        // Qwen selector, fresh window guard, hit-test and gesture runtime.
        let runtime=DesktopRuntime(allowedBundleIDs:[nativeBundle])
        defer { runtime.cancel() }
        do {
            try await runtime.openApplication(nativeBundle)
            for (instruction,expected) in [("la loupe de recherche en haut à droite","search"),("le plus à droite de Atom","plus"),("la petite flèche qui permet de répondre en haut","reply-top"),("le gros bouton Répondre en bas","reply-bottom"),("le bouton rose avec le carré qui arrête l'exécution","stop")] {
                let started=Date();progress("Atelier Mac : "+instruction)
                do {
                    let scene=try runtime.observe(),anchor=try ApplicationContextAnchor(scene)
                    let previousCount=scene.controls.compactMap { Int(($0.label+$0.value).components(separatedBy:"clics : ").last?.trimmingCharacters(in:.whitespacesAndNewlines) ?? "") }.max() ?? 0
                    let capture=try await ScreenCaptureService().captureFrontmostWindow(matching:runtime.captureInfo(in:scene))
                    guard let selection=try await client.select(instruction,scene:scene,capture:capture) else { throw DesktopRuntimeError.missingControl }
                    let fresh=try runtime.reobserveSameWindow(scene)
                    guard anchor.matches(fresh) else { throw DesktopRuntimeError.changed() }
                    let reference=ApplicationControlReference(selection.control),matching=fresh.controls.filter {reference.matches($0)}
                    guard matching.count == 1 else { throw DesktopRuntimeError.changed() }
                    try await runtime.press(controlID:matching[0].id,in:fresh,requireVisibleHit:true)
                    var verified=false
                    for _ in 0..<20 {
                        let observed=try runtime.observe()
                        if observed.controls.contains(where:{($0.label+$0.value).contains("Résultat : \(expected) ; clics : \(previousCount+1)")}) { verified=true;break }
                        try await Task.sleep(for:.milliseconds(100))
                    }
                    guard verified else { throw ProcedureError.missingProof(expected) }
                    steps.append(.init(app:"Atelier Mac natif",request:instruction,passed:true,seconds:Date().timeIntervalSince(started),evidence:"Résultat natif \(expected) relu après clic."))
                } catch { steps.append(.init(app:"Atelier Mac natif",request:instruction,passed:false,seconds:Date().timeIntervalSince(started),evidence:error.localizedDescription)) }
                try? save()
            }
            let started=Date();progress("Atelier Mac : cibler puis remplir Brouillon")
            do {
                let scene=try runtime.observe(),anchor=try ApplicationContextAnchor(scene)
                let image=try await ScreenCaptureService().captureFrontmostWindow(matching:runtime.captureInfo(in:scene))
                guard let selection=try await client.select("le champ Brouillon",scene:scene,capture:image),selection.control.textInput else { throw DesktopRuntimeError.missingControl }
                let fresh=try runtime.reobserveSameWindow(scene)
                guard anchor.matches(fresh) else { throw DesktopRuntimeError.changed() }
                let reference=ApplicationControlReference(selection.control),matching=fresh.controls.filter { reference.matches($0) }
                guard matching.count == 1,matching[0].value.isEmpty else { throw DesktopRuntimeError.changed() }
                try await runtime.focus(controlID:matching[0].id,in:fresh)
                let focused=try runtime.observe(),field=try ApplicationTargetResolver.named("Brouillon",scene:focused,editable:true)
                guard field.id == focused.focusedControlID else { throw DesktopRuntimeError.changed() }
                try await runtime.enterText("Bonjour Alex",controlID:field.id,in:focused)
                let after=try runtime.observe()
                guard (try? ApplicationTargetResolver.named("Brouillon",scene:after,editable:true))?.value == "Bonjour Alex" else { throw ProcedureError.missingProof("Texte natif") }
                steps.append(.init(app:"Atelier Mac natif",request:"Cibler Brouillon puis écrire Bonjour Alex",passed:true,seconds:Date().timeIntervalSince(started),evidence:"Champ natif ciblé par Qwen, focus et texte relus."))
            } catch { steps.append(.init(app:"Atelier Mac natif",request:"Cibler puis remplir Brouillon",passed:false,seconds:Date().timeIntervalSince(started),evidence:error.localizedDescription)) }
            try? save()
        } catch { steps.append(.init(app:"Atelier Mac natif",request:"Ouvrir le banc",passed:false,seconds:0,evidence:error.localizedDescription));try? save() }
        return Report(date:Date(),steps:steps,measurements:client.measurements,budget:access.ledger)
    }
}
