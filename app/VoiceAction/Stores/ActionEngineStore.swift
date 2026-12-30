//
//  ActionEngineStore.swift
//  VoiceAction
//
//  Orchestration d'une action vocale :
//  capture → /resolve → confirmation humaine → clic → capture → /verify.
//  La confirmation humaine avant chaque clic est la politique v1.
//

import AppKit
import Observation

/// Frontière injectable : les tests traversent l'orchestrateur réel avec un
/// écran et un serveur contrôlés, sans produire d'événements sur le Mac.
@MainActor
struct VisionExecutionIO {
    var snapshot: () -> FrontmostAppInfo
    var capture: (FrontmostAppInfo) async throws -> ScreenCapture
    var resolve: (ResolveRequest) async throws -> ResolveResponse
    var verify: (VerifyRequest) async throws -> VerifyResponse
    var click: (CGPoint, @escaping @MainActor () throws -> Void) async throws -> Void
    var feedback: (Int, String) async -> Void
    var canCapture: () -> Bool
    var canClick: () -> Bool
    var hide: () -> Void
}

@MainActor
@Observable
final class ActionEngineStore {

    // MARK: - Phases

    enum Phase: Equatable {
        case idle
        case capturing
        case resolving
        case awaitingConfirmation(x: Int, y: Int)
        case awaitingLaunchConfirmation(AppMatch)
        case awaitingQuitConfirmation(AppMatch)
        case launching
        case clicking
        case verifying
        case completed(String)
        case awaitingTarget(String)
        case failed(String)

        var isBusy: Bool {
            switch self {
            case .capturing, .resolving, .launching, .clicking, .verifying: true
            default: false
            }
        }

        /// Une confirmation est-elle en attente (quel que soit son type) ?
        /// Utilisé par la boucle vocale et la hotkey pour l'anti-course.
        var isAwaitingConfirmationPhase: Bool {
            switch self {
            case .awaitingConfirmation, .awaitingLaunchConfirmation, .awaitingQuitConfirmation: true
            default: false
            }
        }
    }

    // MARK: - Dépendances

    private let bridge: VisionBridge
    private let visionIO: VisionExecutionIO?
    private var missionID = UUID()
    private var missionTask: Task<Void, Never>?
    private let documentRuntime = DocumentMissionRuntime()
    private var documentMissionActive = false
    private var documentReviewPending = false
    private var documentUsesCloud = false
    private var documentClarification: String?
    private(set) var pendingFileChoices: [String]?
    private let applicationProofValidator: ((ApplicationCommand) async throws -> Void)?
    var applicationSequenceReport: ApplicationSequenceReport? { applicationSequence?.report }
    private let fileProcedureBuilder: ((URL) async throws -> VerifiedProcedure)?
    private var assistantObserving = false
    private var assistantRequestID: String?
    private var assistantReviewAtEnd = true
    private var assistantReportSink: ((AssistantJSON) -> Void)?
    private var assistantCoordinator: AssistantCoordinator?
    private var assistantServer: AssistantSocketServer?
    private var assistantAcceptance: AssistantAcceptanceSuite?
    private(set) var assistantConnected = false
    private(set) var assistantConnectionMessage = "Assistant déconnecté"
    // Première activation prudente de la couche générique ; d'autres apps
    // pourront être ajoutées au périmètre après leurs essais d'intégration.
    private let applicationMission: ApplicationMission
    var memorySummary: String { applicationMission.memorySummary }
    /// La garde des gestes protégés donnée au pilote (D30). Fermée tant que l'app n'en pose pas une autre.
    /// D33 : un nom de la liste des contacts apparaît-il dans ce texte ? Donné par le démarrage de l'app (lecture
    /// seule) : le moteur et la porte ne connaissent pas la liste. Sans lui : non.
    var mentionsContact: (String) -> Bool = { _ in false }
    var protectedGate: ProtectedGestureGate {
        get { applicationMission.protectedGate }
        set { applicationMission.protectedGate = newValue }
    }
    private let voiceTestingSession = VoiceTestingSession()
    var pendingApplicationQuestion: String? { applicationMission.dialogue.question?.prompt }
    private var applicationSequence: ApplicationSequence?
    private var applicationDocuments: [String: ApplicationDocumentSource] = [:]
    private let desktopRuntime = DesktopRuntime(allowedBundleIDs: ["com.apple.calculator"])
    private let fileDesktopRuntime = DesktopRuntime(allowedBundleIDs: ["com.apple.finder", "com.apple.TextEdit"])
    private var desktopProcedure: VerifiedProcedure?
    private var desktopMissionActive = false
    private(set) var desktopReviewPending = false
    private(set) var desktopProgress = ""
    var canResumeDesktop: Bool {
        if applicationSequence?.canResume == true { return true }
        guard let desktopProcedure else { return false }
        switch desktopProcedure.state { case .paused, .failed: return true; default: return false }
    }
    var canValidateDesktopStep: Bool { applicationSequence?.canValidate == true || desktopProcedure?.state == .paused }
    private let captureService = ScreenCaptureService()
    private let clickService = ClickExecutorService()
    private let frontmostService = FrontmostAppService()
    private let launcher = AppLauncherService()
    private let navigator = URLNavigationService()
    private let audioDemo = AudioMissionDemo()
    let documentFolder: DocumentFolderScope
    private var usingAudioDemo = false
    let voice: VoiceInputService
    private var replayingVoice = false
    private var pendingReplayClip: URL?
    private(set) var handsFreeEnabled = false
    private var voiceModeID = UUID()
    private var consumingSpokenInstruction = false
    private var consecutiveVoiceFailures = 0
    private var lastVoiceResponseMissionID: UUID?
    let feedback: VoiceFeedbackService
    let permissions = PermissionCenter()

    // MARK: - État observé

    private(set) var phase: Phase = .idle
    private(set) var serverHealthy = false
    private(set) var modelLoaded = false
    private(set) var lastSource: String?
    private(set) var elementCount = 0
    private(set) var lastSeconds: Double?
    private(set) var frontmostName = "—"
    private(set) var logLines: [String] = []
    var instruction = ""

    /// Mode auto : les actions déjà validées ≥ 2 fois (succès confirmés en
    /// cache) s'exécutent sans re-confirmation. Désactivable dans le panneau.
    var autoConfirmEnabled = true

    /// Chaîne multi-étapes en cours ([] = action simple). Le HUD affiche
    /// « Étape i/n » tant que la chaîne est active.
    private(set) var stepPlan: [String] = []
    private(set) var currentStepIndex = 0

    /// Mode vocal : l'action en cours attend une confirmation PARLÉE
    /// (« confirme » / « annule ») — l'utilisateur ne touche à rien.

    // MARK: - État interne

    private var frontmostSnapshot: FrontmostAppInfo = .unknown
    private var beforeCapture: ScreenCapture?
    /// Compteur de la boucle scroll→re-résolution (élément pas à l'écran).
    private var scrollAttempts = 0
    /// Bundle ID de l'app activée par la dernière étape (« ouvre X ») —
    /// l'étape suivante attend son activation réelle avant de capturer.
    private var lastLaunchedBundleID: String?
    /// Moteur de recherche hérité du contexte de la chaîne (« va sur YouTube »
    /// à l'étape 2 → « cherche Amixem » à l'étape 3 cherche sur YouTube).
    /// Remis à zéro à CHAQUE nouvelle consigne — jamais de fuite entre consignes.
    private var currentSearchEngine: String?
    /// Ligne de cache renvoyée par la dernière résolution — le verdict réel
    /// du clic (succès/annulation) lui est reporté via /feedback.
    private var pendingResolutionId: Int?
    /// L'action vient de la voix (hotkey) → proposition + confirmation parlées.
    /// Une consigne tapée garde les boutons du panneau, sans TTS.
    private var voiceOriginated = false
    /// Garde-fou anti-double-interprétation : la confirmation vocale peut être
    /// validée par la hotkey OU par le timer — jamais les deux.

    init(baseURL: URL = VisionBridge.defaultURL, visionIO: VisionExecutionIO? = nil,
         voice: VoiceInputService? = nil, feedback: VoiceFeedbackService? = nil,
         documentFolder: DocumentFolderScope? = nil,
         fileProcedureBuilder: ((URL) async throws -> VerifiedProcedure)? = nil,
         applicationProofValidator: ((ApplicationCommand) async throws -> Void)? = nil,
         applicationMission: ApplicationMission? = nil,
         visionFallback: Bool? = nil) {
        self.bridge = VisionBridge(baseURL: baseURL)
        self.visionIO = visionIO
        // Par défaut, seulement quand un pont visuel est injecté explicitement (bancs de test).
        self.allowsVisionFallback = visionFallback ?? (visionIO != nil)
        self.voice = voice ?? VoiceInputService()
        self.feedback = feedback ?? VoiceFeedbackService()
        self.documentFolder = documentFolder ?? DocumentFolderScope()
        self.fileProcedureBuilder = fileProcedureBuilder
        self.applicationProofValidator = applicationProofValidator
        self.applicationMission = applicationMission ?? ApplicationMission()
        self.applicationMission.onContextInvalidated = { [weak self] message in
            guard let self, self.applicationSequence?.state == .awaitingTarget else { return }
            self.applicationSequence?.invalidateTargetChoice(message)
            self.phase = .failed(message)
        }
    }

    /// Ancien moteur (capture + modèle de pointage) comme VOIE DE SECOURS automatique.
    /// Désactivé en production depuis le 16/10 : au micro, il a pris la main sur des consignes
    /// non comprises et a toujours fait pire (capture de VoiceAction elle-même, 16 à 30 s,
    /// clics hasardeux). Les usages visuels explicites (vidéo n°3, bouton Envoyer) restent.
    let allowsVisionFallback: Bool

    /// Refus clair à la place de l'ancien moteur.
    private func refuseUnknown(_ step: String, why: String) {
        appendLog("🚫 \(why) (« \(step) ») — ancien moteur visuel désactivé, rien n'est exécuté")
        phase = .failed("Je n'ai pas compris cette consigne. Nomme l'application, par exemple « dans Chrome, clique sur Brouillons ».")
    }

    private func checkMission(_ id: UUID) throws {
        try Task.checkCancellation()
        guard id == missionID else { throw CancellationError() }
    }

    // MARK: - Open Mic (demande produit 19/09 : bouton task-bar, fin de parole auto)

    /// Clic sur le bouton Open Mic (icône task-bar) :
    /// - idle → démarre l'écoute (fin de consigne = silence 1,2 s ou 2ᵉ clic)
    /// - écoute → stop immédiat + exécution de la consigne
    func openMicButtonPressed() async {
        switch voice.phase {
        case .requestingPermission:
            await stopVoiceListening()
        case .finishing:
            return
        case .listening:
            appendLog("🎙️ Open Mic : consigne validée (bouton) — exécution…")
            await executeSpokenInstruction()
        case .idle:
            guard !phase.isBusy || documentMissionActive || desktopMissionActive else { return }
            handsFreeEnabled = true
            voiceModeID = UUID()
            consecutiveVoiceFailures = 0
            appendLog("🎙️ Mode vocal activé — parle, puis laisse une courte pause.")
            await startVoiceListening()
            // Un échec de démarrage (locale, assets, moteur) ne doit JAMAIS être
            // silencieux : 19/09, deux « j'écoute » sans aucune suite dans le log.
            if voice.phase != .listening {
                appendLog("🎙️ ❌ \(voice.lastError ?? "démarrage micro impossible — raison inconnue")")
            }
        }
    }

    func stopVoiceListening() async {
        handsFreeEnabled = false
        voiceModeID = UUID()
        await voice.cancel()
        appendLog("Micro coupé.")
    }

    /// Les audios synthétiques passent par le même service et les mêmes
    /// décisions que le micro. Le mode de rejeu ne peut jamais ouvrir le micro.
    func replayVoiceClip(_ url: URL) async {
        installPushToTalk()
        replayingVoice = true
        handsFreeEnabled = true
        voiceModeID = UUID()
        pendingReplayClip = url
        await voice.cancel()
        await startVoiceListening()
    }

    private func startVoiceListening() async {
        guard handsFreeEnabled, !Task.isCancelled, voice.phase == .idle else { return }
        if replayingVoice && pendingReplayClip == nil { return }
        let id = voiceModeID
        let catalog = usingAudioDemo ? FileMissionCatalog.demo : documentFolder.catalog
        let names = (try? await Task.detached { try catalog.names() }.value) ?? []
        guard handsFreeEnabled, id == voiceModeID, !Task.isCancelled else { return }
        voice.contextualStrings = ApplicationSpeechVocabulary.hints(filenames: names, visibleControls: applicationMission.visibleSpeechNames)
        guard voice.phase == .idle else { return }
        let clip = pendingReplayClip
        pendingReplayClip = nil
        await voice.start(replaying: clip)
        guard handsFreeEnabled, id == voiceModeID else { return }
        if voice.phase == .listening { appendLog("🎙️ Écoute active — reconnaissance française locale.") }
        else if let error = voice.lastError { appendLog("🎙️ Démarrage impossible : \(error)") }
    }

    private func reportVoiceAndListen(_ message: String) async {
        let id = voiceModeID
        await voice.cancel()
        guard handsFreeEnabled, id == voiceModeID, !Task.isCancelled else { return }
        lastVoiceResponseMissionID = missionID
        await feedback.speakAndWait(message)
        guard handsFreeEnabled, id == voiceModeID, !Task.isCancelled else { return }
        await startVoiceListening()
    }

    /// Câblé sur VoiceInputService.onSilenceEnd : la parole s'est arrêtée
    /// d'elle-même → transcription finale → exécution automatique.
    private func handleSilenceEnd() async {
        // Toute phrase doit être consommée, même pendant une action : le
        // contrôle vocal décide ensuite de l'arrêter ou de demander d'attendre.
        appendLog("🎙️ fin de consigne détectée (silence) — exécution…")
        await executeSpokenInstruction()
    }

