import Foundation

enum VoiceInputEvent {
    case audio(Float)
    case transcript(String?, final: Bool)
    case failure(domain: String, code: Int, message: String)
}

/// Frontière du système audio. Les tests peuvent rejouer des callbacks tardifs,
/// des permissions refusées et des erreurs sans enregistrer le micro.
@MainActor
struct VoiceInputIO {
    var authorize: () async -> String?
    var begin: ([String], @escaping @MainActor (VoiceInputEvent) -> Void) throws -> Void
    var endAudio: () -> Void
    var cancel: () -> Void
}
