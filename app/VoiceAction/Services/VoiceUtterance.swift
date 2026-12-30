import Foundation

/// Apple peut publier un résultat vide à la fermeture du flux. Il ne doit
/// jamais effacer une consigne déjà reconnue dans cette même session.
struct VoiceUtterance {
    private(set) var text = ""
    private(set) var lastChangeAt: Date?
    private(set) var lastSpeechAt: Date?

    @discardableResult
    mutating func receive(_ candidate: String?, at date: Date) -> Bool {
        guard let candidate else { return false }
        let cleaned = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, cleaned != text else { return false }
        text = cleaned
        lastChangeAt = date
        return true
    }

    mutating func receiveAudio(rms: Float, at date: Date) {
        if rms >= 0.015 { lastSpeechAt = date }
    }

    func shouldFinish(at date: Date, silence: TimeInterval = 1.8) -> Bool {
        guard !text.isEmpty, let lastChangeAt else { return false }
        let lastActivity = max(lastChangeAt, lastSpeechAt ?? lastChangeAt)
        return date.timeIntervalSince(lastActivity) >= silence
    }
}
