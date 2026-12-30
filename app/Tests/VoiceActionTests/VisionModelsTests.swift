//
//  VisionModelsTests.swift
//  VoiceActionTests
//
//  Contrat JSON serveur ↔ modèles Swift (Swift Testing).
//

import Foundation
import Testing
@testable import VoiceAction

struct VisionModelsTests {

    @Test func resolveResponseDecodesCompletePayload() throws {
        let json = """
        {"source": "vision", "x": 579, "y": 81, "element_count": 25, "seconds": 5.46, "raw": "<|box_start|>(579,81)<|box_end|>"}
        """
        let response = try JSONDecoder().decode(ResolveResponse.self, from: Data(json.utf8))
        #expect(response.source == "vision")
        #expect(response.x == 579)
        #expect(response.y == 81)
        #expect(response.elementCount == 25)
        #expect(response.isGrounded)
    }

    @Test func resolveResponseToleratesMissingFields() throws {
        let json = #"{"source": "cache_L1", "seconds": 0.01}"#
        let response = try JSONDecoder().decode(ResolveResponse.self, from: Data(json.utf8))
        #expect(response.source == "cache_L1")
        #expect(response.x == -1)
        #expect(response.y == -1)
        #expect(!response.isGrounded)
    }

    @Test func resolveRequestEncodesSnakeCase() throws {
        let request = ResolveRequest(
            imagePng: "QUJD",
            instruction: "clique sur Répondre",
            appId: "com.apple.Mail",
            windowTitle: "Boîte de réception",
            conf: 0.25
        )
        let data = try JSONEncoder().encode(request)
        let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        #expect(object?["image_png"] as? String == "QUJD")
        #expect(object?["app_id"] as? String == "com.apple.Mail")
        #expect(object?["window_title"] as? String == "Boîte de réception")
        #expect(object?["instruction"] as? String == "clique sur Répondre")
    }

    @Test func verifyResponseDecodesVerdicts() throws {
        let json = """
        {"changed": true, "element_gone": false, "confirmed": true, "verdict": "changed_confirmed"}
        """
        let response = try JSONDecoder().decode(VerifyResponse.self, from: Data(json.utf8))
        #expect(response.changed)
        #expect(response.confirmed == true)
        #expect(response.humanVerdict.contains("confirmé"))
    }

    @Test func verifyResponseToleratesMissingConfirmed() throws {
        let json = #"{"changed": false, "verdict": "unchanged"}"#
        let response = try JSONDecoder().decode(VerifyResponse.self, from: Data(json.utf8))
        #expect(!response.changed)
        #expect(response.confirmed == nil)
        #expect(response.humanVerdict.contains("Rien n'a changé"))
    }

    @Test func screenCaptureGlobalPointConversion() {
        // Écran Retina 1440x900 points / 2880x1800 pixels, origine (0,0).
        let capture = ScreenCapture(
            png: Data(),
            pixelWidth: 2880,
            pixelHeight: 1800,
            originX: 0,
            originY: 0,
            scale: 2.0
        )
        let point = capture.globalPoint(imageX: 1158, imageY: 162)
        #expect(point.x == 579)
        #expect(point.y == 81)

        // Écran secondaire décalé : l'origine s'ajoute.
        let offset = ScreenCapture(
            png: Data(),
            pixelWidth: 2880,
            pixelHeight: 1800,
            originX: -1440,
            originY: 0,
            scale: 2.0
        )
        let pointLeft = offset.globalPoint(imageX: 200, imageY: 100)
        #expect(pointLeft.x == -1340)
        #expect(pointLeft.y == 50)
    }
}

@MainActor
private final class MissionFixture {
    var target = FrontmostAppInfo(bundleID: "test.editor", name: "Éditeur de test", windowTitle: "Brouillon", windowID: 42, windowBounds: CGRect(x: 0, y: 0, width: 100, height: 100))
    var clicks = 0
    var resolutions = 0
    var feedbacks: [String] = []
    var onResolve: (() async -> Void)?
    var onVerify: (() async -> Void)?
    var onClick: (() async -> Void)?
    var confirmed: Bool? = true
    var x = 10

