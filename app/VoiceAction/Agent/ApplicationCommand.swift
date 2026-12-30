import Foundation

/// Périmètre annoncé : des commandes observables, et non une promesse de contrôle universel.
enum SupportedApplication: String, CaseIterable, Codable, Sendable {
    case chrome, firefox, safari, whatsapp, telegram, chatGPT, yukkai, claude
    var name: String {
        switch self { case .chrome: "Chrome"; case .firefox: "Firefox"; case .safari: "Safari"; case .whatsapp: "WhatsApp"; case .telegram: "Telegram"; case .chatGPT: "ChatGPT"; case .yukkai: "Yukkai"; case .claude: "Claude" }
    }
    var bundleID: String {
        switch self { case .chrome: "com.google.Chrome"; case .firefox: "org.mozilla.firefox"; case .safari: "com.apple.Safari"; case .whatsapp: "net.whatsapp.WhatsApp"; case .telegram: "com.tdesktop.Telegram"; case .chatGPT: "com.openai.chat"; case .yukkai: "com.yukkai.app"; case .claude: "com.anthropic.claudefordesktop" }
    }
    var browser: Bool { self == .chrome || self == .firefox || self == .safari }
    var aliases: [String] {
        switch self { case .chrome: ["google chrome", "chrome"]; case .firefox: ["firefox", "fire fox"]; case .safari: ["safari"]; case .whatsapp: ["whatsapp", "whats app", "whatsapp messenger"]; case .telegram: ["telegram", "télégram"]; case .chatGPT: ["chatgpt", "chat gpt", "chat g p t"]; case .yukkai: ["yukkai", "yukai", "youkai", "you kai", "you kay", "youkay", "yuk", "youk", "yukay", "yu kai", "yookai", "uk", "u k"]; case .claude: ["claude", "cloud", "clode"] }
    }
}

enum ApplicationOperation: Equatable, Sendable {
    case open, navigate(URL), search(String), click(String), draft(String), fill(label: String, text: String)
    case openMail(Int), reply, readDraft, saveDraft, replaceDraft(String), replaceDraftFragment(old: String, new: String)
    /// Alex, 01/12 : ouvrir un mail par son expéditeur ou son sujet, le premier non lu, répondre avec un texte,
    /// préparer un nouveau message (brouillon). Jamais d'envoi.
    case openMailNamed(String), openUnreadMail(Int), replyWith(String), compose(to: String, subject: String, body: String)
    /// Banc d'Ana, 01/12 : chercher dans le champ de recherche de la page (Wikipédia, YouTube, une carte), pas sur Google.
    case searchPage(String)
    case setChecked(label: String, checked: Bool), choose(option: String, field: String)
    case draftDocument(String), fillDocument(label: String, reference: String)
    case back, newTab, scrollDown, scrollUp, close, pause, selectMode(String), unsupported(String)
    /// Exploration de WhatsApp, 04/12 : un menu ou une bulle ouverte (sélecteur d'emoji) ne se refermait pas, et cachait
    /// la fenêtre. La touche Échap, et elle seule : elle referme sans rien choisir.
    case dismiss
    /// Ouvrir un dossier ou un fichier d'une liste (Drive) par son nom : double-clic sur sa cellule.
    case openItem(String)
    /// 11/12 (D40) : remplir les champs reconnus d'un formulaire de commande avec l'identité d'essai ; jamais de carte, jamais
    /// d'envoi ; seulement des champs vides.
    case fillIdentity
    /// 11/12 : fermer une fenêtre de la page ou refuser les cookies (le ferme-fenêtres) ; sinon Échap. Distinct de .dismiss.
    case closePopup
    /// 11/12 (D41) : joindre un document au message ouvert (trouvé dans les dossiers personnels, collé dans le message ;
    /// jamais envoyé : l'envoi reste le clic gardé, avec le nom du fichier lu à voix haute).
    case attach(String)
}
struct ApplicationCommand: Equatable, Sendable {
    let app: SupportedApplication
    let operation: ApplicationOperation
}

enum ApplicationSpeechVocabulary {
    static func hints(filenames: [String], visibleControls: [String] = []) -> [String] {
        let applications = SupportedApplication.allCases
        let sceneHints = visibleControls.filter { !$0.isEmpty && $0.count <= 70 }.prefix(20).flatMap { [$0, "Clique sur " + $0] }
        let phrases = applications.map(\.name) + applications.map { "Ouvre " + $0.name }
            + ["Nouveau chat", "Nouvelle conversation", "Clique sur nouveau", "Ouvre l'application ChatGPT", "Ouvre l'application Claude"] + sceneHints
            + ["VoiceAction", "Gmail", "Va sur Gmail", "Répondre", "Réponds au mail", "Réponds au message", "Ouvre le premier mail", "Relis le brouillon", "Enregistre le brouillon", "Remplace le brouillon par", "Actus", "Discussions", "Main menu", "Je valide", "Reprends", "Attends ma validation", "Passe en mode Chat"]
            + ["Peux-tu", "Merci de", "Appuie sur", "Renseigne", "Sélectionne", "Crée un nouvel onglet", "Deuxième lien", "Bouton numéro deux", "En bas à droite", "Coin supérieur gauche", "Poursuis la mission", "Je confirme cette étape", "Coupe le microphone"]
            + ["Ouvre le test de réponse", "Ouvre le test de lecture", "Retiens ce bouton sous le nom", "Oublie le nom", "Numéro un", "Ouvre les tests vocaux", "Ouvre le test des boutons", "Ouvre le test de bouton", "Ouvre le test du formulaire", "Ouvre le test de messagerie", "Ouvre le test de navigation", "Clique sur Continuer en bas à droite", "Celui du bas", "Celui de gauche", "Non l'autre bouton", "Écris ici"]
            + applications.flatMap(\.aliases) + FileVoiceTarget.hints(filenames)
        var seen = Set<String>()
        return Array(phrases.filter { seen.insert(ApplicationTargetResolver.normalized($0)).inserted }.prefix(100))
    }
}

