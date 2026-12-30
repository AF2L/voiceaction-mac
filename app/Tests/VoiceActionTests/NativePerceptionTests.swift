import Foundation
import Testing
@testable import VoiceAction

@Suite("Applications natives et perception automatique") @MainActor
struct NativePerceptionTests {
    @Test("Le nom de produit résout l'app native installée, jamais Chrome")
    func nativeInstallation() {
        #expect(ApplicationInstallation.resolve(.chatGPT,installed:{$0 == "com.openai.codex"}) == "com.openai.codex")
        #expect(ApplicationInstallation.resolve(.chatGPT,installed:{$0 == "com.google.Chrome"}) == nil)
        #expect(ApplicationInstallation.resolve(.chatGPT,installed:{_ in true}) == "com.openai.chat")
        #expect(ApplicationInstallation.allowedBundles.contains("com.openai.codex"))
    }
    @Test("Les variantes vocales gardent le contexte et ne réécrivent pas une dictée")
    func nativeLanguage() {
        #expect(ApplicationCommandParser.parse("Ouvrir l'application Chat GPT",current:nil) == .init(app:.chatGPT,operation:.open))
        #expect(ApplicationCommandParser.parse("Ouvre l'application Cloud",current:nil) == .init(app:.claude,operation:.open))
        #expect(ApplicationCommandParser.parse("Clique sur nouveau",current:.chatGPT)?.operation == .click("nouveau"))
        #expect(ApplicationCommandParser.parse("Ouvre une nouvelle conversation",current:.chatGPT)?.operation == .click("une nouvelle conversation"))
        #expect(ApplicationCommandParser.parse("Écris Ouvre Cloud puis nouveau chat",current:.chatGPT)?.operation == .draft("Ouvre Cloud puis nouveau chat"))
    }
    func scene(bundle:String = "com.openai.chat",new:Bool = false) -> DesktopScene {
        let frame=CGRect(x:-1200,y:30,width:1000,height:900)
        let controls:[DesktopControl]=[
            .init(id:1,role:"AXButton",label:"Nouveau chat",value:"",actions:["AXPress"],editable:false,enabled:true,frame:CGRect(x:-1180,y:100,width:200,height:40)),
            .init(id:2,role:"AXButton",label:"Nouveau projet",value:"",actions:["AXPress"],editable:false,enabled:true,frame:CGRect(x:-1180,y:170,width:200,height:40)),
            .init(id:3,role:"AXButton",label:"Nouveau chat",value:"",actions:["AXPress"],editable:false,enabled:true,frame:CGRect(x:-1180,y:1800,width:200,height:40)),
            .init(id:4,role:"AXTextArea",label:"Message",value:new ? "" : "Brouillon à conserver",actions:[],editable:true,enabled:true,frame:CGRect(x:-800,y:400,width:400,height:70)),
            .init(id:5,role:"AXHeading",label:new ? "Qu’avez-vous en tête aujourd’hui ?" : "Conversation existante",value:"",actions:[],editable:false,enabled:true,frame:CGRect(x:-800,y:300,width:400,height:40))]
        return .init(revision:UUID(),bundleID:bundle,windowTitle:"ChatGPT",controls:controls,windowFrame:frame,windowIdentity:"native-window")
    }
    @Test("Nouveau cible la conversation visible, pas un projet ni un doublon hors écran")
    func semanticNew() {
        #expect(ApplicationConversationTarget.candidates("nouveau",app:.chatGPT,scene:scene())?.map(\.id) == [1])
        #expect(ApplicationConversationTarget.candidates("le bouton nouveau en haut",app:.chatGPT,scene:scene())?.map(\.id) == [1])
        #expect(ApplicationConversationTarget.candidates("nouveau",app:.chatGPT,scene:scene(bundle:"other")) == nil)
        #expect(ApplicationConversationTarget.intent("Nouveau projet") == nil)
        #expect(!ApplicationConversationTarget.emptyNewView(scene()))
        #expect(ApplicationConversationTarget.emptyNewView(scene(new:true)))
    }
    @Test("Le geste Nouveau exige l'éditeur vide et la vraie vue, pas un changement de compteur")
    func newEffect() async throws {
        var created=false,clicks=0
        let mission=ApplicationMission(sceneProvider:{_ in scene(new:created)},controlActivator:{c,_ in
            #expect(c.id == 1);clicks += 1;created=true
        })
        _ = try await mission.run(.init(app:.chatGPT,operation:.open),progress:{_ in})
        let result=try await mission.run(.init(app:.chatGPT,operation:.click("nouveau")),progress:{_ in})
        #expect(clicks == 1 && created && result.facts["app"] == "com.openai.chat")
        mission.cancel()
    }
    @Test("Le point du modèle doit tomber sur une cible visible unique, sans choix par proximité")
    func visualPointGuard() throws {
        let controls=LocalVisualTargetSelector.eligible(scene(),request:"le bouton pour démarrer une conversation")
        #expect(try LocalVisualTargetSelector.target(at:CGPoint(x:-1100,y:120),in:controls).id == 1)
        #expect(throws:(any Error).self) { try LocalVisualTargetSelector.target(at:CGPoint(x:-900,y:750),in:controls) }
        #expect(throws:(any Error).self) { try LocalVisualTargetSelector.target(at:CGPoint(x:-1100,y:120),in:controls+controls) }
        #expect(!controls.contains{$0.id == 3 || $0.id == 4})
    }
    @Test("Le moteur vocal reçoit les vrais noms de boutons, dans le budget local")
    func speechVocabulary() {
        let hints=ApplicationSpeechVocabulary.hints(filenames:[],visibleControls:["Nouveau chat","Nouvelle tâche"])
        #expect(hints.contains("Clique sur Nouveau chat") && hints.contains("Nouvelle tâche"))
        #expect(hints.contains("Ouvre Claude") && hints.count <= 100)
    }
}
