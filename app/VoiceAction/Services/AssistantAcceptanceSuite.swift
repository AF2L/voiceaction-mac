import Foundation

@MainActor
final class AssistantAcceptanceSuite {
    private var engine: ActionEngineStore?
    private var process: Process?
    func cancel() { if process?.isRunning == true { process?.terminate() }; engine?.cancel() }
    func run(progress: @escaping (String) -> Void) async throws -> AssistantJSON {
        let child = ActionEngineStore(feedback: VoiceFeedbackService(output: { _ in }))
        engine = child
        let coordinator = AssistantCoordinator(adapter: child.makeAssistantAdapter()); coordinator.activate()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("va-assistant-" + UUID().uuidString.prefix(8))
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        let endpoint = directory.appendingPathComponent("bridge.sock").path
        let server = AssistantSocketServer(path: endpoint) { request in await coordinator.handle(request) }
        let fixture = LocalBrowserFixture()
        defer { cancel(); coordinator.deactivate(); server.stop(); fixture.stop(); try? FileManager.default.removeItem(at: directory); engine = nil; process = nil }
        try server.start()
        let url = try await fixture.start().appendingPathComponent("form")
        guard let script = Bundle.main.url(forResource: "assistant-acceptance", withExtension: "py") else { throw AssistantBridgeError.invalid("Client d'acceptation MCP absent du paquet.") }
        let process = Process(), output = Pipe(), errors = Pipe()
        self.process = process
        process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        process.arguments = [script.path, "--socket", endpoint, "--url", url.absoluteString]
        process.standardOutput = output; process.standardError = errors
        // Lire hors du thread UI : les actions AX et la passerelle restent libres.
        progress("Client MCP réel : observer, agir, vérifier sur une page synthétique…")
        try process.run()
        let watchdog = Task {
            try? await Task.sleep(for: .seconds(90))
            if !Task.isCancelled, process.isRunning { process.terminate() }
        }
        defer { watchdog.cancel() }
        let data = await Task.detached { output.fileHandleForReading.readDataToEndOfFile() }.value
        let stderr = await Task.detached { errors.fileHandleForReading.readDataToEndOfFile() }.value
        await Task.detached { process.waitUntilExit() }.value
        try Task.checkCancellation()
        guard process.terminationStatus == 0 else {
            throw AssistantBridgeError.invalid(String(data: stderr, encoding: .utf8) ?? "Client MCP interrompu.")
        }
        let report = try JSONDecoder().decode(AssistantJSON.self, from: data)
        for result in report.object?["results"]?.array ?? [] {
            progress((result.object?["passed"]?.bool == true ? "Réussi : " : "Échec : ") + (result.object?["name"]?.string ?? "connexion"))
        }
        return report
    }
}
