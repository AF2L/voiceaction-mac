import Foundation
import Testing
@testable import VoiceAction

@MainActor
private final class MicrophoneFixture {
    var callbacks: [(@MainActor (VoiceInputEvent) -> Void)] = []
    var callback: (@MainActor (VoiceInputEvent) -> Void)?
    var permissionError: String?
    var authorize: (() async -> String?)?
    var starts = 0
    var cancels = 0
    var startError = false
    var hints: [String] = []

    var io: VoiceInputIO {
        .init(authorize: { await self.authorize?() ?? self.permissionError }, begin: { hints, callback in
            if self.startError { throw NSError(domain: "audio", code: 1) }
            self.hints = hints
            self.starts += 1
            self.callback = callback
            self.callbacks.append(callback)
        }, endAudio: {
            self.callback?(.transcript("", final: true))
        }, cancel: { self.cancels += 1; self.callback = nil })
    }
    func emit(_ text: String, final: Bool = true) { callback?(.transcript(text, final: final)) }
}

@Suite("Parcours vocal réel avec erreurs audio simulées", .serialized)
@MainActor
struct VoiceLifecycleTests {
    private func until(_ check: () -> Bool) async throws {
        for _ in 0..<300 {
            if check() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        Issue.record("Le parcours n'a pas atteint l'état attendu en trois secondes")
        throw CancellationError()
    }

    @Test("La fermeture Apple vide conserve les mots dans le service utilisé par le micro")
    func emptyFinalThroughService() async {
        let microphone = MicrophoneFixture()
        let voice = VoiceInputService(io: microphone.io)
        await voice.start()
        microphone.emit("Ouvre mon projet", final: false)
        let result = await voice.stop()
        #expect(result == "Ouvre mon projet")
        #expect(voice.phase == .idle)
        #expect(microphone.cancels == 1)
    }

    @Test("Les callbacks tardifs d'une écoute annulée ne peuvent ni écrire ni terminer la suivante")
    func oldSessionCannotChangeNewSession() async {
        let microphone = MicrophoneFixture()
        let voice = VoiceInputService(io: microphone.io)
        await voice.start()
        let old = microphone.callbacks[0]
        await voice.cancel()
        await voice.start()
        old(.transcript("Je valide", final: true))
        old(.failure(domain: "old", code: 1101, message: "Ancienne erreur"))
        #expect(voice.phase == .listening)
        #expect(voice.partialText.isEmpty)
        #expect(voice.lastError == nil)
        microphone.emit("Nouvelle consigne", final: false)
        #expect(await voice.stop() == "Nouvelle consigne")
    }

    @Test("Annuler pendant l'autorisation n'ouvre pas le micro après la réponse")
    func cancellationDuringAuthorization() async throws {
        let microphone = MicrophoneFixture()
        var gate: CheckedContinuation<String?, Never>?
        microphone.authorize = { await withCheckedContinuation { gate = $0 } }
        let voice = VoiceInputService(io: microphone.io)
        let opening = Task { await voice.start() }
        try await until { gate != nil }
        await voice.cancel()
        gate?.resume(returning: nil)
        await opening.value
        #expect(voice.phase == .idle)
        #expect(microphone.starts == 0)
    }

    @Test("Une autorisation refusée reste visible et n'active aucun audio")
    func deniedPermission() async {
        let microphone = MicrophoneFixture()
        microphone.permissionError = "Micro refusé"
        let voice = VoiceInputService(io: microphone.io)
        await voice.start()
        #expect(voice.phase == .idle)
        #expect(voice.lastError == "Micro refusé")
        #expect(microphone.starts == 0)
    }

    @Test("Une panne à l'ouverture libère le service et permet un nouvel essai")
    func failedStartRecovers() async {
        let microphone = MicrophoneFixture()
        microphone.startError = true
        let voice = VoiceInputService(io: microphone.io)
        await voice.start()
        #expect(voice.phase == .idle)
        #expect(voice.lastError != nil)
        microphone.startError = false
        await voice.start()
        #expect(voice.phase == .listening)
        #expect(voice.lastError == nil)
        await voice.cancel()
    }

    @Test("Deux démarrages ne créent qu'une seule session audio")
    func doubleStartIsIgnored() async {
        let microphone = MicrophoneFixture()
        let voice = VoiceInputService(io: microphone.io)
        await voice.start()
        await voice.start()
        #expect(microphone.starts == 1)
        await voice.cancel()
    }

    @Test("Une fin répétée livre une seule consigne")
    func repeatedFinalIsSingleTurn() async throws {
        let microphone = MicrophoneFixture()
        let voice = VoiceInputService(io: microphone.io)
        var results: [String] = []
        voice.onSilenceEnd = {
            if let text = await voice.stop() { results.append(text) }
        }
        await voice.start()
        microphone.emit("Ouvre mon projet")
        microphone.emit("Ouvre mon projet")
        try await until { voice.phase == .idle }
        #expect(results == ["Ouvre mon projet"])
    }

    @Test("Une écoute vide et une panne du recognizer réarment le vrai orchestrateur")
    func emptyAndRecognizerFailureRearm() async throws {
        let microphone = MicrophoneFixture()
        let voice = VoiceInputService(io: microphone.io)
        let engine = ActionEngineStore(voice: voice, feedback: VoiceFeedbackService(output: { _ in }))
        engine.installPushToTalk()
        await engine.openMicButtonPressed()
        microphone.emit("")
        try await until { microphone.starts == 2 }
        #expect(engine.handsFreeEnabled)
        microphone.callback?(.failure(domain: "kAFAssistantErrorDomain", code: 1101, message: "Erreur de reconnaissance"))
        try await until { microphone.starts == 3 }
        #expect(voice.phase == .listening)
        await engine.stopVoiceListening()
    }

    @Test("Trois pannes consécutives ne créent pas une boucle de redémarrage infinie")
    func repeatedFailureStopsWithReason() async throws {
        let microphone = MicrophoneFixture()
        let voice = VoiceInputService(io: microphone.io)
        let engine = ActionEngineStore(voice: voice, feedback: VoiceFeedbackService(output: { _ in }))
        engine.installPushToTalk()
        await engine.openMicButtonPressed()
        for index in 1...3 {
            microphone.callback?(.failure(domain: "recognizer", code: 1101, message: "Panne"))
            if index < 3 { try await until { microphone.starts == index + 1 } }
        }
        try await until { !engine.handsFreeEnabled }
        #expect(voice.phase == .idle)
        #expect(microphone.starts == 3)
        if case .failed(let message) = engine.phase { #expect(message.contains("échoue plusieurs fois")) }
        else { Issue.record("La panne n'est pas affichée") }
    }

    @Test("Couper le micro pendant une réponse interdit une réouverture tardive")
    func muteDuringFeedbackDoesNotReopen() async throws {
        let microphone = MicrophoneFixture()
        let voice = VoiceInputService(io: microphone.io)
        var gate: CheckedContinuation<Void, Never>?
        let engine = ActionEngineStore(voice: voice, feedback: VoiceFeedbackService(output: { _ in
            await withCheckedContinuation { gate = $0 }
        }))
        engine.installPushToTalk()
        await engine.openMicButtonPressed()
        microphone.emit("Je valide")
        try await until { gate != nil }
        await engine.stopVoiceListening()
        gate?.resume()
        await Task.yield()
        #expect(!engine.handsFreeEnabled)
        #expect(voice.phase == .idle)
        #expect(microphone.starts == 1)
    }

    @Test("La coupure du micro est possible à la voix sans déclencher d'action")
    func spokenMute() async throws {
        let microphone = MicrophoneFixture()
        let voice = VoiceInputService(io: microphone.io)
        let engine = ActionEngineStore(voice: voice, feedback: VoiceFeedbackService(output: { _ in }))
        engine.installPushToTalk()
        await engine.openMicButtonPressed()
        microphone.emit("Peux-tu couper le microphone")
        try await until { !engine.handsFreeEnabled }
        #expect(voice.phase == .idle)
        #expect(microphone.starts == 1)
    }

    @Test("Une erreur après des mots partiels ne transforme pas une phrase interrompue en action")
    func interruptedTranscriptDoesNotAct() async throws {
        let microphone = MicrophoneFixture()
        let voice = VoiceInputService(io: microphone.io)
        let engine = ActionEngineStore(voice: voice, feedback: VoiceFeedbackService(output: { _ in }))
        engine.installPushToTalk()
        await engine.openMicButtonPressed()
        microphone.emit("Ouvre le projet", final: false)
        microphone.callback?(.failure(domain: "audio", code: -100, message: "Le microphone a changé"))
        try await until { microphone.starts == 2 }
        #expect(engine.instruction.isEmpty)
        #expect(!engine.desktopReviewPending)
        #expect(voice.phase == .listening)
        await engine.stopVoiceListening()
    }

    @Test("Les noms exacts qui se chevauchent restent distincts")
    func distinctExactFilenames() {
        #expect(FileVoiceTarget.matches("Ouvre Mon-projet.txt.", filenames: ["Projet.txt", "Mon-projet.txt"]) == ["Mon-projet.txt"])
        #expect(FileVoiceTarget.hasExplicitExtension("Ouvre absent point T X T"))
        #expect(VoiceControlCommand.parse("Oui, je valide, s'il te plaît.") == .validate)
        #expect(VoiceControlCommand.parse("écris oui je valide dans mon texte") == .instruction)
    }

    @Test("Une seconde phrase pendant l'action ne bloque pas l'arrêt puis la reprise")
    func interruptionAndResumeAcrossVoiceTurns() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try "Test".write(to: root.appendingPathComponent("Mon-test.txt"), atomically: true, encoding: .utf8)
        let defaults = try #require(UserDefaults(suiteName: "VoiceAction.test." + UUID().uuidString))
        let folder = DocumentFolderScope(defaults: defaults)
        try await folder.select(root)
        let microphone = MicrophoneFixture()
        let voice = VoiceInputService(io: microphone.io)
        var done = false
        var actions = 0
        let proof = ProcedureProof(summary: "Contenu observé", facts: ["source": "test"])
        let engine = ActionEngineStore(voice: voice, feedback: VoiceFeedbackService(output: { _ in }), documentFolder: folder,
            fileProcedureBuilder: { _ in
                try VerifiedProcedure(steps: [.init(id: "open", title: "Ouvrir", check: { done ? proof : nil }, perform: {
                    actions += 1
                    done = true
                    try await Task.sleep(for: .seconds(20))
                })])
            })
        engine.installPushToTalk()
        await engine.openMicButtonPressed()
        microphone.emit("Ouvre le fichier Mon-test.txt")
        try await until { actions == 1 && voice.phase == .listening }
        let starts = microphone.starts
        microphone.emit("Une autre phrase pendant la mission")
        try await until { microphone.starts > starts }
        #expect(actions == 1)
        microphone.emit("Peux-tu arrêter la mission", final: false)
        try await until { engine.canResumeDesktop && voice.phase == .listening && engine.phase == .idle }
        microphone.emit("Merci de reprendre")
        try await until { engine.desktopReviewPending && voice.phase == .listening }
        #expect(actions == 1)
        #expect(done)
        await engine.stopVoiceListening()
    }

    @Test("La précision d'un nom ambigu se fait au tour vocal suivant sans répéter la consigne")
    func fileClarificationUsesNextTurn() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        for name in ["Projet.txt", "Mon-projet.txt"] {
            try "Test".write(to: root.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
        let defaults = try #require(UserDefaults(suiteName: "VoiceAction.test." + UUID().uuidString))
        let folder = DocumentFolderScope(defaults: defaults)
        try await folder.select(root)
        let microphone = MicrophoneFixture()
        let voice = VoiceInputService(io: microphone.io)
        var opened: [String] = []
        let proof = ProcedureProof(summary: "Contenu observé", facts: ["source": "test"])
        let engine = ActionEngineStore(voice: voice, feedback: VoiceFeedbackService(output: { _ in }), documentFolder: folder,
            fileProcedureBuilder: { url in
                try VerifiedProcedure(steps: [.init(id: "open", title: "Ouvrir", check: { opened.contains(url.lastPathComponent) ? proof : nil },
                    perform: { opened.append(url.lastPathComponent) })])
            })
        engine.installPushToTalk()
        await engine.openMicButtonPressed()
        microphone.emit("Ouvre le projet")
        try await until { engine.pendingFileChoices != nil && voice.phase == .listening }
        #expect(opened.isEmpty)
        microphone.emit("Mon-projet.txt")
        try await until { engine.desktopReviewPending && voice.phase == .listening }
        #expect(opened == ["Mon-projet.txt"])
        microphone.emit("Oui, je valide, merci")
        try await until { !engine.desktopReviewPending && voice.phase == .listening }
        #expect(engine.pendingFileChoices == nil)
        await engine.stopVoiceListening()
    }
}

@Suite("Clarification au tour vocal suivant", .serialized)
@MainActor struct VoiceTargetDialogueTests {
    @Test("Le microphone simulé précise la cible sans valider une action inexistante")
    func spokenTargetChoice() async throws {
        let microphone = MicrophoneFixture()
        let voice = VoiceInputService(io: microphone.io)
        var clicked: [Int] = []
        func scene() -> DesktopScene {
            let page = DesktopControl(id: 1, role: "AXWebArea", label: "Démo", value: "", actions: [], editable: false, enabled: true, url: "https://example.com/", frame: CGRect(x: 0, y: 0, width: 900, height: 900))
            let buttons = [DesktopControl(id: 2, role: "AXButton", label: "Continuer", value: "", actions: ["AXPress"], editable: false, enabled: true, frame: CGRect(x: 50, y: 50, width: 100, height: 40), parentPath: [1]), DesktopControl(id: 3, role: "AXButton", label: "Continuer", value: "", actions: ["AXPress"], editable: false, enabled: true, frame: CGRect(x: 700, y: 700, width: 100, height: 40), parentPath: [1])]
            return .init(revision: UUID(), bundleID: SupportedApplication.chrome.bundleID, windowTitle: "Démo", controls: [page] + buttons + [.init(id: 10, role: "AXStaticText", label: "Compteur", value: String(clicked.count), actions: [], editable: false, enabled: true, parentPath: [1])], windowFrame: CGRect(x: 0, y: 0, width: 900, height: 900), windowIdentity: "window", documentIdentity: "document")
        }
        let pilot = ApplicationMission(sceneProvider: { _ in scene() }, controlActivator: { item, _ in clicked.append(item.id) })
        let e = ActionEngineStore(voice: voice, feedback: VoiceFeedbackService(output: { _ in }), applicationMission: pilot)
        func until(_ check: () -> Bool) async throws {
            for _ in 0..<400 { if check() { return }; try await Task.sleep(for: .milliseconds(10)) }
            throw NSError(domain: "DialogueVoiceTimeout", code: 1)
        }
        e.installPushToTalk(); await e.openMicButtonPressed()
        microphone.emit("Dans Chrome, clique sur le bouton Continuer")
        try await until { e.pendingApplicationQuestion != nil && voice.phase == .listening }
        #expect(clicked.isEmpty)
        let starts = microphone.starts
        microphone.emit("Je valide")
        try await until { microphone.starts > starts && voice.phase == .listening }
        #expect(clicked.isEmpty && e.pendingApplicationQuestion != nil)
        microphone.emit("Celui du bas")
        try await until { clicked == [3] && e.desktopReviewPending && voice.phase == .listening }
        microphone.emit("Non, l'autre bouton")
        try await until { clicked == [3, 2] && e.desktopReviewPending && voice.phase == .listening }
        microphone.emit("Coupe le micro")
        try await until { !e.handsFreeEnabled && voice.phase == .idle }
        #expect(clicked == [3, 2])
    }
}
