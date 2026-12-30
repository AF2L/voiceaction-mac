//
//  VoiceFeedbackService.swift
//  VoiceAction
//
//  Retour vocal : TOUT passe par la seule voix de l'app, Pocket TTS (VoiceService, D38 du 06/12/2026). Plus de voix
//  du Mac et pas de voix de secours : sans service de voix, le texte reste affiché et le journal le dit.
//
//  Rationale 19/09 : le mode principal de l'app est vocal (décision produit).
//  Sans TTS, un utilisateur mains-libres ne voit jamais la confirmation
//  demandée dans le panneau — l'app doit PARLER ses propositions.
//

import Foundation

// MARK: - Service

@MainActor
final class VoiceFeedbackService {

    private let output: ((String) async -> Void)?
    init(output: ((String) async -> Void)? = nil) { self.output = output }

    /// D31 : pendant que l'app écoute le « oui » d'Alex, elle ne dit rien (aucune IA ne peut lui faire dire « oui ») ;
    /// en passant à vrai, la voix en cours est coupée.
    static var silenced = false {
        didSet { if silenced { Task { @MainActor in await VoiceService.shared.stop() } } }
    }

    /// Parle sans bloquer (verdicts finaux).
    func speak(_ text: String) {
        let text = Self.brief(text)
        guard !text.isEmpty, !Self.silenced else { return }
        if let output { Task { await output(text) }; return }
        Task { await VoiceService.shared.say(text, wait: false) }
    }

    /// Ce que la VOIX dit (16/10, Alex : d'abord « trop de texte », puis « un peu trop court »).
    /// Verdict + objet en quelques mots : « Fait : Brouillons dans Chrome. », « Erreur : page non
    /// vérifiée dans Chrome. ». Le panneau et le journal gardent le message complet.
    nonisolated static func brief(_ full: String) -> String {
        // les diagnostics entre crochets sont pour le journal, pas pour l'oreille
        let t = full.replacingOccurrences(of: #"\s*\[[^\]]*\]"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return "" }
        let n = t.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "fr_FR"))
        func has(_ words: String...) -> Bool { words.contains { n.contains($0) } }
        func first(_ pattern: String) -> String? {
            guard let r = t.range(of: pattern, options: .regularExpression) else { return nil }
            let m = String(t[r])
            guard let re = try? NSRegularExpression(pattern: pattern),
                  let g = re.firstMatch(in: m, range: NSRange(m.startIndex..., in: m)), g.numberOfRanges > 1,
                  let gr = Range(g.range(at: 1), in: m) else { return nil }
            return String(m[gr]).trimmingCharacters(in: .whitespaces)
        }
        func short(_ s: String, _ max: Int = 9) -> String {
            let w = s.split(separator: " ")
            return w.count <= max ? s : w.prefix(max).joined(separator: " ") + "…"
        }
        let sites = ["mail.google.com": "Gmail", "drive.google.com": "Drive", "www.google.com": "Google", "calendar.google.com": "Agenda"]

        if n.hasPrefix("voici le brouillon") { return t }
        if has("plusieurs controles correspondent", "plusieurs fichiers correspondent", "dis le numero") {
            let count = t.components(separatedBy: " : ").count - 1
            return count > 1 ? "\(count) choix possibles. Lequel ? Dis le numéro, ou en haut, en bas." : "Lequel ? Dis le numéro, ou en haut, en bas."
        }
        if has("mission arretee") { return "Arrêté. Dis reprends pour continuer." }
        if has("micro coupe") { return "Micro coupé." }
        if has("reste incertain", "dis je valide", "attend une preuve ou ta confirmation", "attends ma validation") {
            if let what = first(#"activer ([^»]+)»"#) { return "À valider : \(short(what, 6))." }
            return "À valider. Vérifie à l'écran."
        }
        if has("valide par", "resultat valide", "document valide", "confirme par toi", "geste confirme") { return "Validé." }
        if has("sans action reconnue", "pas comprise", "non reconnue", "n'est pas reconnue") { return "Pas compris, répète." }
        if t.hasPrefix("❌") || has("erreur", "echec", "aucun clic", "aucune etape", "redonne", "n'a pas pu", "impossible", "introuvable", "je ne vois pas", "precise", "manque", "refuse", "panne") {
            // première phrase de la cause, sans les consignes (« Tu peux dire reprends »)
            var cause = t.replacingOccurrences(of: "❌", with: "").split(whereSeparator: { ".;".contains($0) }).first.map(String.init) ?? t
            cause = cause.replacingOccurrences(of: "Diagnostic du geste : ", with: "")
                .replacingOccurrences(of: "La page n'a pas pu être vérifiée", with: "page non vérifiée")
                .trimmingCharacters(in: .whitespaces)
            return "Erreur : \(short(cause.prefix(1).lowercased() + cause.dropFirst(), 9))."
        }
        if has("mission terminee", "verifie", "activee", "active dans", "ouverte", "saisi et relu", "effectue") {
            let steps = first(#"(\d+/\d+) étapes"#)
            var what: String?
            if let label = first(#"([^.:;]+?) activé dans"#), let app = first(#"activé dans ([^ ;.]+)"#) { what = "\(label) dans \(app)" }
            else if let host = first(#"Page ([^ ]+) ouverte"#) { what = "\(sites[host] ?? host) ouvert" }
            else if let app = first(#"saisi et relu dans ([^ ;.]+)"#) { what = "texte saisi dans \(app)" }
            else if let app = first(#"^([^ ]+) ouverte"#) { what = "\(app) ouvert" }
            let head = steps.map { "Fait, \($0) étapes" } ?? "Fait"
            return what.map { "\(head) : \(short($0, 7))." } ?? "\(head)."
        }
        let sentence = t.split(whereSeparator: { ".!?\n".contains($0) }).first.map(String.init) ?? t
        return short(sentence, 10)
    }

    /// Parle puis attend la fin de la synthèse. Utilisé AVANT d'ouvrir le micro
    /// de confirmation : sinon le TTS sortirait des haut-parleurs pendant que
    /// le micro écoute, et l'app s'entendrait parler.
    func speakAndWait(_ text: String) async {
        let text = Self.brief(text)
        guard !Self.silenced else { return }
        if let output { await output(text); return }
        await VoiceService.shared.say(text, wait: true)
    }

    /// Dit le texte EN ENTIER (sans le raccourcir) puis attend la fin. Sert à la demande d'accord à la voix (D31) :
    /// l'humain doit entendre tout ce qui va partir.
    /// Vrai seulement si le texte a été dit EN ENTIER (revue de sécurité du 06/12 : sans voix, la demande d'accord D31 doit
    /// échouer fermée — Alex ne dit pas « oui » à un message qu'il n'a pas entendu).
    @discardableResult
    func speakInFullAndWait(_ text: String) async -> Bool {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !Self.silenced else { return false }
        if let output { await output(text); return true }
        return await VoiceService.shared.say(text, wait: true)
    }
}
