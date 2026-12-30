import Foundation

/// Commandes dites en anglais (« Click on Drafts », « In WhatsApp, search Basile »).
/// Seule l'ossature est traduite vers la grammaire française du moteur : verbes, liaisons,
/// rôles, positions et rangs. Les noms visés et le texte dicté restent tels quels ; le
/// lexique d'interface (InterfaceVocabulary) les rapproche ensuite de l'écran, quelle que
/// soit sa langue. Une consigne française ressort inchangée.
enum EnglishCommand {
    /// Traduit chaque étape anglaise ; laisse intacte toute étape qui ne l'est pas.
    static func toFrench(_ raw: String) -> String {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return raw }
        let clauses = split(text)
        guard clauses.contains(where: { translateClause($0) != nil }) else { return raw }
        return clauses.map { translateClause($0) ?? $0 }.joined(separator: " puis ")
    }

    // MARK: - Étapes

    private static var aliasPattern: String {
        SupportedApplication.allCases.flatMap(\.aliases).sorted { $0.count > $1.count }
            .map(NSRegularExpression.escapedPattern).joined(separator: "|")
    }
    private static let polite = #"(?:please|kindly|now|ok(?:ay)?|hey|(?:can|could|would|will) you(?: please)?|i(?: would|'d)? (?:want|like) you to|i need you to|go ahead and)"#
    private static let verbs = #"(?:open|launch|start|run|create|begin|go|navigate|visit|browse|head|search|look|find|click|press|tap|hit|push|select|choose|pick|check|tick|uncheck|untick|deselect|fill|enter|type|write|dictate|draft|compose|replace|reply|answer|respond|read|save|scroll|close|quit|exit|wait|pause|switch|show|display|back|new|don't|dont|do not|never|send|delete|remove|erase|pay|buy|purchase|publish|post|submit|forward)"#

    /// Découpe sur « then », « and then », « and », « after that », « ; » suivis d'un verbe.
    private static func split(_ text: String) -> [String] {
        let quotes = quoteRanges(text)
        let pattern = #"\s*(?:;|,?\s+(?:and then|and after that|after that|then|and|next)\s*,?)\s+(?=(?:"# + polite + #"\s+)*(?:(?:in|on|inside) (?:the )?(?:app )?(?:"# + aliasPattern + #")\b|"# + verbs + #"\b))"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return [text] }
        var parts: [String] = [], start = text.startIndex
        for m in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let r = Range(m.range, in: text), !quotes.contains(where: { $0.contains(r.lowerBound) }) else { continue }
            // après « write / type… » tout le reste est dicté, comme après « écris »
            if dictates(String(text[start..<r.lowerBound])) { break }
            parts.append(String(text[start..<r.lowerBound])); start = r.upperBound
        }
        parts.append(String(text[start...]))
        return parts.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    private static func dictates(_ clause: String) -> Bool {
        var t = clause.trimmingCharacters(in: .whitespaces)
        for _ in 0..<3 { if let rest = cap(t, "^" + polite + #"[,.:]?\s+(.+)$"#)?.first { t = rest } else { break } }
        if let rest = cap(t, #"^(?:in|on|inside|within) (?:the )?(?:app )?(?:"# + aliasPattern + #")(?: app)?\s*[,.:]?\s+(.+)$"#)?.first { t = rest }
        return cap(t, #"^(?:type|write|dictate|enter|draft|compose|replace)\b"#) != nil && cap(t, #"^(?:type|write|enter) (?:in|into) "#) == nil
    }

    /// Une étape anglaise en français, ou nil si elle n'est pas reconnue comme anglaise.
    static func translateClause(_ raw: String) -> String? {
        var text = raw.trimmingCharacters(in: CharacterSet(charactersIn: " \n"))
        for _ in 0..<3 {
            if let rest = cap(text, "^" + polite + #"[,.:]?\s+(.+)$"#)?.first { text = rest } else { break }
        }
        if let body = cap(text, #"^(.+?),?\s+(?:please|thanks|thank you)[.!?]*$"#)?.first { text = body }
        // « In WhatsApp, search Basile »
        if let p = cap(text, #"^(?:in|on|inside|within) (?:the )?(?:app )?("# + aliasPattern + #")(?: app)?\s*[,.:]?\s+(.+)$"#), p.count == 2 {
            guard let body = body(p[1]) else { return nil }
            return "Dans " + p[0] + ", " + body
        }
        // « Search accessibility in Firefox » (jamais au milieu d'un texte dicté)
        if cap(text, #"^(?:type|write|dictate|enter|draft|compose|fill|replace)\b"#) == nil,
           let p = cap(text, #"^(.+?)\s+(?:in|on|with|using) (?:the )?(?:app )?("# + aliasPattern + #")(?: app)?[.!?]*$"#), p.count == 2,
           let body = body(p[0]) {
            return body + " dans " + p[1]
        }
        return body(text)
    }

    // MARK: - Verbes

    private static func body(_ raw: String) -> String? {
        let t = raw.trimmingCharacters(in: CharacterSet(charactersIn: " ,.!?"))
        let n = t.lowercased()
        // contrôle de la page
        if ["go back", "back", "previous page", "go to the previous page", "go back to the previous page", "navigate back"].contains(n) { return "reviens" }
        if let x = cap(t, #"^(?:go|get) back to (?:the )?(.+)$"#)?.first { return "clique sur " + description(x) }
        if ["new tab", "open a new tab", "open new tab", "open a tab", "create a new tab", "add a new tab"].contains(n) { return "nouvel onglet" }
        if ["scroll down", "go down", "page down", "scroll the page down"].contains(n) { return "descends" }
        if ["scroll up", "go up", "page up", "scroll the page up"].contains(n) { return "remonte" }
        if let _ = cap(t, #"^(?:close|quit|exit)(?: (?:the )?(?:app|application|window|it))?$"#) { return "ferme" }
        if let _ = cap(t, #"^(?:pause|take a pause|wait for my (?:approval|confirmation|go-ahead|ok|validation)|wait until i (?:approve|confirm|validate))$"#) { return "attends ma validation" }
        if let m = cap(t, #"^(?:switch to |go to |use )?(chat|work) mode$"#)?.first { return "passe en mode " + m.lowercased() }
        // brouillons et mails
        if let _ = cap(t, #"^(?:reply|answer|respond)(?: to (?:the |this |that )?(?:email|e-mail|mail|message))?$"#) ?? cap(t, #"^open (?:the |a )?reply$"#) { return "reponds" }
        if let _ = cap(t, #"^read (?:back )?(?:the |my )?(?:draft|reply)(?: back)?$"#) { return "relis le brouillon" }
        if let _ = cap(t, #"^save (?:the |my )?draft$"#) { return "enregistre le brouillon" }
        if let c = cap(t, #"^replace (?:the |my )?draft with (.+)$"#)?.first { return "remplace le brouillon par " + c }
        if let p = cap(t, #"^replace (.+?) with (.+)$"#), p.count == 2 { return "remplace " + p[0] + " par " + p[1] }
        if let r = cap(t, #"^open (?:the )?(\w+) (?:email|e-mail|mail|message)$"#)?.first, let o = ordinal(r) { return "ouvre le " + o + " mail" }
        if let r = cap(t, #"^open (?:the )?(?:email|e-mail|mail|message) (?:number |no\.? ?|#)?(\w+)$"#)?.first, let k = number(r) { return "ouvre le mail numero " + k }
        if let d = cap(t, #"^(?:prepare|write|create) (?:a |the )?draft (?:with|from|using) (?:the )?document (.+)$"#)?.first { return "prepare un brouillon avec le document " + d }
        if let p = cap(t, #"^fill(?: in| out)? (.+?) (?:with|from|using) (?:the )?document (.+)$"#), p.count == 2 { return "remplis " + description(p[0]) + " avec le document " + p[1] }
        // ouvrir, naviguer
        if let p = cap(t, #"^(?:open|launch|start|run) (?:the )?(?:app )?("# + aliasPattern + #")(?: app)? (?:on|at|to|with) (.+)$"#), p.count == 2 { return "ouvre " + p[0] + " sur " + p[1] }
        // dossiers et fichiers d'une liste (Drive) : ouverture par double-clic
        if let p = cap(t, #"^(?:open|double[- ]?click(?: on)?) (?:the |a )?(folder|file|document|directory) (.+)$"#), p.count == 2 {
            return "ouvre le " + (p[0].lowercased() == "file" ? "fichier" : p[0].lowercased() == "document" ? "document" : "dossier") + " " + p[1]
        }
        if let x = cap(t, #"^double[- ]?click(?: on)? (.+)$"#)?.first { return "double-clique sur " + x }
        if let x = cap(t, #"^open (?:the |a )?(?:ticket|issue|task|card|story|epic|bug) (.+)$"#)?.first { return "ouvre le ticket " + x }
        if let x = cap(t, #"^(?:go|navigate|browse|head) (?:to|on|onto) (?:the (?:website |site |page )?)?(.+)$"#)?.first {
            // « go to example.com » navigue ; « go to Drafts » vise un nom visible
            return ApplicationCommandParser.url(x) != nil ? "va sur " + x : "clique sur " + description(x)
        }
        if let x = cap(t, #"^visit (?:the (?:website |site |page )?)?(.+)$"#)?.first { return "va sur " + x }
        if let x = cap(t, #"^(?:create|start|begin|open) (?:a |an |the )?(new (?:chat|conversation|thread|task))$"#)?.first { return "cree " + x }
        if let x = cap(t, #"^(?:open|launch|start|run|show|display) (?:the )?(?:app |application |website |site )?(.+)$"#)?.first { return "ouvre " + description(x) }
        // chercher
        if let x = cap(t, #"^(?:search for|search|look for|look up|find)(?: the contact)? (.+)$"#)?.first { return "cherche " + x }
        // choisir, cocher, remplir
        if let p = cap(t, #"^(?:choose|select|pick) (.+?) (?:in|from) (?:the )?(.+)$"#), p.count == 2 { return "choisis " + p[0] + " dans " + description(p[1]) }
        if let x = cap(t, #"^(?:uncheck|untick|deselect|clear the checkbox) (.+)$"#)?.first { return "decoche " + description(x) }
        if let x = cap(t, #"^(?:check|tick)(?: the box)? (.+)$"#)?.first { return "coche " + description(x) }
        if let p = cap(t, #"^(?:type|write|enter) (?:in|into) (?:the )?(.+?) (?:field|box|text box|text area)\s*(?:with|:)\s*(.+)$"#), p.count == 2 { return "ecris dans le champ " + p[0] + " avec " + p[1] }
        if let p = cap(t, #"^fill(?: in| out)? (.+?) with (.+)$"#), p.count == 2 { return "remplis " + description(p[0]) + " avec " + p[1] }
        // cliquer
        if let x = cap(t, #"^(?:click on|click|press on|press|tap on|tap|hit|push|select|activate)\b\s*(.*)$"#)?.first {
            return x.isEmpty ? "clique sur" : "clique sur " + description(x)
        }
        // dicter
        if let x = cap(t, #"^(?:type|write|dictate|enter|draft|compose)[:,]?\s+(.+)$"#)?.first { return "ecris " + x }
        // refus et négations : ramenés aux formes françaises que le moteur refuse déjà
        if let x = cap(t, #"^(?:don't|dont|do not|never)\s+(.+)$"#)?.first { return "ne pas " + (body(x) ?? x) }
        let protected: [(String, String)] = [("send", "envoie"), ("forward", "envoie"), ("submit", "envoie"), ("delete", "supprime"), ("remove", "supprime"),
                                             ("erase", "efface"), ("pay", "paie"), ("buy", "achete"), ("purchase", "achete"), ("publish", "publie"), ("post", "publie")]
        if let (en, fr) = protected.first(where: { n == $0.0 || n.hasPrefix($0.0 + " ") }) { return fr + t.dropFirst(en.count) }
        return nil
    }

    // MARK: - Descriptions de contrôle

    /// « the small button at the top right » → « le petit bouton en haut a droite ».
    /// Un nom cité ou un libellé simple (« Drafts ») traverse sans changement.
    static func description(_ raw: String) -> String {
        if raw.contains(where: { "«»“”\"".contains($0) }) { return raw }
        var t = " " + raw.trimmingCharacters(in: .whitespaces) + " "
        func sub(_ pattern: String, _ template: String) {
            t = t.replacingOccurrences(of: pattern, with: template, options: [.regularExpression, .caseInsensitive])
        }
        // positions
        for (v, vf) in [("top", "haut"), ("upper", "haut"), ("bottom", "bas"), ("lower", "bas")] {
            for (h, hf) in [("left", "gauche"), ("right", "droite")] {
                sub(#" (?:(?:in|at|on) (?:the )?)?"# + v + "[- ]" + h + #"(?: corner)?(?: of the (?:page|window|screen|app))? "#, " en " + vf + " a " + hf + " ")
            }
            sub(#" (?:(?:in|at|on) (?:the )?)?"# + v + #"[- ](?:center|centre|middle) "#, " en " + vf + " au centre ")
        }
        sub(#" (?:at|on) (?:the )?top(?: of the (?:page|window|screen))? "#, " en haut ")
        sub(#" at (?:the )?bottom(?: of the (?:page|window|screen))? "#, " en bas ")
        sub(#" (?:on|to) the left(?: side)? "#, " a gauche ")
        sub(#" (?:on|to) the right(?: side)? "#, " a droite ")
        sub(#" in the (?:middle|center|centre) "#, " au centre ")
        // Rôles, rangs et tailles seulement après un article, un rang ou une taille :
        // « New Tab » reste un nom ; « the Drafts tab » devient « le onglet Drafts ».
        let lead = #"^ (?:the|a|an|last|small|little|tiny|big|large|\d{1,2}(?:st|nd|rd|th)|"# + englishOrdinals.map(\.0).joined(separator: "|") + #") "#
        if cap(t, lead) != nil { structure(&t) }
        sub(#" (?:called|named|labeled|labelled|titled) "#, " appele ")
        sub(#" (?:that says|which says|saying) "#, " qui dit ")
        // l'article ne reste que devant une description (rôle ou zone) ; devant un simple nom il gênerait
        let described = [" bouton ", " lien ", " onglet ", " case a cocher ", " champ ", " zone de texte ", " menu deroulant ", " en haut", " en bas", " a gauche", " a droite", " au centre"].contains { t.contains($0) }
        sub(#"^ (?:the|a|an|le) "#, described ? " le " : " ")
        return t.trimmingCharacters(in: .whitespaces)
    }

    private static func structure(_ t: inout String) {
        func sub(_ pattern: String, _ template: String) {
            t = t.replacingOccurrences(of: pattern, with: template, options: [.regularExpression, .caseInsensitive])
        }
        // nom avant le rôle : « the Send button » → « le bouton Send »
        let roles = [("button", "bouton"), ("link", "lien"), ("tab", "onglet"), ("checkbox", "case a cocher"), ("check box", "case a cocher"),
                     ("text field", "champ"), ("field", "champ"), ("text box", "zone de texte"), ("dropdown", "menu deroulant"), ("drop-down", "menu deroulant"), ("menu button", "bouton de menu")]
        for (en, fr) in roles {
            if let p = cap(t, #"^\s*(?:the |a |an )?(.+?) "# + NSRegularExpression.escapedPattern(for: en) + #"( .*)?\s*$"#),
               let name = p.first, ordinal(name) == nil, !["small", "little", "big", "large", "tiny"].contains(name.lowercased()) {
                t = " le " + fr + " " + name + (p.count > 1 ? p[1] : "") + " "
                break
            }
        }
        for (en, fr) in roles { sub(" " + NSRegularExpression.escapedPattern(for: en) + " ", " " + fr + " ") }
        // rangs, tailles, articles
        sub(#" (?:the )?last "#, " le dernier ")
        for (en, fr) in englishOrdinals { sub(#" (?:the )?"# + en + " ", " le " + fr + " ") }
        if let r = cap(t, #"(?i) (?:the )?(\d{1,2})(?:st|nd|rd|th) "#)?.first { sub(#" (?:the )?\d{1,2}(?:st|nd|rd|th) "#, " le " + r + "e ") }
        sub(#" (?:small|little|tiny) "#, " petit ")
        sub(#" (?:big|large) "#, " gros ")
        sub(#" (?:number|no\.?) "#, " numero ")
        sub(#"^ (?:the|a|an) "#, " le ")
        sub(#" le le "#, " le ")
    }

    // MARK: - Nombres

    private static let englishOrdinals: [(String, String)] = [
        ("first", "premier"), ("second", "deuxieme"), ("third", "troisieme"), ("fourth", "quatrieme"), ("fifth", "cinquieme"),
        ("sixth", "sixieme"), ("seventh", "septieme"), ("eighth", "huitieme"), ("ninth", "neuvieme"), ("tenth", "dixieme"),
    ]
    private static let englishCardinals = ["one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten",
                                           "eleven", "twelve", "thirteen", "fourteen", "fifteen", "sixteen", "seventeen", "eighteen", "nineteen", "twenty"]
    private static func ordinal(_ raw: String) -> String? {
        let w = raw.lowercased()
        if w == "last" { return "dernier" }
        if let fr = englishOrdinals.first(where: { $0.0 == w })?.1 { return fr }
        if let d = cap(w, #"^(\d{1,2})(?:st|nd|rd|th)$"#)?.first { return d + "e" }
        return nil
    }
    private static func number(_ raw: String) -> String? {
        let w = raw.lowercased()
        if Int(w) != nil { return w }
        return englishCardinals.firstIndex(of: w).map { String($0 + 1) }
    }

    // MARK: - Outils

    private static func cap(_ s: String, _ pattern: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]),
              let m = regex.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return nil }
        return (1..<max(1, m.numberOfRanges)).map { Range(m.range(at: $0), in: s).map { String(s[$0]) } ?? "" }
    }
    private static func quoteRanges(_ text: String) -> [Range<String.Index>] {
        var ranges: [Range<String.Index>] = [], open: String.Index?
        for i in text.indices where "«»“”\"".contains(text[i]) {
            if let o = open { ranges.append(o..<i); open = nil } else { open = i }
        }
        return ranges
    }
}