/// Vocabulaire opératoire : réécrit uniquement l'en-tête humain, jamais
/// les noms, URL ou textes qui suivent le verbe. Les ambiguïtés restent refusées.
enum ApplicationUtterance {
    static let politePattern = #"(?:est[- ]ce que vous (?:pouvez|pourriez)|(?:pouvez|pourriez)[- ]vous(?: bien)?|vous (?:pouvez|pourriez)(?: bien)?|je (?:voudrais|veux|souhaite|aimerais) que vous|je vous demande de|est[- ]ce que tu (?:peux|pourrais)|(?:peux|pourrais|veux|voudrais)[- ]tu(?: bien)?|tu (?:peux|pourrais)(?: bien)?|je (?:voudrais|veux|souhaite|aimerais) que tu|je te demande de|(?:je (?:voudrais|veux|souhaite|aimerais)|j[' ]aimerais|il faut|il faudrait) que|je (?:voudrais|veux|souhaite|aimerais)|j[' ](?:aimerais|aimerai)|merci de|s[' ]il te plait|s[' ]il vous plait|svp)"#
    static let families: [(String, [String])] = [
        ("affiche l'application", ["affiche l'application"]),
        ("ouvre", ["ouvre", "ouvres", "ouvriez", "ouvrez", "ouvrir", "lance", "lances", "lanciez", "lancez", "lancer", "demarre", "demarrer", "affiche", "afficher"]),
        ("clique sur", ["clique sur", "cliques sur", "cliquiez sur", "cliquez sur", "cliquer sur", "clique", "clic sur", "appuie sur", "appuyer sur", "presse sur", "presser sur", "active", "activer"]),
        ("recherche", ["recherche le contact", "cherche le contact", "chercher le contact", "rechercher le contact", "recherche", "rechercher", "cherche", "chercher", "fais une recherche de", "fais une recherche sur", "effectue une recherche sur"]),
        ("ecris", ["ecris", "ecrives", "ecrivez", "ecriviez", "ecrit", "ecrire", "dicte", "dicter", "saisis", "saisir", "tape", "taper", "inscris", "inscrire", "redige", "rediger"]),
        ("remplis", ["remplis", "rempli", "remplir", "renseigne", "renseigner", "complete", "completer"]),
        ("choisis", ["choisis", "choisi", "choisir", "choisit", "selectionne", "selectionner"]),
        ("coche", ["coche", "cocher", "coches", "mets une coche sur"]),
        ("decoche", ["decoche", "decocher", "decoches", "retire la coche de"]),
        ("va sur", ["va sur", "vas sur", "va vers", "vas vers", "va a", "aller sur", "navigue vers", "naviguer vers", "rends toi sur", "rends-toi sur", "accede a", "acceder a", "visite", "visiter", "ouvre le site"]),
        ("descends", ["descends", "descendre", "defile vers le bas", "defiler vers le bas", "scrolle vers le bas", "scroll vers le bas", "descends la page", "fais defiler vers le bas"]),
        ("remonte", ["remonte", "remonter", "defile vers le haut", "defiler vers le haut", "scrolle vers le haut", "scroll vers le haut", "remonte la page", "fais defiler vers le haut"]),
        ("reviens", ["reviens", "retour", "reviens en arriere", "retourne en arriere", "retourne a la page precedente", "reviens a la page precedente", "va a la page precedente", "page precedente"]),
        ("nouvel onglet", ["nouvel onglet", "ouvre un nouvel onglet", "ouvre un onglet", "cree un onglet", "cree un nouvel onglet", "creer un onglet", "creer un nouvel onglet", "ajoute un onglet", "ajoute un nouvel onglet", "ajouter un onglet", "ajouter un nouvel onglet"]),
        ("ferme", ["ferme", "fermer", "quitte", "quitter", "ferme l'application", "quitte l'application"]),
        ("reponds au mail", ["reponds aux mails", "reponds au mail", "repondre au mail", "reponds au message", "repondre au message", "reponds a ce mail", "reponds a ce message", "ouvre la reponse", "ouvre une reponse", "prepare une reponse", "reponds", "repondre"]),
        ("relis le brouillon", ["relis le brouillon", "relis mon brouillon", "lis le brouillon", "lis mon brouillon", "lis moi le brouillon", "lis-moi le brouillon", "relis la reponse", "lis la reponse"]),
        ("enregistre le brouillon", ["enregistre le brouillon", "enregistre mon brouillon", "sauvegarde le brouillon", "sauvegarde mon brouillon", "verifie la sauvegarde du brouillon", "verifie que le brouillon est enregistre"]),
        ("attends ma validation", ["attends ma validation", "attends mon accord", "attends mon feu vert", "attends que je valide", "fais une pause", "mets en pause", "pause"])
    ]
    static func tail(_ raw: String, pattern: String) -> String? {
        let folded = ApplicationCommandParser.normalized(raw)
        guard folded.utf16.count == raw.utf16.count,
              let regex = try? NSRegularExpression(pattern: pattern, options: .dotMatchesLineSeparators),
              let match = regex.firstMatch(in: folded, range: NSRange(folded.startIndex..., in: folded)),
              let range = Range(match.range(at: 1), in: raw) else { return nil }
        return String(raw[range])
    }
    static func stripPoliteness(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for _ in 0..<4 {
            guard let rest = tail(text, pattern: "^" + politePattern + #"(?:\s*[,.:]\s*|\s+)(.+)$"#) ?? tail(text, pattern: #"^merci d'(.+)$"#) else { break }
            text = rest
        }
        return text
    }
    /// Lia, 28/11 : Whisper met souvent un sujet devant l'ordre (« on recherche », « je cherche »,
    /// « je vais sur », « nous cherchons »). Retirer ce sujet seulement devant un verbe connu ou une
    /// négation : « on ne cherche pas » reste une négation, « on envoie » reste un envoi (refusé).
    static func stripSubject(_ raw: String) -> String {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let n = ApplicationCommandParser.normalized(text)
        guard n.utf16.count == text.utf16.count else { return text }
        func rest(after count: Int) -> String { String(text[text.index(text.startIndex, offsetBy: count)...]) }
        for (spoken, verb) in [("je vais ", "va "), ("on va ", "va "), ("nous allons ", "va "), ("je m'en vais sur ", "va sur ")] where n.hasPrefix(spoken) {
            return verb + rest(after: spoken.count)
        }
        let plural = ["cherchons": "cherche", "recherchons": "recherche", "ouvrons": "ouvre", "cliquons": "clique", "lancons": "lance",
                      "tapons": "tape", "ecrivons": "ecris", "remplissons": "remplis", "cochons": "coche", "decochons": "decoche",
                      "choisissons": "choisis", "fermons": "ferme", "descendons": "descends", "remontons": "remonte", "affichons": "affiche",
                      "envoyons": "envoie", "supprimons": "supprime", "partageons": "partage", "appelons": "appelle", "payons": "paie"]
        if n.hasPrefix("nous "), let word = n.dropFirst(5).split(separator: " ").first, let verb = plural[String(word)] {
            return verb + rest(after: 5 + word.count)
        }
        let variants: [String] = Array(families.map { $0.1 }.joined())
        let verbs = Set(variants.compactMap { $0.split(separator: " ").first.map(String.init) })
            .union(["envoie", "envoyer", "supprime", "efface", "publie", "paie", "achete", "partage", "transfere", "appelle", "telephone"])
        func firstWord(_ s: Substring) -> String { String(s.prefix { $0.isLetter }) }
        // Alex, 01/12 : « tu ouvres le mail », « tu m'ouvres », « peux-tu m'ouvrir » : même règle, devant un verbe connu
        for subject in ["tu m'", "vous m'", "tu me ", "vous me ", "moi je ", "je ", "j'", "on ", "nous ", "tu ", "vous ", "m'", "me "] where n.hasPrefix(subject) {
            let after = n.dropFirst(subject.count)
            if verbs.contains(firstWord(after)) { return rest(after: subject.count) }
            // négation d'un geste connu (« on ne cherche pas ») ; « je ne sais pas » reste une réponse
            let negatedVerb = after.hasPrefix("ne ") ? after.dropFirst(3) : after.hasPrefix("n'") ? after.dropFirst(2) : nil
            if let negatedVerb, verbs.contains(firstWord(negatedVerb)) { return rest(after: subject.count) }
        }
        return text
    }
    static func canonical(_ raw: String) -> String {
        let text = stripSubject(stripPoliteness(raw))
        if negated(text) { return text }
        let aliases = families.flatMap { canonical, variants in variants.map { ($0, canonical) } }.sorted { $0.0.count > $1.0.count }
        for (alias, verb) in aliases {
            let pattern = "^" + NSRegularExpression.escapedPattern(for: alias)
            if let rest = tail(text, pattern: pattern + #"(?:\s*[,.:]\s*|\s+)(.+)$"#) { return trimGesturePoliteness(verb + " " + rest, verb: verb) }
            if ApplicationCommandParser.normalized(text).trimmingCharacters(in: CharacterSet(charactersIn: " .!?")) == alias { return verb }
        }
        return text
    }
    private static func trimGesturePoliteness(_ raw: String, verb: String) -> String {
        guard ["ouvre", "affiche l'application", "clique sur", "va sur", "descends", "remonte", "reviens", "nouvel onglet", "ferme", "reponds au mail", "relis le brouillon", "enregistre le brouillon", "attends ma validation"].contains(verb) else { return raw }
        return tail(raw, pattern: #"^(.+?)(?:,?\s+)(?:s[' ]il te plait|s[' ]il vous plait|svp)\s*[.!?]*$"#) ?? raw
    }
    static func clause(_ raw: String) -> String {
        let text = stripPoliteness(raw)
        for app in SupportedApplication.allCases {
            for alias in app.aliases {
                let name = NSRegularExpression.escapedPattern(for: ApplicationCommandParser.normalized(alias))
                if let rest = tail(text, pattern: #"^(?:dans|sur|avec) (?:l'application |l'app |le navigateur )?"# + name + #"\s*[,.:]?\s+(.+)$"#) {
                    return "Dans " + app.name + ", " + canonical(rest)
                }
            }
        }
        return canonical(text)
    }
    /// Alex, 01/12 : « Dans Firefox, tu as ouvert Gmail et je veux que tu ouvres le mail… », « le mail… qui est dans
    /// mon Gmail, que tu as déjà ouvert ». Un rappel de ce qui est déjà fait n'est pas une étape : le retirer avant de
    /// découper la mission (sinon « tu as ouvert Gmail » devenait une étape inconnue et tout était refusé).
    static func dropContext(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let leading = #"^((?:dans|sur) [^,]+?\s*,\s*)?(?:(?:tu as|t'as|j'ai|on a) (?:deja |bien )?ouvert|(?:tu es|t'es|je suis|on est) (?:deja )?(?:sur|dans)|(?:gmail|la page|ma boite|la boite) est (?:deja )?ouverte?)\b[^,]*?(?:\s*,\s*(?:et |alors |donc )?|\s+(?:et|alors|donc)\s+)(.+)$"#
        if let parts = groups(text, pattern: leading), let rest = parts[1], !rest.isEmpty {
            text = (parts[0] ?? "") + rest
        }
        let trailing = #"^(.+?)(?:\s*,?\s*(?:qui (?:est|se trouve) |que tu vois )?dans (?:mon |ma |la |le |ta )?(?:gmail|boite de reception|boite mail|messagerie)\b)?(?:\s*,?\s*(?:que|qu')\s*(?:tu as|t'as|j'ai|on a) (?:deja )?ouverte?)?(\s*[.!?]*)$"#
        if let parts = groups(text, pattern: trailing), let head = parts[0] { text = head + (parts[1] ?? "") }
        return text
    }
    /// Groupes d'une expression lue sur le texte désaccentué, rendus dans le texte d'origine (nil = groupe absent).
    static func groups(_ raw: String, pattern: String) -> [String?]? {
        let n = ApplicationCommandParser.normalized(raw)
        guard n.utf16.count == raw.utf16.count,
              let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]),
              let m = regex.firstMatch(in: n, range: NSRange(n.startIndex..., in: n)) else { return nil }
        return (1..<m.numberOfRanges).map { Range(m.range(at: $0), in: raw).map { String(raw[$0]) } }
    }
    static func negated(_ raw: String) -> Bool {
        let text = ApplicationCommandParser.normalized(stripSubject(stripPoliteness(raw)))
        return text.range(of: #"^(?:ne (?:pas|jamais) \w+|(?:ne |n')\w+(?:\s+\w+){0,2}\s+(?:pas|jamais)|(?:ouvre|ouvrir|clique|cliquer|appuie|ecris|dicte|saisis|envoie|supprime|ferme|quitte)\s+(?:pas|jamais))\b"#, options: .regularExpression) != nil
    }
    static var startPattern: String {
        let variants: [String] = families.flatMap { entry -> [String] in entry.1 }
        let words = Set(variants.compactMap { variant -> String? in variant.split(separator: " ").first.map { String($0) } })
        return words.sorted().map(NSRegularExpression.escapedPattern).joined(separator: "|")
            + "|remplace|prepare|attends|passe|enregistre|sauvegarde|relis|reponds|repondre|ne|n'|double-clique|double"
    }
}

/// Les phrases d'achat (11/12/2026, tests d'achat réels d'Ana sur decathlon.fr : « ajoute au panier », « refuse les cookies »,
/// « sur le site Decathlon dans Chrome, cherche une gourde » n'étaient pas comprises). Chaque phrase devient un geste déjà
/// connu et déjà gardé : un clic sur un nom visible (« Ajouter au panier » attend le « oui » d'Alex, D37 ; « Supprimer »
/// et « Passer commande » seulement sur un panier et avec son « oui », D40), Échap ou le ferme-fenêtres, la recherche de la
/// page. Aucun nouveau pouvoir : payer reste refusé partout.
enum ShoppingCommand {
    static let cart = #"(?:panier|caddie|cart)"#
    static let article = #"(?:(?:le|la|les|l'|un|une|des|ce|cet|cette|ces|mon|ma|mes) ?)"#

    /// « Sur le site Decathlon dans Chrome, cherche une gourde » → « dans Chrome, cherche une gourde sur ce site ».
    static func siteFirst(_ text: String) -> String {
        let browsers = #"(chrome|google chrome|firefox|safari)"#
        guard let p = groups(text, #"^sur (?:le site (?:de |d')?|ce site |le site )?([^,]+?)\s+(?:dans|sur|avec) "# + browsers + #"\s*[,.:]?\s+(.+)$"#),
              p.count == 3 else { return text }
        let rest = p[2].trimmingCharacters(in: CharacterSet(charactersIn: " ,.!?"))
        let n = ApplicationCommandParser.normalized(rest)
        // relecture à froid du 11/12 : le site nommé n'est pas forcément celui qui est devant ; on garde son nom (recherche)
        if n.hasPrefix("cherche ") || n.hasPrefix("recherche ") { return "dans \(p[1]), \(rest) sur le site \(p[0])" }
        return "dans \(p[1]), \(rest)"
    }

    static func parse(_ raw: String) -> ApplicationOperation? {
        let n = ApplicationCommandParser.normalized(raw).trimmingCharacters(in: CharacterSet(charactersIn: " ,.!?"))
        let s = raw.trimmingCharacters(in: CharacterSet(charactersIn: " ,.!?"))
        // ajouter au panier (le clic garde la règle d'achat : le « oui » d'Alex quand une IA le demande)
        if n.range(of: #"^(?:ajoute|ajouter|ajoutes|mets|mettre|met|place|rajoute)(?:-(?:le|la|les|moi|y))?(?: .+?)? (?:au|dans le|dans mon|a mon) "# + cart + "$", options: .regularExpression) != nil
            || n.range(of: #"^(?:ajout|ajoute|ajouter) au "# + cart + "$", options: .regularExpression) != nil {
            return .click("Ajouter au panier")
        }
        // cookies et fenêtres gênantes : le ferme-fenêtres (refuse les cookies, ferme le dialogue)
        if n.range(of: #"^(?:refuse|refuser|refuses|decline)(?: tous| toutes)?(?: les)? cookies?$"#, options: .regularExpression) != nil
            || n.range(of: #"^(?:ferme|fermer|enleve|enlever|vire|virer|retire|ignore)(?: la| le| les| cette| ce| ces)? (?:banniere (?:des |de )?)?cookies?$"#, options: .regularExpression) != nil
            || n.range(of: #"^(?:ferme|fermer|enleve|enlever|vire|virer|retire|ignore|cache|refuse)(?: la| le| les| cette| ce| ces| l')? ?(?:pop ?-?up|popup|fenetre(?: qui gene)?|publicite|pub|banniere|newsletter|promo|promotion|offre|fenetre surgissante|modale|bandeau)s?$"#, options: .regularExpression) != nil {
            return .closePopup
        }
        // le panier
        if n.range(of: #"^(?:ouvre|affiche|montre(?: moi)?|voir|regarde|va (?:au|dans le|dans mon|sur le|sur mon)|vas (?:au|dans le|dans mon)|consulte)(?: le| mon)? "# + cart + "$", options: .regularExpression) != nil
            || n.range(of: #"^(?:va|vas) au "# + cart + "$", options: .regularExpression) != nil {
            return .click("Panier")
        }
        // retirer un article (le clic garde D40 : un panier, et le « oui » d'Alex) ; l'article nommé est gardé dans le nom visé
        // (« Supprimer Câble USB »), pour que le « oui » d'Alex porte sur LUI, jamais sur un autre
        if let parts = groups(s, #"^(?:retire|retirer|enleve|enlever|supprime|supprimer|vire|virer|ote|oter)(?: (.+?))? (?:du|de mon) "# + cart + "$") {
            let what = (parts.first ?? "").replacingOccurrences(of: #"^(?:le|la|les|l'|cet|cette|ce|un|une|mon|ma)\s*"#, with: "", options: [.regularExpression, .caseInsensitive])
                .trimmingCharacters(in: .whitespaces)
            let pronoun = ["le", "la", "les", "l'", "ça", "ca", "cela", "", "article", "cet article", "ce produit"].contains(what.lowercased())
            return .click(pronoun ? "Supprimer" : "Supprimer " + what)
        }
        // aller au formulaire (D40 : seulement depuis un panier, avec le « oui »)
        if n.range(of: #"^(?:valide|valider|confirme le|confirme mon)(?: le| mon)? "# + cart + "$", options: .regularExpression) != nil { return .click("Valider mon panier") }
        if n.range(of: #"^(?:passe|passer|va|vas)(?: a| la| ma)? commande$|^commande$|^va a la caisse$|^passe en caisse$"#, options: .regularExpression) != nil { return .click("Passer commande") }
        // le formulaire de commande : l'identité d'essai (jamais de carte, jamais envoyé)
        if n.range(of: #"^(?:remplis|remplir|complete|completer|renseigne|renseigner)(?: le| ce| les| mon)? (?:formulaire|champs|coordonnees|adresse de livraison|informations)(?: .*)?$"#, options: .regularExpression) != nil
            || n.range(of: #"^(?:mets|utilise|tape|ecris)(?: l')? ?identite d'?essai.*$"#, options: .regularExpression) != nil {
            return .fillIdentity
        }
        // taille, couleur : le bouton qui porte ce nom
        if let size = groups(s, #"^(?:choisis|choisir|choisi|prends|prendre|selectionne|selectionner|mets|met|clique sur)(?: la)? taille (.+)$"#)?.first, !size.isEmpty {
            return .click(size.count <= 3 ? size.uppercased() : size)
        }
        if let colour = groups(s, #"^(?:choisis|choisir|prends|prendre|selectionne|selectionner|mets|met)(?: la)? couleur (.+)$"#)?.first, !colour.isEmpty {
            return .click(colour)
        }
        // la quantité : le menu « Quantité »
        if let q = groups(s, #"^(?:mets|met|change|passe|choisis|regle|selectionne)(?: la)? quantite (?:a |de |sur |en )?(.+)$"#)?.first,
           let count = Self.count(q) {
            return .choose(option: String(count), field: "Quantité")
        }
        // chercher sur ce site : le champ de recherche de la page, jamais Google
        if let what = groups(s, #"^(?:cherche|recherche|trouve)(?: moi)? (.+?) sur (?:ce|le) site$"#)?.first ?? groups(s, #"^sur (?:ce|le) site,? (?:cherche|recherche) (.+)$"#)?.first,
           !what.isEmpty {
            // « cherche une gourde sur ce site » : le site cherche « gourde » (l'article dit n'est pas un mot du produit)
            let bare = what.replacingOccurrences(of: #"^(?:une?|des|du|de la|de l'|le|la|les|l')\s*"#, with: "", options: [.regularExpression, .caseInsensitive])
            return .searchPage(bare.isEmpty ? what : bare)
        }
        return nil
    }

    /// Une quantité dite : « 2 », « deux », « trois exemplaires » ; de 1 à 20.
    static func count(_ raw: String) -> Int? {
        let w = ApplicationCommandParser.normalized(raw).split(separator: " ").first.map(String.init) ?? ""
        if let n = Int(w), (1...20).contains(n) { return n }
        let names = ["un": 1, "une": 1, "deux": 2, "trois": 3, "quatre": 4, "cinq": 5, "six": 6, "sept": 7, "huit": 8, "neuf": 9, "dix": 10]
        return names[w]
    }

    /// Les groupes d'un motif, lus sur le texte désaccentué mais rendus dans le texte d'origine (mêmes positions).
    static func groups(_ s: String, _ pattern: String) -> [String]? {
        let n = ApplicationCommandParser.normalized(s)
        guard n.utf16.count == s.utf16.count, let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators, .caseInsensitive]),
              let m = regex.firstMatch(in: n, range: NSRange(n.startIndex..., in: n)) else { return nil }
        return (1..<m.numberOfRanges).compactMap { Range(m.range(at: $0), in: s).map { String(s[$0]) } }
    }
}

/// « Joins le devis de mars », « joindre le fichier facture.pdf au message », « ajoute la photo plage en pièce jointe ».
enum AttachCommand {
    static func parse(_ raw: String) -> String? {
        let s = raw.trimmingCharacters(in: CharacterSet(charactersIn: " ,.!?"))
        let pattern = #"^(?:joins|joindre|joint|attache|attacher|ajoute|ajouter|mets|mettre)(?:[- ]le|[- ]la|[- ]les)?(?: moi)? (?:(?:le|la|les|l'|un|une|mon|ma|mes) )?(?:(?:fichier|document|doc|photo|image|video|pdf|piece jointe)s? )?(.+?)(?: (?:au|a ce|dans le|en) (?:message|mail|e-mail|courriel|piece jointe))?$"#
        let n = ApplicationCommandParser.normalized(s)
        // « joins », « joindre », « pièce jointe » : sans eux, seulement « ajoute/mets le fichier|document|photo … »
        let joinVerb = n.range(of: #"^(?:joins|joindre|joint|attache|attacher)\b"#, options: .regularExpression) != nil
        let fileWord = n.range(of: #"\b(?:fichier|document|doc|photo|image|video|pdf|piece jointe)s?\b"#, options: .regularExpression) != nil
        // « joins l'appel », « joindre le groupe » : rejoindre, pas joindre un fichier
        if n.range(of: #"\b(?:appel|appels|reunion|groupe|discussion|conversation|salon|meeting|call|visio|equipe)\b"#, options: .regularExpression) != nil, !fileWord { return nil }
        guard joinVerb || fileWord, !n.contains("panier"), let what = ShoppingCommand.groups(s, pattern)?.first else { return nil }
        let clean = what.trimmingCharacters(in: CharacterSet(charactersIn: " ,.!?«»\"'"))
        return clean.isEmpty ? nil : clean
    }
}

/// Alex, 01/12 : ouvrir un mail visible par son expéditeur ou son sujet, le dernier, le premier non lu ;
/// préparer un nouveau message. Seulement dans un navigateur (Gmail). L'envoi reste refusé ailleurs.
enum ApplicationMailRequest {
    static let noun = #"(?:mail|message|e-mail|email|courriel|mel)"#
    static func parse(_ raw: String) -> ApplicationOperation? {
        let article = #"(?:le |la |l'|un |une |ce |cet |mon |ma )?"#
        // Démo du 09/12 au micro : « Clique sur le mail entretien développeur » partait en clic sur un nom introuvable.
        // Cliquer, afficher, lire, montrer UN MAIL = l'ouvrir (seulement devant le mot mail/message).
        var body = raw
        if let r = ApplicationCommandParser.normalized(raw).range(of: #"^(?:clique sur|clique|appuie sur|affiche|lis|lit|montre moi|montre-moi|montre|va sur|va dans) (?=(?:le |la |l'|un |une |ce |cet |mon |ma )?(?:(?:premier|deuxieme|second|troisieme|quatrieme|cinquieme|dernier|plus recent) )?"# + noun + #"\b)"#, options: .regularExpression),
           raw.utf16.count == ApplicationCommandParser.normalized(raw).utf16.count {
            let cut = raw.utf16.index(raw.utf16.startIndex, offsetBy: ApplicationCommandParser.normalized(raw).utf16.distance(from: ApplicationCommandParser.normalized(raw).utf16.startIndex, to: r.upperBound))
            body = "ouvre " + String(raw[cut...])
        }
        let n = ApplicationCommandParser.normalized(body).trimmingCharacters(in: CharacterSet(charactersIn: " ,.!?"))
        if let compose = composition(body) { return compose }
        guard n.hasPrefix("ouvre ") else { return nil }
        // « ouvre le mail de X et envoie-le » : l'envoi ne se glisse pas dans un nom de mail
        if n.range(of: #"\b(?:envoie|envoyer|envoies|transfere|transferer|transferes|supprime|supprimer|efface|effacer|partage|partager|forward|send|delete)\b"#, options: .regularExpression) != nil {
            return .unsupported("Le MVP prépare les brouillons et s'arrête avant l'envoi, la publication, la suppression ou le paiement.")
        }
        // premier / deuxième / dernier mail non lu
        if let parts = ApplicationUtterance.groups(n, pattern: "^ouvre " + article + #"(?:(.+?) )?"# + noun + #"s? non lus?$"#) {
            guard let word = parts[0] else { return .openUnreadMail(1) }
            if ["dernier", "plus recent"].contains(word) { return .openUnreadMail(1) }
            return ApplicationSpokenNumber.rank(word).map(ApplicationOperation.openUnreadMail)
        }
        // le dernier mail (le plus récent est en haut de la liste)
        if n.range(of: "^ouvre " + article + #"(?:dernier|plus recent)(?: "# + noun + #")?(?: recu| arrive)?$"#, options: .regularExpression) != nil
            || n.range(of: "^ouvre " + article + noun + #" (?:le plus recent|le dernier|recu en dernier)$"#, options: .regularExpression) != nil {
            return .openMail(1)
        }
        let from = #"(?:de la part de |venant de |qui vient de |envoye par |recu de |de |d'|du |des )"#
        let about = #"(?:intitule |qui s'appelle |a propos de |concernant |avec l'objet |sur |objet )?"#
        let patterns = ["^ouvre " + article + noun + "s? " + from + "(.+)$",
                        "^ouvre " + article + noun + " " + about + "(.+)$",
                        "^ouvre " + article + "(.+?) " + noun + "$"]
        for pattern in patterns {
            guard let parts = ApplicationUtterance.groups(body.trimmingCharacters(in: CharacterSet(charactersIn: " ,.!?")), pattern: pattern),
                  let raw = parts[0] else { continue }
            let name = ApplicationCommandParser.clean(raw)
            let folded = ApplicationCommandParser.normalized(name)
            // un rang (« ouvre le premier mail. », « le mail numéro 2 ») : le point final cachait ces phrases à l'ancien motif
            let rankText = folded.replacingOccurrences(of: #"^(?:numero |n° ?|n )"#, with: "", options: .regularExpression)
            if let rank = ApplicationSpokenNumber.rank(rankText) { return .openMail(rank) }
            if name.isEmpty || ["suivant", "precedent", "non lu", "non lus"].contains(folded) { return nil }
            return .openMailNamed(name)
        }
        return nil
    }
    /// « prépare un brouillon pour essai@example.com qui dit Bonjour », « écris un mail à Paul : … »,
    /// « rédige un brouillon pour Paul avec l'objet Réunion qui dit … ».
    static func composition(_ body: String) -> ApplicationOperation? {
        let verb = #"^(?:prepare[rz]?|ecris|ecrit|ecrire|ecrivez|redige[rz]?|fais|faire|faites|cree[rz]?|commence[rz]?)(?:[- ]moi)? (?:un |une |le |mon )?(?:brouillon|nouveau message|nouveau mail|mail|message|e-mail|email|courriel)(?: de brouillon)?"#
        let to = #" (?:pour|a|à|destine a|adresse a|a destination de) (.+?)"#
        let subject = #"(?:,? (?:avec (?:l'objet|le sujet|pour objet)|objet) (.+?))?"#
        let text = #"(?:,? (?:qui dit que|qui dit|disant|avec le texte|avec le message|en disant|pour dire)\s*|\s*[:：]\s*)(.+)$"#
        guard let parts = ApplicationUtterance.groups(body.trimmingCharacters(in: .whitespacesAndNewlines), pattern: verb + to + subject + text),
              let recipient = parts[0], let message = parts[2] else { return nil }
        let r = ApplicationCommandParser.clean(recipient), m = ApplicationCommandParser.unquote(message).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !r.isEmpty, !m.isEmpty else { return nil }
        return .compose(to: r, subject: parts[1].map(ApplicationCommandParser.clean) ?? "", body: m)
    }
}

/// Nombres français prononcés et ordinaux, bornés aux rangs du pilote.
enum ApplicationSpokenNumber {
    static func cardinal(_ n: Int) -> String {
        let small = ["zero", "un", "deux", "trois", "quatre", "cinq", "six", "sept", "huit", "neuf", "dix", "onze", "douze", "treize", "quatorze", "quinze", "seize", "dix sept", "dix huit", "dix neuf"]
        if n < 20 { return small[n] }
        if n < 70 {
            let tens = [2: "vingt", 3: "trente", 4: "quarante", 5: "cinquante", 6: "soixante"][n / 10]!
            return tens + (n % 10 == 0 ? "" : n % 10 == 1 ? " et un" : " " + small[n % 10])
        }
        if n < 80 { return "soixante" + (n == 71 ? " et " : " ") + small[n - 60] }
        return "quatre vingt" + (n == 80 ? "" : " " + small[n - 80])
    }
    static let cardinalRanks: [String: Int] = {
        var map: [String: Int] = [:]
        for n in 1...99 {
            map[cardinal(n)] = n
            if n >= 70 {
                let tens = n < 80 ? "septante" : n < 90 ? "huitante" : "nonante"
                map[tens + (n % 10 == 0 ? "" : n % 10 == 1 ? " et un" : " " + cardinal(n % 10))] = n
            }
        }
        map["quatre vingts"] = 80
        return map
    }()
    static let ordinalRanks: [String: Int] = {
        var map: [String: Int] = ["premier": 1, "premiere": 1, "second": 2, "seconde": 2]
        for (name, n) in cardinalRanks {
            var words = name.split(separator: " ").map(String.init)
            let last = words.removeLast()
            let stem = last == "cinq" ? "cinqu" : last == "neuf" ? "neuv" : last == "vingts" ? "vingt" : last.hasSuffix("e") ? String(last.dropLast()) : last
            words.append(stem + "ieme")
            map[words.joined(separator: " ")] = n
        }
        return map
    }()
    static func rank(_ raw: String, ordinalOnly: Bool = false) -> Int? {
        guard !raw.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("-") else { return nil }
        let text = FileVoiceTarget.words(raw).joined(separator: " ")
        if let n = ordinalRanks[text] { return n }
        if !ordinalOnly, let n = cardinalRanks[text] { return n }
        let pattern = ordinalOnly ? #"^([1-9][0-9]?)(?:e|eme|ieme|er|ere|nd|re)$"# : #"^([1-9][0-9]?)(?:e|eme|ieme|er|ere|nd|re)?$"#
        guard let value = ApplicationUtterance.tail(text, pattern: pattern) else { return nil }
        return Int(value)
    }
}

enum ApplicationCommandParser {
    static let maximumSteps = 64
    /// Navigateur visé par un site sans application nommée ni en cours. Le moteur le
    /// renseigne avec le navigateur au premier plan ; Chrome sinon (et dans les tests).
    nonisolated(unsafe) static var defaultBrowser: SupportedApplication = .chrome

    static func plan(_ spoken: String, current: SupportedApplication?) -> [ApplicationCommand]? {
        let text = expandedFieldList(ApplicationUtterance.dropContext(spoken))
        if let completed = completedBareTarget(text) { return plan(completed, current: current) }
        let n = normalized(text)
        // Banc réel du 09/12 : « Dans WhatsApp, ouvre la discussion avec Grégoire » était refusé. Ouvrir une discussion =
        // chercher la personne puis cliquer sur son nom (deux gestes que VoiceAction prouve déjà).
        if n.utf16.count == text.utf16.count,
           let re = try? NSRegularExpression(pattern: #"^(.*?)\b(?:ouvre|ouvrir|va dans|affiche|montre moi|montre-moi|montre) (?:la |le |les |ma |mon )?(?:discussion|conversation|chat) (?:avec |de |d')(.+?)[ .!?]*$"#),
           let m = re.firstMatch(in: n, range: NSRange(n.startIndex..., in: n)),
           let before = Range(m.range(at: 1), in: text), let who = Range(m.range(at: 2), in: text) {
            let name = clean(String(text[who]))
            if !name.isEmpty, !normalized(name).contains(" puis "), !normalized(name).contains(" et ") {
                return plan(String(text[before]) + "cherche " + name + " puis clique sur " + name, current: current)
            }
        }
        let aliases = SupportedApplication.allCases.flatMap(\.aliases)
            .map { NSRegularExpression.escapedPattern(for: normalized($0)) }.joined(separator: "|")
        let appPrefix = "(?:(?:dans|sur|avec) (?:l'application |l'app |le navigateur )?(?:" + aliases + ")\\s*[,.:]?\\s+)?"
        let polite = "(?:" + ApplicationUtterance.politePattern + #"(?:\s*[,.:]\s*|\s+)|merci d')*"#
        let pattern = #"\s*(?:;|\s+(?:et puis|et ensuite|apres quoi|apres ca|puis|ensuite|et)[,.:]?)\s+(?="# + polite + appPrefix + polite + "(?:" + ApplicationUtterance.startPattern + #")\b)"#
        guard n.utf16.count == text.utf16.count,
              let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return nil }
        let quotes = quoteRanges(text)
        let matches = regex.matches(in: n, range: NSRange(n.startIndex..., in: n)).filter { match in
            guard let range = Range(match.range, in: text) else { return false }
            return !quotes.ranges.contains { $0.contains(range.lowerBound) }
        }
        var start = text.startIndex
        var context = current
        var commands: [ApplicationCommand] = []
        func rejected(_ reason: String) -> [ApplicationCommand]? {
            (commands.first?.app ?? parse(text, current: current)?.app ?? current).map {
                [.init(app: $0, operation: .unsupported(reason))]
            }
        }
        for match in matches {
            guard let range = Range(match.range, in: text) else { return rejected("Découpage de la mission non reconnu.") }
            let clause = String(text[start..<range.lowerBound])
            guard let command = parse(clause, current: context) else {
                return rejected("Une étape de la mission n'est pas reconnue. Aucune étape n'a été lancée.")
            }
            // « écris X dans le champ Y » : le texte est borné par le nom du champ, ce n'est pas une dictée ouverte
            let boundedFill = normalized(clause).range(of: #"\becris .+ dans (?:le champ|la zone de texte|la zone|la case) "#, options: .regularExpression) != nil
            if isDictation(command) && !delimitedBody(clause) && !boundedFill {
                if quotes.unclosed { return rejected("Le texte entre guillemets n'est pas fermé. Aucune étape n'a été lancée.") }
                guard let draft = parse(String(text[start...]), current: context) else { return rejected("Dictée non reconnue.") }
                commands.append(draft)
                return commands.count <= maximumSteps ? commands : rejected("Une mission contient au maximum 64 étapes.")
            }
            commands.append(command)
            guard commands.count < maximumSteps else { return rejected("Une mission contient au maximum 64 étapes.") }
            context = command.app
            start = range.upperBound
        }
        guard let last = parse(String(text[start...]), current: context) else {
            return commands.isEmpty ? nil : rejected("La dernière étape n'est pas reconnue. Aucune étape n'a été lancée.")
        }
        commands.append(last)
        if quotes.unclosed { return rejected("Le texte entre guillemets n'est pas fermé. Aucune étape n'a été lancée.") }
        return commands
    }
    /// « écris Alex dans le champ du nom et essai dans les commentaires » : deux saisies dites en une fois.
    /// Réécrit en « écris … dans le champ … et écris … dans le champ … », seulement pour cette forme exacte.
    static func expandedFieldList(_ text: String) -> String {
        let pattern = #"^(.*?\b(?:ecris|ecrit|ecrire|tape|saisis) .+? dans (?:le champ|la zone|la case|les|le|la) .+?) et (?!(?:ecris|ecrit|tape|saisis|clique|ouvre|va|envoie|coche)\b)(.+?) dans (?:le champ |la zone |la case |les |le |la )(?:du |de la |de l'|des |d')?(.+?)((?:,? sans (?:l')?(?:envoyer|valider|soumettre))?[.!]?)$"#
        guard let parts = ApplicationUtterance.groups(text, pattern: pattern), parts.count == 4,
              let first = parts[0], let second = parts[1], let field = parts[2] else { return text }
        return first + " et écris " + second + " dans le champ " + field + (parts[3] ?? "")
    }
    /// « Ouvre Gmail et Inbox » (16/10) : un simple nom après « et » est la cible suivante.
    /// Une app ou un site s'ouvre (« Ouvre WhatsApp et Telegram ») ; sinon c'est un clic.
    /// Rien n'est complété si ce qui suit « et » commence déjà par un verbe.
    static func completedBareTarget(_ text: String) -> String? {
        let pattern = #"^\s*((?:ouvre|ouvrir|lance|va sur|vas sur)\s+[^,;]+?)\s+et\s+([^,;]+?)[.!]?\s*$"#
        guard let re = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
              let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let r1 = Range(m.range(at: 1), in: text), let r2 = Range(m.range(at: 2), in: text) else { return nil }
        let head = String(text[r1]), tail = String(text[r2]).trimmingCharacters(in: .whitespaces)
        let nTail = normalized(tail)
        let verbs = ApplicationUtterance.startPattern + "|clique|ouvre|va|reviens|attends|puis|ensuite"
        if nTail.range(of: "^(?:" + verbs + ")\\b", options: .regularExpression) != nil { return nil }
        guard parse(head, current: nil) != nil || parse(head, current: .chrome) != nil else { return nil }
        let isApp = SupportedApplication.allCases.contains { app in app.aliases.contains { normalized($0) == nTail } }
        let isSite = ["gmail", "drive", "youtube", "google", "agenda"].contains(nTail)
        return head + (isApp || isSite ? " et ouvre " : " et clique sur ") + tail
    }

    private static func isDictation(_ command: ApplicationCommand) -> Bool {
        switch command.operation { case .draft, .fill, .replaceDraft, .replaceDraftFragment, .replyWith, .compose: true; default: false }
    }
    private static func delimitedBody(_ raw: String) -> Bool {
        let clause = ApplicationUtterance.clause(raw)
        let body = captures(clause, pattern: #"(?:^|\s)ecris dans (?:le champ|la zone de texte) .+? (?:avec|:) (.+)$"#)?.first
            ?? captures(clause, pattern: #"(?:^|\s)(?:ecris|ecrit|ecrire|dicte|saisis|prepare (?:un|le) brouillon)(?:\s*[:：,])? (.+)$"#)?.first
            ?? captures(clause, pattern: #"(?:^|\s)(?:remplis|rempli|remplir)(?:\s*[:：,])? .+? avec (.+)$"#)?.first
        if case .replaceDraftFragment = parse(clause, current: .chrome)?.operation {
            let spans = quoteRanges(clause)
            return !spans.unclosed && spans.ranges.count == 2
        }
        let correction = capture(clause, pattern: #"(?:^|\s)remplace (?:le |mon )?brouillon par (.+)$"#)
        guard let body = body ?? correction else { return false }
        let cleaned = body.trimmingCharacters(in: .whitespacesAndNewlines)
        let ranges = quoteRanges(cleaned)
        return !ranges.unclosed && ranges.ranges.count == 1
            && ranges.ranges.first?.lowerBound == cleaned.startIndex && ranges.ranges.first?.upperBound == cleaned.endIndex
    }
    private static func quoteRanges(_ text: String) -> (ranges: [Range<String.Index>], unclosed: Bool) {
        var spans: [Range<String.Index>] = []
        var opening: String.Index?
        var closing: Character?
        for index in text.indices {
            let c = text[index]
            if let expected = closing {
                if c == expected, let start = opening {
                    spans.append(start..<text.index(after: index)); opening = nil; closing = nil
                }
            } else if c == "«" || c == "“" || c == "\"" {
                opening = index; closing = c == "«" ? "»" : (c == "“" ? "”" : "\"")
            }
        }
        if let opening { spans.append(opening..<text.endIndex) }
        return (spans, closing != nil)
    }
    static func normalized(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "fr_FR"))
            .replacingOccurrences(of: "’", with: "'")
    }
    /// Les noms dans un corps dicté ne changent jamais la cible. Seuls les
    /// préfixes « dans X », les suffixes « dans X » et « ouvre X » la fixent.
    static func parse(_ text: String, current: SupportedApplication?) -> ApplicationCommand? {
        var body = ApplicationUtterance.clause(ShoppingCommand.siteFirst(text))
        var target: SupportedApplication?
        for app in SupportedApplication.allCases {
            for alias in app.aliases {
                let a = NSRegularExpression.escapedPattern(for: normalized(alias))
                // « Chrome, sur Drive » (sans verbe, 17/10 au micro) : ouvrir l'app sur ce site
                if let site = capture(body, pattern: "^" + a + #"\s*,?\s+sur (.+)$"#), let u = url(site) {
                    return .init(app: app, operation: .navigate(u))
                }
                // Démo du 09/12 au micro : « Ouvre dans Chrome, lemonde.fr », « Va dans Chrome sur lemonde.fr » : le verbe
                // AVANT l'app. On retire « dans Chrome » et on garde le verbe devant le reste.
                if let parts = captures(body, pattern: "^(ouvre|ouvrir|recherche|cherche|affiche|lance|navigue vers|va sur|vas sur) (?:dans|sur|avec) " + a + "\\s*[,.:]?\\s+(.+)$"), parts.count == 2 {
                    target = app; body = parts[0] + " " + parts[1]; break
                }
                if let rest = capture(body, pattern: "^(?:va|vas) (?:dans|sur) " + a + "\\s*[,.:]?\\s+(?:sur |vers )?(.+)$") {
                    target = app; body = "va sur " + rest; break
                }
                if let match = capture(body, pattern: "^(?:dans|sur) " + a + "\\s*[,.:]?\\s+(.+)$") {
                    target = app; body = match; break
                }
                if !beginsDictation(body), let match = capture(body, pattern: "^(.+?)\\s+(?:dans|sur|avec) " + a + "[.!?]*$") {
                    target = app; body = match; break
                }
                if let tail = capture(body, pattern: "^(?:ouvre|ouvrir|lance|lancer|affiche)(?: l'application| l'app)? " + a + "\\b(?=$|[,!?]|\\s|\\.$)(.*)$") {
                    target = app
                    let cleaned = tail.trimmingCharacters(in: CharacterSet(charactersIn: " ,.!?"))
                    if cleaned.isEmpty { return .init(app: app, operation: .open) }
                    if cleaned.lowercased().hasPrefix("sur ") {
                        return .init(app: app, operation: url(String(cleaned.dropFirst(4))).map(ApplicationOperation.navigate) ?? .unsupported("Adresse non reconnue."))
                    }
                    body = cleaned; break
                }
            }
            if target != nil { break }
        }
        // 16/10 : « Ouvre Gmail » juste après le lancement (aucune app en cours) tombait sur
        // l'ancien moteur. Un SITE sans application nommée vise le navigateur par défaut.
        if target == nil, current == nil,
           let value = capture(body, pattern: "^(?:va sur|vas sur|navigue vers|ouvre le site|ouvre) (.+)$"), url(value) != nil {
            // seulement un service nommé (« Gmail », « Drive ») ou une adresse explicite :
            // « Ouvre Chrome.txt » reste un fichier, jamais un site deviné
            let v = normalized(value).trimmingCharacters(in: CharacterSet(charactersIn: " ,.!?"))
            if !v.contains(".") || v.hasPrefix("http") || v.hasPrefix("www.") { target = defaultBrowser }
        }
        // « ouvre le site … » dit explicitement un site : le navigateur, adresse ou non (sinon recherche).
        // Lu sur la phrase d'origine : la forme canonique a déjà fait de « ouvre le site » un « va sur ».
        let saidSite = normalized(text).range(of: #"\b(?:ouvre|ouvrir|va sur|vas sur|visite|affiche) le site\b"#, options: .regularExpression) != nil
        if target == nil, current == nil, saidSite { target = defaultBrowser }
        guard let app = target ?? current else { return nil }
        let n = normalized(body).trimmingCharacters(in: CharacterSet(charactersIn: " ,.!?"))
        if ApplicationUtterance.negated(body) { return .init(app: app, operation: .unsupported("La consigne est négative : aucun geste exécuté. Précise ce que tu veux faire.")) }
        let op: ApplicationOperation
        if ["ouvre", "ouvrir"].contains(n) {
            op = target == nil ? .unsupported("Précise quelle application ouvrir. Aucune étape n'a été lancée.") : .open
        }
        else if n == "affiche l'application" { op = .open }
        else if app == .chatGPT && ["passe en mode chat", "mode chat", "passe en mode work", "mode work"].contains(n) { op = .selectMode(n.hasSuffix("work") ? "Work" : "Chat") }
        else if [.chatGPT, .claude, .yukkai].contains(app), let name = capture(body, pattern: "^(?:ouvre|cree|demarre|commence) (.+)$"), ApplicationConversationTarget.intent(name) != nil { op = .click(clean(name)) }
        else if ["attends ma validation", "attends mon accord", "pause", "fais une pause"].contains(n) { op = .pause }
        else if ["reviens", "retour", "reviens en arriere", "page precedente"].contains(n) { op = .back }
        else if ["nouvel onglet", "ouvre un nouvel onglet", "ouvre un onglet"].contains(n) { op = .newTab }
        else if ["descends", "defile vers le bas", "scrolle vers le bas"].contains(n) { op = .scrollDown }
        else if ["remonte", "defile vers le haut", "scrolle vers le haut"].contains(n) { op = .scrollUp }
        else if ["ferme", "quitte", "ferme l'application"].contains(n) { op = .close }
        // « appuie sur » est déjà devenu « clique sur » : « appuie sur échap » arrive ici en « clique sur echap »
        // 11/12 (tests d'achat réels) : les phrases d'achat dans un navigateur (ajouter au panier, cookies, pop-up, taille…)
        else if app.browser, let shop = ShoppingCommand.parse(body) { op = shop }
        // 11/12 (D41) : joindre un document, dans une messagerie ou un navigateur
        else if let file = AttachCommand.parse(body) { op = .attach(file) }
        else if ["appuie sur echap", "appuie sur escape", "clique sur echap", "clique sur escape", "clique sur la touche echap",
                 "echap", "touche echap", "ferme le menu", "ferme ce menu", "ferme la bulle",
                 "ferme les emojis", "referme le menu", "press escape", "close the menu"].contains(n) { op = .dismiss }
        else if let parts = captures(body, pattern: "^ouvre (?:le |l')?(.+?) (?:mail|message|e-mail|email)$"), let rank = ApplicationSpokenNumber.rank(parts[0]) { op = .openMail(rank) }
        else if let rankText = capture(body, pattern: "^ouvre (?:le |l')?(?:mail|message|e-mail|email) (?:numero |n° ?|n )?(.+)$"), let rank = ApplicationSpokenNumber.rank(rankText) { op = .openMail(rank) }
        else if app.browser, let mail = ApplicationMailRequest.parse(body) { op = mail }
        else if ["reponds", "repondre", "reponds au mail", "reponds au message", "repondre au mail", "ouvre la reponse"].contains(n) { op = .reply }
        // « réponds à ce mail : texte », « réponds en disant texte ». Lu sur la phrase d'origine : il faut les deux-points
        // (ou « en disant », « qui dit »…) ; « Réponds à tous les mails » et « réponds et envoie-le » restent refusés.
        else if app.browser, let reply = capture(ApplicationUtterance.stripPoliteness(text),
                    pattern: #"(?:^|[,.:]\s*)(?:reponds|repondre|repond)(?: (?:a ce|au|a cet|a ce dernier) (?:mail|message|e-mail|email|courriel))?\s*(?:[:：]\s*|,?\s+(?:en disant|pour dire|qui dit|avec le texte|avec le message)\s*[:：,]?\s*)(.+)$"#),
                !clean(reply).isEmpty,
                normalized(reply).range(of: #"^(?:et|puis|ensuite|apres|mais|sans|ne|n')\b"#, options: .regularExpression) == nil {
            op = .replyWith(unquote(reply).trimmingCharacters(in: .whitespacesAndNewlines))
        }
        else if n.hasPrefix("reponds au mail "), n.range(of: #"\b(?:envoie|envoyer|envoies|transfere|transferer|send|forward)\b"#, options: .regularExpression) != nil {
            op = .unsupported("Le MVP prépare les brouillons et s'arrête avant l'envoi, la publication, la suppression ou le paiement.")
        }
        else if ["relis le brouillon", "lis le brouillon", "relis mon brouillon"].contains(n) { op = .readDraft }
        else if ["enregistre le brouillon", "enregistre mon brouillon", "sauvegarde le brouillon", "verifie la sauvegarde du brouillon"].contains(n) { op = .saveDraft }
        else if let content = capture(body, pattern: "^remplace (?:le |mon )?brouillon par (.+)$") { op = .replaceDraft(unquote(content)) }
        else if let parts = captures(body, pattern: #"^remplace [«“\"](.+?)[»”\"] par [«“\"](.+?)[»”\"](?: dans (?:le |mon )?brouillon)?$"#), parts.count == 2 { op = .replaceDraftFragment(old: parts[0].trimmingCharacters(in: .whitespacesAndNewlines), new: parts[1].trimmingCharacters(in: .whitespacesAndNewlines)) }
        else if let parts = captures(body, pattern: #"^remplace (.+?) par (.+?)(?: dans (?:le |mon )?brouillon)?$"#), parts.count == 2,
                !normalized(parts[1]).contains(" par ") { op = .replaceDraftFragment(old: clean(parts[0]), new: clean(parts[1])) }
        else if n.hasPrefix("remplace ") { op = .unsupported("Pour corriger, dis remplace le brouillon par ton texte, ou remplace « ancien texte » par « nouveau texte ».") }
        else if let name = capture(body, pattern: #"^(?:ouvre|ouvrir|clique sur|clique|double[- ]?clique(?: sur)?|double[- ]?clic(?: sur)?) (?:le |la |l'|un |une )?(?:dossier|fichier|document|repertoire) (.+)$"#) { op = .openItem(clean(name)) }
        else if let name = capture(body, pattern: #"^(?:double[- ]?clique|double[- ]?cliquer|double[- ]?clic|double[- ]?clic) (?:sur )?(.+)$"#) { op = .openItem(clean(name)) }
        // Jira et autres listes : « ouvre le ticket ABC-123 » = cliquer dessus
        else if let name = capture(body, pattern: #"^(?:ouvre|ouvrir|affiche) (?:le |la |l'|un |une )?(?:ticket|tache|issue|carte|demande|story|epic|bug) (.+)$"#) { op = .click(clean(name)) }
        else if let value = capture(body, pattern: "^(?:va sur|vas sur|navigue vers|ouvre le site|ouvre) (.+)$"), let u = url(value) { op = .navigate(u) }
        // un site nommé sans adresse (« ouvre le site leboncoin ») : une recherche, pas un refus
        else if app.browser, saidSite || n.contains(" le site "),
                let site = capture(body, pattern: #"^(?:va sur|vas sur|navigue vers|ouvre le site|ouvre|visite|affiche) (?:le site )?(?:de |du |des |d')?(.+)$"#), url(site) == nil { op = .search(clean(site)) }
        else if app.browser, let query = capture(body, pattern: #"^recherche (.+?) (?:sur|dans) (?:ce site|cette page|la page|le site|la carte|cette carte|wikipedia|youtube|openstreetmap|google maps|maps|amazon|leboncoin|linkedin|github|l'agenda|le drive|drive)[ .!?]*$"#) { op = .searchPage(clean(query)) }
        // « recherche lemonde.fr », « cherche le monde point fr » : une ADRESSE dite (avec son domaine) est le site lui-même
        else if app.browser, let query = capture(body, pattern: "^(?:cherche|recherche) (?:le site )?(.+)$"),
                spokenAddress(query).contains("."), let u = url(query) { op = .navigate(u) }
        else if let query = capture(body, pattern: "^(?:cherche|recherche|recherche le contact|cherche le contact) (.+)$") { op = .search(clean(query)) }
        else if n == "clique sur" { op = .unsupported("Précise la cible du clic.") }
        else if let label = capture(body, pattern: "^(?:clique sur|cliquer sur|clique|appuie sur|appuyer sur) (.+)$") { op = .click(clean(label)) }
        else if let parts = captures(body, pattern: "^(?:choisis|choisi|choisir|choisit)(?:\\s*[:：,])? (.+?) dans (.+)$"), parts.count == 2 { op = .choose(option: clean(parts[0]), field: clean(parts[1])) }
        else if let label = capture(body, pattern: "^(?:decoche|decocher|decoches)(?:\\s*[:：,])? (.+)$") { op = .setChecked(label: clean(label), checked: false) }
        else if let label = capture(body, pattern: "^(?:coche|cocher|coches)(?:\\s*[:：,])? (.+)$") { op = .setChecked(label: clean(label), checked: true) }
        else if let reference = capture(body, pattern: "^prepare (?:un|le) brouillon avec le document (.+)$") { op = .draftDocument(clean(reference)) }
        else if let parts = captures(body, pattern: "^(?:remplis|rempli|remplir)(?:\\s*[:：,])? (.+?) avec le document (.+)$"), parts.count == 2 { op = .fillDocument(label: clean(parts[0]), reference: clean(parts[1])) }
        else if let parts = captures(body, pattern: #"^ecris dans ((?:le champ|la zone de texte) .+?) (?:avec|:) (.+)$"#), parts.count == 2 { op = .fill(label: clean(parts[0]), text: unquote(parts[1])) }
        // Banc d'Ana, 01/12 : « écris Alex dans le champ du nom » partait en dictée de toute la phrase dans un autre champ
        else if let parts = captures(body, pattern: #"^ecris (.+?) dans (?:le champ|la zone de texte|la zone|la case)(?: du| de la| de l'| des| d')? ?(.+?)(?:,? sans (?:l')?(?:envoyer|valider|soumettre))?[ .!?]*$"#), parts.count == 2,
                !clean(parts[0]).isEmpty, !clean(parts[1]).isEmpty { op = .fill(label: clean(parts[1]), text: unquote(parts[0])) }
        else if let content = capture(body, pattern: "^(?:prepare un brouillon|prepare le brouillon|ecris|ecrit|ecrire|dicte|saisis)(?:\\s*[:：,])? (.+)$") { op = .draft(unquote(content)) }
        else if let parts = captures(body, pattern: "^(?:remplis|rempli|remplir)(?:\\s*[:：,])? (.+?) avec (.+)$"), parts.count == 2 { op = .fill(label: clean(parts[0]), text: unquote(parts[1])) }
        else {
            // partager donne accès à quelqu'un, comme un envoi (28/11 : « Partager » avait été pressé)
            if let verb = FileVoiceTarget.words(n).first, ["envoie", "envoyer", "supprime", "supprimer", "efface", "effacer", "publie", "publier", "paie", "payer", "achete", "acheter",
                "partage", "partager", "appelle", "appeler", "telephone", "telephoner",
                "send", "forward", "submit", "delete", "remove", "erase", "publish", "post", "pay", "buy", "purchase", "share", "call"].contains(verb) {
                return .init(app: app, operation: .unsupported("Le MVP prépare les brouillons et s'arrête avant l'envoi, la publication, la suppression ou le paiement."))
            }
            if target == nil && (n.hasPrefix("dans ") || n.hasPrefix("sur ")) {
                return .init(app: app, operation: .unsupported("Je n'ai pas reconnu le nom de cette application. Précise Chrome, Firefox, Safari, WhatsApp, Telegram, ChatGPT ou Yukkai."))
            }
            if target == nil, !ApplicationUtterance.families.contains(where: { normalized(body) == $0.0 || normalized(body).hasPrefix($0.0 + " ") }) { return nil }
            if app.browser, n.range(of: #"\b(?:mail|mails|message|e-mail|email|courriel|brouillon|gmail)\b"#, options: .regularExpression) != nil {
                op = .unsupported("Commande non disponible pour Gmail. Dis par exemple : ouvre le mail de Google Agenda, ouvre le dernier mail, ouvre le premier mail non lu, réponds à ce mail : ton texte, ou prépare un brouillon pour une adresse qui dit ton texte.")
            } else {
                op = .unsupported("Commande non disponible. Tu peux ouvrir, chercher, naviguer, cliquer sur un nom visible ou préparer un brouillon.")
            }
        }
        return .init(app: app, operation: op)
    }
    /// Lia, 28/11 : « exemple. Con », « example point com », « google point fr », « example dot org ».
    static func spokenAddress(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let tlds = "com|con|fr|org|net|io|ai|be|ch|ca|co|eu|info|dev|app|tv|me|uk|de|es|it"
        // « va sur le site lemonde.fr » : « le site » n'appartient pas à l'adresse (démo du 09/12)
        s = s.replacingOccurrences(of: #"^(?:le |un )?site (?:web |internet )?(?:de |du |d')?"#, with: "", options: [.regularExpression, .caseInsensitive])
        s = s.replacingOccurrences(of: #"\s*(?:\.|\bpoint\b|\bdot\b)\s*("# + tlds + #")\b"#, with: ".$1", options: [.regularExpression, .caseInsensitive])
        // l'oreille coupe le nom du site en mots : « le monde.fr » → « lemonde.fr » (au plus quatre mots, devant un domaine connu)
        if s.range(of: #"^(?:[\p{L}0-9-]+\s+){1,3}[\p{L}0-9-]+\.("# + tlds + #")(?:/\S*)?[.!?]*$"#, options: [.regularExpression, .caseInsensitive]) != nil {
            s = s.replacingOccurrences(of: #"\s+"#, with: "", options: .regularExpression)
        }
        s = s.replacingOccurrences(of: #"\.con\b"#, with: ".com", options: [.regularExpression, .caseInsensitive])
        // le nom de domaine ne garde pas d'espace : « exemple .com » → « exemple.com »
        if let r = s.range(of: #"^[\p{L}0-9-]+\.[a-z]{2,6}(?:/\S*)?[.!?]*$"#, options: [.regularExpression, .caseInsensitive]) { s = String(s[r]) }
        return s.lowercased() == raw.lowercased() ? raw : s.lowercased()
    }
    static func url(_ raw: String) -> URL? {
        let raw = spokenAddress(raw)
        // Même catalogue de sites pour une consigne isolée et une chaîne.
        // Garder les contrôles d'URL stricts ci-dessous après résolution d'alias.
        let alias = URLIntentService.siteAliases[normalized(raw).trimmingCharacters(in: CharacterSet(charactersIn: " ,.!?"))]
        // le point final de la phrase n'appartient pas à l'adresse (« va sur fr.wikipedia.org. » donnait l'hôte « …org. »)
        var typed = raw.trimmingCharacters(in: CharacterSet(charactersIn: " \n\"«»!?"))
        while typed.hasSuffix(".") || typed.hasSuffix(",") { typed.removeLast() }
        let s = alias.map { "https://" + $0 } ?? typed
        guard !s.contains(" "), s.contains("."),
              let url = URL(string: s.contains("://") ? s : "https://" + s),
              ["http", "https"].contains(url.scheme?.lowercased() ?? ""), let host = url.host, host.contains("."),
              url.user == nil, url.password == nil else { return nil }
        return url
    }
    static func clean(_ raw: String) -> String { unquote(raw).trimmingCharacters(in: CharacterSet(charactersIn: " ,.!?")) }
    static func unquote(_ raw: String) -> String {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let pairs: [Character: Character] = ["«": "»", "“": "”", "\"": "\""]
        guard let first = text.first, let last = text.last, pairs[first] == last, text.count > 1 else { return text }
        return String(text.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    private static func beginsDictation(_ text: String) -> Bool {
        normalized(text).range(of: #"^(?:ecris|ecrit|ecrire|dicte|saisis|prepare (?:un|le) brouillon|remplis|rempli|remplir|remplace)\b"#, options: .regularExpression) != nil
    }
    private static func capture(_ s: String, pattern: String) -> String? { captures(s, pattern: pattern)?.first }
    private static func captures(_ s: String, pattern: String) -> [String]? {
        // La désaccentuation française conserve ici les offsets UTF-16. En cas
        // de transformation de longueur, refuser plutôt que découper un texte faux.
        let n = normalized(s)
        guard n.utf16.count == s.utf16.count, let regex = try? NSRegularExpression(pattern: pattern, options: .dotMatchesLineSeparators),
              let m = regex.firstMatch(in: n, range: NSRange(n.startIndex..., in: n)) else { return nil }
        return (1..<m.numberOfRanges).compactMap { Range(m.range(at: $0), in: s).map { String(s[$0]) } }
    }
}

enum ApplicationActionError: LocalizedError {
    case clarification(String), noEvidence(String), notExecuted(String), targetChoice(ApplicationTargetQuestion), protectedAction, existingDraft
    /// Un geste protégé refusé par la garde (pas d'accord, rien de lisible, son pendant l'écoute…) : rien n'a été fait,
    /// et ce n'est PAS une pause à reprendre. Ana, 04/12 : « Tu peux dire reprends » lui faisait attendre un « oui ».
    case guarded(String)
    var errorDescription: String? {
        switch self {
        case .clarification(let s), .noEvidence(let s), .notExecuted(let s), .guarded(let s): s
        case .targetChoice(let question): question.prompt
        case .protectedAction: "Cette commande peut envoyer, supprimer, payer ou modifier un accès. Le MVP s'arrête avant cette action."
        case .existingDraft: "Ce champ contient déjà du texte. Je le conserve ; choisis un champ vide pour ce brouillon."
        }
    }
}

/// Une description de contrôle : rôle, nom facultatif, rang et zone.
/// Les couleurs et le sens d'une icône requièrent une perception visuelle ;
/// ils ne sont jamais déduits du nom d'un contrôle différent.
struct ApplicationControlDescription {
    let roles: Set<String>
    let name: String
    let rank: Int?
    let horizontal: Int?
    let vertical: Int?
    var size: ControlSize? = nil
    enum ControlSize { case small, large }
    static func parse(_ raw: String) -> Self? {
        // Protéger le nom cité avant de lire les positions : « Continuer en
        // bas » est un nom, même si la position vient avant ou après ce nom.
        let marker = "voiceactionquotedlabel"
        guard !raw.contains(marker) else { return nil }
        var source = raw
        var quotedName: String?
        let quotes = raw.indices.filter { "«»“”\"".contains(raw[$0]) }
        if !quotes.isEmpty {
            let pairs: [Character: Character] = ["«": "»", "“": "”", "\"": "\""]
            guard quotes.count == 2, let first = quotes.first, let last = quotes.last,
                  first < last, pairs[raw[first]] == raw[last] else { return nil }
            quotedName = ApplicationTargetResolver.normalized(String(raw[raw.index(after: first)..<last]))
            guard quotedName?.isEmpty == false else { return nil }
            source.replaceSubrange(first...last, with: marker)
        }
        var text = ApplicationTargetResolver.normalized(source)
        for article in ["le ", "la ", "l "] where text.hasPrefix(article) { text = String(text.dropFirst(article.count)); break }
        var x: Int?, y: Int?
        let zones: [(String, Int?, Int?)] = [
            ("dans le coin superieur gauche", 0, 0), ("dans le coin superieur droit", 2, 0),
            ("dans le coin inferieur gauche", 0, 2), ("dans le coin inferieur droit", 2, 2),
            ("dans le coin en haut a gauche", 0, 0), ("dans le coin en haut a droite", 2, 0),
            ("dans le coin en bas a gauche", 0, 2), ("dans le coin en bas a droite", 2, 2),
            ("tout en haut a gauche", 0, 0), ("tout en haut a droite", 2, 0),
            ("tout en bas a gauche", 0, 2), ("tout en bas a droite", 2, 2),
            ("au centre a gauche", 0, 1), ("au centre a droite", 2, 1),
            ("en haut au centre", 1, 0), ("en bas au centre", 1, 2),
            ("a gauche en haut", 0, 0), ("a droite en haut", 2, 0),
            ("a gauche en bas", 0, 2), ("a droite en bas", 2, 2),
            ("en bas et a droite", 2, 2), ("en bas et a gauche", 0, 2),
            ("en haut et a droite", 2, 0), ("en haut et a gauche", 0, 0),
            ("en bas sur la droite", 2, 2), ("en haut sur la gauche", 0, 0),
            ("en haut a gauche", 0, 0), ("en haut a droite", 2, 0),
            ("en bas a gauche", 0, 2), ("en bas a droite", 2, 2),
            ("sur la gauche", 0, nil), ("sur la droite", 2, nil),
            ("tout a gauche", 0, nil), ("tout a droite", 2, nil),
            ("tout en haut", nil, 0), ("tout en bas", nil, 2),
            ("dans la partie haute", nil, 0), ("dans la partie basse", nil, 2),
            ("au milieu", 1, 1), ("au centre", 1, 1),
            ("en haut", nil, 0), ("en bas", nil, 2), ("a gauche", 0, nil), ("a droite", 2, nil)
        ]
        let padded = " " + text + " "
        if let zone = zones.first(where: {
            guard let range=padded.range(of:" "+$0.0+" ") else { return false }
            let tail=String(padded[range.upperBound...]).trimmingCharacters(in:.whitespaces)
            let relation=["de ","du ","d "].contains(where:tail.hasPrefix)
            let wholeScope=["de la page","de la fenetre","de l ecran","de l application","du document","du navigateur"].contains { tail == $0 || tail.hasPrefix($0+" ") }
            // Right OF Atom is a relation between two controls, not the
            // right-hand third of the window. Leave this to visual grounding.
            return !relation || wholeScope
        }),
           let range = padded.range(of: " " + zone.0 + " ") {
            var before = String(padded[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
            var after = String(padded[range.upperBound...]).trimmingCharacters(in: .whitespaces)
            for filler in [" qui se trouve", " qui est", " se trouvant", " situee", " situe", " placee", " place"] where before.hasSuffix(filler) {
                before = String(before.dropLast(filler.count)); break
            }
            for suffix in ["de la page", "de la fenetre", "de l ecran", "de l application", "du document", "du navigateur"] where after == suffix || after.hasPrefix(suffix + " ") {
                after = String(after.dropFirst(suffix.count)).trimmingCharacters(in: .whitespaces); break
            }
            for prefix in ["et qui s appelle ", "qui s appelle ", "qui dit "] where after.hasPrefix(prefix) {
                after = String(after.dropFirst(prefix.count)); break
            }
            text = (before + " " + after).trimmingCharacters(in: .whitespaces)
            x = zone.1; y = zone.2
            // Deux zones ou une position contradictoire demandent une précision.
            guard !zones.contains(where: { (" " + text + " ").contains(" " + $0.0 + " ") }) else { return nil }
        }
        var requestedSize: ControlSize?
        for (adjective, size) in [("petit", ControlSize.small), ("petite", .small), ("gros", .large), ("grosse", .large), ("grand", .large), ("grande", .large)] {
            if text.hasPrefix(adjective + " bouton ") || text == adjective + " bouton" {
                text = String(text.dropFirst(adjective.count + 1)); requestedSize = size; break
            }
        }
        let types: [(String, Set<String>)] = [
            ("champ de texte", ["AXTextField", "AXTextArea", "AXComboBox"]), ("zone de texte", ["AXTextArea", "AXTextField"]), ("champ", ["AXTextField", "AXTextArea", "AXComboBox"]),
            ("bouton de menu", ["AXMenuButton", "AXPopUpButton"]), ("menu deroulant", ["AXPopUpButton"]),
            ("case a cocher", ["AXCheckBox"]), ("case", ["AXCheckBox"]), ("checkbox", ["AXCheckBox"]),
            ("bouton", ["AXButton", "AXMenuButton", "AXPopUpButton"]), ("hyperlien", ["AXLink"]), ("lien", ["AXLink"]), ("onglet", ["AXTab"])
        ]
        var rank: Int?
        let ordinals = (Array(ApplicationSpokenNumber.ordinalRanks.keys) + ["dernier", "derniere"]).sorted { $0.count > $1.count }
        if let ordinal = ordinals.first(where: { ordinal in text.hasPrefix(ordinal + " ") && types.contains(where: { type in
            let tail = String(text.dropFirst(ordinal.count + 1)); return tail == type.0 || tail.hasPrefix(type.0 + " ")
        }) }) {
            rank = ["dernier", "derniere"].contains(ordinal) ? -1 : ApplicationSpokenNumber.rank(ordinal, ordinalOnly: true)
            text = String(text.dropFirst(ordinal.count + 1))
        } else if let first = text.split(separator: " ").first, let value = ApplicationSpokenNumber.rank(String(first), ordinalOnly: true) {
            rank = value; text = String(text.dropFirst(first.count)).trimmingCharacters(in: .whitespaces)
        }
        let type = types.first(where: { text == $0.0 || text.hasPrefix($0.0 + " ") })
        guard type != nil || x != nil || y != nil else { return nil }
        if let type { text = String(text.dropFirst(type.0.count)).trimmingCharacters(in: .whitespaces) }
        if let marker = ["numero ", "n "].first(where: text.hasPrefix) {
            guard rank == nil else { return nil }
            let rest = String(text.dropFirst(marker.count))
            let numbers = Array(ApplicationSpokenNumber.cardinalRanks.keys).sorted { $0.count > $1.count }
            if let number = numbers.first(where: { rest == $0 || rest.hasPrefix($0 + " ") }) {
                rank = ApplicationSpokenNumber.rank(number)
                text = String(rest.dropFirst(number.count)).trimmingCharacters(in: .whitespaces)
            } else {
                let pieces = rest.split(separator: " ", maxSplits: 1)
                guard let first = pieces.first, let value = ApplicationSpokenNumber.rank(String(first)) else { return nil }
                rank = value; text = pieces.count == 2 ? String(pieces[1]) : ""
            }
        }
        for prefix in ["appelee ", "appele ", "intitulee ", "intitule ", "nommee ", "nomme "] where text.hasPrefix(prefix) { text = String(text.dropFirst(prefix.count)); break }
        if let quotedName {
            guard text == marker else { return nil }
            text = quotedName
        }
        let roles: Set<String> = type?.1 ?? ["AXButton", "AXCheckBox", "AXRadioButton", "AXTab", "AXLink", "AXPopUpButton", "AXMenuButton"]
        return Self(roles: roles, name: text, rank: rank, horizontal: x, vertical: y, size: requestedSize)
    }
    func contains(_ frame: CGRect, in scope: CGRect) -> Bool {
        func zone(_ value: CGFloat, start: CGFloat, size: CGFloat) -> Int { min(2, max(0, Int((value - start) / size * 3))) }
        return (horizontal == nil || horizontal == zone(frame.midX, start: scope.minX, size: scope.width))
            && (vertical == nil || vertical == zone(frame.midY, start: scope.minY, size: scope.height))
    }
}

/// Sélection uniquement parmi les contrôles de l'observation courante.
enum ApplicationTargetResolver {
    static func normalized(_ s: String) -> String { FileVoiceTarget.words(s).joined(separator: " ") }
    /// Champ de recherche : par son rôle, ou par son nom (« Rechercher… », « Search… »). Jamais un champ de message.
    static func isSearchField(_ c: DesktopControl) -> Bool {
        guard c.textInput, c.role != "AXTextArea" else { return false }
        if c.role == "AXSearchField" || c.subrole == "AXSearchField" { return true }
        let name = normalized(c.label + " " + c.help)
        if ["recherch", "search", "cherch"].contains(where: { name.contains($0) }) { return true }
        // YouTube (Chrome) : champ à suggestions sans aucun nom exposé
        return c.role == "AXComboBox" && name.isEmpty
    }
    /// Le champ de recherche DE LA PAGE (dans le document Web, pas la barre d'adresse) ; le plus haut s'il y en a plusieurs.
    static func pageSearchField(_ scene: DesktopScene) -> DesktopControl? {
        let areas = scene.controls.filter { $0.role == "AXWebArea" }
        let fields = scene.controls.filter { c in
            guard c.enabled, isSearchField(c) else { return false }
            let name = normalized(c.label)
            // la barre d'adresse du navigateur dit aussi « Rechercher… » : jamais elle
            if name.contains("adresse") || name.contains("address") || name.contains("url") { return false }
            if areas.contains(where: { c.parentPath?.contains($0.id) == true }) { return true }
            // un champ qui tient le focus est lu à part, sans ses parents : il reste le champ de la page
            if scene.focusedControlID == c.id { return true }
            guard let f = c.frame else { return false }
            return areas.contains { $0.frame?.contains(f) == true }
        }
        // un champ nommé « Rechercher… » d'abord ; sinon un champ à suggestions sans nom, s'il est seul et en haut de page
        let named = fields.filter { !normalized($0.label + " " + $0.help).isEmpty || $0.role == "AXSearchField" }
        if let best = named.min(by: { ($0.frame?.minY ?? 0, $0.frame?.minX ?? 0) < ($1.frame?.minY ?? 0, $1.frame?.minX ?? 0) }) { return best }
        guard fields.count == 1, let only = fields.first, let f = only.frame,
              let top = areas.compactMap(\.frame).map(\.minY).min(), f.minY - top < 160 else { return nil }
        return only
    }
    /// Lia, 28/11 : « completed » prouve la saisie, pas le résultat. Après une recherche dans une app :
    /// combien de contrôles visibles portent tous les mots cherchés (le champ exclu), et si l'app
    /// affiche « aucun résultat ». Ce qui est VISIBLE seulement ; jamais une promesse sur le reste.
    struct SearchResults: Equatable { let visible: Int; let noneShown: Bool }
    static func searchResults(_ query: String, scene: DesktopScene) -> SearchResults {
        let words = normalized(query).split(separator: " ").map(String.init).filter { $0.count > 1 }
        let roles: Set<String> = ["AXButton", "AXCell", "AXRow", "AXLink", "AXStaticText", "AXRadioButton"]
        let names = Set(scene.controls.filter { c in
            c.enabled && !c.textInput && roles.contains(c.role) && !words.isEmpty
                && words.allSatisfy { w in normalized(c.label).split(separator: " ").contains { $0 == w } }
        }.map { normalized($0.label) })
        let empty = ["aucun resultat", "aucun contact", "aucune discussion", "aucun message trouve", "aucun element", "no results", "no result", "no chats", "no contacts", "not found", "nothing found"]
        let none = scene.controls.contains { c in let l = normalized(c.label + " " + c.value); return empty.contains { l.contains($0) } }
        return .init(visible: names.count, noneShown: none && names.isEmpty)
    }
    /// Un BOUTON « Corbeille » supprime (Yukkai, Gmail) ; un LIEN « Corbeille » mène à la corbeille (Drive).
    static func protectedControl(_ item: DesktopControl) -> Bool {
        if protected(item.label + " " + item.visibleText.joined(separator: " ")) || protected(item.identifier) { return true }
        let name = normalized(item.label)
        let trash = ["corbeille", "trash", "bin", "mettre a la corbeille", "move to trash", "placer dans la corbeille", "jeter"]
        return ["AXButton", "AXMenuItem", "AXMenuButton"].contains(item.role) && trash.contains(where: { name == $0 || name.hasPrefix($0 + " ") })
    }
    static func protected(_ label: String) -> Bool {
        let words = Set(FileVoiceTarget.words(label))
        // lancer un appel joint quelqu'un, comme un envoi (17/10, WhatsApp : « Démarrer l'appel vocal avec … »)
        let text = " " + FileVoiceTarget.words(label).joined(separator: " ") + " "
        // Jira : clore ou lancer un sprint agit pour toute l'équipe (18/10)
        if [" terminer le sprint ", " demarrer le sprint ", " complete sprint ", " start sprint ", " cloturer le sprint "].contains(where: text.contains) { return true }
        // vider la corbeille supprime pour de bon, sans porter aucun mot de suppression (trou trouvé le 03/12)
        if [" vider la corbeille ", " empty trash ", " empty the trash ", " empty bin ", " empty the bin "].contains(where: text.contains) { return true }
        if [" appeler ", " demarrer l appel ", " lancer l appel ", " appel video ", " appel vocal ", " appel audio ", " start call ", " start a call ", " start video call ", " start voice call ", " video call ", " voice call ", " audio call ", " call back "].contains(where: text.contains) { return true }
        if !words.isDisjoint(with: ["envoyer", "envoie", "send", "submit", "supprimer", "delete", "effacer", "erase", "acheter", "buy", "payer", "pay", "transferer", "publier", "publish", "autoriser", "allow", "authorize", "logout", "deconnecter", "disconnect", "purchase", "checkout", "transfer", "partager", "share"]) { return true }
        // relecture à froid du 06/12 : un seul vocabulaire pour toutes les gardes (commander, appels de groupe, corbeille…)
        return !ProtectedGestures.recognizedFamilies(in: label).isEmpty
    }
    /// Recherche d'un contrôle par son nom, du plus sûr au moins sûr :
    /// 1. nom exact (dans un navigateur, la page passe avant la barre du navigateur) ;
    /// 2. nom traduit exact (Brouillons → Drafts) ;
    /// 3. noms partiels et traductions partielles réunis, dans la page d'abord, le plus proche gardé ;
    /// 4. sigle épelé (« A.F2 L » → AF2L).
    /// `exactOnly` s'arrête après l'étape 2 : un nom vraiment présent passe avant la mémoire.
    static func namedCandidates(_ label: String, scene: DesktopScene, editable: Bool = false, exactOnly: Bool = false) throws -> [DesktopControl] {
        var name = normalized(label)
        if editable {
            let prefixes = ["le champ de texte ", "le champ de saisie ", "la zone de texte ", "la zone de saisie ", "le champ ", "champ "]
            if let prefix = prefixes.first(where: name.hasPrefix) { name = String(name.dropFirst(prefix.count)) }
        }
        if !editable {
            for prefix in ["le dossier ", "dossier ", "le fichier ", "fichier ", "la discussion ", "le contact ", "le ", "la ", "l ", "les ", "the "] where name.hasPrefix(prefix) && name.count > prefix.count {
                name = String(name.dropFirst(prefix.count)); break
            }
        }
        guard !name.isEmpty else { throw ApplicationActionError.clarification("Précise le nom du contrôle.") }
        let clickableRoles: Set<String> = ["AXButton", "AXCheckBox", "AXRadioButton", "AXTab", "AXLink", "AXPopUpButton", "AXMenuButton"]
        let available = scene.controls.filter {
            $0.enabled && (editable ? $0.textInput : (clickableRoles.contains($0.role) || ($0.role == "AXStaticText" && $0.identifier.hasPrefix("SidebarButton_"))))
        }
        let page = ApplicationContextAnchor.primaryPage(scene)
        func translatedExact() -> [DesktopControl] {
            available.filter { ([ $0.label ] + $0.visibleText).contains { InterfaceVocabulary.matches(normalized($0), name: name, contains: false) } }
        }
        // 1. exact
        let exact = available.filter { ([ $0.label, $0.identifier ] + $0.visibleText).contains { normalized($0) == name } }
        if !exact.isEmpty {
            // 18/10 (Gmail) : « Actualiser » visait le bouton de Chrome ; Refresh dans la page l'emporte
            if let page, !editable, exact.allSatisfy({ !isInPage($0, page) }) {
                let inside = translatedExact().filter { isInPage($0, page) }
                if !inside.isEmpty { return inside }
            }
            return exact
        }
        if editable { return available.filter { ([ $0.label ] + $0.visibleText).contains { normalized($0).contains(name) } } }
        // 2. traduit exact
        let translated = translatedExact()
        if !translated.isEmpty { return inPage(translated, scene: scene) }
        if exactOnly { return [] }
        // 3. partiels (texte et traduction) réunis, puis le plus proche
        let partial = available.filter { ([ $0.label ] + $0.visibleText).contains { normalized($0).contains(name) } }
        let loose = available.filter { item in !partial.contains { $0.id == item.id }
            && ([ item.label ] + item.visibleText).contains { InterfaceVocabulary.matches(normalized($0), name: name, contains: true) } }
        var found = inPage(partial + loose, scene: scene)
        if found.count > 1 {
            // « Stockage » → « Espace de stockage », pas « Augmenter l'espace de stockage » (18/10)
            let words = { (c: DesktopControl) in normalized(c.label).split(separator: " ").count }
            let best = found.map(words).min() ?? 0
            found = found.filter { words($0) == best }
        }
        if !found.isEmpty { return found }
        // 4. sigle épelé
        let compact = name.replacingOccurrences(of: " ", with: "")
        guard compact.count >= 3 else { return [] }
        return inPage(available.filter { item in ([item.label] + item.visibleText).contains { label in
            normalized(label).split(separator: " ").map(String.init).contains(compact) || normalized(label).replacingOccurrences(of: " ", with: "") == compact
        } }, scene: scene)
    }
    private static func isInPage(_ c: DesktopControl, _ page: DesktopControl) -> Bool {
        c.parentPath?.contains(page.id) == true
            || (page.frame.map { p in c.frame.map { p.contains(CGPoint(x: $0.midX, y: $0.midY)) } ?? false } ?? false)
    }
    /// Dossier ou fichier d'une liste (Drive : cellules « AF2L Dossier partagé Situé dans … ») dont le
    /// nom commence par le nom dit. Une cellule passe avant la ligne qui la contient.
    static func itemCandidates(_ raw: String, scene: DesktopScene) -> [DesktopControl] {
        func fold(_ t: String) -> String {
            t.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "fr_FR"))
                .replacingOccurrences(of: "’", with: "'").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        var name = fold(raw)
        for prefix in ["le dossier ", "dossier ", "le fichier ", "fichier ", "le document ", "document ", "le ", "la ", "l'"] where name.hasPrefix(prefix) && name.count > prefix.count {
            name = String(name.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces); break
        }
        guard !name.isEmpty else { return [] }
        let compact = name.filter { $0.isLetter || $0.isNumber }
        // le nom dit, suivi d'une espace (type, emplacement) ou d'un point (extension) — jamais d'un tiret :
        // « AF2L » n'est pas « AF2L-archive »
        func starts(_ label: String) -> Bool {
            let l = fold(label)
            if l == name || l.hasPrefix(name + " ") || l.hasPrefix(name + ".") { return true }
            // sigle épelé par la reconnaissance (« A.F2 L » pour « AF2L ») : premier mot du libellé
            guard compact.count >= 3, let first = l.split(separator: " ").first else { return false }
            return String(first) == compact || (!first.contains("-") && first.filter { $0.isLetter || $0.isNumber } == compact)
        }
        let visible = scene.controls.filter { c in
            c.enabled && starts(c.label) && !protected(c.label)
                && c.frame.map { f in scene.windowFrame?.contains(CGPoint(x: f.midX, y: f.midY)) == true && f.width > 1 && f.height > 1 } == true
        }
        let cells = visible.filter { $0.role == "AXCell" }
        let cellLabels = Set(cells.map(\.label))
        let rows = visible.filter { row in row.role == "AXRow" && !cellLabels.contains(row.label) }
        let found = cells + rows
        return inPage(found.isEmpty ? visible.filter { ["AXLink", "AXGroup"].contains($0.role) } : found, scene: scene)
    }
    /// Dans un navigateur, un nom de la page passe avant les onglets et la barre du navigateur.
    private static func inPage(_ candidates: [DesktopControl], scene: DesktopScene) -> [DesktopControl] {
        guard candidates.count > 1, let page = ApplicationContextAnchor.primaryPage(scene) else { return candidates }
        let inside = candidates.filter { isInPage($0, page) }
        return inside.isEmpty ? candidates : inside
    }
    static func named(_ label: String, scene: DesktopScene, editable: Bool = false) throws -> DesktopControl {
        let candidates = try namedCandidates(label, scene: scene, editable: editable)
        guard candidates.count == 1, let item = candidates.first else { throw ApplicationActionError.clarification(candidates.isEmpty ? "Je ne vois pas de contrôle appelé \(label). Précise son nom visible." : "Plusieurs contrôles correspondent à \(label). Précise lequel.") }
        return item
    }
    /// Ciblage descriptif indépendant du site. Aucun mot de la page ne
    /// devient une consigne ; seule la demande humaine filtre l'observation.
    static func clickCandidates(_ description: String, scene: DesktopScene) throws -> [DesktopControl] {
        // Essayer d'abord le nom complet : un vrai libellé peut contenir « pour ».
        let literal = try clickCandidatesLiteral(description, scene: scene)
        if !literal.isEmpty { return literal }
        guard let target = ApplicationClickPurpose.target(description) else { return [] }
        return try clickCandidatesLiteral(target, scene: scene)
    }
    private static func clickCandidatesLiteral(_ description: String, scene: DesktopScene) throws -> [DesktopControl] {
        // Les contrôles sans cadre ne suffisent pas à interpréter un rang
        // ou une position visible. Le chemin des noms simples est conservé.
        guard let query = ApplicationControlDescription.parse(description) else {
            return try namedCandidates(description, scene: scene)
        }
        guard var scope = scene.windowFrame, scope.width > 0, scope.height > 0 else {
            throw ApplicationActionError.clarification("La zone visible n'est pas lisible. Précise un nom de contrôle.")
        }
        var pageID: Int?
        let webAreas = scene.controls.filter { $0.role == "AXWebArea" }
        if SupportedApplication.allCases.contains(where: { $0.browser && $0.bundleID == scene.bundleID }) {
            let pages = webAreas.filter { area in
                !webAreas.contains { $0.id != area.id && area.parentPath?.contains($0.id) == true }
                    && URL(string: area.url).map { ["http", "https"].contains($0.scheme ?? "") } == true
            }
            guard pages.count == 1, let page = pages.first, let frame = page.frame else {
                throw ApplicationActionError.clarification("Je ne vois pas une page Web principale unique. Précise la page à piloter.")
            }
            scope = scope.intersection(frame)
            pageID = page.id
        }
        guard !scope.isNull, !scope.isEmpty else { throw ApplicationActionError.clarification("La page n'est pas visible.") }
        var roles = query.roles
        // Sur le Web, un bouton nommé peut être exposé comme lien (Gmail).
        // Un rang sans nom conserve strictement le rôle demandé.
        if !query.name.isEmpty, query.roles == ["AXButton", "AXMenuButton", "AXPopUpButton"] { roles.insert("AXLink") }
        var candidates = scene.controls.filter { item in
            guard item.enabled, roles.contains(item.role), let frame = item.frame,
                  frame.width > 1, frame.height > 1, scope.contains(CGPoint(x: frame.midX, y: frame.midY)) else { return false }
            if let pageID, let parents = item.parentPath,
               webAreas.contains(where: { $0.id != pageID && parents.contains($0.id) }), !parents.contains(pageID) { return false }
            return query.contains(frame, in: scope)
        }
        if !query.name.isEmpty {
            let exact = candidates.filter { ([$0.label, $0.identifier] + $0.visibleText).contains { normalized($0) == query.name } }
            let partial = exact.isEmpty ? candidates.filter { ([$0.label] + $0.visibleText).contains { normalized($0).contains(query.name) } } : exact
            // même repli de langue que les noms simples
            candidates = partial.isEmpty
                ? candidates.filter { ([$0.label] + $0.visibleText).contains { InterfaceVocabulary.matches(normalized($0), name: query.name, contains: true) } }
                : partial
        }
        if let size = query.size, candidates.count > 1 {
            let ordered = candidates.sorted { $0.frame!.width * $0.frame!.height < $1.frame!.width * $1.frame!.height }
            let extreme = size == .small ? ordered.first! : ordered.last!
            let area = extreme.frame!.width * extreme.frame!.height
            // Une taille identique ou presque identique reste une ambiguïté.
            candidates = ordered.filter { abs($0.frame!.width * $0.frame!.height - area) <= max(4, area * 0.05) }
        }
        if candidates.isEmpty { return [] }
        if let rank = query.rank {
            let byHeight = candidates.sorted { a, b in
                let af = a.frame!, bf = b.frame!
                return (af.minY, af.minX) < (bf.minY, bf.minX)
            }
            // Les arrondis AX peuvent déplacer d'une fraction de pixel un lien
            // sur la même ligne. Former des lignes ancrées avant l'ordre gauche/droite.
            var rows: [[DesktopControl]] = []
            for item in byHeight {
                if let anchor = rows.last?.first,
                   abs(item.frame!.midY - anchor.frame!.midY) <= min(8, min(item.frame!.height, anchor.frame!.height) / 4) {
                    rows[rows.count - 1].append(item)
                } else { rows.append([item]) }
            }
            let ordered = rows.flatMap { row in row.sorted { $0.frame!.minX < $1.frame!.minX } }
            // Deux contrôles superposés ne définissent pas un ordre humain.
            for pair in zip(ordered, ordered.dropFirst()) {
                if abs(pair.0.frame!.midY - pair.1.frame!.midY) < 2 && abs(pair.0.frame!.midX - pair.1.frame!.midX) < 2 {
                    throw ApplicationActionError.clarification("Des contrôles se superposent ; leur ordre est ambigu. Précise leur nom.")
                }
            }
            let index = rank == -1 ? ordered.count - 1 : rank - 1
            guard ordered.indices.contains(index) else {
                throw ApplicationActionError.clarification("Je vois seulement \(ordered.count) contrôles visibles correspondant à cette demande.")
            }
            return [ordered[index]]
        }
        return candidates
    }
    static func clickTarget(_ description: String, scene: DesktopScene) throws -> DesktopControl {
        let candidates = try clickCandidates(description, scene: scene)
        guard candidates.count == 1, let item = candidates.first else { throw ApplicationActionError.clarification(candidates.isEmpty ? "Aucun contrôle visible ne correspond. Précise son nom ou sa position." : "Plusieurs contrôles correspondent. Précise le rang ou la position.") }
        return item
    }
    static func input(_ scene: DesktopScene, purpose: String) throws -> DesktopControl {
        let inputs = scene.controls.filter { $0.enabled && $0.textInput }
        let terms = purpose == "search" ? ["search", "recherch", "chercher"] : ["message", "prompt", "question", "demande", "composer", "brouillon", "reponse", "reply"]
        let eligible = purpose == "search" ? inputs : inputs.filter { item in
            !["search", "recherch", "adresse", "address"].contains { normalized(item.label + " " + item.identifier).contains($0) }
        }
        let named = eligible.filter { item in terms.contains { normalized(item.label + " " + item.identifier).contains($0) } }
        let editableNamed = named.filter(\.editable)
        let preferred = editableNamed.isEmpty ? named : editableNamed
        let otherInputs = eligible
        let areas = otherInputs.filter { $0.role == "AXTextArea" && $0.editable }
        let candidates = preferred.isEmpty && purpose != "search" ? (areas.count == 1 ? areas : otherInputs) : preferred
        guard candidates.count == 1, let item = candidates.first else { throw ApplicationActionError.clarification("Je ne trouve pas un champ \(purpose == "search" ? "de recherche" : "de message") unique. Ouvre la bonne vue ou nomme le champ à remplir.") }
        return item
    }
    /// Une barre d'adresse modifiée ne prouve pas que la page a chargé.
    /// Banc d'Ana, 01/12 : l'accueil d'un site renvoie souvent vers une page d'accueil nommée
    /// (fr.wikipedia.org/ → /wiki/Wikipédia:Accueil_principal, calendar.google.com/ → /calendar/u/0/r).
    /// Pour une adresse demandée SANS chemin, accepter une page du même site (hôte, schéma, port) SEULEMENT si
    /// l'adresse a changé depuis l'avant-geste : une ancienne page restée là ne prouve rien (règle du 16/10).
    /// Même adresse qu'avant (on était déjà sur l'accueil) : admis si le document a été rechargé (identité nouvelle).
    static func homeRedirectProof(_ scene: DesktopScene, url: URL, previous: String?, previousDocument: String? = nil) -> Bool {
        guard url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).isEmpty, url.query == nil, url.fragment == nil,
              let page = ApplicationContextAnchor.primaryPage(scene),
              page.url != previous || (previousDocument != nil && scene.documentIdentity != nil && scene.documentIdentity != previousDocument),
              let actual = URL(string: page.url),
              let host = actual.host?.lowercased(), let wanted = url.host?.lowercased(),
              host == wanted || host == "www." + wanted || "www." + host == wanted,
              actual.scheme?.lowercased() == url.scheme?.lowercased(), ["http", "https"].contains(actual.scheme ?? "") else { return false }
        return (actual.port ?? (actual.scheme == "https" ? 443 : 80)) == (url.port ?? (url.scheme == "https" ? 443 : 80))
    }
    /// Ana, 02/12 : une adresse AVEC chemin que le site renvoie ailleurs (…/w/index.php?search=Louvre → /wiki/Louvre)
    /// attendait 15 s puis finissait en pause, page ouverte depuis une seconde. Après NOTRE navigation, une page du
    /// même site (hôte, schéma, port) dont l'adresse ou le document a changé est une redirection : arrivée admise,
    /// et dite comme telle. Une ancienne page restée là ne prouve toujours rien (règle du 16/10).
    static func sameSiteRedirect(_ scene: DesktopScene, url: URL, previous: String?, previousDocument: String?) -> URL? {
        guard let page = ApplicationContextAnchor.primaryPage(scene),
              page.url != previous || (previousDocument != nil && scene.documentIdentity != nil && scene.documentIdentity != previousDocument),
              let actual = URL(string: page.url),
              let host = actual.host?.lowercased(), let wanted = url.host?.lowercased(),
              host == wanted || host == "www." + wanted || "www." + host == wanted,
              actual.scheme?.lowercased() == url.scheme?.lowercased(), ["http", "https"].contains(actual.scheme ?? ""),
              (actual.port ?? (actual.scheme == "https" ? 443 : 80)) == (url.port ?? (url.scheme == "https" ? 443 : 80)) else { return nil }
        return actual
    }
    static func navigationProof(_ scene: DesktopScene, url: URL) -> Bool {
        // L'adresse de la fenêtre peut changer avant même l'apparition du
        // document. Attendre une page principale unique réellement exposée.
        guard let page = ApplicationContextAnchor.primaryPage(scene) else { return false }
        let displayed = [page.url]
        return displayed.contains { raw in
            // iana.org → www.iana.org : la redirection vers « www. » du même site est admise, rien d'autre
            let a = URL(string: raw)?.host?.lowercased() ?? "", wanted = url.host?.lowercased() ?? ""
            guard let actual = URL(string: raw), a == wanted || a == "www." + wanted || "www." + a == wanted,
                  actual.scheme?.lowercased() == url.scheme?.lowercased(),
                  ["http", "https"].contains(actual.scheme ?? "") else { return false }
            let actualPort = actual.port ?? (actual.scheme == "https" ? 443 : 80)
            let targetPort = url.port ?? (url.scheme == "https" ? 443 : 80)
            let requestedPath = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            let actualPath = actual.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            // Les deux accueils Google redirigent vers l'espace du compte.
            // N'accepter que leurs routes d'accueil connues, sans élargir une
            // adresse précise ni considérer la barre d'adresse comme preuve.
            // 16/10 : avec un seul compte, Chrome affiche drive/home (sans /u/0), parfois
            // ?pli=1 ou ?authuser=0 — seuls ces paramètres de compte sont admis, et seulement
            // pour un accueil demandé sans chemin.
            let accountQuery = actual.query == nil
                || actual.query!.range(of: #"^(?:(?:authuser=\d+|pli=1)&?)+$"#, options: .regularExpression) != nil
            let accountHome = requestedPath.isEmpty && url.query == nil && url.fragment == nil && accountQuery && (
                actual.host == "mail.google.com" && actualPath.range(of: #"^mail(?:/u/\d+)?$"#, options: .regularExpression) != nil && (actual.fragment == nil || actual.fragment == "inbox")
                || actual.host == "drive.google.com" && actualPath.range(of: #"^drive(?:/u/\d+)?/(?:home|my-drive)$"#, options: .regularExpression) != nil && actual.fragment == nil
            )
            return actualPort == targetPort
                && (actualPath == requestedPath || accountHome)
                && (actual.query == url.query || accountHome)
                && (url.fragment == nil || actual.fragment == url.fragment)
        }
    }
    static func isMainMenu(_ label: String) -> Bool {
        let n = normalized(label)
        return n == "main menu" || InterfaceVocabulary.matches("main menu", name: n, contains: false)
    }
    static func telegramMenuVisible(_ scene: DesktopScene) -> Bool {
        guard scene.bundleID == SupportedApplication.telegram.bundleID else { return false }
        let buttons = scene.controls.filter { $0.role == "AXButton" && $0.identifier.contains("MainMenu") }
        return buttons.contains { ["settings", "parametres"].contains(normalized($0.label)) }
            && buttons.contains { ["saved messages", "messages enregistres"].contains(normalized($0.label)) }
    }
    /// « Ajouter » / « Add » : même geste dédié (nouvelle conversation vérifiée).
    static func isYukkaiAdd(_ label: String) -> Bool { ["ajouter", "add"].contains(normalized(label)) }
    static func isYukkaiNewChat(_ item: DesktopControl) -> Bool {
        item.enabled && item.role == "AXButton" && item.identifier == "plus" && ["ajouter", "add"].contains(normalized(item.label))
            && ["new chat", "nouvelle conversation", "nouveau chat", "nouvelle discussion", "new conversation"].contains(normalized(item.help))
    }
    static func yukkaiNewChat(_ scene: DesktopScene) throws -> DesktopControl {
        guard scene.bundleID == SupportedApplication.yukkai.bundleID else { throw DesktopRuntimeError.outsideScope }
        let candidates = scene.controls.filter(isYukkaiNewChat)
        guard candidates.count == 1, let item = candidates.first else {
            throw ApplicationActionError.clarification("La commande Nouvelle conversation de Yukkai n'est pas identifiée de façon unique.")
        }
        return item
    }
    static func yukkaiNewChatView(_ scene: DesktopScene) -> Bool {
        guard scene.bundleID == SupportedApplication.yukkai.bundleID,
              let editor = try? input(scene, purpose: "draft"), editor.role == "AXTextArea" else { return false }
        let buttons = Set(scene.controls.filter { $0.enabled && $0.role == "AXButton" }.map { normalized($0.label) })
        // suggestions de la vue vide, interface anglaise ou française
        return ["explain", "generate image", "write docs"].allSatisfy { name in
            buttons.contains { $0 == name || InterfaceVocabulary.matches($0, name: name, contains: false) }
        }
    }
    static func yukkaiEmptyDraft(_ scene: DesktopScene) -> Bool {
        guard scene.bundleID == SupportedApplication.yukkai.bundleID,
              let input = try? input(scene, purpose: "draft") else { return false }
        return input.value.isEmpty && input.role == "AXTextArea"
    }
    static func firefoxDefaultPrompt(_ scene: DesktopScene) -> Bool {
        scene.bundleID == SupportedApplication.firefox.bundleID
            && scene.controls.contains { $0.role == "AXWebArea" && $0.url == "chrome://global/content/commonDialog.xhtml" }
            && scene.controls.contains { normalized($0.label + " " + $0.value).contains("faire de firefox votre navigateur par defaut") }
            && scene.controls.contains { $0.role == "AXButton" && normalized($0.label) == "plus tard" }
    }
    static func requiresHintTyping(_ control: DesktopControl, scene: DesktopScene) -> Bool {
        let label = normalized(control.label)
        let chatPage = (scene.controls.filter { $0.role == "AXWebArea" }.map(\.url) + [scene.windowURL]).contains { URL(string: $0)?.host == "chatgpt.com" }
        return (chatPage && scene.bundleID == SupportedApplication.chrome.bundleID || ApplicationInstallation.chatGPTBundles.contains(scene.bundleID)) && control.role == "AXTextArea"
            && ["demander a chatgpt", "travailler avec chatgpt"].contains(label) && normalized(control.value) == label
    }
    /// Preuve d'un défilement : les mêmes éléments ont changé de hauteur à l'écran. L'empreinte des clics ne contient
    /// aucune position : un défilement réussi passait pour « sans effet » (banc du 01/12).
    static func scrollFingerprint(_ scene: DesktopScene) -> String {
        let page = ApplicationContextAnchor.primaryPage(scene)
        let controls = scene.controls.filter { c in
            guard c.frame != nil, !c.label.isEmpty || !c.value.isEmpty else { return false }
            return page == nil || c.parentPath?.contains(page!.id) == true
        }
        return controls.prefix(120).map { "\($0.role):\($0.label.prefix(30)):\(Int($0.frame!.minY))" }.joined(separator: "|")
    }
    static func fingerprint(_ scene: DesktopScene) -> String {
        // Les onglets du navigateur affichent une consommation mémoire
        // variable : ce texte ne prouve jamais l'effet d'un clic dans la page.
        let page = ApplicationContextAnchor.primaryPage(scene)
        let controls = scene.controls.filter { page == nil || $0.id == page!.id || $0.parentPath?.contains(page!.id) == true }
        return (page == nil ? scene.windowTitle : page!.url) + "|" + controls.map { "\($0.role):\($0.label):\($0.value):\($0.selected):\($0.url)" }.sorted().joined(separator: "|")
    }
}

/// Une explication de but ne devient ni un libellé ni une deuxième action.
/// Les citations et les noms réellement présents sont conservés par l'appelant.
enum ApplicationClickPurpose {
    static func target(_ description: String) -> String? {
        guard !description.contains(where: { "«»“”\"".contains($0) }) else { return nil }
        let pattern = #"\s+(?:pour|afin de|de manière à|de façon à)\s+(?:pouvoir\s+)?(?:réécrire|reecrire|écrire|ecrire|répondre|repondre|ouvrir|voir|lire|afficher|continuer|consulter|préparer|preparer|modifier|remplir)\b"#
        guard let range = description.range(of: pattern, options: [.regularExpression, .caseInsensitive]) else { return nil }
        let target = String(description[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        return target.isEmpty ? nil : target
    }
}

/// Contexte éphémère : ni coordonnées rejouées, ni persistance du contenu.
struct ApplicationContextAnchor: Sendable, Equatable {
    let window: String
    let document: String?
    let bundle: String
    let frame: CGRect?
    let content: String
    init(_ scene: DesktopScene) throws {
        guard let window = scene.windowIdentity else { throw ApplicationActionError.notExecuted("La fenêtre de référence n'est pas identifiable. Renomme la cible.") }
        let browser = SupportedApplication.allCases.contains { $0.browser && $0.bundleID == scene.bundleID }
        guard !browser || scene.documentIdentity != nil else { throw ApplicationActionError.notExecuted("La page de référence n'est pas identifiable. Renomme la cible.") }
        self.window = window; document = scene.documentIdentity; bundle = scene.bundleID
        frame = scene.windowFrame
        if browser, let page = Self.primaryPage(scene) {
            // La barre du navigateur peut finir de charger après la page.
            // Lier le dialogue au document et à son contenu, pas à cette barre.
            content = scene.controls.filter { $0.id == page.id || $0.parentPath?.contains(page.id) == true }
                .map { "\($0.role):\($0.label):\($0.identifier):\($0.value):\($0.selected):\($0.url):\($0.frame?.debugDescription ?? "")" }
                .sorted().joined(separator: "|")
        } else { content = ApplicationTargetResolver.fingerprint(scene) }
    }
    func matches(_ scene: DesktopScene) -> Bool { (try? Self(scene)) == self }
    static func primaryPage(_ scene: DesktopScene) -> DesktopControl? {
        let areas = scene.controls.filter { $0.role == "AXWebArea" }
        let pages = areas.filter { area in
            !areas.contains { $0.id != area.id && area.parentPath?.contains($0.id) == true }
                && URL(string: area.url).map { ["http", "https"].contains($0.scheme ?? "") } == true
        }
        return pages.count == 1 ? pages[0] : nil
    }
    func changeReason(_ scene: DesktopScene) -> String {
        guard let fresh = try? Self(scene) else { return "Le contexte n'est plus identifiable" }
        if window != fresh.window || bundle != fresh.bundle { return "La fenêtre a changé" }
        if document != fresh.document { return "Le document de la page a changé" }
        if frame != fresh.frame { return "La fenêtre a été déplacée ou redimensionnée" }
        return "Le contenu de la page a changé"
    }
}
struct ApplicationControlReference: Sendable {
    let role: String
    let label: String
    let identifier: String
    let frame: CGRect?
    init(_ item: DesktopControl) { role = item.role; label = item.label; identifier = item.identifier; frame = item.frame }
    func matches(_ item: DesktopControl) -> Bool {
        item.enabled && item.role == role && item.label == label && item.identifier == identifier && item.frame == frame
    }
}
struct ApplicationTargetQuestion: Sendable {
    let command: ApplicationCommand
    let anchor: ApplicationContextAnchor
    let options: [ApplicationControlReference]
    let prompt: String
}
enum ApplicationChoiceSelector: Equatable {
    case number(Int), top, bottom, left, right
    static func parse(_ raw: String) -> Self? {
        var text = ApplicationTargetResolver.normalized(ApplicationUtterance.canonical(raw))
        for prefix in ["non ", "oui ", "clique sur ", "choisis ", "le bouton ", "le lien "] where text.hasPrefix(prefix) { text = String(text.dropFirst(prefix.count)) }
        let spatial: [String: Self] = ["celui du haut": .top, "celle du haut": .top, "du haut": .top, "en haut": .top,
            "celui du bas": .bottom, "celle du bas": .bottom, "du bas": .bottom, "en bas": .bottom,
            "celui de gauche": .left, "celle de gauche": .left, "a gauche": .left, "de gauche": .left,
            "celui de droite": .right, "celle de droite": .right, "a droite": .right, "de droite": .right]
        if let value = spatial[text] { return value }
        for prefix in ["le numero ", "numero ", "le ", "la "] where text.hasPrefix(prefix) { text = String(text.dropFirst(prefix.count)); break }
        return ApplicationSpokenNumber.rank(text).map(Self.number)
    }
}
enum ApplicationReferenceRequest: Equatable {
    case click(other: Bool), fill(String)
    static func parse(_ raw: String) -> Self? {
        let text = ApplicationUtterance.canonical(raw)
        let n = ApplicationTargetResolver.normalized(text)
        if ["clique sur celui ci", "clique sur celle ci", "clique sur le meme", "clique sur le meme bouton", "clique sur ce bouton"].contains(n) { return .click(other: false) }
        if ["clique sur l autre", "clique sur l autre bouton", "clique sur l autre lien", "non l autre", "non l autre bouton", "l autre", "l autre bouton"].contains(n) { return .click(other: true) }
        if let body = ApplicationUtterance.tail(text, pattern: #"^ecris (?:ici|dans ce champ)(?:\s*:\s*|\s+)(.+)$"#) { return .fill(ApplicationCommandParser.unquote(body)) }
        return nil
    }
}
@MainActor
final class ApplicationDialogue {
    private(set) var question: ApplicationTargetQuestion?
    private var selected: (ApplicationCommand, ApplicationContextAnchor, ApplicationControlReference)?
    private var lastTarget: (SupportedApplication, ApplicationContextAnchor, ApplicationControlReference)?
    private var lastField: (SupportedApplication, ApplicationContextAnchor, ApplicationControlReference)?
    func clear() { question = nil; selected = nil; lastTarget = nil; lastField = nil }
    func discardQuestion() { question = nil; selected = nil }
    var referenceAnchor: ApplicationContextAnchor? { lastTarget?.1 }
    var fieldAnchor: ApplicationContextAnchor? { lastField?.1 }
    var referenceApp: SupportedApplication? { lastTarget?.0 }
    var fieldApp: SupportedApplication? { lastField?.0 }
    func ask(_ command: ApplicationCommand, candidates: [DesktopControl], scene: DesktopScene, suggestion: Bool = false) throws -> Never {
        guard (suggestion ? 1...8 : 2...8).contains(candidates.count), candidates.allSatisfy({ $0.frame != nil }) else {
            throw ApplicationActionError.notExecuted("Précise le nom ou la position de la cible ; je ne peux pas proposer une liste fiable.")
        }
        var rows: [[DesktopControl]] = []
        for item in candidates.sorted(by: { ($0.frame!.minY, $0.frame!.minX) < ($1.frame!.minY, $1.frame!.minX) }) {
            if let first = rows.last?.first, abs(item.frame!.midY - first.frame!.midY) <= min(8, min(item.frame!.height, first.frame!.height) / 4) {
                rows[rows.count - 1].append(item)
            } else { rows.append([item]) }
        }
        let ordered = rows.flatMap { $0.sorted { $0.frame!.minX < $1.frame!.minX } }
        let anchor = try ApplicationContextAnchor(scene)
        let entries = ordered.enumerated().map { i, item in
            let f = item.frame!, w = scene.windowFrame ?? f
            let vertical = f.midY < w.minY + w.height / 3 ? "en haut" : f.midY > w.minY + w.height * 2 / 3 ? "en bas" : "au milieu"
            let horizontal = f.midX < w.minX + w.width / 3 ? "à gauche" : f.midX > w.minX + w.width * 2 / 3 ? "à droite" : "au centre"
            let name = item.visibleText.first ?? (item.label.isEmpty ? "contrôle sans nom" : item.label)
            return "\(i + 1) : \(String(name.prefix(64))), \(vertical), \(horizontal)"
        }
        let q = ApplicationTargetQuestion(command: command, anchor: anchor, options: ordered.map(ApplicationControlReference.init),
            prompt: (suggestion ? "Le nom est proche de ces contrôles. Choisis avant tout clic. " : "Plusieurs contrôles correspondent. ") + entries.joined(separator: "; ") + ". Dis le numéro, celui du haut, du bas, de gauche ou de droite.")
        question = q; selected = nil
        throw ApplicationActionError.targetChoice(q)
    }
    /// Retourne false pour une réponse absente ou encore ambiguë, sans geste.
    func answer(_ raw: String, scene: DesktopScene) throws -> Bool {
        guard let q = question else { return false }
        guard q.anchor.matches(scene) else { clear(); throw ApplicationActionError.notExecuted(q.anchor.changeReason(scene) + ". La question a expiré ; redonne ta consigne.") }
        let items = try q.options.map { ref in
            let matches = scene.controls.filter(ref.matches)
            guard matches.count == 1 else { throw ApplicationActionError.notExecuted("La cible a changé. Redonne ta consigne.") }
            return matches[0]
        }
        guard let selector = ApplicationChoiceSelector.parse(raw) else { return false }
        let chosen: DesktopControl?
        switch selector {
        case .number(let n): chosen = items.indices.contains(n - 1) ? items[n - 1] : nil
        default:
            let values = items.compactMap { item -> (DesktopControl, CGFloat)? in
                guard let f = item.frame else { return nil }
                return (item, selector == .left || selector == .right ? f.midX : f.midY)
            }
            let extreme = selector == .top || selector == .left ? values.map(\.1).min() : values.map(\.1).max()
            let matches = values.filter { pair in extreme.map { abs($0 - pair.1) < 2 } ?? false }
            chosen = matches.count == 1 ? matches[0].0 : nil
        }
        guard let chosen else { return false }
        selected = (q.command, q.anchor, ApplicationControlReference(chosen)); question = nil
        return true
    }
    func consume(_ command: ApplicationCommand, candidates: [DesktopControl], scene: DesktopScene) throws -> DesktopControl? {
        guard let choice = selected else { return nil }
        selected = nil
        guard choice.0 == command, choice.1.matches(scene) else { throw ApplicationActionError.notExecuted("La cible précisée a changé. Redonne ta consigne.") }
        let matches = candidates.filter(choice.2.matches)
        guard matches.count == 1 else { throw ApplicationActionError.notExecuted("La cible précisée n'est plus unique. Redonne ta consigne.") }
        return matches[0]
    }
    func remember(_ item: DesktopControl, app: SupportedApplication, scene: DesktopScene) {
        guard let anchor = try? ApplicationContextAnchor(scene) else { clear(); return }
        let ref = ApplicationControlReference(item)
        let fresh = scene.controls.filter(ref.matches)
        guard fresh.count == 1 else { lastTarget = nil; return }
        lastTarget = (app, anchor, ApplicationControlReference(fresh[0]))
        if fresh[0].textInput { lastField = lastTarget }
    }
    func teachingTarget(in scene: DesktopScene) throws -> DesktopControl {
        guard let (_, anchor, ref) = lastTarget, anchor.matches(scene) else {
            throw ApplicationActionError.notExecuted("Désigne d'abord un contrôle avec une commande de clic, puis dis retiens ce bouton sous le nom suivi de ton nom.")
        }
        let matches = scene.controls.filter(ref.matches)
        guard matches.count == 1 else { throw DesktopRuntimeError.changed() }
        return matches[0]
    }
    func reference(_ request: ApplicationReferenceRequest, scene: DesktopScene) throws -> ApplicationCommand {
        let memory: (SupportedApplication, ApplicationContextAnchor, ApplicationControlReference)?
        if case .fill = request { memory = lastField } else { memory = lastTarget }
        guard let (app, anchor, ref) = memory, anchor.matches(scene) else { clear(); throw ApplicationActionError.notExecuted("La référence n'est plus valable. Nomme à nouveau le contrôle ou le champ.") }
        let original = scene.controls.filter(ref.matches)
        guard original.count == 1 else { clear(); throw ApplicationActionError.notExecuted("Le contrôle mémorisé a changé. Nomme-le à nouveau.") }
        let command: ApplicationCommand
        var candidates = original
        switch request {
        case .click(let other):
            command = .init(app: app, operation: .click(ref.label))
            if other {
                let page = ApplicationContextAnchor.primaryPage(scene)
                let originalInPage = page.map { original[0].parentPath?.contains($0.id) == true } ?? false
                let roleDescription = ref.role == "AXButton" ? "le bouton" : ref.role == "AXLink" ? "le lien" : nil
                let visible = try roleDescription.map { try ApplicationTargetResolver.clickCandidates($0, scene: scene) } ?? scene.controls
                candidates = visible.filter { item in
                    item.enabled && item.role == ref.role && item.label == ref.label && !ref.matches(item)
                        && (!originalInPage || item.parentPath?.contains(page!.id) == true)
                        && item.frame.map { scene.windowFrame?.contains(CGPoint(x: $0.midX, y: $0.midY)) == true } == true
                }
            }
        case .fill(let text): command = .init(app: app, operation: .fill(label: ref.label, text: text))
        }
        if candidates.count > 1 { try ask(command, candidates: candidates, scene: scene) }
        guard candidates.count == 1 else { throw ApplicationActionError.notExecuted("Je ne vois pas un autre contrôle correspondant. Précise son nom.") }
        selected = (command, anchor, ApplicationControlReference(candidates[0])); question = nil
        return command
    }
}
