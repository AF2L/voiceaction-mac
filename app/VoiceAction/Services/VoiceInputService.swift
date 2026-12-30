//
//  VoiceInputService.swift
//  VoiceAction
//
//  Transcription vocale via SFSpeechRecognizer (API Apple legacy).
//
//  Décision 19/09/2026 (leçon VoiceType) : la nouvelle API SpeechAnalyzer
//  restait bloquée en « Préparation du micro » (téléchargement d'assets
//  on-device jamais terminé). L'API legacy SFSpeechRecognizer est dépréciée
//  dans le SDK 26.5 mais PLEINEMENT FONCTIONNELLE — preuve : VoiceType
//  (com.voicetype.app) l'utilise en production sur cette machine.
//
//  Recette reprise de VoiceType/VoiceEngine.swift (prouvée) :
//    - AVAudioEngine tap (buffer 4096) → SFSpeechAudioBufferRecognitionRequest
//    - format = node.outputFormat(forBus: 0) — PAS un format converti
//    - shouldReportPartialResults + taskHint .dictation + addsPunctuation
//    - reconnaissance locale obligatoire ; pas de repli réseau silencieux
//    - erreurs de fermeture ignorées seulement pendant la finalisation ;
//      une erreur pendant l'écoute est remontée à l'orchestrateur
//  Garde-fous macOS 26 conservés : toute closure système est @Sendable et
//  ne capture jamais self directement (ponts Sendable dédiés).
//
//  Limite connue : un segment Apple dure max ~60 s — nos consignes sont
//  courtes et la détection de silence arrête l'écoute bien avant.
//
//  Ce service ne fait que transcrire : il rend du texte, l'orchestration
//  (ActionEngineStore) décide quoi en faire.
//

import AVFoundation
import Foundation
import Observation
import Speech

// MARK: - Ponts Sendable (garde-fou macOS 26)

/// Transport du tampon audio vers la requête de reconnaissance.
/// Justification @unchecked : `SFSpeechAudioBufferRecognitionRequest.append(_:)`
/// est conçu par Apple pour être appelé depuis le tap audio (thread temps-réel) ;
/// c'est le pattern officiel, prouvé en production par VoiceType.
private final class RequestBox: @unchecked Sendable {
    private let request: SFSpeechAudioBufferRecognitionRequest
    private let level: @MainActor (Float) -> Void
    init(_ request: SFSpeechAudioBufferRecognitionRequest, level: @MainActor @escaping (Float) -> Void) {
        self.request = request
        self.level = level
    }
    func append(_ buffer: AVAudioPCMBuffer) {
        request.append(buffer)
        guard let channel = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return }
        var energy: Float = 0
        for index in 0..<Int(buffer.frameLength) { energy += channel[index] * channel[index] }
        let rms = sqrt(energy / Float(buffer.frameLength))
        Task { @MainActor [level] in level(rms) }
    }
}

/// Publication des résultats vers le MainActor sans capturer `self`.
/// Justification @unchecked : la propriété est une closure @MainActor immuable,
/// appelée exclusivement via `Task { @MainActor }` — aucune donnée mutable partagée.
private final class ResultBridge: @unchecked Sendable {
    let publish: @MainActor (String?, Bool, Error?) -> Void
    init(publish: @MainActor @escaping (String?, Bool, Error?) -> Void) {
        self.publish = publish
    }
}

// MARK: - Service

@MainActor
@Observable
final class VoiceInputService {
    /// Langue de reconnaissance choisie dans le menu 🎙️ (« fr-FR » ou « en-US »).
    static let recognitionLocaleKey = "voiceRecognitionLocale"
    static var recognitionLocale: String { UserDefaults.standard.string(forKey: recognitionLocaleKey) ?? "fr-FR" }


    // MARK: Phases

    enum VoicePhase: Equatable {
        case idle
        case requestingPermission
        case listening
        case finishing
    }

    // MARK: État observable

    private(set) var phase: VoicePhase = .idle
    private(set) var partialText: String = ""
    private(set) var lastError: String?
    private(set) var inputLevel: Float = 0
    private(set) var receivedAudio = false
    var contextualStrings: [String] = []
    var onDiagnostic: ((String) -> Void)?

