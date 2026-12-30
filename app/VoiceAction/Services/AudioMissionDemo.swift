import Foundation
import Speech

/// Diagnostic reproductible avec un audio synthétique, sans capturer le micro.
/// Même reconnaissance Apple que le service vocal, en mode local obligatoire.
@MainActor
final class AudioMissionDemo {
    private var recognizer: SFSpeechRecognizer?
    private var task: SFSpeechRecognitionTask?
    private var timer: Task<Void, Never>?
    private var continuation: CheckedContinuation<String, Error>?
    private var generation = UUID()

    func transcribe(_ url: URL) async throws -> String {
        guard continuation == nil else { throw ProcedureError.concurrentRun }
        guard SFSpeechRecognizer.authorizationStatus() == .authorized else {
            throw MissionAgentError.unverified("Active la reconnaissance vocale dans les autorisations avant cet essai audio.")
        }
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "fr-FR")),
              recognizer.supportsOnDeviceRecognition else { throw MissionAgentError.unavailable }
        self.recognizer = recognizer
        let request = SFSpeechURLRecognitionRequest(url: url)
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = false
        request.addsPunctuation = true
        generation = UUID()
        let id = generation
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                self.continuation = continuation
                self.task = recognizer.recognitionTask(with: request) { result, error in
                    let text = result?.bestTranscription.formattedString
                    let final = result?.isFinal == true
                    let message = error?.localizedDescription
                    Task { @MainActor [weak self] in
                        guard let self, self.generation == id else { return }
                        if final, let text, !text.isEmpty { self.finish(.success(text)) }
                        else if let message { self.finish(.failure(MissionAgentError.unverified("Transcription : \(message)"))) }
                    }
                }
                self.timer = Task { @MainActor [weak self] in
                    do { try await Task.sleep(for: .seconds(20)) } catch { return }
                    guard let self, self.generation == id else { return }
                    self.finish(.failure(MissionAgentError.unverified("La transcription locale n'a pas répondu en 20 secondes.")))
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                guard let self, self.generation == id else { return }
                self.finish(.failure(CancellationError()))
            }
        }
    }

    private func finish(_ result: Result<String, Error>) {
        guard let continuation else { return }
        self.continuation = nil
        generation = UUID()
        timer?.cancel(); timer = nil
        task?.cancel(); task = nil
        recognizer = nil
        continuation.resume(with: result)
    }
}
