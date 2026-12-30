import Foundation

enum VoiceControlCommand: Equatable {
    case stop, resume, validate, mute, instruction
    static func parse(_ text: String) -> Self {
        var words = FileVoiceTarget.words(ApplicationUtterance.stripPoliteness(text))
        if words.starts(with: ["s", "il", "te", "plait"]) { words.removeFirst(4) }
        for _ in 0..<3 {
            if words.suffix(4) == ["s", "il", "te", "plait"] || words.suffix(4) == ["s", "il", "vous", "plait"] { words.removeLast(4) }
            else if words.last == "svp" || words.last == "merci" { words.removeLast() }
            else { break }
        }
        if words.first == "please" { words.removeFirst() }
        if words.last == "please" || words.last == "thanks" { words.removeLast() }
        if words.suffix(2) == ["thank", "you"] { words.removeLast(2) }
        if words.first == "oui" || words.first == "yes" || words.first == "ok" || words.first == "okay" { words.removeFirst() }
        let normalized = words.joined(separator: " ")
        switch normalized {
        case "stop", "stoppe", "arrete", "arreter", "annule", "abandonne", "arrete la mission", "arreter la mission", "annule la mission", "arrete l action", "annule l action", "stoppe l action", "stoppe la mission", "interromps la mission", "interromps l action",
             "cancel", "abort", "halt", "stop it", "stop that", "cancel that", "stop the mission", "stop the action", "cancel the mission", "cancel the action", "abort the mission", "stop everything": return .stop
        case "reprends", "reprendre", "continue", "continuer", "reprends la mission", "continue la mission", "reprends l action", "poursuis", "poursuivre", "poursuis la mission", "tu peux reprendre", "tu peux continuer", "reprenons",
             "resume", "go on", "carry on", "keep going", "proceed", "resume the mission", "continue the mission", "resume the action", "you can continue", "you can resume": return .resume
        case "valider", "valider le resultat", "valide", "je valide", "c est bon", "confirme", "je confirme", "je valide le resultat", "confirme le resultat", "je confirme le resultat", "je valide cette etape", "je confirme cette etape", "c est valide",
             "validate", "i validate", "i confirm", "approve", "i approve", "approved", "confirmed", "looks good", "that s right", "that s correct", "confirm the result", "i confirm the result", "validate the result": return .validate
        case "couper le microphone", "couper le micro", "coupe le micro", "desactive le micro", "arrete le micro", "n ecoute plus", "coupe l ecoute", "desactive l ecoute", "arrete l ecoute", "eteins le micro", "desactive le microphone", "coupe le microphone",
             "mute", "mute the mic", "mute the microphone", "mute mic", "mic off", "microphone off", "turn off the mic", "turn off the microphone", "stop listening", "disable the mic", "disable the microphone": return .mute
        default: return .instruction
        }
    }
}
