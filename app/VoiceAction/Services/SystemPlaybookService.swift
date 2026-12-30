//
//  SystemPlaybookService.swift
//  VoiceAction
//
//  Playbooks déterministes pour apps Apple, via AppleScript natif :
//    - Notes   : « crée une note titrée Courses contenant lait et beurre »
//    - Rappels : « ajoute un rappel acheter du pain », « rappelle-moi d'appeler Marco »
//
//  Même politique que MailWorkflowService :
//    - NSAppleScript est MainActor-only → fonctions @MainActor, appelées
//      depuis le store @MainActor.
//    - Script construit LIGNE PAR LIGNE (piège 19/09 : segments collés sans
//      \n → « Mail a refusé le script »).
//    - Aucune action irréversible : création locale, visible, supprimable.
//
//  Permission : Apple Events (NSAppleEventsUsageDescription déjà présente).
//  Premier appel par app → prompt macOS « VoiceAction veut contrôler Notes /
//  Rappels » — normal, une seule fois.
//

import Foundation

// MARK: - Intentions

struct NoteIntent: Equatable {
    let title: String
    let body: String?
}

struct ReminderIntent: Equatable {
    let text: String
}

// MARK: - Service

enum SystemPlaybookService {

    enum PlaybookError: LocalizedError {
        case script(String)

        var errorDescription: String? {
            switch self {
            case .script(let message): return "script refusé : \(message)"
            }
        }
    }

    // MARK: Parsing

    private static let notePattern =
        #"^(?:crée|cree|creer|créer)\s+(?:une\s+|la\s+)?note(?:\s+titrée|\s+nommée|\s*:)??\s+(.+?)(?:\s+(?:contenant|disant|avec\s+le\s+texte)\s+(.+))?\s*$"#

    private static let reminderPatternAdd =
        #"^(?:ajoute|ajouter)\s+(?:un\s+)?rappel\s*:?\s*(.+)$"#
    private static let reminderPatternRecall =
        #"^rappelle[\s-]moi\s+(?:de\s+|d')?(.+)$"#

    /// « crée une note titrée Courses contenant lait » → (Courses, lait).
    /// « crée une note Courses » → (Courses, nil).
    static func parseNoteIntent(_ text: String) -> NoteIntent? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 8 else { return nil }
        let groups = captures(notePattern, in: trimmed)
        guard let rawTitle = groups.first else { return nil }
        let title = rawTitle
            .trimmingCharacters(in: CharacterSet(charactersIn: "\"«»“”"))
            .trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty else { return nil }
        var body: String?
        if groups.count >= 2 {
            let candidate = groups[1]
                .trimmingCharacters(in: CharacterSet(charactersIn: "\"«»“”"))
                .trimmingCharacters(in: .whitespaces)
            body = candidate.isEmpty ? nil : candidate
        }
        return NoteIntent(title: title, body: body)
    }

    /// « ajoute un rappel X », « rappelle-moi de X », « rappelle-moi d'X ».
    static func parseReminderIntent(_ text: String) -> ReminderIntent? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 8 else { return nil }
        let content = (firstCapture(reminderPatternAdd, in: trimmed)
            ?? firstCapture(reminderPatternRecall, in: trimmed))?
            .trimmingCharacters(in: CharacterSet(charactersIn: "\"«»“”"))
            .trimmingCharacters(in: .whitespaces) ?? ""
        guard content.count >= 3 else { return nil }
        return ReminderIntent(text: content)
    }

    // MARK: Exécution AppleScript

    /// Source testable et compilable — exposée pour les tests + osacompile.
    static func appleScriptSourceNote(title: String, body: String?) -> String {
        let t = escapeAppleScript(title)
        let htmlBody: String
        if let body, !body.isEmpty {
            let b = escapeAppleScript(body).replacingOccurrences(of: "\n", with: "<br>")
            htmlBody = "<div>\(b)</div>"
        } else {
            htmlBody = "<div>\(t)</div>"
        }
        return """
        tell application "Notes"
            activate
            make new note with properties {name:"\(t)", body:"\(htmlBody)"}
        end tell
        """
    }

    static func appleScriptSourceReminder(text: String) -> String {
        let t = escapeAppleScript(text)
        return """
        tell application "Reminders"
            activate
            make new reminder with properties {name:"\(t)"}
        end tell
        """
    }

    @MainActor
    static func createNote(title: String, body: String?) throws -> String {
        let source = appleScriptSourceNote(title: title, body: body)
        try runScript(source)
        var log = "📝 note « \(title) » créée dans Notes"
        if let body, !body.isEmpty { log += " — « \(body) »" }
        return log
    }

    @MainActor
    static func createReminder(text: String) throws -> String {
        try runScript(appleScriptSourceReminder(text: text))
        return "⏰ rappel « \(text) » créé dans Rappels"
    }

    // MARK: Privé

    @MainActor
    private static func runScript(_ source: String) throws {
        var error: NSDictionary?
        let result = NSAppleScript(source: source)?.executeAndReturnError(&error)
        if let error {
            throw PlaybookError.script(
                error[NSAppleScript.errorMessage] as? String ?? "échec AppleScript"
            )
        }
        _ = result
    }

    static func escapeAppleScript(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }

    // MARK: Regex helpers

    private static func firstCapture(_ pattern: String, in text: String) -> String? {
        captures(pattern, in: text).first
    }

    private static func captures(_ pattern: String, in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return []
        }
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, options: [], range: range) else { return [] }
        var out: [String] = []
        for i in 1..<match.numberOfRanges where match.range(at: i).location != NSNotFound {
            if let r = Range(match.range(at: i), in: text) { out.append(String(text[r])) }
        }
        return out
    }
}
