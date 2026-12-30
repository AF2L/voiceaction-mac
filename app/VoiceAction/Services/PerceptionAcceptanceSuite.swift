import Foundation

struct PerceptionAcceptanceStep: Codable {
    let application: String
    let instruction: String
    let passed: Bool
    let seconds: Double
    let cloudTokens: Int
    let evidence: String
}
struct PerceptionAcceptanceReport: Codable {
    let date: Date
    let component: String
    let revision: String
    let steps: [PerceptionAcceptanceStep]
}

@MainActor enum PerceptionAcceptanceSuite {
    static func run(progress: @escaping (String) -> Void) async -> PerceptionAcceptanceReport {
        let fixture = LocalBrowserFixture(), observer = ApplicationMission()
        var steps: [PerceptionAcceptanceStep] = []
        defer { fixture.stop(); observer.cancel() }
        do {
            let root = try await fixture.start()
            for app in [SupportedApplication.chrome, .firefox, .safari] {
                try Task.checkCancellation()
                let file = FileManager.default.temporaryDirectory.appendingPathComponent("voiceaction-acceptance-names-\(UUID()).json")
                defer { try? FileManager.default.removeItem(at: file) }
                let address = root.appendingPathComponent("perception")
                var perceptionEvidence = ""
                func makeEngine() -> ActionEngineStore {
                    let mission = ApplicationMission(targetMemory: ApplicationTargetMemory(file: file))
                    mission.onPerception = { scene, pixels in
                        guard ApplicationContextAnchor.primaryPage(scene)?.url == address.absoluteString else { return }
                        perceptionEvidence = "\nOCR page synthétique : " + pixels.observations.map { "\($0.text) confiance=\($0.confidence) cadre=\($0.boundingBox)" }.joined(separator: "\n")
                            + "\nFenêtre : \(String(describing: scene.windowFrame)) ; boutons : "
                            + scene.controls.filter { $0.role == "AXButton" }.map { "\($0.label) : \(String(describing: $0.frame))" }.joined(separator: "\n")
                    }
                    return ActionEngineStore(feedback: VoiceFeedbackService(output: { _ in }), applicationMission: mission)
                }
                var engine = makeEngine()
                defer { engine.cancel() }
                // Chaque verdict inclut une relecture indépendante du compteur.
                let commands: [(String, String, String, Int)] = [
                    ("Dans \(app.name), va sur " + address.absoluteString, "completed", "aucune", 0),
                    ("__baseline__", "baseline", "aucune", 0),
                    ("clique sur Valider la lecture", "completed", "lecture", 1),
                    ("retiens ce bouton sous le nom Mon prochain geste", "completed", "lecture", 1),
                    ("clique sur Mon prochain geste", "completed", "lecture", 2),
                    ("__restart_engine__", "completed", "lecture", 2),
                    ("Dans \(app.name), clique sur Mon prochain geste", "completed", "lecture", 3),
                    ("oublie le nom Mon prochain geste", "completed", "lecture", 3),
                    ("clique sur Mon prochain geste", "failed", "lecture", 3),
                    ("clique sur Détoils", "awaitingTarget", "lecture", 3),
                    ("numéro un", "completed", "details", 4),
                    ("clique sur le quatrième bouton", "failed", "details", 4),
                    ("clique sur Afficher la suite", "completed", "suite", 5)
                ]
                for (instruction, expected, target, count) in commands {
                    try Task.checkCancellation()
                    let started = Date()
                    perceptionEvidence = ""
                    progress(app.name + " : " + instruction)
                    do {
                        var evidence = ""
                        if instruction == "__baseline__" {
                            let raw = try await observer.snapshot(app)
                            guard try ApplicationTargetResolver.clickCandidates("Valider la lecture", scene: raw).isEmpty else {
                                throw ApplicationActionError.noEvidence("Le bouton est déjà nommé dans AX : cette page ne prouve pas l'apport de l'OCR.")
                            }
                            evidence = "Sans perception visuelle : zéro contrôle nommé Valider la lecture. Aucun geste."
                        } else if instruction == "__restart_engine__" {
                            engine.cancel(); engine = makeEngine()
                            evidence = "Nouveau pilote, nouveau magasin de mémoire ; fichier local conservé. Aucun geste."
                        } else {
                            engine.instruction = instruction
                            await engine.resolveInstruction()
                            let actual: String
                            switch engine.phase {
                            case .completed: actual = "completed"
                            case .awaitingTarget: actual = "awaitingTarget"
                            case .failed: actual = "failed"
                            default: actual = "other"
                            }
                            guard actual == expected else {
                                throw ApplicationActionError.noEvidence("État attendu \(expected), obtenu \(actual). \(engine.applicationSequenceReport?.failure ?? String(describing: engine.phase))")
                            }
                            evidence = engine.applicationSequenceReport?.receipts.last?.proof.summary ?? String(describing: engine.phase)
                        }
                        let marker = "Lecture : \(target) ; clics : \(count)"
                        try await ApplicationAcceptanceSuite.verify(observer, app: app, failure: "Le compteur indique un autre geste que celui demandé.") {
                            $0.controls.contains { ($0.label + $0.value).contains(marker) }
                        }
                        steps.append(.init(application: app.name, instruction: instruction, passed: true,
                            seconds: Date().timeIntervalSince(started), cloudTokens: 0, evidence: evidence + "\nCompteur indépendant : " + marker))
                    } catch {
                        var diagnostic = ""
                        if let scene = try? await observer.snapshot(app), let page = ApplicationContextAnchor.primaryPage(scene), page.url == address.absoluteString {
                            diagnostic = "\nPage synthétique — " + scene.controls.filter { $0.parentPath?.contains(page.id) == true }
                                .map { "\($0.role) : \($0.label) ; \($0.value)" }.joined(separator: "\n")
                        }
                        steps.append(.init(application: app.name, instruction: instruction, passed: false,
                            seconds: Date().timeIntervalSince(started), cloudTokens: 0, evidence: error.localizedDescription + diagnostic + perceptionEvidence))
                        break
                    }
                }
            }
        } catch {
            steps.append(.init(application: "local", instruction: "Préparer la campagne", passed: false, seconds: 0, cloudTokens: 0, evidence: error.localizedDescription))
        }
        return .init(date: Date(), component: "Peekaboo OCRService + VoiceAction semantic target memory",
            revision: "efd65b5814f722c6b1715271dab2b6a3902ec9a4", steps: steps)
    }
    static func save(_ report: PerceptionAcceptanceReport) throws -> URL {
        let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("VoiceAction/acceptance")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("perception-memory.json"), encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]; encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(report).write(to: url, options: .atomic)
        return url
    }
}
