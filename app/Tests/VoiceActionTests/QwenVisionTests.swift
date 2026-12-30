import AppKit
import Testing
@testable import VoiceAction

@Suite("Qwen : transmission, coordonnées et contrôle réel désigné") @MainActor
struct QwenVisionTests {
    func scene() -> DesktopScene {
        .init(revision:UUID(),bundleID:"com.test.native",windowTitle:"Synthétique",controls:[
            .init(id:1,role:"AXButton",label:"Continuer",value:"",actions:["AXPress"],editable:false,enabled:true,frame:CGRect(x:-150,y:70,width:100,height:40)),
            .init(id:2,role:"AXButton",label:"Supprimer",value:"",actions:["AXPress"],editable:false,enabled:true,frame:CGRect(x:-40,y:70,width:100,height:40))
        ],windowFrame:CGRect(x:-200,y:30,width:400,height:200),windowIdentity:"native")
    }
    func capture() throws -> ScreenCapture {
        let rep=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:800,pixelsHigh:400,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
        return .init(png:try #require(rep.representation(using:.png,properties:[:])),pixelWidth:800,pixelHeight:400,originX:-200,originY:30,scale:2)
    }
    func response(_ point: [Double]? = [250,300],space:String="normalized_1000",found:Bool=true,ambiguous:Bool=false,finish:String="stop",cost:Double=0.0002,candidateID:Int?=nil) throws -> Data {
        let decision=QwenVisualTargetSelector.Decision(found:found,ambiguous:ambiguous,coordinate_space:space,point_2d:point,label:"Continuer",candidate_id:candidateID)
        return try JSONSerialization.data(withJSONObject:["choices":[["finish_reason":finish,"message":["content":String(decoding:try JSONEncoder().encode(decision),as:UTF8.self)]]],"usage":["prompt_tokens":1000,"completion_tokens":30,"cost":cost]])
    }
    func http(_ request: URLRequest) -> HTTPURLResponse { HTTPURLResponse(url:request.url!,statusCode:200,httpVersion:nil,headerFields:nil)! }
    @Test("Vérification avant/après : une mauvaise cible, l'incertitude et la révocation ne donnent aucune preuve")
    func effectVerification() async throws {
        for (satisfied, certain) in [(false, true), (true, false), (true, true)] {
            let access = QwenVisionAccess(); access.authorize(.applications(["com.test.native"]))
            let client = QwenVisualTargetSelector(access: access, key: { "synthetic" }, transport: { request in
                let body = try #require(try JSONSerialization.jsonObject(with: request.httpBody!) as? [String: Any])
                let messages = try #require(body["messages"] as? [[String: Any]])
                let content = try #require(messages.last?["content"] as? [[String: Any]])
                #expect(content.filter { $0["type"] as? String == "image_url" }.count == 2)
                let decision = QwenVisualTargetSelector.EffectDecision(satisfied: satisfied, certain: certain, reason: "synthetic")
                let data = try JSONSerialization.data(withJSONObject: ["choices": [["finish_reason": "stop", "message": ["content": String(decoding: try JSONEncoder().encode(decision), as: UTF8.self)]]], "usage": ["prompt_tokens": 2000, "completion_tokens": 35, "cost": 0.0004]])
                return (data, http(request))
            })
            let verified = try await client.verifyEffect("Continuer", control: scene().controls[0], before: scene(), after: scene(), beforeCapture: capture(), afterCapture: capture())
            #expect(verified == (satisfied && certain))
            #expect(access.ledger.calls == 1 && access.ledger.chargedUSD == 0.0004)
            #expect(client.measurements.last?.outcome == (verified ? "effect_verified" : "effect_rejected"))
        }
        let revoked = QwenVisionAccess(); revoked.authorize(.applications(["com.test.native"]))
        let client = QwenVisualTargetSelector(access: revoked, key: { "synthetic" }, transport: { request in
            revoked.revoke(); return (try response(), http(request))
        })
        await #expect(throws: (any Error).self) { try await client.verifyEffect("Continuer", control: scene().controls[0], before: scene(), after: scene(), beforeCapture: capture(), afterCapture: capture()) }
        #expect(client.measurements.isEmpty)
    }
    @Test("La grille normalisée respecte l'origine écran négative et les rapports rectangulaires")
    func coordinates() throws {
        let d=QwenVisualTargetSelector.Decision(found:true,ambiguous:false,coordinate_space:"normalized_1000",point_2d:[250,300],label:"")
        #expect(try QwenVisualTargetSelector.point(d,in:scene().windowFrame!) == CGPoint(x:-100,y:90))
        let crop=try OpenRouterVisualTargetSelector.croppedImage(capture(),rect:CGRect(x:-150.2,y:70.2,width:100.1,height:40.1))
        #expect(crop.screenRect == CGRect(x:-150.5,y:70,width:100.5,height:40.5))
        #expect(throws:(any Error).self) { try OpenRouterVisualTargetSelector.croppedImage(capture(),rect:CGRect(x:-201,y:70,width:20,height:20)) }
    }
    @Test("Une identité visible calcule le centre ; un numéro absent ou protégé ne revient jamais au point voisin")
    func visibleIdentity() async throws {
        for id in [1, 2, 99] {
            let access=QwenVisionAccess();access.authorize(.applications(["com.test.native"]))
            var measured: QwenVisualTargetSelector.Measurement?
            let client=QwenVisualTargetSelector(access:access,key:{"synthetic"},transport:{ request in
                let body=try #require(try JSONSerialization.jsonObject(with: request.httpBody!) as? [String:Any])
                let content=try #require((body["messages"] as? [[String:Any]])?.last?["content"] as? [[String:Any]])
                let text=try #require(content.first?["text"] as? String)
                let candidates=try #require(try JSONSerialization.jsonObject(with: Data(text.components(separatedBy:"units): ").last!.utf8)) as? [[String:Any]])
                #expect(candidates.first?["id"] as? Int == 1)
                return (try response([990,990],candidateID:id),http(request))
            })
            client.onMeasurement={ measured=$0 }
            if id == 1 {
                let result=try #require(try await client.select("Continuer",scene:scene(),capture:capture()))
                #expect(result.control.id == 1 && result.measurement.selectionMethod == "visible_control_identity")
                #expect(measured?.candidateID == 1)
            } else {
                await #expect(throws:(any Error).self) { try await client.select("Continuer",scene:scene(),capture:capture()) }
                #expect(client.measurements.last?.outcome == "unknown_candidate")
            }
            #expect(client.measurements.count == 1 && access.ledger.calls == 1)
        }
    }
    @Test("Aucune transmission quand l'autorisation manque, même avec une clé présente")
    func noPermission() async throws {
        var calls=0
        let client=QwenVisualTargetSelector(access:QwenVisionAccess(),key:{"synthetic"},transport:{req in calls += 1;return (try response(),http(req))})
        await #expect(throws:(any Error).self) { try await client.select("Continuer",scene:scene(),capture:capture()) }
        #expect(calls == 0)
    }
    @Test("Une image réelle du banc local doit avoir la même origine autorisée")
    func scope() {
        let access=QwenVisionAccess();access.authorize(.fixture(URL(string:"http://127.0.0.1:12345/")!,nativeBundle:nil))
        func browser(_ url:String) -> DesktopScene {
            .init(revision:UUID(),bundleID:SupportedApplication.chrome.bundleID,windowTitle:"Page",controls:[.init(id:1,role:"AXWebArea",label:"Page",value:"",actions:[],editable:false,enabled:true,url:url)],windowFrame:scene().windowFrame,windowIdentity:"window",documentIdentity:"page")
        }
        #expect(access.permits(browser("http://127.0.0.1:12345/reply-targets?case=test")))
        for url in ["http://127.0.0.1:12346/reply-targets","https://127.0.0.1:12345/reply-targets","https://mail.google.com/","http://127.0.0.1:12345/personal"] { #expect(!access.permits(browser(url))) }
    }
    @Test("Le client renvoie la bonne cible avec coût et refuse une cible voisine protégée")
    func requestAndPoint() async throws {
        let access=QwenVisionAccess();access.authorize(.applications(["com.test.native"]))
        var calls=0
        let client=QwenVisualTargetSelector(access:access,key:{"synthetic"},transport:{req in
            calls += 1
            let body=try #require(try JSONSerialization.jsonObject(with:req.httpBody!) as? [String:Any])
            #expect(body["model"] as? String == QwenVisualTargetSelector.model)
            #expect((body["response_format"] as? [String:Any])?["type"] as? String == "json_schema")
            return (try response(),http(req))
        })
        let chosen=try await client.select("Continuer",scene:scene(),capture:capture())
        #expect(chosen?.control.id == 1 && calls == 1 && access.ledger.calls == 1)
        #expect(access.ledger.chargedUSD == 0.0002 && access.ledger.pending.isEmpty)
        let original=scene()
        let fractional=DesktopScene(revision:UUID(),bundleID:original.bundleID,windowTitle:original.windowTitle,
                                    controls:original.controls,windowFrame:CGRect(x:-199.8,y:30.2,width:399.3,height:199.3),windowIdentity:original.windowIdentity)
        let aligned=QwenVisualTargetSelector(access:access,key:{"synthetic"},transport:{ req in
            let body=try #require(try JSONSerialization.jsonObject(with:req.httpBody!) as? [String:Any])
            let messages=try #require(body["messages"] as? [[String:Any]])
            let content=try #require(messages.last?["content"] as? [[String:Any]])
            let prompt=try #require(content.first?["text"] as? String)
            let json=try #require(prompt.components(separatedBy:"units): ").last)
            let candidates=try #require(try JSONSerialization.jsonObject(with:Data(json.utf8)) as? [[String:Any]])
            #expect(candidates.first?["box"] as? [Int] == [125,200,250,200])
            return (try response(),http(req))
        })
        #expect(try await aligned.select("Continuer",scene:fractional,capture:capture())?.control.id == 1)
        let wrong=QwenVisualTargetSelector(access:access,key:{"synthetic"},transport:{req in (try response([525,300]),http(req))})
        await #expect(throws:(any Error).self) { try await wrong.select("Continuer",scene:scene(),capture:capture()) }
        #expect(wrong.measurements.count == 1)
        #expect(wrong.measurements.last?.outcome == "point_not_unique")
        #expect(wrong.measurements.last?.normalizedPoint == [525,300])
        #expect(wrong.measurements.last?.candidateCount == 1 && wrong.measurements.last?.leafHitCount == 0)
    }
    @Test("Refus des pixels, points hors image, cibles ambiguës et réponses tronquées")
    func invalidResponse() async throws {
        for (point,space,found,ambiguous,finish) in [([250.0,300.0],"pixels",true,false,"stop"),([-1.0,300.0],"normalized_1000",true,false,"stop"),([1000.0,300.0],"normalized_1000",true,false,"stop"),([250.0,300.0],"normalized_1000",true,false,"length")] {
            let a=QwenVisionAccess();a.authorize(.applications(["com.test.native"]))
            let c=QwenVisualTargetSelector(access:a,key:{"synthetic"},transport:{req in (try response(point,space:space,found:found,ambiguous:ambiguous,finish:finish),http(req))})
            await #expect(throws:(any Error).self) { try await c.select("Continuer",scene:scene(),capture:capture()) }
        }
        let a=QwenVisionAccess();a.authorize(.applications(["com.test.native"]))
        let c=QwenVisualTargetSelector(access:a,key:{"synthetic"},transport:{req in (try response(nil,found:false,ambiguous:true),http(req))})
        #expect(try await c.select("Continuer",scene:scene(),capture:capture()) == nil)
    }
    @Test("Révocation pendant le réseau : aucune cible utilisable après la réponse")
    func revokedDuringRequest() async throws {
        let a=QwenVisionAccess();a.authorize(.applications(["com.test.native"]))
        let c=QwenVisualTargetSelector(access:a,key:{"synthetic"},transport:{req in a.revoke();return (try response(),http(req))})
        await #expect(throws:(any Error).self) { try await c.select("Continuer",scene:scene(),capture:capture()) }
        #expect(a.ledger.calls == 1 && a.ledger.chargedUSD == 0.0002 && c.measurements.isEmpty)
    }
    @Test("Erreurs et budgets survivent à une relance ; aucune réinitialisation gratuite")
    func budget() throws {
        let file=FileManager.default.temporaryDirectory.appendingPathComponent("qwen-budget-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at:file) }
        let a=QwenVisionAccess(maxCalls:2,maxUSD:0.02,ledgerFile:file);a.authorize(.applications(["com.test.native"]))
        _=try a.reserve(for:scene());_=try a.reserve(for:scene())
        #expect(throws:(any Error).self) { try a.reserve(for:scene()) }
        let restored=QwenVisionAccess(maxCalls:2,maxUSD:0.02,ledgerFile:file);restored.authorize(.applications(["com.test.native"]))
        #expect(restored.ledger.calls == 2 && restored.accountedUSD == 0.02)
        #expect(throws:(any Error).self) { try restored.reserve(for:scene()) }
        try Data("invalid".utf8).write(to:file)
        let corrupt=QwenVisionAccess(maxCalls:2,maxUSD:0.02,ledgerFile:file);corrupt.authorize(.applications(["com.test.native"]))
        #expect(throws:(any Error).self) { try corrupt.reserve(for:scene()) }
    }
    @Test("À droite d'un contrôle ne signifie pas le tiers droit de l'écran")
    func relativePosition() throws {
        #expect(ApplicationControlDescription.parse("le bouton à droite de Atom")?.horizontal == nil)
        #expect(ApplicationControlDescription.parse("le bouton à gauche du texte Atom")?.horizontal == nil)
        #expect(ApplicationControlDescription.parse("le bouton en bas à droite de la fenêtre")?.horizontal == 2)
        #expect(ApplicationControlDescription.parse("le bouton en bas à droite de la fenêtre")?.vertical == 2)
        let original=scene()
        let s=DesktopScene(revision:UUID(),bundleID:original.bundleID,windowTitle:original.windowTitle,
                           controls:[.init(id:3,role:"AXButton",label:"Ajouter",value:"",actions:["AXPress"],editable:false,enabled:true,frame:CGRect(x:-20,y:70,width:40,height:40))],
                           windowFrame:original.windowFrame,windowIdentity:original.windowIdentity)
        let candidates=QwenVisualTargetSelector.eligible(s,instruction:"le plus à droite de Atom")
        #expect(candidates.map(\.id) == [3])
        #expect(try LocalVisualTargetSelector.target(at:CGPoint(x:0,y:90),in:candidates).id == 3)
    }
}