    func io() -> VisionExecutionIO {
        VisionExecutionIO(
            snapshot: { self.target },
            capture: { _ in ScreenCapture(png: Data(), pixelWidth: 100, pixelHeight: 100, originX: 0, originY: 0, scale: 1) },
            resolve: { _ in
                self.resolutions += 1
                await self.onResolve?()
                return try JSONDecoder().decode(ResolveResponse.self, from: Data("{\"x\":\(self.x),\"y\":10,\"resolution_id\":1,\"element_boxes\":[[0,0,99,99]]}".utf8))
            },
            verify: { _ in
                await self.onVerify?()
                let confirmation = self.confirmed.map { $0 ? "true" : "false" } ?? "null"
                return try JSONDecoder().decode(VerifyResponse.self, from: Data("{\"changed\":true,\"confirmed\":\(confirmation),\"verdict\":\"changed_confirmed\"}".utf8))
            },
            click: { _, validate in
                await self.onClick?()
                try validate()
                self.clicks += 1
            },
            feedback: { _, outcome in self.feedbacks.append(outcome) },
            canCapture: { true }, canClick: { true }, hide: {}
        )
    }
}

@Suite("Preuves de fiabilité — orchestrateur réel, entrées/sorties simulées")
@MainActor
struct MissionReliabilityTests {
    private func waitUntil(_ predicate: () -> Bool) async throws {
        for _ in 0..<200 {
            if predicate() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw NSError(domain: "TestTimeout", code: 1)
    }

    @Test("Une négation polie n'appelle ni la perception ni le clic")
    func negativeInstructionDoesNotAct() async {
        let fixture = MissionFixture()
        let engine = ActionEngineStore(visionIO: fixture.io())
        for text in ["Ne clique pas sur Continuer", "Peux-tu ne pas cliquer sur Continuer", "Merci de ne pas ouvrir Chrome"] {
            engine.instruction = text
            await engine.resolveInstruction()
            #expect(fixture.clicks == 0 && fixture.resolutions == 0)
            guard case .failed = engine.phase else { Issue.record("Négation exécutée : \(text)"); continue }
        }
    }

    @Test("Sans activation explicite, l'ancien moteur visuel ne sert plus de secours")
    func legacyVisionFallbackIsOffByDefault() async {
        let fixture = MissionFixture()
        let engine = ActionEngineStore(visionIO: fixture.io(), visionFallback: false)
        engine.instruction = "clique sur Suivant"
        await engine.resolveInstruction()
        #expect(fixture.clicks == 0 && fixture.resolutions == 0)
        guard case .failed(let message) = engine.phase else { Issue.record("La consigne doit être refusée"); return }
        #expect(message.contains("Nomme l'application"))
        #expect(!ActionEngineStore(feedback: VoiceFeedbackService(output: { _ in })).allowsVisionFallback)
    }

    @Test("Un écran modifié sans preuve ne devient pas un succès")
    func unprovenChangeStopsChain() async {
        let fixture = MissionFixture()
        fixture.confirmed = nil
        let engine = ActionEngineStore(visionIO: fixture.io())
        engine.instruction = "clique sur Suivant puis clique sur Terminer"
        await engine.resolveInstruction(fromVoice: true)
        #expect(fixture.clicks == 1)
        #expect(fixture.resolutions == 1)
        #expect(fixture.feedbacks.isEmpty)
        guard case .failed(let message) = engine.phase else { Issue.record("La chaîne doit s'arrêter"); return }
        #expect(message.contains("reste à vérifier"))
    }

    @Test("Une mission dont les deux résultats sont prouvés termine ses deux étapes")
    func provenResultsContinue() async {
        let fixture = MissionFixture()
        let engine = ActionEngineStore(visionIO: fixture.io())
        engine.instruction = "clique sur Suivant puis clique sur Terminer"
        await engine.resolveInstruction(fromVoice: true)
        #expect(fixture.clicks == 2)
        #expect(fixture.feedbacks == ["success", "success"])
        #expect(engine.stepPlan.isEmpty)
        guard case .completed = engine.phase else { Issue.record("Mission non terminée"); return }
    }

    @Test("Une réponse de résolution arrivée après Annuler ne clique pas")
    func lateResolutionCannotClick() async throws {
        let fixture = MissionFixture()
        var continuation: CheckedContinuation<Void, Never>?
        fixture.onResolve = { await withCheckedContinuation { continuation = $0 } }
        let engine = ActionEngineStore(visionIO: fixture.io())
        engine.instruction = "clique sur Suivant"
        let task = Task { await engine.resolveInstruction(fromVoice: true) }
        try await waitUntil { continuation != nil }
        engine.cancel()
        continuation?.resume()
        await task.value
        #expect(fixture.clicks == 0)
        #expect(engine.phase == .idle)
    }

    @Test("Une ancienne réponse n'écrase pas le résultat d'une nouvelle mission")
    func staleResultCannotOverwriteNewMission() async throws {
        let fixture = MissionFixture()
        var continuation: CheckedContinuation<Void, Never>?
        fixture.onResolve = { await withCheckedContinuation { continuation = $0 } }
        let engine = ActionEngineStore(visionIO: fixture.io())
        engine.instruction = "clique sur Suivant"
        let old = Task { await engine.resolveInstruction(fromVoice: true) }
        try await waitUntil { continuation != nil }
        engine.cancel()
        fixture.onResolve = nil
        engine.instruction = "clique sur Terminer"
        await engine.resolveInstruction(fromVoice: true)
        let newPhase = engine.phase
        continuation?.resume()
        await old.value
        #expect(fixture.clicks == 1)
        #expect(engine.phase == newPhase)
    }

    @Test("Un arrêt au dernier instant avant l'appui empêche le clic")
    func cancelAtClickBoundary() async {
        let fixture = MissionFixture()
        let engine = ActionEngineStore(visionIO: fixture.io())
        fixture.onClick = { engine.cancel() }
        engine.instruction = "clique sur Suivant"
        await engine.resolveInstruction(fromVoice: true)
        #expect(fixture.clicks == 0)
        #expect(engine.phase == .idle)
    }

    @Test("Une fenêtre déplacée pendant la résolution empêche le clic")
    func movedWindowCannotReceiveOldPoint() async {
        let fixture = MissionFixture()
        fixture.onResolve = { fixture.target.windowBounds = CGRect(x: 200, y: 0, width: 100, height: 100) }
        let engine = ActionEngineStore(visionIO: fixture.io())
        engine.instruction = "clique sur Suivant"
        await engine.resolveInstruction(fromVoice: true)
        #expect(fixture.clicks == 0)
        guard case .failed = engine.phase else { Issue.record("Déplacement non détecté"); return }
    }

    @Test("Une cible hors image ne déclenche aucun clic")
    func outOfBoundsCannotClick() async {
        let fixture = MissionFixture()
        fixture.x = 100
        let engine = ActionEngineStore(visionIO: fixture.io())
        engine.instruction = "clique sur Suivant"
        await engine.resolveInstruction(fromVoice: true)
        #expect(fixture.clicks == 0)
    }

    @Test("La chaîne attend la confirmation manuelle avant l'étape suivante")
    func chainWaitsForConfirmation() async throws {
        let fixture = MissionFixture()
        let engine = ActionEngineStore(visionIO: fixture.io())
        engine.instruction = "clique sur Suivant puis clique sur Terminer"
        let task = Task { await engine.resolveInstruction() }
        try await waitUntil { engine.phase.isAwaitingConfirmationPhase }
        try await Task.sleep(for: .milliseconds(100))
        #expect(fixture.resolutions == 1)
        #expect(fixture.clicks == 0)
        await engine.confirmClick()
        try await waitUntil { fixture.resolutions == 2 }
        #expect(fixture.clicks == 1)
        await engine.confirmClick()
        await task.value
        #expect(fixture.clicks == 2)
    }

    @Test("Une vérification tardive après arrêt n'enregistre aucun succès")
    func lateVerificationIsIgnored() async throws {
        let fixture = MissionFixture()
        var continuation: CheckedContinuation<Void, Never>?
        fixture.onVerify = { await withCheckedContinuation { continuation = $0 } }
        let engine = ActionEngineStore(visionIO: fixture.io())
        engine.instruction = "clique sur Suivant"
        let task = Task { await engine.resolveInstruction(fromVoice: true) }
        try await waitUntil { continuation != nil }
        engine.cancel()
        continuation?.resume()
        await task.value
        #expect(fixture.clicks == 1)
        #expect(fixture.feedbacks.isEmpty)
        #expect(engine.phase == .idle)
    }

    @Test("Un point sans boîte détectée n'autorise pas le mode automatique")
    func noBoxesMeansNoVisualEvidence() throws {
        let response = try JSONDecoder().decode(ResolveResponse.self, from: Data(#"{"x":10,"y":10,"success_count":20}"#.utf8))
        #expect(!response.isVisuallyBacked)
    }
}
