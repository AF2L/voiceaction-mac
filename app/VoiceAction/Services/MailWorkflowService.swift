//
//  MailWorkflowService.swift
//  VoiceAction
//
//  Playbook e-mail : intention sémantique « compose un mail pour X disant Y
//  et envoie » → séquence déterministe, pas de clics à l'aveugle.
//
//  Niveau 1 (composition) : AppleScript natif de Mail — API publique depuis
//  macOS 10, robuste, indépendante de la langue de l'UI. Le brouillon s'ouvre
//  rempli (destinataire + corps), l'utilisateur le voit à l'écran.
//
//  Niveau 2 (envoi) : volontairement PAS fait en AppleScript — l'envoi est une
//  action irréversible et externe. Il passe par le pipeline vision existant
//  (« clique sur le bouton Envoyer ») : confirmation humaine la 1re fois,
//  exécution auto ensuite via le mode auto (≥ 2 envois validés en cache).
//
//  Permission TCC : Automation (AppleEvents) vers Mail — prompt système au
//  premier appel, inscrit par l'API officielle (jamais de « + » manuel).
//

import Foundation

// MARK: - Intention

struct MailComposeIntent: Equatable {
    let recipient: String?
    let body: String?
    let shouldSend: Bool
}

// MARK: - Service

@MainActor
enum MailWorkflowService {

    // MARK: Détection de l'intention

    /// Reconnaît les formulations FR/EN du type :
    ///   « ouvre un nouveau mail pour a@b.fr disant hello et envoie le direct »
    ///   « écris un mail à bob@test.fr disant coucou »
    ///   « nouveau mail pour x@y.fr "merci beaucoup" »
    /// Retourne nil si ce n'est PAS une intention e-mail (ne jamais deviner).
    static func parseComposeIntent(_ text: String) -> MailComposeIntent? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 8 else { return nil }

        let lower = trimmed.lowercased()
        let hasEmail = recipientPattern.firstMatch(in: trimmed, range: fullRange(trimmed)) != nil
        let mentionsMail = lower.contains("mail") || lower.contains("e-mail")
            || lower.contains("nouveau message") || lower.contains("new message")
        let composeVerb = ["nouveau", "nouvelle", "new", "écris", "ecris", "écrire",
                           "write", "compose", "rédige", "redige"].contains { lower.contains($0) }

        // Condition stricte : un email explicite OU (mail + verbe de composition).
        guard hasEmail || (mentionsMail && composeVerb) else { return nil }

        // Destinataire : email explicite, sinon nom simple après « à / pour »
        // (« écris un mail à Grégoire » — complété à l'envoi par Mail/Contacts).
        var recipient: String?
        if let match = recipientPattern.firstMatch(in: trimmed, range: fullRange(trimmed)),
           match.range(at: 1).location != NSNotFound,
           let range = Range(match.range(at: 1), in: trimmed) {
            recipient = String(trimmed[range]).lowercased()
        } else {
            recipient = plainNameRecipient(in: trimmed, lower: lower)
        }

        // Corps : après le marqueur « disant / en disant / dis que / saying »
        // ou contenu entre guillemets ; coupé avant le déclencheur d'envoi.
        let body = extractBody(from: trimmed, lower: lower)

        // Envoi : « envoie » apparaît après le marqueur de corps (sinon c'est
        // peut-être un mot du corps lui-même).
        let sendRange = sendMarkerRange(in: lower)
        let bodySendRange = bodyMarkerRange(in: lower)
        let shouldSend: Bool
        if let send = sendRange, let bodyStart = bodySendRange?.lowerBound {
            shouldSend = send.lowerBound > bodyStart
        } else if let send = sendRange {
            shouldSend = bodySendRange == nil // « envoie » sans corps marqué
        } else {
            shouldSend = false
        }

