import Foundation

@MainActor
enum VisualClickAcceptanceSuite {
    enum Mode { case local, localIntelligence, cloud, focusedCloud }
    struct Step: Codable {
        let application: String
        let instruction: String
        let passed: Bool
        let localCandidates: [Int]
        let seconds: Double
        let evidence: String
    }
    struct Report: Codable {
        let date: Date
        let model: String
        let steps: [Step]
        let measurements: [OpenRouterVisualTargetSelector.Measurement]
    }
    static func run(mode: Mode = .cloud, progress: @escaping (String) -> Void) async -> Report {
        let fixture = LocalBrowserFixture(), driver = ApplicationMission(), observer = ApplicationMission()
        var steps: [Step] = []
        var selector: OpenRouterVisualTargetSelector?
        var fixturePage: URL?
        var localMeasurements: [OpenRouterVisualTargetSelector.Measurement] = []
        let local = mode == .local || mode == .localIntelligence
        let original = try? await observer.inspectionSnapshot(.chrome)
        let returnURL = original.flatMap(ApplicationContextAnchor.primaryPage).flatMap { URL(string: $0.url) }
        defer { fixture.stop(); driver.cancel(); observer.cancel() }
        do {
            let root = try await fixture.start(), page = root.appendingPathComponent("reply-targets")
            fixturePage = page
            let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("VoiceAction/acceptance")
            if mode == .focusedCloud {
                let approval = directory.appendingPathComponent("visual-cloud-second-experiment-approved-2026-10-07.json")
                guard let data = try? Data(contentsOf: approval),
                      let record = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      record["scope"] as? String == "synthetic_reply_targets_only", record["additional_calls"] as? Int == 6 else {
                    throw ApplicationActionError.notExecuted("Les six appels fictifs supplémentaires attendent leur autorisation ; aucun nouvel appel.")
                }
            }
            let client = OpenRouterVisualTargetSelector(ownedFixture: page, budgetFile: directory.appendingPathComponent("visual-cloud-budget-2026-10-07.json"), requestLimit: mode == .focusedCloud ? 18 : 12)
            selector = client
            if !local { driver.visualSelector = { instruction, scene, capture in try await client.select(instruction, scene:scene, capture:capture) } }
            if mode == .localIntelligence {
                driver.onLocalVisualSelection = { instruction, selected in
                    localMeasurements.append(.init(instruction:instruction,targetID:selected.control.id,seconds:selected.seconds,promptTokens:nil,completionTokens:nil,costUSD:0,reason:"GTA1 local ; cible AX : " + selected.control.label))
                }
            }
            let model = mode == .local ? "local AX, sans IA cloud" : mode == .localIntelligence ? "GTA1-7B local, perception permanente" : client.model
            let initial: [(String, String)] = [
                ("Clique sur ce qui permet de répondre à ce message en bas de la page", "bas"),
                ("Clique sur le petit bouton Répondre en haut", "haut"),
                ("Clique sur la grosse flèche qui sert à répondre en bas", "bas"),
                ("Clique sur le bouton répondre en bas de la page", "bas")
            ]
            let instructions: [(String, String)] = mode == .local ? [
                ("Clique sur le bouton Répondre en bas de la page", "bas"),
                ("Clique sur le petit bouton Répondre en haut", "haut"),
                ("Clique sur le gros bouton Répondre", "bas"),
                ("Clique sur le bouton Répondre en haut pour réécrire un mail s'il te plaît", "haut")
            ] : mode == .localIntelligence ? [
                ("Clique sur ce qui permet de répondre à ce message en bas de la page", "bas"),
                ("Clique sur la petite flèche qui permet de répondre en haut", "haut")
            ] : mode == .focusedCloud ? Array(initial.prefix(2)) : initial
            for app in [SupportedApplication.chrome, .firefox, .safari] {
                for (index, test) in instructions.enumerated() {
                    try Task.checkCancellation()
                    progress(app.name + " : " + test.0)
                    let address = URL(string: page.absoluteString + "?case=\(app.rawValue)-\(index)")!
                    _ = try await driver.run(.init(app: app, operation: .navigate(address)), progress: progress)
                    let before = try await observer.inspectionSnapshot(app)
                    let command = try ApplicationCommandParser.parse(test.0, current: app).unwrap()
                    guard case .click(let label) = command.operation else { throw DesktopRuntimeError.unsupported }
                    let local = (try? ApplicationTargetResolver.clickCandidates(label, scene: before).map(\.id)) ?? []
                    let started = Date()
                    do {
                        _ = try await driver.run(command, progress: progress)
                        let counter = "Réponse : \(test.1) ; clics : 1"
                        try await ApplicationAcceptanceSuite.verify(observer, app: app, failure: "La cible ou le nombre de clics diffère.") { scene in
                            scene.controls.contains { ($0.label + $0.value).contains(counter) }
                                && (try? ApplicationMailResolver.replyEditor(scene)) != nil
                        }
                        steps.append(.init(application: app.name, instruction: test.0, passed: true, localCandidates: local,
                            seconds: Date().timeIntervalSince(started), evidence: counter + " ; éditeur fictif observé, aucun texte ni envoi."))
                    } catch {
                        steps.append(.init(application: app.name, instruction: test.0, passed: false, localCandidates: local,
                            seconds: Date().timeIntervalSince(started), evidence: error.localizedDescription))
                    }
                    _ = try? save(.init(date: Date(), model:model,steps:steps,measurements:mode == .localIntelligence ? localMeasurements : client.measurements))
                }
            }
        } catch {
            // Diagnose only this owned synthetic page. Never archive the
            // contents of another app or a previous personal browser page.
            var diagnostic = ""
            if let fixturePage, let observed = try? await observer.inspectionSnapshot(.chrome),
               observed.controls.contains(where: { URL(string: $0.url)?.host == "127.0.0.1" && URL(string: $0.url)?.port == fixturePage.port }) {
                diagnostic = " ; page attendue " + fixturePage.absoluteString + " ; zones exposées " + observed.controls.filter { $0.role == "AXWebArea" }.map { "id=\($0.id) url=\($0.url) parents=\($0.parentPath ?? [])" }.joined(separator:" | ")
            }
            steps.append(.init(application: "banc", instruction: "préparer la page fictive", passed: false,
                localCandidates: [], seconds: 0, evidence: error.localizedDescription + diagnostic))
        }
        driver.visualSelector = nil
        if let returnURL, ["https", "http"].contains(returnURL.scheme ?? "") {
            _ = try? await driver.run(.init(app: .chrome, operation: .navigate(returnURL)), progress: { _ in })
        }
        return .init(date: Date(), model:mode == .local ? "local AX, sans IA cloud" : mode == .localIntelligence ? "GTA1-7B local, perception permanente" : (selector?.model ?? "google/gemini-2.5-flash-lite"),steps:steps,measurements:mode == .localIntelligence ? localMeasurements : selector?.measurements ?? [])
    }
    static func save(_ report: Report) throws -> URL {
        let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("VoiceAction/acceptance")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(report.model == "local AX, sans IA cloud" ? "visible-click-local.json" : report.model.hasPrefix("GTA1") ? "local-visual-intelligence.json" : "visual-intelligence.json")
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]; encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(report).write(to: url, options: .atomic)
        return url
    }
}

private extension Optional {
    func unwrap() throws -> Wrapped {
        guard let value = self else { throw DesktopRuntimeError.unsupported }; return value
    }
}
