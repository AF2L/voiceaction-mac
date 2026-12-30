import AppKit
import Testing
@testable import VoiceAction

@Suite("Clic visible et sélection visuelle") @MainActor
struct VisibleClickTests {
    @Test("Chromium : relire une approximation, sans accepter une racine ni cliquer avant le résultat exact")
    func hitReadiness() async throws {
        var probes = 0, fresh = 0, pauses = 0
        try await DesktopHitReadiness.verify(retryApproximation: true, probe: {
            probes += 1
            if probes == 1 { throw DesktopHitApproximation(message: "AXWebArea") }
        }, revalidate: { fresh += 1 }, pause: { _ in pauses += 1 })
        #expect(probes == 2 && fresh == 2 && pauses == 1)
        probes = 0
        await #expect(throws: DesktopHitApproximation.self) {
            try await DesktopHitReadiness.verify(retryApproximation: true, probe: {
                probes += 1; throw DesktopHitApproximation(message: "toujours AXWebArea")
            }, revalidate: {}, pause: { _ in })
        }
        #expect(probes == 4)
        probes = 0
        await #expect(throws: DesktopRuntimeError.self) {
            try await DesktopHitReadiness.verify(retryApproximation: true, probe: {
                probes += 1; throw DesktopRuntimeError.changedTarget
            }, revalidate: {}, pause: { _ in Issue.record("Une vraie erreur ne doit pas être réessayée") })
        }
        #expect(probes == 1)
        probes = 0
        await #expect(throws: DesktopRuntimeError.self) {
            try await DesktopHitReadiness.verify(retryApproximation: true, probe: {
                probes += 1; throw DesktopHitApproximation(message: "AXWebArea")
            }, revalidate: { if probes == 1 { throw DesktopRuntimeError.changedTarget } }, pause: { _ in })
        }
        #expect(probes == 1)
        await #expect(throws: CancellationError.self) {
            try await DesktopHitReadiness.verify(retryApproximation: true, probe: {
                throw DesktopHitApproximation(message: "AXWebArea")
            }, revalidate: {}, pause: { _ in throw CancellationError() })
        }
    }
    func scene(_ extra: [DesktopControl] = []) -> DesktopScene {
        let frame = CGRect(x: 0, y: 0, width: 1000, height: 900)
        let page = DesktopControl(id: 1, role: "AXWebArea", label: "Fictif", value: "", actions: [], editable: false, enabled: true,
            url: "http://127.0.0.1:12345/reply-targets", frame: frame)
        let top = DesktopControl(id: 2, role: "AXButton", label: "Répondre", value: "", actions: ["AXPress"], editable: false, enabled: true,
            frame: CGRect(x: 850, y: 120, width: 34, height: 34), parentPath: [1])
        let bottom = DesktopControl(id: 3, role: "AXLink", label: "Répondre", value: "", actions: ["AXPress"], editable: false, enabled: true,
            frame: CGRect(x: 30, y: 800, width: 180, height: 50), parentPath: [1])
        return .init(revision: UUID(), bundleID: SupportedApplication.chrome.bundleID, windowTitle: "Fictif", controls: [page,top,bottom]+extra,
            windowFrame: frame, windowIdentity: "window", documentIdentity: "document")
    }
    @Test("Gros bouton Gmail exposé comme lien : le nom et la position déterminent le contrôle")
    func bottomLink() throws {
        let item = try ApplicationTargetResolver.clickTarget("le bouton répondre en bas de la page", scene: scene())
        #expect(item.id == 3 && item.role == "AXLink")
        #expect(try ApplicationTargetResolver.clickTarget("le bouton répondre en haut", scene: scene()).id == 2)
        #expect(try ApplicationTargetResolver.clickCandidates("le bouton Répondre", scene: scene()).count == 2)
    }
    @Test("Taille et position se combinent ; un rang sans nom garde le rôle bouton")
    func size() throws {
        #expect(try ApplicationTargetResolver.clickTarget("le petit bouton Répondre", scene: scene()).id == 2)
        #expect(try ApplicationTargetResolver.clickTarget("le gros bouton Répondre", scene: scene()).id == 3)
        #expect(try ApplicationTargetResolver.clickTarget("le premier bouton", scene: scene()).id == 2)
        #expect(try ApplicationTargetResolver.clickTarget("le gros bouton Répondre en bas", scene: scene()).id == 3)
    }
    @Test("L'explication de but ne devient pas le nom ; les vrais noms contenant pour sont prioritaires")
    func purpose() throws {
        let source = scene()
        #expect(try ApplicationTargetResolver.clickCandidates("répondre pour réécrire un mail", scene: source).map(\.id) == [2,3])
        #expect(try ApplicationTargetResolver.clickTarget("le bouton répondre en bas pour écrire un mail", scene: source).id == 3)
        let real = DesktopControl(id: 4, role: "AXButton", label: "Répondre pour réécrire un mail", value: "", actions: ["AXPress"], editable: false, enabled: true, frame: CGRect(x: 100, y: 400, width: 300, height: 50), parentPath: [1])
        #expect(try ApplicationTargetResolver.clickTarget("Répondre pour réécrire un mail", scene: scene([real])).id == 4)
        #expect(ApplicationClickPurpose.target("le bouton « Aide pour écrire »") == nil)
        #expect(ApplicationClickPurpose.target("Pour écrire") == nil)
    }
    @Test("Le but n'ajoute ni texte ni action à la demande de clic")
    func route() async throws {
        var clicked: [Int] = [], writes = 0
        let source = scene()
        var clicks = 0
        let mission = ApplicationMission(sceneProvider: { _ in
            .init(revision: UUID(), bundleID: source.bundleID, windowTitle: source.windowTitle,
                controls: source.controls + [.init(id: 5, role: "AXStaticText", label: "Compteur", value: String(clicks), actions: [], editable: false, enabled: true, parentPath: [1])],
                windowFrame: source.windowFrame, windowIdentity: source.windowIdentity, documentIdentity: source.documentIdentity)
        }, controlActivator: { item,_ in clicked.append(item.id); clicks += 1 }, textWriter: { _,_,_ in writes += 1 })
        let engine = ActionEngineStore(feedback: VoiceFeedbackService(output: { _ in }), applicationMission: mission)
        engine.instruction = "Dans Chrome, clique sur le bouton répondre en bas de la page pour réécrire un mail s'il te plaît"
        await engine.resolveInstruction()
        #expect(clicked == [3] && writes == 0)
        #expect(engine.applicationSequenceReport?.state == "completed")
        engine.cancel()
    }
    @Test("Page dense : une vraie lecture Vision retrouve le texte sans le plafond de 64 cadres")
    func crowdedPage() async throws {
        let extras = (0..<70).map { i in
            DesktopControl(id: i+10, role: "AXButton", label: "Option \(i)", value: "", actions:["AXPress"],editable:false,enabled:true,
                frame:CGRect(x:(i%10)*95,y:300+(i/10)*40,width:80,height:30),parentPath:[1])
        }
        let source = scene(extras)
        let image = NSImage(size:CGSize(width:1000,height:900),flipped:false) { _ in
            NSColor.white.setFill(); NSRect(x:0,y:0,width:1000,height:900).fill()
            ("Répondre" as NSString).draw(at:CGPoint(x:45,y:65),withAttributes:[.font:NSFont.systemFont(ofSize:24),.foregroundColor:NSColor.black]);return true
        }
        let cg = try #require(image.cgImage(forProposedRect:nil,context:nil,hints:nil))
        let png = try #require(NSBitmapImageRep(cgImage:cg).representation(using:.png,properties:[:]))
        let pixels = try await ApplicationPerception().read(.init(png:png,pixelWidth:1000,pixelHeight:900,originX:0,originY:0,scale:1),scene:source)
        let enriched = ApplicationPerception.enrich(source,result:pixels)
        #expect(enriched.controls.first(where:{$0.id==3})?.visibleText.contains(where:{$0.lowercased().contains("répondre")}) == true)
    }
    @Test("Une sélection IA ne peut inventer un id, choisir un champ, sortir de la page ou sélectionner Envoyer")
    func visualGuard() throws {
        let source = scene([
            .init(id: 4, role: "AXTextArea", label: "Répondre", value: "secret", actions: [], editable: true, enabled: true, frame: CGRect(x: 100,y:400,width:400,height:80),parentPath:[1]),
            .init(id: 5, role: "AXButton", label: "Envoyer", value: "", actions:["AXPress"],editable:false,enabled:true,frame:CGRect(x:100,y:550,width:80,height:40),parentPath:[1]),
            .init(id: 6, role: "AXButton", label: "Répondre", value: "", actions:["AXPress"],editable:false,enabled:true,frame:CGRect(x:100,y:1000,width:80,height:40),parentPath:[1])])
        for id in [4,5,6,99] {
            #expect(throws: (any Error).self) { try OpenRouterVisualTargetSelector.validate(.init(target_id:id,ambiguous:false,reason:""),scene:source) }
        }
        #expect(try OpenRouterVisualTargetSelector.validate(.init(target_id:3,ambiguous:false,reason:""),scene:source) == 3)
        #expect(try OpenRouterVisualTargetSelector.validate(.init(target_id:3,ambiguous:true,reason:""),scene:source) == nil)
        #expect(throws: (any Error).self) {
            try OpenRouterVisualTargetSelector.validate(.init(target_id:3,ambiguous:false,reason:""),scene:source,instruction:"le petit bouton Répondre en haut")
        }
        #expect(OpenRouterVisualTargetSelector.eligible(source,instruction:"le petit bouton Répondre en haut").map(\.id) == [2])
    }
    @Test("L'autorisation de pages fictives n'envoie jamais une capture Gmail")
    func syntheticOnly() async {
        var source = scene(); var controls = source.controls
        controls[0].url = "https://mail.google.com/mail/u/0/#inbox/test"
        source = .init(revision:source.revision,bundleID:source.bundleID,windowTitle:"privé",controls:controls,windowFrame:source.windowFrame)
        let client = OpenRouterVisualTargetSelector(ownedFixture:URL(string:"http://127.0.0.1:12345/reply-targets")!,budgetFile:FileManager.default.temporaryDirectory.appendingPathComponent("unused-cloud-budget-\(UUID()).json"))
        do {
            _ = try await client.select("Répondre",scene:source,capture:.init(png:Data(),pixelWidth:1,pixelHeight:1,originX:0,originY:0,scale:1))
            Issue.record("Une page privée a passé la garde synthétique")
        } catch { #expect(error.localizedDescription.contains("page fictive")) }
        #expect(!FileManager.default.fileExists(atPath:client.ownedFixture.path))
    }
    @Test("Capture Retina : le fichier envoyé reste borné en pixels, pas seulement en points")
    func retinaImageBound() throws {
        let space = try #require(CGColorSpace(name:CGColorSpace.sRGB))
        let context = try #require(CGContext(data:nil,width:3200,height:1800,bitsPerComponent:8,bytesPerRow:0,space:space,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red:1,green:1,blue:1,alpha:1));context.fill(CGRect(x:0,y:0,width:3200,height:1800))
        let cg = try #require(context.makeImage()), png = try #require(NSBitmapImageRep(cgImage:cg).representation(using:.png,properties:[:]))
        let capture = ScreenCapture(png:png,pixelWidth:3200,pixelHeight:1800,originX:-1600,originY:30,scale:2)
        let sent = try OpenRouterVisualTargetSelector.pageImage(capture,rect:CGRect(x:-1600,y:30,width:1600,height:900))
        let bitmap = try #require(NSBitmapImageRep(data:sent))
        #expect(bitmap.pixelsWide == 1280 && bitmap.pixelsHigh == 720)
    }
}