        return MailComposeIntent(recipient: recipient, body: body, shouldSend: shouldSend)
    }

    // MARK: Composition AppleScript

    /// Source AppleScript du brouillon, ligne par ligne (internal : testée).
    /// ⚠️ Bug 19/09 corrigé ici : les segments étaient collés SANS "\n"
    /// (« …properties {…}    tell newMessage » sur une ligne) → Mail refusait
    /// « Expected end of line, etc. but found “tell” ». Toujours joindre par "\n".
    static func appleScriptSource(recipient: String?, body: String?) -> String {
        var properties = "visible:true"
        if let body, !body.isEmpty {
            properties += ", content:\(appleScriptLiteral(body))"
        }

        var lines = [
            "tell application \"Mail\"",
            "    activate",
            "    set newMessage to make new outgoing message with properties {\(properties)}",
        ]

        if let recipient, !recipient.isEmpty {
            lines += [
                "    tell newMessage",
                "        make new to recipient at end of to recipients with properties {address:\"\(escapeAppleScript(recipient))\"}",
                "    end tell",
            ]
        }

        lines.append("end tell")
        return lines.joined(separator: "\n")
    }

    /// Ouvre un brouillon Mail rempli (destinataire + corps). Retourne un log.
    /// NSAppleScript est MainActor-only — appelé depuis le store @MainActor.
    static func composeDraft(recipient: String?, body: String?) throws -> String {
        guard recipient != nil || body != nil else {
            throw WorkflowError.nothingToCompose
        }

        let script = appleScriptSource(recipient: recipient, body: body)

        var error: NSDictionary?
        let result = NSAppleScript(source: script)?.executeAndReturnError(&error)
        if let error {
            throw WorkflowError.appleScript(
                error[NSAppleScript.errorMessage] as? String ?? "échec AppleScript"
            )
        }
        _ = result
        var log = "📧 brouillon créé dans Mail"
        if let recipient { log += " — à \(recipient)" }
        if let body { log += " — « \(body) »" }
        return log
    }

    // MARK: - Privé

    enum WorkflowError: LocalizedError {
        case nothingToCompose
        case appleScript(String)

        var errorDescription: String? {
            switch self {
            case .nothingToCompose: return "aucun destinataire ni contenu à composer."
            case .appleScript(let message): return "Mail a refusé le script : \(message)"
            }
        }
    }

    private static let recipientPattern = try! NSRegularExpression(
        pattern: #"([A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,})"#
    )

    /// Nom simple après « à / pour » : « écris un mail à Grégoire disant… ».
    /// Captures 1-4 lettres min, la Première majuscule évite « un mail à »
    /// et autres mots de liaison.
    private static let plainNamePattern = try! NSRegularExpression(
        pattern: #"(?:\bà|\bpour|\bto)\s+([A-ZÀ-Þ][a-zà-ÿ]{2,})\s"#
    )

    private static func plainNameRecipient(in text: String, lower: String) -> String? {
        guard let match = plainNamePattern.firstMatch(in: text, range: fullRange(text)),
              match.range(at: 1).location != NSNotFound,
              let range = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[range])
    }

    private static let bodyMarkerPattern = try! NSRegularExpression(
        pattern: #"(?:disant|en disant|dis que|dis |lui écrire|lui ecrire|saying|message\s*:)"#
    )

    private static let sendMarkerPattern = try! NSRegularExpression(
        pattern: #"(?:\b(?:et|puis|ensuite|,|;)\s*|\b)envoi(?:e|er|ez|oi|oyer)\b[^.]*$"#
    )

    private static func fullRange(_ s: String) -> NSRange {
        NSRange(s.startIndex..., in: s)
    }

    private static func bodyMarkerRange(in lower: String) -> Range<String.Index>? {
        guard let m = bodyMarkerPattern.firstMatch(in: lower, range: fullRange(lower)),
              m.range.location != NSNotFound,
              let r = Range(m.range, in: lower) else { return nil }
        return r
    }

    private static func sendMarkerRange(in lower: String) -> Range<String.Index>? {
        guard let m = sendMarkerPattern.firstMatch(in: lower, range: fullRange(lower)),
              m.range.location != NSNotFound,
              let r = Range(m.range, in: lower) else { return nil }
        return r
    }

    private static func extractBody(from text: String, lower: String) -> String? {
        // 1. Contenu entre guillemets (prioritaire)
        if let match = try? NSRegularExpression(pattern: #"[«"“]([^»"”]+)[»"”]"#)
            .firstMatch(in: text, range: fullRange(text)),
           match.range(at: 1).location != NSNotFound,
           let r = Range(match.range(at: 1), in: text) {
            let content = String(text[r]).trimmingCharacters(in: .whitespaces)
            if !content.isEmpty { return content }
        }

        // 2. Après le marqueur de corps, coupé avant le marqueur d'envoi
        guard let marker = bodyMarkerRange(in: lower) else { return nil }
        var candidate = String(text[marker.upperBound...]).trimmingCharacters(in: .whitespaces)

        if let send = sendMarkerRange(in: candidate.lowercased()) {
            candidate = String(candidate[..<send.lowerBound])
                .trimmingCharacters(in: .whitespaces)
        }
        // Nettoyage final : virgules/connecteurs résiduels en fin de corps
        while let last = candidate.last, ",;.".contains(last) {
            candidate.removeLast()
        }
        candidate = candidate.trimmingCharacters(in: .whitespaces)
        return candidate.isEmpty ? nil : candidate
    }

    private static func escapeAppleScript(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }

    /// Littéral AppleScript multi-lignes : les sauts de ligne deviennent
    /// des concaténations « & linefeed & » (AppleScript n'interprète pas \n).
    private static func appleScriptLiteral(_ s: String) -> String {
        let escaped = escapeAppleScript(s)
        let parts = escaped.components(separatedBy: "\n")
        guard parts.count > 1 else { return "\"\(escaped)\"" }
        let quoted = parts.map { "\"\($0)\"" }
        return quoted.joined(separator: " & linefeed & ")
    }
}