    /// Transcription finale → injection dans instruction → pipeline habituel.
    /// Les erreurs vocales sont journalisées — un échec STT silencieux est
    /// indistinguable d'un micro mort (piège 18/09).
    private func executeSpokenInstruction() async {
        guard !consumingSpokenInstruction else { return }
        consumingSpokenInstruction = true
        let voiceID = voiceModeID
        let hadAudio = voice.receivedAudio
        let hadSpeech = !voice.partialText.isEmpty
        let text = await voice.stop()
        // La protection porte sur la transcription, pas sur toute la mission.
        // Sinon la phrase suivante peut laisser le micro bloqué en finishing.
        consumingSpokenInstruction = false
        guard handsFreeEnabled, voiceID == voiceModeID else { return }
        if let error = voice.lastError {
            appendLog("🎙️ \(error)")
        }
        guard voice.lastError == nil, let text, !text.isEmpty else {
            appendLog(hadSpeech && voice.lastError != nil ? "🎙️ Consigne non exécutée : reconnaissance interrompue." : "🎙️ aucune parole détectée")
            appendLog(hadAudio ? "Le micro a livré de l'audio ; aucun mot conservé." : "Le micro n'a livré aucun tampon audio.")
            // Une écoute vide ne doit pas éteindre le mode vocal. Une panne
            // répétée du moteur est toutefois arrêtée plutôt que bouclée.
            if voice.lastError != nil || hadSpeech { consecutiveVoiceFailures += 1 }
            if consecutiveVoiceFailures >= 3 {
                handsFreeEnabled = false
                phase = .failed("La reconnaissance échoue plusieurs fois. Relance le micro ; le détail est dans le journal.")
                appendLog("Mode vocal suspendu après trois erreurs de reconnaissance.")
                feedback.speak("La reconnaissance vocale rencontre une erreur. Relance le micro.")
            } else if hadSpeech || voice.lastError != nil {
                await reportVoiceAndListen("Je n'ai pas compris cette consigne. Réessaie, je t'écoute.")
            } else { await startVoiceListening() }
            return
        }
        consecutiveVoiceFailures = 0
        appendLog("🎙️ Consigne reconnue : « \(text) »")
        let command = VoiceControlCommand.parse(text)
        if command == .mute {
            await stopVoiceListening()
            feedback.speak("Micro coupé.")
            return
        }
        if command == .stop {
            cancel()
            await reportVoiceAndListen("Mission arrêtée. J'écoute ta prochaine demande.")
            return
        }
        if let question = pendingApplicationQuestion, command == .validate || command == .resume {
            await reportVoiceAndListen("Précise la cible avant de continuer. " + question)
            return
        }
        if desktopReviewPending && command == .validate {
            validateDesktopResult()
            appendLog("Résultat validé par commande vocale.")
            await feedback.speakAndWait("Résultat validé. J'écoute ta prochaine demande.")
            await startVoiceListening()
            return
        }
        if canResumeDesktop && (command == .resume || (command == .validate && canValidateDesktopStep)) {
            await resumeDesktopMission(fromVoice: true, humanValidation: command == .validate)
            return
        }
        if documentReviewPending && command == .validate {
            documentReviewPending = false
            phase = .completed("Document validé par toi.")
            await feedback.speakAndWait("Document validé. J'écoute ta prochaine demande.")
            await startVoiceListening()
            return
        }
        if phase.isAwaitingConfirmationPhase && command == .validate {
            await runVoiceConfirmationAction()
            await startVoiceListening()
            return
        }
        if command == .validate || command == .resume {
            await reportVoiceAndListen(command == .validate ? "Aucun résultat n'attend ta validation." : "Aucune mission ne peut être reprise.")
            return
        }
        if documentMissionActive || desktopMissionActive || phase.isBusy {
            appendLog("🎙️ Mission en cours. Dis stop pour l'arrêter avant de donner une nouvelle consigne.")
            await startVoiceListening()
            return
        }
        guard !phase.isBusy, !phase.isAwaitingConfirmationPhase else { return }
        instruction = text
        await resolveInstruction(fromVoice: true)
        guard handsFreeEnabled, voiceID == voiceModeID, voice.phase == .idle,
              !phase.isBusy, !phase.isAwaitingConfirmationPhase, lastVoiceResponseMissionID != missionID else { return }
        switch phase {
        case .failed(let message), .completed(let message), .awaitingTarget(let message): await reportVoiceAndListen(message)
        default: await startVoiceListening()
        }
    }

    private func runVoiceConfirmationAction() async {
        switch phase {
        case .awaitingConfirmation:
            await confirmClick()
        case .awaitingLaunchConfirmation:
            await confirmLaunch()
        case .awaitingQuitConfirmation:
            await confirmQuit()
        default:
            break
        }
    }

    /// Câblage Open Mic (idempotent), appelé au lancement de l'app.
    /// Le déclencheur utilisateur est le BOUTON task-bar (jamais une hotkey —
    /// Space n'a jamais fonctionné sur cette machine, abandon 19/09).
    /// Le callback de fin de parole (silence 1,2 s) est la seule installation.
    private var pushToTalkInstalled = false
    func installPushToTalk() {
        guard !pushToTalkInstalled else { return }
        pushToTalkInstalled = true
        Task { [weak self] in
            do { try await self?.documentFolder.restore() }
            catch { self?.appendLog("Le dossier choisi doit être sélectionné à nouveau : \(error.localizedDescription)") }
        }
        voice.onSilenceEnd = { [weak self] in
            await self?.handleSilenceEnd()
        }
        voice.onDiagnostic = { [weak self] in self?.appendLog("🎙️ \($0)") }
        voice.onPartialText = { [weak self] text in
            guard let self, self.documentMissionActive || self.desktopMissionActive || self.phase.isBusy,
                  VoiceControlCommand.parse(text) == .stop else { return }
            self.cancel()
            let id = self.missionID
            Task { @MainActor [weak self] in
                guard let self else { return }
                await self.voice.cancel()
                guard self.missionID == id else { return }
                await self.feedback.speakAndWait("Mission arrêtée. Tu peux dire reprends.")
                guard self.missionID == id else { return }
                await self.startVoiceListening()
            }
        }
    }

    // MARK: - Santé serveur

    func refreshServerHealth() async {
        do {
            let health = try await bridge.health()
            serverHealthy = (health.status == "ok")
            modelLoaded = health.modelLoaded
        } catch {
            serverHealthy = false
            appendLog("⚠️ serveur injoignable — \(error.localizedDescription)")
        }
    }

    // MARK: - Snapshot app active

    /// Appelé à l'ouverture de la popover, AVANT que VoiceAction prenne le focus.
    func snapshotFrontmost() {
        frontmostSnapshot = visionIO?.snapshot() ?? frontmostService.snapshot()
        let name = frontmostSnapshot.name
        frontmostName = name.isEmpty ? "—" : name
    }

    /// Attend l'activation RÉELLE de l'app attendue puis snapshot (multi-étapes).
    /// Un lancement à froid met 2-4 s à devenir frontmost — on poll NSWorkspace
    /// (vérité terrain) plutôt qu'un timer fixe qui capturait l'ancienne app.
    ///
    /// GARDE-FOU 19/09 : timeout sans activation → la chaîne S'ARRÊTE ici.
    /// Enchaîner sur l'app active de substitution = capturer et cliquer dans
    /// la mauvaise app (le bug « clic dans le vent » rapporté par Alex).
    private func snapshotFrontmost(waitingFor expectedBundleID: String) async -> Bool {
        let id = missionID
        guard let result = await frontmostService.snapshot(
            waitingFor: expectedBundleID,
            timeout: 6,
            onWait: { [weak self] waited in
                self?.appendLog("⏳ attente de l'app lancée… (\(String(format: "%.1f", waited)) s)")
            }
        ) else {
            guard id == missionID, !Task.isCancelled else { return false }
            appendLog("🛑 \(expectedBundleID) n'est jamais devenue l'app active — chaîne arrêtée avant toute capture.")
            phase = .failed("L'app lancée n'a pas pris le focus (\(expectedBundleID)). Je ne clique pas dans une autre app au hasard — reformule ou vérifie qu'elle s'est bien ouverte.")
            return false
        }
        guard id == missionID, !Task.isCancelled else { return false }
        frontmostSnapshot = result
        frontmostName = result.name.isEmpty ? "—" : result.name
        appendLog("🎯 app active : \(frontmostName) (\(result.bundleID))")
        return true
    }

    // MARK: - Résolution

    func resolveInstruction(fromVoice: Bool = false) async {
        guard !assistantObserving, !phase.isBusy, !phase.isAwaitingConfirmationPhase else { return }
        missionTask?.cancel()
        missionID = UUID()
        let id = missionID
        lastLaunchedBundleID = nil
        currentSearchEngine = nil
        scrollAttempts = 0
        let task = Task { await self.executeInstruction(fromVoice: fromVoice) }
        missionTask = task
        await task.value
        if id == missionID { missionTask = nil }
    }

    /// Dernière consigne que VoiceAction n'a pas su traiter : « avec Claude » seul la confie à l'IA.
    private var lastUnhandledInstruction: String?
    /// Confier la consigne à Claude ou Yukkai (relais MCP) ; VoiceAction ne devine rien à sa place.
    private func relayToAssistant(_ text: String, fromVoice: Bool) async {
        let request = text.isEmpty ? lastUnhandledInstruction : text
        guard let request, !request.isEmpty else {
            phase = .completed("Dis ce que Claude ou Yukkai doit faire, par exemple « Avec Claude, remplis ce formulaire ».")
            if fromVoice { await reportVoiceAndListen("Dis ce que Claude doit faire.") }
            return
        }
        guard assistantConnected, let coordinator = assistantCoordinator, coordinator.isListening else {
            let message = "Claude ou Yukkai n'écoute pas : ouvre une session connectée à VoiceAction (clic droit 🎙️ › Connexion IA), ou dis « seul, » devant ta consigne."
            appendLog("🤝 Relais impossible : aucune IA à l'écoute (« \(request) »)")
            phase = .failed(message)
            if fromVoice { await reportVoiceAndListen("Claude n'écoute pas. Dis seul pour que je le fasse.") }
            return
        }
        coordinator.relay(request, app: applicationMission.current)
        lastUnhandledInstruction = nil
        appendLog("🤝 Transmis à l'IA : « \(request) »")
        phase = .completed("Transmis à Claude ou Yukkai : « \(request) ». Il te répondra ici.")
        if fromVoice { await reportVoiceAndListen("Transmis à Claude.") }
    }

