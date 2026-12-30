//
//  TypeExecutorService.swift
//  VoiceAction
//
//  Frappe clavier native : « tape bonjour », « écris "merci beaucoup" ».
//  Zéro vision — texte extrait de la consigne, tapé via CGEvent unicode
//  (chaîne complète en un couple down/up, retour chariot pour \n).
//
//  Permission : Accessibilité (PostEvent) — déjà requise par le clic.
//  Conformité projet : aucune closure API système, aucune isolation
//  implicite — posting synchrone depuis le MainActor.
//

import ApplicationServices
import CoreGraphics

// MARK: - Service

enum TypeExecutorService {

    /// Extrait le texte à taper d'une consigne « tape/écris X ».
    /// Retourne nil si la consigne n'est pas une intention de frappe.
    static func parseTypedText(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 3 else { return nil }

        let pattern = #"^(?:tape|taper|écris|écrire|ecris|ecrire|write|type)\s+(?:le\s+texte\s+)?[«"“]?(.+?)[»"”]?\s*$"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return nil
        }
        let range = NSRange(trimmed.startIndex..., in: trimmed)
        guard let match = regex.firstMatch(in: trimmed, options: [], range: range),
              match.range(at: 1).location != NSNotFound,
              let groupRange = Range(match.range(at: 1), in: trimmed) else {
            return nil
        }
        let content = String(trimmed[groupRange]).trimmingCharacters(in: .whitespaces)
        return content.isEmpty ? nil : content
    }
}

// MARK: - Exécution

struct TypeTextService {

    /// Tape le texte dans l'app au premier plan (le focus doit déjà être
    /// dans le champ — géré par l'étape de clic précédente d'une chaîne).
    func type(_ text: String) throws {
        let segments = text.components(separatedBy: "\n")
        for (index, segment) in segments.enumerated() {
            if index > 0 {
                try postReturn()
            }
            if !segment.isEmpty {
                try postUnicode(segment)
            }
        }
    }

    /// Chaîne unicode complète : un event down + un event up porteurs du
    /// texte (mécanisme CGEvent keyboardSetUnicodeString, officiel).
    private func postUnicode(_ text: String) throws {
        let utf16 = Array(text.utf16)
        guard let down = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: true),
              let up = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: false) else {
            throw TypeError.eventCreation
        }
        down.keyboardSetUnicodeString(stringLength: utf16.count, unicodeString: utf16)
        up.keyboardSetUnicodeString(stringLength: utf16.count, unicodeString: utf16)
        down.postSynthetic(tap: .cghidEventTap)
        usleep(20_000)
        up.postSynthetic(tap: .cghidEventTap)
    }

    /// Retour chariot = touche physique (kVK_Return = 0x24), pas de chaîne.
    private func postReturn() throws {
        guard let down = CGEvent(keyboardEventSource: nil, virtualKey: 0x24, keyDown: true),
              let up = CGEvent(keyboardEventSource: nil, virtualKey: 0x24, keyDown: false) else {
            throw TypeError.eventCreation
        }
        down.postSynthetic(tap: .cghidEventTap)
        usleep(20_000)
        up.postSynthetic(tap: .cghidEventTap)
    }

    enum TypeError: LocalizedError {
        case eventCreation

        var errorDescription: String? {
            "Impossible de créer l'événement clavier (CGEvent)."
        }
    }
}