    // MARK: Détection de fin de parole (demande produit 19/09)

    /// Dernière modification du texte ; la fin de phrase tient aussi compte
    /// du signal micro pour ne pas couper pendant un retard de transcription.
    private(set) var lastResultAt: Date?
    var onSilenceEnd: (() async -> Void)?
    var onPartialText: ((String) -> Void)?
    private var watchdogTask: Task<Void, Never>?

    // MARK: État interne

    private var audioEngine: AVAudioEngine?
    private var sessionID = UUID()
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var utterance = VoiceUtterance()
    private var finalResultReceived = false
    private var replayTask: Task<Void, Never>?
    private var audioConfigurationObserver: NSObjectProtocol?
    private let io: VoiceInputIO?

    init(io: VoiceInputIO? = nil) { self.io = io }

    // MARK: API publique

    /// Ouvre l'écoute : permissions → micro → reconnaissance live.
    func start(replaying audioFile: URL? = nil) async {
        guard phase == .idle else { return }
        partialText = ""
        utterance = VoiceUtterance()
        finalResultReceived = false
        inputLevel = 0
        receivedAudio = false
        lastError = nil
        lastResultAt = nil
        sessionID = UUID()
        let id = sessionID

        // 1. Permission Reconnaissance vocale (TCC) — d'abord, comme VoiceType.
        phase = .requestingPermission
        if let io {
            let error = await io.authorize()
            guard id == sessionID, phase == .requestingPermission else { return }
            if let error { lastError = error; phase = .idle; return }
            do {
                phase = .listening
                try io.begin(contextualStrings) { [weak self] event in
                    guard let self, self.sessionID == id, self.phase == .listening || self.phase == .finishing else { return }
                    switch event {
                    case .audio(let rms): self.handleAudio(rms)
                    case .transcript(let text, let final): self.handleRecognizerResult(text: text, final: final, error: nil)
                    case .failure(let domain, let code, let message):
                        self.handleRecognizerResult(text: nil, final: false,
                            error: NSError(domain: domain, code: code, userInfo: [NSLocalizedDescriptionKey: message]))
                    }
                }
                armWatchdog(id: id)
            } catch { lastError = error.localizedDescription; await teardown(); phase = .idle }
            return
        }
        let speechGranted = await Self.requestSpeechPermission()
        guard id == sessionID, phase == .requestingPermission else { return }
        guard speechGranted else {
            lastError = "Reconnaissance vocale refusée — Réglages Système › Confidentialité › Reconnaissance vocale."
            phase = .idle
            return
        }

        // 2. Permission micro (TCC).
        let micGranted = audioFile != nil ? true : await Self.requestMicrophonePermission()
        guard id == sessionID, phase == .requestingPermission else { return }
        guard micGranted else {
            lastError = "Micro refusé — Réglages Système › Confidentialité › Micro."
            phase = .idle
            return
        }

        // 3. Recognizer dans la langue choisie (menu 🎙️ › Langue de la voix ; fr-FR par
        // défaut), sinon locale courante, puis défaut système. Les commandes anglaises sont
        // traduites ensuite (EnglishCommand) : la langue de l'écran ne compte pas.
        if let chosen = SFSpeechRecognizer(locale: Locale(identifier: Self.recognitionLocale)) {
            recognizerInstance = chosen
        } else if let current = SFSpeechRecognizer() {
            recognizerInstance = current
        } else {
            lastError = "Aucun moteur de reconnaissance vocale disponible."
            phase = .idle
            return
        }
        guard recognizerInstance?.supportsOnDeviceRecognition == true else {
            lastError = Self.recognitionLocale == "fr-FR" ? "La reconnaissance vocale locale française n'est pas disponible sur ce Mac." : "La reconnaissance vocale locale anglaise n'est pas disponible sur ce Mac (Réglages Système › Clavier › Dictée : ajouter l'anglais)."
            phase = .idle
            return
        }
        guard recognizerInstance?.isAvailable == true else {
            lastError = "Le moteur vocal est temporairement indisponible. Réessaie dans un instant."
            phase = .idle
            return
        }

        // 4. Moteur audio + tap micro (recette VoiceType : format hardware direct).
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.taskHint = .dictation
        request.addsPunctuation = true
        request.requiresOnDeviceRecognition = true
        request.contextualStrings = contextualStrings
        recognitionRequest = request
        let requestBox = RequestBox(request) { [weak self] rms in
            guard let self, self.sessionID == id, self.phase == .listening else { return }
            self.handleAudio(rms)
        }

        // Pont des résultats : le callback Apple arrive sur une queue arbitraire.
        let bridge = ResultBridge { [weak self] text, final, error in
            guard let self, self.sessionID == id, self.phase == .listening || self.phase == .finishing else { return }
            self.handleRecognizerResult(text: text, final: final, error: error)
        }

        recognitionTask = recognizerInstance?.recognitionTask(with: request) { result, error in
            let text = result?.bestTranscription.formattedString
            let final = result?.isFinal == true
            Task { @MainActor in
                bridge.publish(text, final, error)
            }
        }

        do {
            phase = .listening
            if let audioFile {
                let file = try AVAudioFile(forReading: audioFile)
                guard file.length > 0, file.processingFormat.sampleRate > 0 else {
                    throw MissionAgentError.unverified("Le fichier audio de test est vide ou illisible.")
                }
                replayTask = Task { @MainActor [weak self] in
                    do {
                        while !Task.isCancelled, let self, self.sessionID == id, self.phase == .listening {
                            let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 4096)!
                            if file.framePosition < file.length { try file.read(into: buffer) }
                            else {
                                buffer.frameLength = 4096
                                if let channels = buffer.floatChannelData {
                                    for channel in 0..<Int(buffer.format.channelCount) {
                                        channels[channel].initialize(repeating: 0, count: Int(buffer.frameLength))
                                    }
                                }
                            }
                            requestBox.append(buffer)
                            try await Task.sleep(for: .seconds(Double(buffer.frameLength) / buffer.format.sampleRate))
                        }
                    } catch is CancellationError { }
                    catch {
                        guard let self, self.sessionID == id else { return }
                        self.handleRecognizerResult(text: nil, final: false, error: error)
                    }
                }
            } else {
                let engine = AVAudioEngine()
                let inputNode = engine.inputNode
                let format = inputNode.outputFormat(forBus: 0)
                guard format.sampleRate > 0, format.channelCount > 0 else {
                    throw MissionAgentError.unverified("Aucun micro disponible.")
                }
                // Garder le moteur même si start() échoue : le tap sera retiré.
                audioEngine = engine
                inputNode.installTap(onBus: 0, bufferSize: 4096, format: format) { @Sendable [requestBox] buffer, _ in
                    requestBox.append(buffer)
                }
                audioConfigurationObserver = NotificationCenter.default.addObserver(
                    forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil
                ) { @Sendable [bridge] _ in
                    let error = NSError(domain: "VoiceAction.Audio", code: -100,
                        userInfo: [NSLocalizedDescriptionKey: "Le périphérique audio a changé. Reconnexion du micro."])
                    Task { @MainActor in bridge.publish(nil, false, error) }
                }
                try engine.start()
            }
            armWatchdog(id: id)
        } catch {
            lastError = "Audio : \(error.localizedDescription)"
            await teardown()
            phase = .idle
        }
    }

    /// Arrête l'écoute et retourne le texte final (nil si vide).
    /// Accepte .finishing : le chien de garde passe dans cette phase AVANT de
    /// détacher la chaîne d'exécution (fix auto-annulation 19/09).
    func stop() async -> String? {
        guard phase == .listening || phase == .finishing else { return nil }
        phase = .finishing
        let id = sessionID
        watchdogTask?.cancel()
        watchdogTask = nil

        // Arrêter le tap AVANT endAudio : aucun nouveau tampon ne doit arriver
        // dans une requête dont la fin audio a déjà été annoncée.
        let fallback = utterance.text
        removeAudioObserver()
        audioEngine?.stop()
        audioEngine?.inputNode.removeTap(onBus: 0)
        audioEngine = nil
        replayTask?.cancel(); replayTask = nil
        io?.endAudio()
        recognitionRequest?.endAudio()
        for _ in 0..<20 {
            if finalResultReceived { break }
            do { try await Task.sleep(for: .milliseconds(100)) } catch { break }
            guard id == sessionID, phase == .finishing else { return nil }
        }
        guard id == sessionID, phase == .finishing else { return nil }
        let final = utterance.text.isEmpty ? fallback : utterance.text
        await teardown()
        sessionID = UUID()
        phase = .idle
        return final.isEmpty ? nil : final
    }

    /// Annule l'écoute sans retourner de texte.
    func cancel() async {
        guard phase != .idle else { return }
        sessionID = UUID()
        watchdogTask?.cancel()
        watchdogTask = nil
        await teardown()
        phase = .idle
        partialText = ""
    }

    // MARK: - Interne

    private var recognizerInstance: SFSpeechRecognizer?

    /// Codes bénins en fermeture. Pendant l'écoute, ils restent visibles.
    private static let ignoredErrorCodes: Set<Int> = [301, 203, 1110, 1101, 216, 1107]

    private func handleAudio(_ rms: Float) {
        guard phase == .listening else { return }
        receivedAudio = true
        inputLevel = min(1, rms * 12)
        utterance.receiveAudio(rms: rms, at: Date())
    }

    private func armWatchdog(id: UUID) {
        let startedAt = Date()
        watchdogTask = Task { [weak self] in
            while let self, self.sessionID == id, self.phase == .listening {
                do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
                guard self.sessionID == id, self.phase == .listening else { return }
                if self.utterance.shouldFinish(at: Date()) || Date().timeIntervalSince(startedAt) >= 55 {
                    self.phase = .finishing
                    let handler = self.onSilenceEnd
                    // Le consommateur doit survivre à l'annulation du watchdog.
                    Task { @MainActor in await handler?() }
                    return
                }
            }
        }
    }

    private func handleRecognizerResult(text: String?, final: Bool, error: Error?) {
        if utterance.receive(text, at: Date()) {
            partialText = utterance.text
            lastResultAt = utterance.lastChangeAt
            onPartialText?(utterance.text)
        } else if let text, text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !utterance.text.isEmpty {
            onDiagnostic?("Résultat vocal vide ignoré ; les mots déjà reconnus sont conservés.")
        }
        if final {
            finalResultReceived = true
            if phase == .listening {
                phase = .finishing
                let handler = onSilenceEnd
                Task { @MainActor in await handler?() }
            }
        }
        if let error = error as? NSError {
            if phase == .finishing, Self.ignoredErrorCodes.contains(error.code) { finalResultReceived = true; return }
            lastError = "Transcription : \(error.localizedDescription)"
            onDiagnostic?("Reconnaissance : \(error.domain) / \(error.code) — \(error.localizedDescription)")
            if phase == .listening {
                phase = .finishing
                finalResultReceived = true
                let handler = onSilenceEnd
                Task { @MainActor in await handler?() }
            }
        }
    }

    private func teardown() async {
        watchdogTask?.cancel(); watchdogTask = nil
        replayTask?.cancel(); replayTask = nil
        io?.cancel()
        removeAudioObserver()
        audioEngine?.stop()
        audioEngine?.inputNode.removeTap(onBus: 0)
        audioEngine = nil
        recognitionTask?.cancel()
        recognitionRequest = nil
        recognitionTask = nil
        recognizerInstance = nil
        inputLevel = 0
    }

    private func removeAudioObserver() {
        if let audioConfigurationObserver { NotificationCenter.default.removeObserver(audioConfigurationObserver) }
        audioConfigurationObserver = nil
    }

    private static func requestSpeechPermission() async -> Bool {
        await withCheckedContinuation { continuation in
            // Garde-fou crash #3 : callback TCC hors thread principal → @Sendable.
            SFSpeechRecognizer.requestAuthorization { @Sendable status in
                continuation.resume(returning: status == .authorized)
            }
        }
    }

    private static func requestMicrophonePermission() async -> Bool {
        await withCheckedContinuation { continuation in
            // Garde-fou crash #3 : idem.
            AVAudioApplication.requestRecordPermission { @Sendable granted in
                continuation.resume(returning: granted)
            }
        }
    }
}
