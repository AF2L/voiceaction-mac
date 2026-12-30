import Foundation

/// Real Apple streaming ASR and the actual voice orchestrator. Native controls
/// are simulated explicitly: this does not operate the protected hosting app.
@MainActor
enum NativeVoiceAcceptanceSuite {
    static func run(progress: @escaping (String) -> Void) async -> VoiceAcceptanceReport {
        var counter=0,newView=false
        let mission=ApplicationMission(sceneProvider:{ app in
            let window=CGRect(x:0,y:30,width:1000,height:900)
            let controls:[DesktopControl]=[
                .init(id:1,role:"AXButton",label:"Nouveau chat",value:"",actions:["AXPress"],editable:false,enabled:true,frame:CGRect(x:20,y:100,width:200,height:40)),
                .init(id:2,role:"AXTextArea",label:"Message",value:"",actions:[],editable:true,enabled:true,frame:CGRect(x:350,y:500,width:500,height:80)),
                .init(id:3,role:"AXHeading",label:newView ? "Qu’avez-vous en tête aujourd’hui ?" : "Conversation existante",value:"",actions:[],editable:false,enabled:true,frame:CGRect(x:350,y:300,width:500,height:40))]
            return .init(revision:UUID(),bundleID:app.bundleID,windowTitle:app.name,controls:controls,windowFrame:window,windowIdentity:"simulated-native-window")
        },controlActivator:{ control,_ in
            guard control.id == 1 else { throw DesktopRuntimeError.unsupported }
            counter += 1;newView=true
        })
        let engine=ActionEngineStore(feedback:VoiceFeedbackService(output:{_ in}),applicationMission:mission)
        engine.installPushToTalk()
        defer { engine.cancel();mission.cancel() }
        let tests:[(String,SupportedApplication,Bool)]=[
            ("native-open-chatgpt",.chatGPT,false),
            ("native-open-application-chatgpt",.chatGPT,false),
            ("native-click-new",.chatGPT,true),
            ("native-click-new-chat",.chatGPT,true),
            ("native-new-conversation",.chatGPT,true),
            ("native-click-new-top",.chatGPT,true),
            ("native-open-claude",.claude,false),
            ("native-click-new",.claude,true)]
        var results:[VoiceAcceptanceResult]=[]
        for (name,app,click) in tests {
            if Task.isCancelled { break }
            progress("Audio synthétique, contrôles simulés : " + name)
            guard let url=Bundle.main.url(forResource:"acceptance-"+name,withExtension:"aiff") else {
                results.append(.init(name:name,passed:false,recognized:"",evidence:"Audio absent"));break
            }
            let before=counter;newView=false
            let previousReceipt = engine.applicationSequenceReport?.receipts.last?.timestamp
            // This private replay engine has no user input. Clear its previous
            // instruction: the bounded UI log loses older entries after 40
            // lines, so its length cannot identify a fresh transcription.
            engine.instruction = ""
            await engine.replayVoiceClip(url)
            let deadline=Date().addingTimeInterval(22)
            while Date()<deadline, !Task.isCancelled {
                // The ASR becomes idle before the async mission is dispatched.
                // Await this clip's fresh receipt, not the previous completed one.
                if engine.voice.phase == .idle && !engine.phase.isBusy,
                   let report=engine.applicationSequenceReport,report.state == "completed",
                   report.receipts.last?.timestamp != previousReceipt,
                   mission.current == app,counter == before+(click ? 1:0) { break }
                do { try await Task.sleep(for:.milliseconds(100)) } catch { break }
            }
            let report=engine.applicationSequenceReport
            let recognized=engine.instruction
            let passed = !recognized.isEmpty && report?.state == "completed" && report?.receipts.last?.timestamp != previousReceipt && mission.current == app && counter == before+(click ? 1:0) && (!click || newView)
            results.append(.init(name:name,passed:passed,recognized:recognized.isEmpty ? "aucune" : recognized,evidence:"ASR Apple réel et orchestrateur réel ; effets natifs SIMULÉS ; clics ajoutés \(counter-before) ; état \(report?.state ?? "absent")."))
            progress((passed ? "Réussi : ":"Échec : ")+name)
            await engine.stopVoiceListening()
        }
        return .init(date:Date(),results:results)
    }
}