    private func executeInstruction(fromVoice: Bool) async {
        // D35 : une consigne de la personne passe avant le banc découverte : il s'arrête avant son geste suivant
        if discoveryRunning { armsGeneration += 1 }
        guard !Task.isCancelled else { return }
        let id = missionID
        var said = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        // Solo ou avec Claude / Yukkai : le mode du menu, ou « Avec Claude, … » / « Seul, … » à la voix.
        // Les mots de contrôle et les réponses à une question de VoiceAction restent toujours ici.
        if !said.isEmpty, VoiceControlCommand.parse(said) == .instruction, ApplicationMemoryFeedback.parse(said) == nil,
           ApplicationMemoryRequest.parse(said) == nil, ApplicationChoiceSelector.parse(said) == nil, pendingFileChoices == nil {
            switch PilotRouting.route(said, mode: PilotMode.current) {
            case .assistant(let text): await relayToAssistant(text, fromVoice: fromVoice); return
            case .solo(let text): said = text
            }
        }
        // Commande dite en anglais : ossature traduite, noms et texte dicté conservés.
        let spoken = EnglishCommand.toFrench(said)
        if spoken != said { appendLog("🌐 Compris : « \(spoken) »") }
        let trimmed = pendingFileChoices != nil && !InstructionFilter.hasActionVerb(spoken)
            ? "Ouvre le fichier " + spoken : spoken
        pendingFileChoices = nil
        guard !trimmed.isEmpty else { return }
        guard !phase.isBusy else { return }
        cancelIfNeeded()
        voiceOriginated = fromVoice

        if VoiceControlCommand.parse(trimmed) == .stop { cancel(); return }
        if ApplicationTargetResolver.normalized(trimmed) == "verifie le pilote qwen" {
            await runQwenAcceptance();return
        }
        if ApplicationTargetResolver.normalized(trimmed) == "verifie le pilote qwen cible" {
            await runQwenAcceptance(focused:true);return
        }
        if ApplicationTargetResolver.normalized(trimmed) == "verifie les corrections locales qwen" {
            await runQwenAcceptance(localOnly:true);return
        }
        if ApplicationTargetResolver.normalized(trimmed) == "verifie l audio natif" {
            await stopVoiceListening()
            phase = .resolving
            let report = await NativeVoiceAcceptanceSuite.run { [weak self] line in self?.desktopProgress = line; self?.appendLog(line) }
            let directory = FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("VoiceAction/Diagnostics")
            do {
                try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
                let encoder=JSONEncoder();encoder.outputFormatting=[.prettyPrinted,.sortedKeys];encoder.dateEncodingStrategy = .iso8601
                try encoder.encode(report).write(to:directory.appendingPathComponent("native-audio-simulated-controls.json"),options:.atomic)
                let message="\(report.results.filter(\.passed).count)/\(report.results.count) audios vérifiés ; gestes natifs simulés."
                phase=report.passed ? .completed(message):.failed(message)
            } catch { phase = .failed(error.localizedDescription) }
            return
        }
        if ApplicationTargetResolver.normalized(trimmed) == "verifie la lecture et la memoire" {
            await runPerceptionAcceptance(); return
        }
        if ApplicationTargetResolver.normalized(trimmed) == "compare la vision ia sur les tests fictifs" {
            await runVisualClickAcceptance(); return
        }
        if ApplicationTargetResolver.normalized(trimmed) == "verifie les boutons repondre fictifs" {
            await runVisualClickAcceptance(mode: .local); return
        }
        if ApplicationTargetResolver.normalized(trimmed) == "verifie la vision locale automatique" {
            await runVisualClickAcceptance(mode:.localIntelligence); return
        }
        if ApplicationTargetResolver.normalized(trimmed) == "compare la vision ia ciblee sur les tests fictifs" {
            await runVisualClickAcceptance(mode: .focusedCloud); return
        }
        if let accepted = ApplicationMemoryFeedback.parse(trimmed) {
            phase = .resolving
            do {
                guard applicationMission.dialogue.question == nil else { throw ApplicationActionError.notExecuted("Précise d'abord le bouton demandé ; aucune connaissance ajoutée.") }
                let proof = try applicationMission.reviewLastClick(accepted: accepted)
                phase = .completed(proof.summary); appendLog(proof.summary); appendLog(memorySummary)
                if fromVoice { await reportVoiceAndListen(proof.summary) }
            } catch {
                phase = .failed(error.localizedDescription)
                if fromVoice { await reportVoiceAndListen(error.localizedDescription) }
            }
            return
        }
        if let memoryRequest = ApplicationMemoryRequest.parse(trimmed) {
            applicationSequence = nil
            desktopReviewPending = false
            phase = .resolving
            do {
                let proof = try await applicationMission.rememberName(memoryRequest)
                try checkMission(id)
                phase = .completed(proof.summary)
                appendLog(proof.summary)
                if fromVoice { await reportVoiceAndListen(proof.summary) }
            } catch {
                guard id == missionID else { return }
                phase = .failed(error.localizedDescription)
                if fromVoice { await reportVoiceAndListen(error.localizedDescription) }
            }
            return
        }
        if let test = VoiceTestPageRequest.parse(trimmed, current: applicationMission.current) {
            applicationMission.dialogue.discardQuestion()
            applicationSequence = nil; applicationDocuments = [:]; desktopProcedure = nil
            desktopReviewPending = false
            phase = .resolving
            do {
                let url = try await voiceTestingSession.address(test.page)
                try checkMission(id)
                await runApplicationCommands([.init(app: test.browser, operation: .navigate(url))], fromVoice: fromVoice)
            } catch is CancellationError { return }
            catch {
                guard id == missionID else { return }
                phase = .failed("La page de test n'a pas pu être ouverte : " + error.localizedDescription)
                if fromVoice { await reportVoiceAndListen("La page de test n'a pas pu être ouverte.") }
            }
            return
        }
        if let question = applicationMission.dialogue.question, applicationSequence?.state == .awaitingTarget {
            let control = VoiceControlCommand.parse(trimmed)
            if control == .validate || control == .resume {
                phase = .awaitingTarget(question.prompt)
                if fromVoice { await reportVoiceAndListen("Précise la cible avant de continuer. " + question.prompt) }
                return
            }
            if ApplicationChoiceSelector.parse(trimmed) != nil || ApplicationCommandParser.plan(trimmed, current: applicationMission.current) == nil {
                do {
                    if try await applicationMission.answerTarget(trimmed) {
                        try checkMission(id)
                        try applicationSequence?.continueAfterTargetChoice()
                        await runPreparedApplicationSequence(fromVoice: fromVoice)
                    } else {
                        phase = .awaitingTarget(question.prompt)
                        if fromVoice { await reportVoiceAndListen("Cette précision ne choisit pas une cible unique. " + question.prompt) }
                    }
                } catch {
                    guard id == missionID else { return }
                    applicationMission.dialogue.clear()
                    applicationSequence?.invalidateTargetChoice(error.localizedDescription)
                    phase = .failed(error.localizedDescription)
                    if fromVoice { await reportVoiceAndListen(error.localizedDescription) }
                }
                return
            }
            applicationMission.dialogue.discardQuestion()
        }
        if let reference = ApplicationReferenceRequest.parse(trimmed) {
            applicationSequence = nil; applicationDocuments = [:]; desktopProcedure = nil
            desktopReviewPending = false
            do {
                let command = try await applicationMission.referenceCommand(reference)
                try checkMission(id)
                await runApplicationCommands([command], fromVoice: fromVoice)
            } catch ApplicationActionError.targetChoice(let q) {
                applicationSequence = try? ApplicationSequence(commands: [q.command], allowed: applicationMission.openProtectedFamilies)
                applicationSequence?.awaitTarget(q.prompt)
                phase = .awaitingTarget(q.prompt)
                if fromVoice { await reportVoiceAndListen(q.prompt) }
            } catch {
                phase = .failed(error.localizedDescription)
                if fromVoice { await reportVoiceAndListen(error.localizedDescription) }
            }
            return
        }
        if ApplicationChoiceSelector.parse(trimmed) != nil {
            phase = .failed("Aucune question n'attend cette précision. Nomme le contrôle à activer.")
            if fromVoice { await reportVoiceAndListen("Nomme le contrôle à activer.") }
            return
        }

        applicationMission.dialogue.discardQuestion()

        // Objectifs libres de rédaction : vraie boucle décision/action/observation.
        // « mission … » permet aussi d'interroger les capacités disponibles.
        let normalized = trimmed.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "fr_FR"))
        if canResumeDesktop && VoiceControlCommand.parse(trimmed) == .resume {
            if applicationSequence?.canResume == true { await runPreparedApplicationSequence(fromVoice: fromVoice) }
            else { await runPreparedProcedure(fromVoice: fromVoice) }
            return
        }
        publishAssistantReport()
        assistantRequestID = nil; assistantReportSink = nil
        applicationSequence = nil
        applicationDocuments = [:]
        desktopProcedure = nil
        desktopReviewPending = false
        desktopProgress = ""
        if ApplicationUtterance.negated(trimmed) {
            phase = .failed("La consigne est négative : aucun geste exécuté. Précise ce que tu veux faire.")
            if fromVoice { await reportVoiceAndListen("Aucun geste exécuté. Précise ta demande.") }
            return
        }
        let explicitFileRequest = FileVoiceTarget.isOpening(trimmed)
            && (normalized.contains("fichier") || normalized.contains("document") || FileVoiceTarget.hasExplicitExtension(trimmed))
            && ApplicationCommandParser.plan(trimmed, current: nil) == nil
        // pendant les tests, ne pas lire le vrai Mac (28/11) : Firefox au premier plan changeait le navigateur
        // par défaut partagé et envoyait « clique sur Suivant » à Firefox au lieu du moteur simulé.
        let front = RunContext.underTests ? nil : NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        if !RunContext.underTests {
            ApplicationCommandParser.defaultBrowser = SupportedApplication.allCases.first { $0.browser && $0.bundleID == front } ?? .chrome
        }
        // 17/10 : après un redémarrage, « Clique sur … » n'avait plus d'app en cours et n'était pas exécuté.
        // L'app que l'humain regarde (au premier plan) sert alors de contexte, si elle est pilotable.
        let frontApp = SupportedApplication.allCases.first { app in ApplicationInstallation.candidates(app).contains(front ?? "") }
        if !explicitFileRequest, let commands = ApplicationCommandParser.plan(trimmed, current: applicationMission.current ?? frontApp) {
            await runApplicationCommands(commands, fromVoice: fromVoice)
            return
        }
        let namedDemoFile = FileMissionCatalog.demoFilenames.contains { trimmed.localizedCaseInsensitiveContains($0) }
        let demoFileRequest = (normalized.contains("document") || normalized.contains("fichier"))
            && ["ouvre", "retrouve", "cherche"].contains(where: normalized.contains)
            && ["planning", "accessibilite", "demonstration"].contains(where: normalized.contains)
        let selectedFolderRequest = documentFolder.directory != nil
            && (normalized.contains("document") || normalized.contains("fichier"))
            && ["ouvre", "retrouve", "cherche"].contains(where: normalized.contains)
        var spokenFilenameRequest = false
        if FileVoiceTarget.isOpening(trimmed) {
            let catalog = usingAudioDemo ? FileMissionCatalog.demo : documentFolder.catalog
            let names = (try? await Task.detached { try catalog.names() }.value) ?? []
            guard id == missionID, !Task.isCancelled else { return }
            spokenFilenameRequest = !FileVoiceTarget.matches(trimmed, filenames: names).isEmpty
        }
        if normalized.hasPrefix("pilote ") || (normalized.contains("calculatrice") && normalized.contains("calcule"))
            || spokenFilenameRequest || selectedFolderRequest || demoFileRequest || (FileVoiceTarget.isOpening(trimmed) && (normalized.contains("fichier") || normalized.contains("document"))) || (namedDemoFile && ["ouvre", "retrouve", "cherche"].contains(where: normalized.contains)) {
            await runDesktopMission(trimmed, fromVoice: fromVoice)
            return
        }
        let documentRequest = normalized.hasPrefix("mission ")
            || ((normalized.contains("document") || normalized.contains("lettre") || normalized.contains("compte rendu"))
                && ["prepare", "redige", "cree", "corrige"].contains(where: normalized.contains))
            || (documentReviewPending && ["corrige", "remplace", "ajoute", "retire"].contains(where: normalized.hasPrefix))
        if documentRequest || documentClarification != nil {
            await runDocumentMission(trimmed, fromVoice: fromVoice)
            return
        }

        // Playbook e-mail : intention sémantique « mail pour X disant Y et
        // envoie » — traitée AVANT le multi-étapes (les connecteurs « et »
        // du corps du message ne doivent JAMAIS être découpés en étapes).
        if let intent = MailWorkflowService.parseComposeIntent(trimmed) {
            await handleMailIntent(intent)
            return
        }

        // Fast path scroll : « scrolle jusqu'à la 3e vidéo et ouvre-la »,
        // « se scroller jusqu'à… » — boucle défiler/re-compter côté Swift,
        // le comptage géométrique côté serveur fait le reste.
        if let intent = ScrollExecutorService.parse(trimmed) {
            await handleScrollIntent(intent)
            return
        }

        // Playbooks natifs Notes / Rappels (même règle : corps = jamais découpé).
        if let intent = SystemPlaybookService.parseNoteIntent(trimmed) {
            await handleNoteIntent(intent)
            return
        }

        // GARDE-FOU nonsense (20/09 : « bla-bla » produisait un clic au

        // Scroll natif : « descends », « scrolle jusqu'à la 3ᵉ vidéo [et
        // ouvre-la] ». AVANT le multi-étapes : « jusqu'à la 3ᵉ vidéo et
        // ouvre-la » contient un connecteur, la décomposition casserait
        // l'intention en fausses étapes.
        if let intent = SystemPlaybookService.parseReminderIntent(trimmed) {
            await handleReminderIntent(intent)
            return
        }

        // GARDE-FOU nonsense (20/09 : « bla-bla » produisait un clic au
        // hasard — le modèle de grounding pointe toujours quelque chose).
        // Placé APRÈS tous les playbooks et parsers déterministes (le rappel
        // « crée un rappel » n'a pas de verbe dans la liste) : sans verbe
        // d'action → refus explicite, zéro clic, jamais de pointage hasardeux.
        if !InstructionFilter.hasActionVerb(trimmed) || InstructionFilter.isQuestion(trimmed) {
            appendLog("🚫 consigne sans action reconnue (« \(trimmed) ») — rien n'est exécuté")
            // une consigne que VoiceAction ne sait pas traiter seul peut être confiée à l'IA
            lastUnhandledInstruction = InstructionFilter.isQuestion(trimmed) ? nil : trimmed
            let handoff = assistantCoordinator?.isListening == true && lastUnhandledInstruction != nil ? " Ou dis « avec Claude » pour la lui confier." : ""
            phase = .completed("Je n'ai pas reconnu d'action dans cette consigne — reformule avec un verbe (ouvre, clique, cherche, scrolle…)." + handoff)
            if fromVoice, !handoff.isEmpty { await reportVoiceAndListen("Je ne sais pas faire ça seul. Dis avec Claude pour la lui confier.") }
            return
        }

        // Multi-étapes : une seule décomposition au point d'entrée. Chaque
        // étape est ensuite exécutée par la MÊME logique qu'une action simple
        // (fast paths + vision + confirmation) — le plan ne fait qu'itérer.
        // lastLaunchedBundleID : l'app activée par l'étape précédente — la
        // suivante doit l'attendre RÉELLEMENT avant de capturer (19/09 :
        // 600 ms fixes capturaient l'ancienne app ; un lancement à froid
        // met 2-4 s à devenir frontmost).
        let steps = StepPlanner.decompose(trimmed)
        guard steps.count > 1 else {
            await runStep(trimmed)
            return
        }

        stepPlan = steps
        currentStepIndex = 0
        // Contexte de chaîne : le moteur de navigation dit à une étape hérite
        // des étapes suivantes (« ouvre Chrome sur youtube, puis cherche
        // Amixem » → recherche YouTube). Remis à zéro AVANT la boucle pour
        // ne jamais hériter d'une consigne précédente (20/09 : « youtube »
        // dit à l'étape 2 fuyait vers la consigne suivante → Google).
        currentSearchEngine = nil
        appendLog("🧩 \(steps.count) étapes : " + steps.enumerated().map { "\($0.offset + 1). « \($0.element) »" }.joined(separator: " → "))

        for (index, step) in steps.enumerated() {
            // Annulation : cancel() vide le plan → la boucle s'arrête net.
            guard id == missionID, !Task.isCancelled, !stepPlan.isEmpty else {
                appendLog("🧩 chaîne interrompue à l'étape \(index + 1)/\(steps.count)")
                return
            }
            currentStepIndex = index
            appendLog("🧩 étape \(index + 1)/\(steps.count) : \(step)")

            // Entre deux étapes, attendre l'activation RÉELLE de l'app
            // lancée à l'étape précédente. GARDE-FOU 19/09 : si l'app
            // attendue n'est jamais devenue active → la chaîne S'ARRÊTE
            // (le retour false met déjà phase en .failed).
            if index > 0, let expected = lastLaunchedBundleID {
                let activated = await snapshotFrontmost(waitingFor: expected)
                guard activated, id == missionID, !Task.isCancelled else { return }
            }

            instruction = step
            await runStep(step)

            // Une proposition de clic n'est pas une étape terminée.
            while id == missionID && (phase.isAwaitingConfirmationPhase || phase.isBusy) {
                do { try await Task.sleep(for: .milliseconds(50)) }
                catch { return }
            }
            guard id == missionID, !Task.isCancelled else { return }

            // Une étape échouée interrompt la chaîne (pas d'exécution à l'aveugle
            // des étapes suivantes sur un état imprévisible).
            guard case .completed = phase else { return }
        }

        if !stepPlan.isEmpty {
            stepPlan = []
            appendLog("🧩 chaîne terminée (\(steps.count)/\(steps.count))")
        }
    }

    /// Exécute UNE étape : exactement la logique d'une action simple.
    private func runStep(_ step: String) async {
        guard !Task.isCancelled else { return }
        // Fast path recherche web : « cherche X (sur youtube) ». AVANT la
        // navigation : « cherche » n'est pas « va sur », mais les deux
        // partagent la syntaxe de navigateur optionnel.
        if let intent = WebSearchService.parseSearch(step, inheritedEngine: currentSearchEngine) {
            await handleSearch(intent)
            return
        }

        // Scroll natif en étape : « descends », « scrolle jusqu'à la vidéo 3
        // et ouvre-la » (aussi atteignable en 2ᵉ étape d'une chaîne).
        if let intent = ScrollExecutorService.parse(step) {
            await handleScrollIntent(intent)
            return
        }

        // Fast path navigation web : « va sur X », « go to X »,
        // « ouvre site.com » (alias ou domaine). AVANT open/close : « ouvre
        // gmail.com » est un site, pas une app.
        if let intent = await URLIntentService.parseNavigation(step) {
            guard !Task.isCancelled else { return }
            await handleNavigation(intent)
            return
        }

        // Fast path frappe clavier : « tape X », « écris X ». Zéro vision.
        if let text = TypeExecutorService.parseTypedText(step) {
            await handleTypeText(text)
            return
        }

        // Fast path média ordinal : « lance la vidéo numéro 3 » → rang
        // déterministe transmis au serveur (comptage géométrique des boîtes).
        // AVANT parseOpenIntent : « lance » déclencherait sinon un matching
        // flou vers une app inexistante.
        if let rank = MediaOrdinalService.parseOrdinalVideo(step) {
            appendLog("🎬 vidéo n°\(rank) — comptage géométrique de la liste")
            await runVisionPipeline(instruction: MediaOrdinalService.visionInstruction(rank: rank), rank: rank)
            return
        }

        // Fast path : « ouvre X » → lancement natif, zéro vision.
        if let target = AppLauncherService.parseOpenIntent(step) {
            appendLog("⚡ intention d'ouverture : « \(target) »")
            await handleOpenIntent(target: target, instruction: step)
            return
        }

        // Fast path : « ferme/quitte X » → quit natif, zéro vision.
        // Bug 18/09 : « ferme Firefox » partait en pipeline vision (~5 s)
        // et finissait en clic approximatif sur le bouton rouge.
        if let target = AppLauncherService.parseCloseIntent(step) {
            appendLog("⚡ intention de fermeture : « \(target) »")
            await handleCloseIntent(target: target, instruction: step)
            return
        }

        guard allowsVisionFallback else { refuseUnknown(step, why: "consigne hors des commandes reconnues"); return }
        await runVisionPipeline(instruction: step)
    }

    // MARK: - Playbook e-mail

    /// Intention « compose un mail pour X disant Y (et envoie) » :
    /// 1. Brouillon créé via AppleScript natif de Mail (destinataire + corps
    ///    remplis, visible à l'écran) — zéro vision, robuste, indépendant UI.
    /// 2. Envoi : JAMAIS en AppleScript (irréversible) — consigne vision
    ///    « clique sur le bouton Envoyer » dans la fenêtre du brouillon,
    ///    confirmation humaine la 1re fois, mode auto ensuite (≥ 2 succès).
    private func handleMailIntent(_ intent: MailComposeIntent) async {
        let id = missionID
        do {
            let log = try MailWorkflowService.composeDraft(
                recipient: intent.recipient,
                body: intent.body
            )
            appendLog(log)
            phase = .completed(log)

            // Le brouillon est à l'écran — Mail est frontmost. Suite
            // uniquement si l'utilisateur a explicitement demandé l'envoi.
            guard intent.shouldSend else { return }

            appendLog("📧 envoi demandé — le clic sur « Envoyer » passe par la vérification visuelle (confirmation la 1re fois, auto ensuite)")
            // Léger délai : laisser Mail afficher la fenêtre de composition.
            try await Task.sleep(for: .milliseconds(600))
            try checkMission(id)
            snapshotFrontmost()
            await runVisionPipeline(instruction: "clique sur le bouton Envoyer")
        } catch is CancellationError {
            return
        } catch {
            appendLog("❌ e-mail : \(error.localizedDescription)")
            phase = .failed("e-mail : \(error.localizedDescription)")
        }
    }

    /// Pipeline vision complet : capture fenêtre active → /resolve → confirmation.
    /// Utilisé par resolveInstruction ET en fallback des fast paths quand
    /// l'intention ne correspond à aucune app (« ferme l'onglet » → clic vision).
    private func runVisionPipeline(instruction: String, rank: Int? = nil, executeClick: Bool = true) async {
        let id = missionID
        guard !Task.isCancelled else { return }
        let trimmed = instruction
        // Snapshot frais : le pipeline peut être entré depuis le fallback
        // d'intention d'ouverture (« ouvre une nouvelle note » → clic dans
        // l'app active) — la cible est l'app RÉELLEMENT au premier plan.
        snapshotFrontmost()
        // Demande TCC officielle avant capture : c'est macOS qui inscrit
        // l'app dans « Enregistrement d'écran » (l'ajout manuel casse).
        guard visionIO?.canCapture() ?? permissions.screenRecording else {
            appendLog("🔒 permission « Enregistrement d'écran » manquante")
            permissions.request(.screenRecording)
            phase = .failed("Permission « Enregistrement d'écran » requise pour capturer l'écran.")
            return
        }

        // Jamais VoiceAction elle-même : son panneau n'est pas une cible (16/10).
        if frontmostSnapshot.bundleID == Bundle.main.bundleIdentifier {
            appendLog("🚫 la fenêtre au premier plan est VoiceAction — aucune capture, aucun clic")
            phase = .failed("Je ne pilote pas VoiceAction elle-même. Nomme l'application, par exemple « dans Chrome, clique sur… ».")
            return
        }
        do {
            phase = .capturing
            appendLog("📷 capture fenêtre « \(frontmostSnapshot.name) »…")
            // Retry borné (3 essais, 0,5 s) : une fenêtre peut être en cours
            // de création (onglet qui s'ouvre, nouvelle page) et ScreenCaptureKit
            // peut ne pas la lister tout de suite (20/09, étape 4 d'une chaîne).
            var screen: ScreenCapture?
            var lastError: Error = CaptureError.frontmostWindowNotFound(frontmostSnapshot.name)
            for attempt in 1...3 {
                do {
                    if let io = visionIO { screen = try await io.capture(frontmostSnapshot) }
                    else { screen = try await captureService.captureFrontmostWindow(matching: frontmostSnapshot) }
                    try checkMission(id)
                    break
                } catch is CancellationError {
                    return
                } catch {
                    lastError = error
                    appendLog("⏳ capture invisible (essai \(attempt)/3) — la fenêtre s'ouvre peut-être…")
                    try await Task.sleep(nanoseconds: 500_000_000)
                    try checkMission(id)
                }
            }
            guard let screen else { throw lastError }
            beforeCapture = screen

            phase = .resolving
            appendLog("🧠 résolution locale (GTA1 4-bit) — app: \(frontmostSnapshot.name)…")
            let request = ResolveRequest(
                imagePng: screen.png.base64EncodedString(),
                instruction: trimmed,
                appId: frontmostSnapshot.bundleID,
                windowTitle: frontmostSnapshot.windowTitle,
                conf: 0.25,
                rank: rank
            )
            let response: ResolveResponse
            if let io = visionIO { response = try await io.resolve(request) }
            else { response = try await bridge.resolve(request) }
            try checkMission(id)

            lastSource = response.source
            elementCount = response.elementCount
            lastSeconds = response.seconds

            guard response.isGrounded else {
                // BOUCLE SCROLL→RE-RÉSOLUTION (bug 20/09 : « scroll jusqu'à
                // la 3ᵉ vidéo » pointait hors écran — le modèle inventait des
                // coordonnées). L'élément n'est pas visible → défiler d'une
                // page vers le bas puis re-demander, max 3 essais.
                scrollAttempts += 1
                if scrollAttempts <= 3 {
                    appendLog("👁️ « \(trimmed) » n'est pas à l'écran — défilement (\(scrollAttempts)/3) puis nouvelle résolution…")
                    await ScrollExecutorService.performScroll(crans: 10, up: false)
                    try await Task.sleep(nanoseconds: 600_000_000)
                    try checkMission(id)
                    await runVisionPipeline(instruction: trimmed, rank: rank, executeClick: executeClick)
                    return
                }
                scrollAttempts = 0
                appendLog("🚫 élément introuvable après 3 défilements (\(response.elementCount) éléments)")
                phase = .failed("Élément introuvable à l'écran, même après défilement. Reformule ta consigne.")
                return
            }
            scrollAttempts = 0

            guard response.x < screen.pixelWidth, response.y < screen.pixelHeight else {
                phase = .failed("La cible proposée est hors de la fenêtre — aucun clic effectué.")
                return
            }

            appendLog("🎯 (\(response.x), \(response.y)) via \(response.source) — \(response.elementCount) éléments, \(String(format: "%.1f", response.seconds)) s")
            pendingResolutionId = response.resolutionId

            // MODE AUTO v2 : un clic n'est jamais auto-exécuté sur un simple
            // compteur — le point doit tomber DANS une boîte détectée
            // (preuve visuelle). Un compteur seul rejouerait un point
            // halluciné (bug 20/09 : « bla-bla » pointé quand même).
            let trusted = response.successCount >= 2 && response.isVisuallyBacked
            if trusted && autoConfirmEnabled && executeClick {
                appendLog("⚡ action déjà validée \(response.successCount)× — exécution automatique")
                phase = .awaitingConfirmation(x: response.x, y: response.y)
                await confirmClick()
                return
            }

            if voiceOriginated || !executeClick {
                // FIX 19/09 (« clique sur une nouvelle note » ne fait rien) :
                // consigne vocale = exécution directe (demande produit : « je
                // donne ma consigne, fin de parole = exécution »). L'ancienne
                // boucle vocale attendait un « confirme » parlé pendant 12 s
                // puis abandonnait — double question jamais voulue.
                //
                // executeClick=false (intention scroll) : la cible est à
                // l'écran, on s'arrête AVANT le clic — la suite de la consigne
                // (« ouvre-la ») passe par le plan scroll, jamais un point flou.
                if !executeClick {
                    appendLog("👁️ cible à l'écran — suite de la consigne…")
                    phase = .idle
                    return
                }
                phase = .awaitingConfirmation(x: response.x, y: response.y)
                await confirmClick()
            } else {
                // Consigne tapée dans le panneau : confirmation humaine conservée.
                phase = .awaitingConfirmation(x: response.x, y: response.y)
            }
        } catch is CancellationError {
            return
        } catch {
            guard id == missionID, !Task.isCancelled else { return }
            appendLog("❌ \(error.localizedDescription)")
            phase = .failed(error.localizedDescription)
        }
    }

    // MARK: - Fast path lancement d'app

    /// Résout une intention « ouvre X » : match → confirmation humaine → lancement.
    private func handleOpenIntent(target: String, instruction: String) async {
        let id = missionID
        phase = .resolving
        let match = await launcher.bestMatch(for: target)
        guard id == missionID, !Task.isCancelled else { return }

        guard let match else {
            if voiceOriginated {
                let message = "Je ne trouve pas d'application appelée \(target). Précise le nom de l'application ou du fichier à ouvrir."
                appendLog(message)
                phase = .failed(message)
                return
            }
            appendLog("🚫 aucune app installée ne correspond à « \(target) » (seuil \(AppLauncherService.confidenceThreshold)) — pipeline vision en secours")
            // FIX 19/09 (log 12:09 « une nouvelle note ») : une intention
            // « ouvre … » qui ne matche aucune APP n'est pas forcément une
            // erreur — « ouvre une nouvelle note » est un CLIC dans l'app
            // active. Fallback vision au lieu d'un échec sec.
            guard allowsVisionFallback else { refuseUnknown(instruction, why: "aucune app « \(target) »"); return }
            await runVisionPipeline(instruction: instruction)
            return
        }

        appendLog("⚡ match : \(match.name) (\(match.running ? "déjà lancée" : "installée"), confiance \(String(format: "%.0f", match.score * 100))%)")
        // 19/09 : une consigne EXPLICITE « ouvre X » n'a pas besoin d'une
        // seconde confirmation — le match ≥ 75 % est le garde-fou. L'ancienne
        // boucle vocale courait en parallèle du détecteur de silence et
        // finissait en « action abandonnée » 3 s plus tard (log 11:47).
        phase = .awaitingLaunchConfirmation(match)
        await confirmLaunch()
    }

    /// Exécute le lancement après confirmation humaine.
    func confirmLaunch() async {
        let id = missionID
        // Anti double-exécution 19/09 (log 12:08:59 : bouton pressé 3× en 1 s
        // → 3 runs concurrents) : seule la PREMIÈRE transition
        // awaitingLaunchConfirmation → launching exécute ; les suivantes
        // tombent sur .launching/.completed et sortent sans effet.
        guard case .awaitingLaunchConfirmation(let match) = phase else { return }
        phase = .launching

        do {
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            try await NSWorkspace.shared.openApplication(at: match.bundleURL, configuration: config)
            try checkMission(id)
            // Mémoriser l'app activée : l'étape suivante du multi-étapes
            // attendra son activation réelle avant de capturer (19/09).
            lastLaunchedBundleID = match.bundleID
            appendLog("🚀 \(match.name) lancée")
            phase = .completed("\(match.name) est lancée.")
        } catch is CancellationError {
            return
        } catch {
            appendLog("❌ lancement impossible : \(error.localizedDescription)")
            phase = .failed("Impossible de lancer \(match.name) : \(error.localizedDescription)")
        }
    }

    // MARK: - Fast path navigation web

    /// « va sur X » / « go to X » : ouvre l'URL dans le navigateur au premier
    /// plan s'il en est un (chaîne « ouvre Firefox sur Gmail » → étape 2),
    /// sinon navigateur par défaut. Zéro vision, zéro IA.
    private func handleNavigation(_ intent: NavigationIntent) async {
        let id = missionID
        guard !Task.isCancelled else { return }
        phase = .resolving
        // Le moteur navigué devient le contexte de recherche de la chaîne
        // (« va sur YouTube » → « cherche Amixem » cherchera sur YouTube).
        currentSearchEngine = intent.site
        let frontmost = lastLaunchedBundleID ?? frontmostSnapshot.bundleID
        appendLog("🌐 navigation : \(intent.site) → \(intent.url.absoluteString)")
        await navigator.open(intent, frontmostBundleID: frontmost)
        guard id == missionID, !Task.isCancelled else { return }
        phase = .completed("Page \(intent.site) ouverte.")
        appendLog("✅ \(intent.site) ouverte")
    }

    // MARK: - Fast path recherche web

    /// « cherche X (sur youtube) » : URL construite, ouverture native.
    /// Navigateur explicitement nommé supporté : « cherche X sur Firefox »
    /// (le parser consomme le suffixe moteur en priorité ; un nom de
    /// navigateur connu restant est transmis comme préférence d'ouverture).
    private func handleSearch(_ intent: WebSearchIntent) async {
        let id = missionID
        guard !Task.isCancelled else { return }
        phase = .resolving
        let frontmost = lastLaunchedBundleID ?? frontmostSnapshot.bundleID
        appendLog("🔎 recherche \(intent.engineLabel) : « \(intent.query) »")
        await navigator.openSearch(intent, frontmostBundleID: frontmost)
        guard id == missionID, !Task.isCancelled else { return }
        phase = .completed("Recherche « \(intent.query) » sur \(intent.engineLabel).")
        appendLog("✅ recherche \(intent.engineLabel) lancée")
    }

    // MARK: - Playbook Notes / Rappels

    /// « crée une note titrée X contenant Y » — AppleScript natif Notes.
    /// Création locale réversible : pas de confirmation humaine requise
    /// (règle : seule une action externe/irréversible est confirmée).
    private func handleNoteIntent(_ intent: NoteIntent) async {
        do {
            let log = try SystemPlaybookService.createNote(title: intent.title, body: intent.body)
            appendLog(log)
            phase = .completed(log)
        } catch {
            appendLog("❌ note : \(error.localizedDescription)")
            phase = .failed("Note : \(error.localizedDescription)")
        }
    }

    /// « ajoute un rappel X », « rappelle-moi de X » — AppleScript natif.
    private func handleReminderIntent(_ intent: ReminderIntent) async {
        do {
            let log = try SystemPlaybookService.createReminder(text: intent.text)
            appendLog(log)
            phase = .completed(log)
        } catch {
            appendLog("❌ rappel : \(error.localizedDescription)")
            phase = .failed("Rappel : \(error.localizedDescription)")
        }
    }

    // MARK: - Fast path frappe clavier

    /// « tape X » / « écris X » : frappe native dans le champ focus.
    /// Doit être précédé d'une étape de clic (focus champ) dans une chaîne.
    private func handleTypeText(_ text: String) async {
        phase = .resolving
        appendLog("⌨️ frappe : « \(text) »")
        do {
            try TypeTextService().type(text)
            phase = .completed("Texte tapé.")
            appendLog("✅ texte tapé")
        } catch {
            phase = .failed("Frappe impossible : \(error.localizedDescription)")
        }
    }

    // MARK: - Fast path fermeture d'app

    /// Résout une intention « ferme/quitte X » : l'app doit être en cours
    /// d'exécution (on ne ferme pas une app fermée), puis confirmation humaine.
    /// Aucun clic simulé, aucun pipeline vision : terminate() est gracieux et
    /// laisse l'app cible gérer ses dialogs de sauvegarde.
    /// Si aucune app ne correspond (« ferme l'onglet »), fallback pipeline vision.
    // MARK: - Fast path scroll (« scrolle jusqu'à la 3e vidéo et ouvre-la »)

    /// Boucle défiler → re-comptage géométrique. Chaque palier : scroll de
    /// 4 crans puis demande au serveur le centre de la carte N° N. Dès que
    /// le serveur la trouve (elle est à l'écran), soit on clique (openAfter),
    /// soit on s'arrête avec la cible visible. Un échec de résolution ne
    /// provoque PAS de clic au hasard — on continue de défiler.
    private func handleScrollIntent(_ intent: ScrollIntent) async {
        let id = missionID
        switch intent {
        case .simple(let crans, let up):
            appendLog("🖱️ défilement : \(crans) crans \(up ? "vers le haut" : "vers le bas")")
            await ScrollExecutorService.performScroll(crans: crans, up: up)
            guard id == missionID, !Task.isCancelled else { return }
            phase = .completed("Défilement effectué.")

        case .untilOrdinal(let rank, let up, let openAfter):
            appendLog("🖱️ défilement jusqu'à la carte \(rank)…")
            for _ in 0..<10 {
                guard id == missionID, !Task.isCancelled else { return }
                await ScrollExecutorService.performScroll(crans: 4, up: up)
                try? await Task.sleep(nanoseconds: 300_000_000)
                guard id == missionID, !Task.isCancelled else { return }
                await runVisionPipeline(
                    instruction: MediaOrdinalService.visionInstruction(rank: rank),
                    rank: rank,
                    executeClick: openAfter
                )
                guard id == missionID, !Task.isCancelled else { return }
                // Carte introuvable sur cette vue → on continue de défiler.
                // Trouvée : runVisionPipeline a déjà affiché la cible / cliqué.
                guard case .failed = phase else { return }
                phase = .resolving
            }
            phase = .failed("Carte n°\(rank) introuvable après défilement — elle est peut-être plus bas, ou la page est plus courte.")
        }
    }

    private func handleCloseIntent(target: String, instruction: String) async {
        phase = .resolving

        // Match sur les apps EN COURS uniquement (une fermeture ne concerne
        // pas une app installée mais non lancée).
        let running = launcher.runningMatches()
        let scored = running.map { ($0, AppLauncherService.score(name: $0.name, query: target)) }
            .max { $0.1 < $1.1 }

        guard let (match, score) = scored, score >= AppLauncherService.confidenceThreshold else {
            guard allowsVisionFallback else { refuseUnknown(instruction, why: "aucune app en cours « \(target) »"); return }
            appendLog("↩️ « \(target) » ne correspond à aucune app en cours — pipeline vision")
            await runVisionPipeline(instruction: instruction)
            return
        }

        appendLog("⚡ fermeture : \(match.name) (confiance \(String(format: "%.0f", score * 100))%)")
        // 19/09 : consigne explicite → exécution directe (même raisonnement
        // que l'ouverture ; terminate() reste gracieux et réversible).
        phase = .awaitingQuitConfirmation(match)
        await confirmQuit()
    }

    /// Exécute la fermeture après confirmation humaine (terminate = quit gracieux).
    func confirmQuit() async {
        guard case .awaitingQuitConfirmation(let match) = phase else { return }
        phase = .launching

        // runningApplication par bundleID : plus fiable que de conserver
        // la référence NSRunningApplication (peut être invalide).
        guard let bundleID = match.bundleID,
              let app = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == bundleID }) else {
            appendLog("❌ \(match.name) n'est plus en cours d'exécution")
            phase = .failed("\(match.name) n'est plus en cours d'exécution.")
            return
        }

        let ok = app.terminate()
        if ok {
            appendLog("👋 \(match.name) — fermeture demandée (gracieuse)")
            phase = .completed("Fermeture de \(match.name) demandée.")
        } else {
            appendLog("❌ terminate refusé pour \(match.name)")
            phase = .failed("macOS a refusé la fermeture de \(match.name).")
        }
    }

    // MARK: - Confirmation + clic + vérification

    func confirmClick() async {
        let id = missionID
        guard case .awaitingConfirmation(let x, let y) = phase else { return }
        guard let before = beforeCapture else {
            phase = .failed("Capture d'origine perdue — relance la résolution.")
            return
        }
        guard visionIO?.canClick() ?? permissions.accessibility else {
            appendLog("🔒 permission « Accessibilité » manquante")
            permissions.request(.accessibility)
            phase = .failed("Permission « Accessibilité » requise pour cliquer.")
            return
        }

        let clickPoint = before.globalPoint(imageX: x, imageY: y)
        let instructionSnapshot = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        let target = frontmostSnapshot
        let resolutionID = pendingResolutionId

        phase = .clicking
        // La popover couvrirait le point de clic : on masque l'app d'abord.
        do {
            if let io = visionIO { io.hide() } else { NSApp.hide(nil) }
            try await Task.sleep(for: .milliseconds(350))
            try checkMission(id)
            let validate: @MainActor () throws -> Void = { [self] in
                try checkMission(id)
                let current = visionIO?.snapshot() ?? frontmostService.snapshot()
                guard current == target, current.bundleID != "unknown" else {
                    throw ClickExecutionError.targetChanged
                }
            }
            try validate()
            if let io = visionIO { try await io.click(clickPoint, validate) }
            else { try await clickService.click(at: clickPoint, validate: validate) }
            try checkMission(id)
            appendLog("🖱️ clic à (\(String(format: "%.0f", clickPoint.x)), \(String(format: "%.0f", clickPoint.y)))")

            try await Task.sleep(for: .milliseconds(450))
            try checkMission(id)
            phase = .verifying
            appendLog("🔎 vérification post-action…")
            let after: ScreenCapture
            if let io = visionIO { after = try await io.capture(target) }
            else { after = try await captureService.captureFrontmostWindow(matching: target) }
            try checkMission(id)

            let request = VerifyRequest(
                    beforePng: before.png.base64EncodedString(),
                    afterPng: after.png.base64EncodedString(),
                    instruction: instructionSnapshot,
                    deep: false
                )
            let verdict: VerifyResponse
            if let io = visionIO { verdict = try await io.verify(request) }
            else { verdict = try await bridge.verify(request) }
            try checkMission(id)
            appendLog(verdict.humanVerdict)
            phase = verdict.isTaskConfirmed ? .completed(verdict.humanVerdict) : .failed(verdict.humanVerdict)
            // Boucle d'apprentissage : le clic a été exécuté — verdict humain
            // réel reporté sur la ligne de cache (positif, neutre ou négatif).
            // Le serveur historique traite "neutral" comme un échec : ne pas
            // entraîner le cache avec un résultat inconnu.
            if let resolutionID, verdict.outcome != "neutral" {
                if let io = visionIO { await io.feedback(resolutionID, verdict.outcome) }
                else { await bridge.feedback(resolutionId: resolutionID, outcome: verdict.outcome) }
                try checkMission(id)
                pendingResolutionId = nil
            }
            if voiceOriginated && visionIO == nil {
                feedback.speak(verdict.humanVerdict)
            }
        } catch is CancellationError {
            return
        } catch {
            guard id == missionID, !Task.isCancelled else { return }
            appendLog("❌ \(error.localizedDescription)")
            phase = .failed(error.localizedDescription)
        }
    }

    // MARK: - Annulation / reset

    private func runApplicationCommands(_ commands: [ApplicationCommand], fromVoice: Bool) async {
        let id = missionID
        do {
            let sequence = try ApplicationSequence(commands: commands, allowed: applicationMission.openProtectedFamilies)
            let references = Set(commands.compactMap { $0.operation.documentReference })
            var documents: [String: ApplicationDocumentSource] = [:]
            if !references.isEmpty {
                try await documentFolder.restore()
                let catalog = documentFolder.catalog
                for reference in references {
                    documents[reference] = try await Task.detached { try ApplicationDocumentSource.capture(reference: reference, catalog: catalog) }.value
                    try checkMission(id)
                }
            }
            try checkMission(id)
            applicationDocuments = documents
            applicationSequence = sequence
            await runPreparedApplicationSequence(fromVoice: fromVoice)
        } catch is CancellationError { return }
        catch {
            guard id == missionID else { return }
            phase = .failed(error.localizedDescription)
            appendLog(error.localizedDescription)
            if fromVoice { await reportVoiceAndListen(error.localizedDescription) }
        }
    }

    private func executeApplicationCommand(_ command: ApplicationCommand, progress: @escaping (String) -> Void) async throws -> ProcedureProof {
        guard let reference = command.operation.documentReference else {
            return try await applicationMission.run(command, progress: progress)
        }
        guard let source = applicationDocuments[reference] else { throw MissionAgentError.invalidFile }
        try await Task.detached { try source.validate() }.value
        progress("Retrouver et relire \(source.filename) dans TextEdit…")
        let procedure = try await FileNavigationMission.build(file: source.file, runtime: fileDesktopRuntime, diagnostic: progress)
        let receipts = try await procedure.run()
        guard let read = receipts.last?.proof, read.facts["sha256"] == source.sha256 else {
            throw ApplicationActionError.noEvidence("La lecture du document ne correspond pas à la source préparée.")
        }
        try await Task.detached { try source.validate() }.value
        let operation: ApplicationOperation
        switch command.operation {
        case .draftDocument: operation = .draft(source.text)
        case .fillDocument(let label, _): operation = .fill(label: label, text: source.text)
        default: throw DesktopRuntimeError.unsupported
        }
        let result = try await applicationMission.run(.init(app: command.app, operation: operation), progress: progress)
        var facts = result.facts
        facts["source_filename"] = source.filename
        facts["source_sha256"] = source.sha256
        facts["source_read_app"] = "com.apple.TextEdit"
        return .init(summary: "\(source.filename) relu dans TextEdit puis transféré à l'identique dans \(command.app.name). Brouillon prêt à relire.", facts: facts)
    }

    private func runPreparedApplicationSequence(fromVoice: Bool) async {
        guard let sequence = applicationSequence else { return }
        let id = missionID
        desktopMissionActive = true
        desktopReviewPending = false
        phase = .resolving
        stepPlan = sequence.commands.count > 1 ? sequence.commands.map(\.title) : []
        sequence.onProgress = { [weak self, weak sequence] line in
            guard let self, self.missionID == id else { return }
            self.currentStepIndex = min(sequence?.checkpoint ?? 0, max(0, (sequence?.commands.count ?? 1) - 1))
            self.desktopProgress = line
            self.appendLog(line)
        }
        sequence.onCheckpoint = { [weak self] report in
            _ = try? ApplicationSequence.save(report)
            self?.publishAssistantReport()
        }
        defer {
            if id == missionID { desktopMissionActive = false; stepPlan = [] }
            publishAssistantReport()
        }
        do {
            if fromVoice { await startVoiceListening() }
            try checkMission(id)
            _ = try await sequence.run { [weak self] command in
                guard let self else { throw CancellationError() }
                try self.checkMission(id)
                let proof = try await self.executeApplicationCommand(command) { [weak self] line in
                    guard let self, self.missionID == id else { return }
                    self.appendLog(line)
                }
                try await self.applicationProofValidator?(command)
                return proof
            }
            try checkMission(id)
            lastSeconds = sequence.activeSeconds
            if sequence.state == .paused {
                let message = "Mission en pause après \(sequence.checkpoint)/\(sequence.commands.count) étapes. Dis je valide ou reprends pour continuer."
                phase = .completed(message)
                if fromVoice { await presentDesktopResult(message, id: id, followup: "") }
                return
            }
            guard let last = sequence.receipts.last else { throw ProcedureError.invalidPlan }
            let summary = sequence.commands.count == 1 ? last.proof.summary
                : String(format: "Mission terminée : %d/%d étapes vérifiées en %.1f secondes. ", sequence.checkpoint, sequence.commands.count, sequence.activeSeconds) + last.proof.summary
            desktopReviewPending = assistantRequestID == nil || assistantReviewAtEnd || sequence.commands.last?.operation == .pause
            desktopProgress = summary
            phase = .completed(summary)
            appendLog("Vérifié : " + summary)
            if fromVoice { await presentDesktopResult(summary, id: id) }
        } catch is CancellationError { return }
        catch ApplicationActionError.targetChoice(let q) {
            guard id == missionID else { return }
            desktopReviewPending = false
            phase = .awaitingTarget(q.prompt); desktopProgress = q.prompt
            appendLog(q.prompt)
            if fromVoice { await reportVoiceAndListen(q.prompt) }
        }
        catch {
            guard id == missionID else { return }
            let message = sequence.state == .requiresReview
                ? ApplicationSequenceError.reviewRequired(sequence.commands[sequence.checkpoint].title).localizedDescription
                : error.localizedDescription + (sequence.canResume ? " Tu peux dire reprends." : "")
            phase = .failed(message)
            appendLog(message)
            if fromVoice { await reportVoiceAndListen(message) }
        }
    }

    private func runDesktopMission(_ goal: String, fromVoice: Bool) async {
        let id = missionID
        desktopProcedure = nil
        desktopReviewPending = false
        desktopProgress = "Comprendre la demande…"
        desktopMissionActive = true
        defer { if id == missionID { desktopMissionActive = false } }
        phase = .resolving
        do {
            if fromVoice { await startVoiceListening() }
            try checkMission(id)
            let normalized = goal.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "fr_FR"))
            let usesFileCatalog = !normalized.contains("calculatrice") && (!normalized.hasPrefix("pilote ")
                || ["fichier", "document", "planning", "accessibilite"].contains(where: normalized.contains))
            if usesFileCatalog {
                let catalog = usingAudioDemo ? FileMissionCatalog.demo : documentFolder.catalog
                let file = try await FileNavigationMission.chooseFile(goal: goal, catalog: catalog)
                try checkMission(id)
                let procedure: VerifiedProcedure
                if let fileProcedureBuilder { procedure = try await fileProcedureBuilder(file) }
                else { procedure = try await FileNavigationMission.build(file: file, runtime: fileDesktopRuntime) { [weak self] in self?.appendLog($0) } }
                try checkMission(id)
                desktopProcedure = procedure
                if normalized.contains("attends") && normalized.contains("validation") { procedure.requestPause() }
                await runPreparedProcedure(fromVoice: fromVoice)
                return
            }
            if goal.localizedCaseInsensitiveContains("calculatrice"), goal.localizedCaseInsensitiveContains("calcule") {
                let evidence = try await CalculatorMission.run(goal: goal, runtime: desktopRuntime) { [weak self] in self?.appendLog($0) }
                try checkMission(id)
                phase = .completed(evidence)
                desktopReviewPending = true
                desktopProgress = evidence
                if fromVoice { await presentDesktopResult(evidence, id: id) }
                return
            }
            let result = try await DesktopMissionAgent.local(allowedApps: desktopRuntime.allowedBundleIDs)
                .run(goal: goal, io: desktopRuntime.io { [weak self] event in
                    if let scene = event.observation {
                        self?.appendLog("Observation : \(scene.digest)")
                    }
                    self?.appendLog("🧭 \(event.step). \(event.explanation) — \(event.result)")
                })
            try checkMission(id)
            switch result {
            case .completed(let proof): phase = .completed(proof)
            case .needsInput(let question): phase = .failed(question)
            }
            if fromVoice {
                await voice.cancel()
                try checkMission(id)
                feedback.speak("Le pilote général est expérimental. Consulte le résultat affiché.")
            }
        } catch is CancellationError { return }
        catch {
            guard id == missionID else { return }
            if let selection = error as? FileSelectionRequired { pendingFileChoices = selection.filenames }
            phase = .failed(error.localizedDescription)
            appendLog(error.localizedDescription)
            if fromVoice { await reportVoiceAndListen(error.localizedDescription) }
        }
    }

    private func runPreparedProcedure(fromVoice: Bool) async {
        guard let procedure = desktopProcedure else { return }
        let id = missionID
        desktopMissionActive = true
        phase = .resolving
        defer { if id == missionID { desktopMissionActive = false } }
        procedure.onProgress = { [weak self] message in
            guard let self, self.missionID == id else { return }
            self.desktopProgress = message
            self.appendLog(message)
        }
        do {
            if fromVoice { await startVoiceListening() }
            try checkMission(id)
            let receipts = try await procedure.run()
            try checkMission(id)
            guard let last = receipts.last else { throw ProcedureError.invalidPlan }
            if procedure.state == .paused {
                let message = last.proof.summary + " Procédure en pause. Dis je valide pour continuer, ou reprends."
                phase = .completed(message)
                if fromVoice { await presentDesktopResult(message, id: id, followup: "") }
                return
            }
            desktopReviewPending = true
            phase = .completed(last.proof.summary + " Tu peux valider le résultat.")
            if fromVoice { await presentDesktopResult(last.proof.summary, id: id) }
        } catch is CancellationError { return }
        catch {
            guard id == missionID else { return }
            phase = .failed(error.localizedDescription + " Tu peux dire reprends.")
            appendLog(error.localizedDescription)
            if fromVoice { await reportVoiceAndListen(error.localizedDescription + " Tu peux dire reprends.") }
        }
    }

    func resumeDesktopMission(fromVoice: Bool = false, humanValidation: Bool = false) async {
        guard !assistantObserving, canResumeDesktop, !phase.isBusy else { return }
        missionTask?.cancel()
        missionID = UUID()
        let id = missionID
        let task = Task {
            if let sequence = self.applicationSequence, sequence.canResume {
                if humanValidation && sequence.state == .requiresReview {
                    do {
                        if case .click = sequence.commands[sequence.checkpoint].operation,
                           let proof = try? self.applicationMission.reviewLastClick(accepted: true) { self.appendLog(proof.summary) }
                        try sequence.confirmUncertainStep()
                    }
                    catch { self.phase = .failed(error.localizedDescription); return }
                }
                await self.runPreparedApplicationSequence(fromVoice: fromVoice)
            } else { await self.runPreparedProcedure(fromVoice: fromVoice) }
        }
        missionTask = task
        await task.value
        if id == missionID { missionTask = nil }
    }

    func validateDesktopResult() {
        guard desktopReviewPending, !phase.isBusy else { return }
        desktopReviewPending = false
        phase = .completed("Résultat validé par toi.")
        publishAssistantReport()
    }

    func acceptDesktopStepOrResult() async {
        if canValidateDesktopStep { await resumeDesktopMission(humanValidation: true) }
        else { validateDesktopResult() }
    }

    func prepareHumanVoiceTests() async {
        guard !assistantObserving, !phase.isBusy, !phase.isAwaitingConfirmationPhase else { return }
        instruction = "Ouvre les tests vocaux"
        await resolveInstruction()
    }

    func runAudioDemonstration() async {
        guard !assistantObserving, !phase.isBusy, !phase.isAwaitingConfirmationPhase else { return }
        guard let audio = Bundle.main.url(forResource: "demo-navigation-fr", withExtension: "aiff") else {
            phase = .failed("L'audio de démonstration n'est pas présent dans cette version.")
            return
        }
        missionTask?.cancel()
        missionID = UUID()
        let id = missionID
        phase = .resolving
        desktopProgress = "Transcrire l'audio de démonstration sur ce Mac…"
        let task = Task {
            do {
                let text = try await self.audioDemo.transcribe(audio)
                try self.checkMission(id)
                self.appendLog("Audio synthétique transcrit localement : \(text)")
                self.instruction = text
                self.phase = .idle
                self.usingAudioDemo = true
                defer { self.usingAudioDemo = false }
                await self.executeInstruction(fromVoice: false)
            } catch is CancellationError { return }
            catch {
                guard id == self.missionID else { return }
                self.phase = .failed(error.localizedDescription)
                self.appendLog(error.localizedDescription)
            }
        }
        missionTask = task
        await task.value
        if id == missionID { missionTask = nil }
    }

    func runVoiceAcceptance() async {
        guard !assistantObserving, !phase.isBusy, !phase.isAwaitingConfirmationPhase else { return }
        await stopVoiceListening()
        missionTask?.cancel()
        missionID = UUID()
        let id = missionID
        phase = .resolving
        desktopProgress = "Vérifier le parcours vocal sans enregistrer le micro…"
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            let report = await VoiceAcceptanceSuite.run { [weak self] line in
                guard let self, self.missionID == id else { return }
                self.desktopProgress = line
                self.appendLog("Autotest vocal : " + line)
            }
            guard self.missionID == id, !Task.isCancelled else { return }
            do {
                let url = try VoiceAcceptanceSuite.save(report)
                self.appendLog("Rapport du parcours vocal : " + url.path)
                let passed = report.results.filter(\.passed).count
                let message = "\(passed)/\(report.results.count) étapes vocales automatiques réussies."
                self.phase = report.passed ? .completed(message) : .failed(message)
            } catch { self.phase = .failed("Rapport non enregistré : " + error.localizedDescription) }
        }
        missionTask = task
        await task.value
        if missionID == id { missionTask = nil }
    }

    func runApplicationAcceptance() async {
        guard !assistantObserving, !phase.isBusy, !phase.isAwaitingConfirmationPhase else { return }
        await stopVoiceListening()
        missionTask?.cancel()
        missionID = UUID()
        let id = missionID
        phase = .resolving
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            let report = await ApplicationAcceptanceSuite.run { [weak self] line in
                guard let self, self.missionID == id else { return }
                self.desktopProgress = line
                self.appendLog("Autotest apps : " + line)
            }
            guard self.missionID == id, !Task.isCancelled else { return }
            do {
                let url = try ApplicationAcceptanceSuite.save(report)
                self.appendLog("Rapport des applications : " + url.path)
                let message = "\(report.results.filter(\.passed).count)/\(report.results.count) essais des applications réussis."
                self.phase = report.results.allSatisfy(\.passed) ? .completed(message) : .failed(message)
            } catch { self.phase = .failed(error.localizedDescription) }
        }
        missionTask = task
        await task.value
        if missionID == id { missionTask = nil }
    }

    func runFormDocumentAcceptance() async {
        guard !assistantObserving, !phase.isBusy, !phase.isAwaitingConfirmationPhase else { return }
        await stopVoiceListening()
        missionTask?.cancel()
        missionID = UUID()
        let id = missionID
        phase = .resolving
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            let report = await FormDocumentAcceptanceSuite.run { [weak self] line in
                guard let self, self.missionID == id else { return }
                self.desktopProgress = line
                self.appendLog("Autotest formulaires : " + line)
            }
            guard self.missionID == id, !Task.isCancelled else { return }
            do {
                let url = try FormDocumentAcceptanceSuite.save(report)
                self.appendLog("Rapport formulaires et documents : " + url.path)
                let message = "\(report.results.filter(\.passed).count)/\(report.results.count) parcours formulaires et documents réussis."
                self.phase = report.results.allSatisfy(\.passed) ? .completed(message) : .failed(message)
            } catch { self.phase = .failed(error.localizedDescription) }
        }
        missionTask = task
        await task.value
        if missionID == id { missionTask = nil }
    }

    func runVisualClickAcceptance(mode: VisualClickAcceptanceSuite.Mode = .cloud) async {
        guard !assistantObserving, !phase.isBusy, !phase.isAwaitingConfirmationPhase else { return }
        await stopVoiceListening()
        missionTask?.cancel(); missionID = UUID(); let id = missionID
        phase = .resolving
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            let report = await VisualClickAcceptanceSuite.run(mode: mode) { [weak self] line in
                guard let self, self.missionID == id else { return }
                self.desktopProgress = line; self.appendLog((mode == .local || mode == .localIntelligence ? "Vision locale fictive : " : "IA visuelle fictive : ") + line)
            }
            guard self.missionID == id, !Task.isCancelled else { return }
            do {
                let url = try VisualClickAcceptanceSuite.save(report)
                self.appendLog("Rapport IA visuelle : " + url.path)
                let message = "\(report.steps.filter(\.passed).count)/\(report.steps.count) clics fictifs vérifiés " + (mode == .local || mode == .localIntelligence ? "sans IA cloud." : "avec IA visuelle.")
                self.phase = report.steps.allSatisfy(\.passed) ? .completed(message) : .failed(message)
            } catch { self.phase = .failed(error.localizedDescription) }
        }
        missionTask = task; await task.value
        if missionID == id { missionTask = nil }
    }
    func runQwenAcceptance(focused:Bool = false,localOnly:Bool = false) async {
        guard !assistantObserving,!phase.isBusy,!phase.isAwaitingConfirmationPhase else { return }
        await stopVoiceListening()
        missionTask?.cancel();missionID=UUID();let id=missionID;phase = .resolving
        let task=Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let progress: (String)->Void = { [weak self] line in
                    guard let self,self.missionID == id else { return }
                    self.desktopProgress=line;self.appendLog("Banc Qwen : "+line)
                }
                let report=try await (localOnly ? QwenLocalRegressionSuite.run(progress:progress) : QwenAcceptanceSuite.run(focused:focused,progress:progress))
                guard self.missionID == id,!Task.isCancelled else { return }
                let message="\(report.steps.filter(\.passed).count)/\(report.steps.count) étapes vérifiées " + (localOnly ? "sans appel cloud" : "avec Qwen") + "; fenêtres synthétiques, aucun envoi de message."
                self.phase=report.steps.allSatisfy(\.passed) ? .completed(message):.failed(message)
            } catch {
                guard self.missionID == id else { return }
                self.phase = .failed(error.localizedDescription);self.appendLog(error.localizedDescription)
            }
        }
        missionTask=task;await task.value
        if missionID == id { missionTask=nil }
    }
    func runPerceptionAcceptance() async {
        guard !assistantObserving, !phase.isBusy, !phase.isAwaitingConfirmationPhase else { return }
        await stopVoiceListening()
        missionTask?.cancel(); missionID = UUID()
        let id = missionID
        phase = .resolving
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            let report = await PerceptionAcceptanceSuite.run { [weak self] line in
                guard let self, self.missionID == id else { return }
                self.desktopProgress = line; self.appendLog("Lecture et mémoire : " + line)
            }
            guard self.missionID == id, !Task.isCancelled else { return }
            do {
                let url = try PerceptionAcceptanceSuite.save(report)
                self.appendLog("Rapport lecture et mémoire : " + url.path)
                let message = "\(report.steps.filter(\.passed).count)/\(report.steps.count) vérifications de lecture et mémoire réussies."
                self.phase = report.steps.allSatisfy(\.passed) ? .completed(message) : .failed(message)
            } catch { self.phase = .failed("Rapport non enregistré : " + error.localizedDescription) }
        }
        missionTask = task; await task.value
        if missionID == id { missionTask = nil }
    }

    func runMailApplicationAcceptance() async {
        guard !assistantObserving, !phase.isBusy, !phase.isAwaitingConfirmationPhase else { return }
        await stopVoiceListening()
        missionTask?.cancel()
        missionID = UUID()
        let id = missionID
        phase = .resolving
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            let report = await MailApplicationAcceptanceSuite.run { [weak self] line in
                guard let self, self.missionID == id else { return }
                self.desktopProgress = line
                self.appendLog("Autotest messagerie : " + line)
            }
            guard self.missionID == id, !Task.isCancelled else { return }
            do {
                let url = try MailApplicationAcceptanceSuite.save(report)
                self.appendLog("Rapport messagerie synthétique : " + url.path)
                let message = "\(report.results.filter(\.passed).count)/\(report.results.count) essais de messagerie synthétique réussis."
                self.phase = report.results.allSatisfy(\.passed) ? .completed(message) : .failed(message)
            } catch { self.phase = .failed(error.localizedDescription) }
        }
        missionTask = task
        await task.value
        if missionID == id { missionTask = nil }
    }

    func runLongApplicationAcceptance() async {
        guard !assistantObserving, !phase.isBusy, !phase.isAwaitingConfirmationPhase else { return }
        await stopVoiceListening()
        missionTask?.cancel()
        missionID = UUID()
        let id = missionID
        phase = .resolving
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            let report = await LongApplicationAcceptanceSuite.run { [weak self] line in
                guard let self, self.missionID == id else { return }
                self.desktopProgress = line
                self.appendLog("Autotest mission longue : " + line)
            }
            guard self.missionID == id, !Task.isCancelled else { return }
            do {
                let url = try LongApplicationAcceptanceSuite.save(report)
                self.appendLog("Rapport mission longue : " + url.path)
                let message = report.passed ? String(format: "64/64 étapes, trois reprises réussies en %.1f secondes.", report.sequence?.activeSeconds ?? 0)
                    : "Mission longue interrompue : " + (report.failure ?? "preuve absente")
                self.phase = report.passed ? .completed(message) : .failed(message)
            } catch { self.phase = .failed(error.localizedDescription) }
        }
        missionTask = task
        await task.value
        if missionID == id { missionTask = nil }
    }

    private func presentDesktopResult(_ evidence: String, id: UUID, followup: String = "Dis je valide, ou donne une autre consigne.") async {
        await voice.cancel()
        guard id == missionID, !Task.isCancelled else { return }
        lastVoiceResponseMissionID = id
        await feedback.speakAndWait(evidence + " " + followup)
        guard id == missionID, !Task.isCancelled else { return }
        desktopMissionActive = false
        await startVoiceListening()
    }

    private func runDocumentMission(_ goal: String, fromVoice: Bool) async {
        let id = missionID
        let continuing = documentReviewPending || documentClarification != nil
        if !continuing { documentUsesCloud = false }
        if goal.lowercased().hasPrefix("mission cloud ") { documentUsesCloud = true }
        let effectiveGoal = documentClarification.map { "Demande initiale : \($0)\nPrécision utilisateur : \(goal)" } ?? goal
        documentClarification = nil
        pendingFileChoices = nil
        documentMissionActive = true
        documentReviewPending = false
        phase = .resolving
        documentRuntime.onProgress = { [weak self] message in self?.appendLog("🧠 \(message)") }
        defer { if id == missionID { documentMissionActive = false } }
        do {
            if fromVoice { await startVoiceListening() }
            try checkMission(id)
            let useCloud = documentUsesCloud
            let agent = useCloud ? OpenRouterMissionPlanner().agent() : LocalMissionAgent()
            appendLog(useCloud ? "Planificateur cloud : objectif et documents de cette mission transmis à OpenRouter." : "Planificateur Apple local.")
            let result = try await agent.run(goal: effectiveGoal, io: documentRuntime.io())
            try checkMission(id)
            let message: String
            switch result {
            case .completed(let evidence):
                documentReviewPending = true
                message = "Document prêt et relu dans TextEdit. \(evidence) Dis je valide, ou dicte une correction."
                phase = .completed(message)
            case .needsInput(let question):
                documentClarification = effectiveGoal + "\nQuestion : " + question
                message = question
                phase = .failed(question)
            }
            appendLog(message)
            if fromVoice {
                await voice.cancel()
                try checkMission(id)
                lastVoiceResponseMissionID = id
                await feedback.speakAndWait(message)
                try checkMission(id)
                documentMissionActive = false
                await startVoiceListening()
            }
        } catch is CancellationError { return }
        catch {
            guard id == missionID else { return }
            phase = .failed(error.localizedDescription)
            appendLog("Mission interrompue : \(error.localizedDescription)")
            if fromVoice { await reportVoiceAndListen(error.localizedDescription) }
        }
    }

    func cancel() {
        armsGeneration += 1   // D34 : un « stop » arrête aussi les bras d'une IA dans une app confiée
        assistantAcceptance?.cancel()
        applicationSequence?.requestPause()
        applicationSequence?.pauseTargetChoice()
        applicationMission.cancel()
        desktopRuntime.cancel()
        fileDesktopRuntime.cancel()
        desktopMissionActive = false
        desktopReviewPending = false
        desktopProgress = "Action arrêtée. Une procédure interrompue peut être reprise."
        documentMissionActive = false
        documentReviewPending = false
        documentClarification = nil
        pendingFileChoices = nil
        missionID = UUID()
        missionTask?.cancel()
        missionTask = nil
        // Boucle d'apprentissage : une résolution confirmée par l'humain mais
        // abandonnée = signal négatif explicite (mauvais élément proposé).
        pendingResolutionId = nil
        // Multi-étapes : vider le plan AVANT de reset — la boucle for de
        // resolveInstruction teste stepPlan à chaque itération pour s'arrêter.
        stepPlan = []
        phase = .idle
        beforeCapture = nil
        publishAssistantReport(cancelled: true)
    }

    // MARK: - Passerelle assistant : le même pilote et les mêmes preuves

    var canStartAssistantMission: Bool {
        !assistantObserving && !armsBusy && !phase.isBusy && !phase.isAwaitingConfirmationPhase
            && !documentMissionActive && !desktopMissionActive && !desktopReviewPending
            && !documentReviewPending && !canResumeDesktop
    }

    func makeAssistantAdapter() -> AssistantEngineAdapter {
        .init(status: { [weak self] in
            guard let self else { throw CancellationError() }
            return .object(["busy": .bool(self.phase.isBusy || self.assistantObserving),
                            "review_pending": .bool(self.desktopReviewPending || self.documentReviewPending || self.canResumeDesktop || self.phase.isAwaitingConfirmationPhase),
                            "progress": .string(self.desktopProgress)])
        }, canStart: { [weak self] in self?.canStartAssistantMission == true },
        observe: { [weak self] app in
            guard let self, !self.assistantObserving, !self.phase.isBusy, !self.desktopMissionActive, !self.documentMissionActive else {
                throw AssistantBridgeError(code: "busy", message: "Une action est en cours. Lis son rapport avant d'observer à nouveau.")
            }
            self.assistantObserving = true
            defer { self.assistantObserving = false }
            // Une IA pilote depuis SA fenêtre (Claude Code, Yukkai…) : l'app visée n'est jamais
            // au premier plan. La ramener si elle tourne déjà (comme le fait un geste) ; ne
            // jamais la lancer pour une simple lecture.
            if NSWorkspace.shared.frontmostApplication?.bundleIdentifier != app.bundleID {
                guard let running = NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID).first(where: { !$0.isTerminated }) else {
                    throw AssistantBridgeError(code: "not_running", message: "\(app.name) n'est pas ouverte. Ouvre-la d'abord : act {app: \"\(app.rawValue)\", action: \"open\"}.")
                }
                // activate() seul est ignoré depuis l'arrière-plan (macOS 14+) : même voie que le
                // moteur pour ses gestes — app déjà lancée, donc aucun nouveau lancement.
                NSApp.yieldActivation(toApplicationWithBundleIdentifier: app.bundleID)
                if let url = running.bundleURL {
                    let config = NSWorkspace.OpenConfiguration(); config.activates = true
                    _ = try? await NSWorkspace.shared.openApplication(at: url, configuration: config)
                }
                running.activate(options: [])
                for _ in 0..<30 where NSWorkspace.shared.frontmostApplication?.bundleIdentifier != app.bundleID {
                    try await Task.sleep(for: .milliseconds(100))
                }
                guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier == app.bundleID else {
                    throw AssistantBridgeError(code: "not_frontmost", message: "\(app.name) n'a pas pu passer au premier plan. Ouvre-la : act {app: \"\(app.rawValue)\", action: \"open\"}.")
                }
            }
            return try await self.applicationMission.snapshot(app)
        }, start: { [weak self] id, commands, review, sink in
            guard let self, self.canStartAssistantMission else { throw AssistantBridgeError(code: "busy", message: "Une mission ou une revue est déjà en cours.") }
            self.assistantRequestID = id; self.assistantReviewAtEnd = review; self.assistantReportSink = sink
            self.applicationSequence = nil; self.applicationDocuments = [:]; self.desktopProcedure = nil
            self.missionID = UUID()
            let generation = self.missionID
            // Admission synchrone AVANT la première suspension (documents inclus).
            self.phase = .resolving; self.desktopMissionActive = true
            self.desktopProgress = "Mission confiée par l'assistant : \(commands.count) actions."
            self.appendLog(self.desktopProgress)
            self.publishAssistantReport()
            // l'IA pilote depuis sa fenêtre : son app peut repasser devant pendant le geste
            self.applicationMission.assistantDriven = true
            self.applicationMission.onForegroundRegained = { [weak self] in
                self?.appendLog("L'app de l'IA est passée devant : fenêtre d'origine réactivée, contrôle relu avant le geste.")
            }
            let task = Task { [weak self] in
                guard let self else { return }
                await self.runApplicationCommands(commands, fromVoice: false)
                self.applicationMission.assistantDriven = false
                if self.missionID == generation { self.desktopMissionActive = false; self.missionTask = nil }
                self.publishAssistantReport()
            }
            self.missionTask = task
        }, cancel: { [weak self] id in
            guard let self, self.assistantRequestID == id else { throw AssistantBridgeError(code: "not_current", message: "Cette mission ne possède plus le pilote. Aucune autre mission n'a été arrêtée.") }
            self.cancel()
            // L'arrêt libère la mission, sans autoriser une reprise par le plug-in.
            self.applicationSequence = nil; self.applicationDocuments = [:]
            self.assistantRequestID = nil; self.assistantReportSink = nil
        }, pin: { [weak self] app, label, reference in
            self?.applicationMission.pin(app, label: label, reference: reference)
        }, confirmObserved: { [weak self] evidence in
            guard let self, !self.phase.isBusy, self.assistantRequestID != nil,
                  let sequence = self.applicationSequence, sequence.state == .requiresReview,
                  (try? sequence.confirmByObservedEffect(evidence)) != nil else { return false }
            self.desktopReviewPending = false
            self.phase = .completed(evidence)
            self.appendLog("Assistant : " + evidence)
            self.publishAssistantReport()
            return true
        }, currentApp: { [weak self] in self?.applicationMission.current },
        speak: { [weak self] text in
            self?.appendLog("🤝 IA : « \(text) »")
            self?.feedback.speak(text)
        }, voiceFamilies: { [weak self] in self?.protectedGate.voiceFamilies ?? [] },
        mentionsContact: { [weak self] text in self?.mentionsContact(text) ?? false },
        installedApps: { [weak self] in self?.installedMacApps() ?? [] },
        anyObserve: { [weak self] app in
            guard let self else { throw DesktopRuntimeError.outsideScope }
            return try self.arms(for: app).observe()
        },
        anyPerform: { [weak self] app, gesture, pinned in
            guard let self else { return .refused("unsupported", "VoiceAction s'arrête.") }
            self.armsBusy = true
            defer { self.armsBusy = false }
            let outcome = await self.arms(for: app).perform(gesture, pinned: pinned)
            // le journal ne garde ni nom de contrôle ni texte : le geste, l'app, l'état
            self.appendLog("🤝 IA dans \(ProtectedGestures.visible(app.name)) : \(Self.gestureKind(gesture)) — \(outcome.state)\(outcome.reason.map { " (\($0))" } ?? "").")
            return outcome
        },
        entrustedApps: { Self.entrustedApps() },
        armsGeneration: { [weak self] in self?.armsGeneration ?? 0 },
        stopArms: { [weak self] in self?.armsGeneration += 1 },
        startDiscovery: { [weak self] app in self?.startDiscovery(app, by: "à ta demande, relayée par l'IA", fromAI: true) ?? .init(code: "unavailable", message: "VoiceAction s'arrête.") },
        discoveryRunning: { [weak self] in self?.discoveryRunning ?? false },
        captureWindow: { bundle, frame in try await ScreenCaptureService().captureWindow(bundleID: bundle, frame: frame) })
    }

    /// Le genre d'un geste des bras, pour le journal.
    static func gestureKind(_ gesture: AnyAppArms.Gesture) -> String {
        switch gesture {
        case .open: "ouvrir"; case .click: "clic"; case .fill: "écrire"; case .dismiss: "Échap"
        case .scrollDown, .scrollUp: "défiler"; case .menu: "commande de menu"
        }
    }

    /// D34 : les apps confiées par la personne — ajoutées à la main dans Apprentissage, ou par « Explorer avec Ana ».
    static func entrustedApps(store: LearningStore = LearningStore()) -> Set<String> {
        Set(store.userTargets().filter { $0.kind == .app }.map(\.address))
    }

    /// Un geste des bras en cours : aucune autre mission ne démarre en même temps.
    private(set) var armsBusy = false
    /// Change à chaque arrêt (voix, bouton, IA) : un rejeu ou un geste des bras s'arrête avant le geste suivant.
    private(set) var armsGeneration = 0

    // MARK: D34 : les bras pour n'importe quelle app installée

    private var anyArms: [String: AnyAppArms] = [:]
    private var installedCache: (date: Date, apps: [MacApp])?
    /// Les apps installées (relues au plus toutes les minutes).
    func installedMacApps() -> [MacApp] {
        if let cache = installedCache, Date().timeIntervalSince(cache.date) < 60 { return cache.apps }
        let apps = MacAppDirectory.installed()
        installedCache = (Date(), apps)
        return apps
    }
    private func arms(for app: MacApp) -> AnyAppArms {
        if let arms = anyArms[app.bundleID] { return arms }
        let arms = AnyAppArms(app: app)
        // D37 : une étape d'achat (« Ajouter au panier ») attend le « oui » d'Alex à la voix
        arms.confirm = { [weak self] question in await self?.protectedGate.confirmByVoice(question, what: "Étape d'achat") ?? false }
        anyArms[app.bundleID] = arms
        return arms
    }

    /// D34 : « Explorer avec Ana » — confier l'exploration d'une app à l'IA qui écoute (Ana, avec l'IA locale). Rend la
    /// phrase à montrer si ce n'est pas possible, sinon rien.
    /// D34/D35 : « Explorer avec Ana » — un seul clic fait tout : l'app est confiée (« Retirer » la reprend), le banc
    /// découverte essaie ses gestes sans risque, remet l'app comme avant et range ce qu'il prouve ; à la fin, si Ana écoute,
    /// elle prend la suite (jamais en même temps que le banc). Rend la phrase à montrer.
    func exploreWithAna(_ app: MacApp) -> String {
        guard AnyAppArms.mayPilot(app.bundleID) else {
            return "Cette app n'est jamais pilotée par une IA (Finder, terminal, réglages, mots de passe, disque, achats, code, autres IA)."
        }
        if let problem = startDiscovery(app, by: "par toi", entrust: true) { return problem.message }
        let name = ProtectedGestures.visible(app.name)
        let listening = assistantConnected && assistantCoordinator?.isListening == true
        return "Banc découverte lancé sur \(name) : il essaie les gestes sans risque, remet l'app comme avant et range ce qu'il prouve. "
            + (listening ? "L'IA branchée sur la porte prendra la suite à la fin." : "Aucune IA n'écoute la porte : le banc tourne seul, ses gestes prouvés serviront ensuite.")
    }

    /// D35 : le banc découverte, lancé par la personne (bouton, ou sa voix relayée par Ana pendant qu'elle est là). Rend la
    /// raison d'un refus, sinon rien ; le rapport arrive à la fin (journal, fichier, fenêtre).
    func startDiscovery(_ app: MacApp, by who: String, entrust: Bool = false, fromAI: Bool = false) -> AssistantBridgeError? {
        guard AnyAppArms.mayPilot(app.bundleID) else { return .init(code: "app_forbidden", message: "Cette app n'est jamais pilotée par une IA.") }
        guard !AnyAppArms.isMessaging(app.bundleID), !LearningCategory.menusOnlyApps.contains(app.bundleID) else {
            return .init(code: "messaging_read_only", message: "Une messagerie n'est jamais mise devant par le banc : une discussion serait marquée comme lue.")
        }
        // les tests ne lancent jamais un vrai banc sur le Mac (le banc est éprouvé avec une fausse app)
        guard !RunContext.underTests else { return .init(code: "unavailable", message: "Pas de banc réel pendant les tests.") }
        guard !discoveryRunning, !LearningCampaign.isRunning, LearningBench.current == nil, canStartAssistantMission,
              assistantCoordinator?.isIdle != false else {
            return .init(code: "busy", message: "VoiceAction est occupée : réessaie dans un instant.")
        }
        // une IA ne lance le banc que si la personne est là (elle a tapé ou cliqué il y a moins d'une minute) : jamais la nuit seule
        if fromAI, Self.secondsSinceHumanInput() > 60 {
            return .init(code: "human_absent", message: "Personne n'est au Mac : le banc découverte ne se lance pas sans toi.")
        }
        let known = SupportedApplication.allCases.first { $0.bundleID == app.bundleID }
        if entrust, known == nil {
            let store = LearningStore()
            let id = LearningTarget.app(app).id
            if !store.userTargets().contains(where: { $0.id == id }) {
                try? store.saveUserTargets(store.userTargets() + [LearningTarget.app(app, addedByUser: true)])
            }
        }
        discoveryRunning = true; armsBusy = true
        let generation = armsGeneration
        let arms = arms(for: app)
        let wasRunning = !NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID).isEmpty
        let name = ProtectedGestures.visible(app.name)
        appendLog("🔎 Banc découverte de \(name), lancé \(who). « Arrêter l'action », ta voix, une frappe ou un clic l'arrêtent.")
        // D37 : un banc demandé par une IA attend en plus le « oui » d'Alex à la voix (dit en entier, entendu par
        // VoiceAction elle-même, aucun autre son pendant l'écoute) ; sans lui, rien ne se lance
        // les gestes du banc lui-même ne comptent pas comme une frappe de la personne
        var lastGesture = Date()
        var humanTook = false
        let environment = DiscoveryBench.Environment(
            perform: { gesture, pinned in
                let outcome = await arms.perform(gesture, pinned: pinned)
                lastGesture = Date()
                return outcome
            },
            observe: { try arms.observe() },
            menus: { only in AnyAppArms.menuEntries(bundleID: app.bundleID, only: only) },
            interruption: { [weak self] in
                guard let self else { return "VoiceAction s'arrête" }
                if self.armsGeneration != generation { return "arrêté par toi (stop)" }
                let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""
                if front != app.bundleID { humanTook = true; return "une autre app est passée devant (toi, ou une commande qui ouvre une autre app)" }
                if Date().addingTimeInterval(-Self.secondsSinceHumanInput()) > lastGesture.addingTimeInterval(0.4) {
                    humanTook = true
                    return "tu as tapé ou cliqué : je te laisse la main"
                }
                return nil
            })
        let bench = DiscoveryBench(app: app, store: ActionListStore(), environment: environment, isPersonal: mentionsContact)
        Task { @MainActor [weak self] in
            if fromAI {
                let agreed = await self?.protectedGate.confirmByVoice(GuardRules.aiBenchQuestion(name), what: "Banc découverte demandé par une IA") ?? false
                guard agreed, let self, self.armsGeneration == generation else {
                    self?.discoveryRunning = false; self?.armsBusy = false
                    let why = self?.protectedGate.voiceRefusal ?? "pas de « oui » entendu"
                    self?.appendLog("🔎 Banc découverte de \(name) : pas lancé, \(why)")
                    NotificationCenter.default.post(name: DiscoveryBench.finished, object: nil, userInfo: ["summary": "Banc découverte de \(name) pas lancé : \(why)", "file": ""])
                    return
                }
                // relecture à froid du 06/12 : un geste d'Alex PENDANT la question arrêtait le banc dès son départ
                lastGesture = Date()
            }
            let report = await bench.run()
            // l'app ouverte pour le banc n'est refermée que si tout s'est bien passé et que la personne n'y a pas touché
            if !wasRunning, report.stoppedBecause == nil, report.restored, !humanTook {
                NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID).first?.terminate()
            }
            guard let self else { return }
            self.discoveryRunning = false; self.armsBusy = false
            // le journal ne garde que des nombres (les noms des gestes sont dans le rapport, dossier privé)
            self.appendLog("🔎 Banc découverte de \(name) : \(report.proven.count) gestes prouvés et rangés, \(report.unproven.count) sans effet, remise comme avant : \(report.restored ? "oui" : "non")\(report.stoppedBecause == nil ? "" : " ; arrêté avant la fin").")
            let file = DiscoveryBench.save(report, app: app)
            // Ana prend la suite seulement après un banc complet (jamais après un « stop »), et jamais en même temps
            if report.stoppedBecause == nil, report.restored, self.assistantConnected, let coordinator = self.assistantCoordinator, coordinator.isListening {
                coordinator.relay("Explore l'app \(name) : le banc découverte a prouvé \(report.proven.count) gestes (voir sa liste) ; découvre la suite, sans rien envoyer, acheter ni supprimer.",
                                  app: known, bundle: known == nil ? app.bundleID : nil, kind: "explore")
            }
            NotificationCenter.default.post(name: DiscoveryBench.finished, object: nil, userInfo: ["summary": report.summary, "file": file?.path ?? ""])
        }
        return nil
    }

    /// Le temps depuis la dernière frappe ou le dernier clic de la personne (clavier et souris physiques). Revue de sécurité
    /// du 06/12 : les gestes simulés par VoiceAction elle-même passent aussi par ce compteur ; un événement arrivé pendant
    /// l'un d'eux ne prouve pas qu'Alex est là.
    static func secondsSinceHumanInput() -> TimeInterval {
        let seconds = [CGEventType.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]
            .map { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: $0) }.min() ?? .infinity
        return SyntheticInput.humanSeconds(lastEventSecondsAgo: seconds)
    }

    /// Un banc découverte tourne (une seule fois à la fois).
    private(set) var discoveryRunning = false

    private func publishAssistantReport(cancelled: Bool = false) {
        guard let id = assistantRequestID, let sink = assistantReportSink else { return }
        var report: [String: AssistantJSON] = ["request_id": .string(id), "state": .string(cancelled ? "cancelled" : (applicationSequenceReport?.state ?? (phase.isBusy ? "preparing" : "failed"))),
            "busy": .bool(!cancelled && phase.isBusy),
            "requires_human": .bool(!cancelled && (desktopReviewPending || canResumeDesktop)),
            "progress": .string(desktopProgress)]
        if let sequence = applicationSequenceReport, let encoded = try? AssistantJSON.encoded(sequence) { report["sequence"] = encoded }
        if case .failed(let message) = phase { report["error"] = .string(message) }
        sink(.object(report))
    }

    func toggleAssistantConnection() {
        if assistantConnected { disconnectAssistant(); return }
        // au démarrage, laisser VoiceAction rendre le premier plan avant la 1re consigne (Lia, 28/11)
        let coordinator = AssistantCoordinator(adapter: makeAssistantAdapter(), warmUp: 2.5)
        coordinator.activate()
        let server = AssistantSocketServer { request in await coordinator.handle(request) }
        do {
            try server.start()
            assistantCoordinator = coordinator; assistantServer = server
            assistantConnected = true
            assistantConnectionMessage = "Assistant connecté sur ce Mac"
            appendLog("Connexion assistant activée. Les outils autorisés peuvent lire la fenêtre cible et confier des actions à VoiceAction.")
        } catch {
            coordinator.deactivate()
            assistantConnectionMessage = error.localizedDescription
            appendLog("Connexion assistant : " + error.localizedDescription)
        }
    }

    func disconnectAssistant() {
        assistantCoordinator?.deactivate(); assistantServer?.stop()
        if assistantRequestID != nil {
            cancel(); applicationSequence = nil; applicationDocuments = [:]
            assistantRequestID = nil; assistantReportSink = nil
        }
        assistantCoordinator = nil; assistantServer = nil; assistantConnected = false
        assistantConnectionMessage = "Assistant déconnecté"
    }

    func runAssistantAcceptance() async {
        guard canStartAssistantMission else { return }
        phase = .resolving; missionID = UUID()
        let id = missionID
        let suite = AssistantAcceptanceSuite(); assistantAcceptance = suite
        let task = Task {
            do {
                let report = try await suite.run { [weak self] line in
                    guard let self, self.missionID == id else { return }
                    self.desktopProgress = line; self.appendLog(line)
                }
                try self.checkMission(id)
                let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("VoiceAction/Diagnostics")
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                try encoder.encode(report).write(to: folder.appendingPathComponent("assistant-acceptance-latest.json"), options: .atomic)
                let results = report.object?["results"]?.array ?? []
                let successes = results.filter { $0.object?["passed"]?.bool == true }.count
                guard !results.isEmpty, successes == results.count else { throw AssistantBridgeError.invalid("Connexion assistant : \(successes)/\(results.count) contrôles réussis. Détail dans le journal et le rapport.") }
                self.phase = .completed("Connexion assistant : \(successes)/\(results.count) contrôles réels réussis.")
            } catch is CancellationError { return }
            catch { if self.missionID == id { self.phase = .failed(error.localizedDescription); self.appendLog(error.localizedDescription) } }
        }
        missionTask = task
        await task.value
        if missionID == id { missionTask = nil; assistantAcceptance = nil }
    }

    func resetForNewAction() {
        cancel()
        applicationSequence = nil
        applicationDocuments = [:]
        stepPlan = []
        currentStepIndex = 0
        phase = .idle
        beforeCapture = nil
        instruction = ""
        // Re-snapshot : l'app active a probablement changé depuis.
        snapshotFrontmost()
    }

    private func cancelIfNeeded() {
        switch phase {
        case .completed, .failed:
            beforeCapture = nil
        default:
            break
        }
    }

    // MARK: - Réglages

    func openScreenRecordingSettings() {
        openSettingsPane("Privacy_ScreenCapture")
    }

    func openAccessibilitySettings() {
        openSettingsPane("Privacy_Accessibility")
    }

    private func openSettingsPane(_ anchor: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - Log

    func appendLog(_ line: String) {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        let stamped = "[\(formatter.string(from: Date()))] \(line)"
        logLines.append(stamped)
        if logLines.count > 40 {
            logLines.removeFirst(logLines.count - 40)
        }
        if visionIO == nil { writeLogToDisk(stamped) }
    }

    /// Journal sur disque : la popover peut être fermée ou l'app crasher —
    /// le diagnostic ne doit jamais dépendre de l'affichage (piège 18-19/09).
    private func writeLogToDisk(_ line: String) {
        let dir = RunContext.underTests
            ? FileManager.default.temporaryDirectory.appendingPathComponent("VoiceAction-tests-log", isDirectory: true)
            : FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/VoiceAction", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("app.log")
        if let handle = try? FileHandle(forWritingTo: url) {
            _ = try? handle.seekToEnd()
            _ = try? handle.write(contentsOf: Data((line + "\n").utf8))
            try? handle.close()
        } else {
            try? (line + "\n").write(to: url, atomically: true, encoding: .utf8)
        }
    }
}
