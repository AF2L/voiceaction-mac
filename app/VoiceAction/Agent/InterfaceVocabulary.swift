import Foundation

/// Noms d'interface FR ↔ EN (essai du 16/10 : Gmail en anglais, « clique sur brouillon »
/// ne trouvait pas « Drafts »). Utilisé seulement si le nom dit ne correspond à rien :
/// le libellé exact reste prioritaire, et plusieurs correspondances restent une question.
///
/// Deux niveaux, dans les deux sens (commande FR sur écran EN, et l'inverse) :
/// 1. expressions entières qui ne se traduisent pas mot à mot (« boîte de réception » ↔ « Inbox ») ;
/// 2. mot à mot, sans tenir compte de l'ordre ni des petits mots (« messages enregistrés » ↔
///    « Saved Messages », « nouveau groupe » ↔ « New Group »).
enum InterfaceVocabulary {
    /// Expressions équivalentes, déjà normalisées (minuscules, sans accents, au singulier).
    private static let phrases: [[String]] = [
        ["boite de reception", "reception", "inbox"],
        ["messages envoye", "elements envoye", "envoye", "sent", "sent items", "sent mail"],
        ["corbeille", "trash", "bin", "deleted items", "elements supprime"],
        ["courrier indesirable", "indesirable", "spam", "junk", "junk email"],
        ["messages suivi", "suivi", "starred"],
        ["nouveau message", "rediger", "compose", "new message"],
        ["tous les messages", "all mail"],
        ["partages avec moi", "partage avec moi", "shared with me"],
        ["elements recent", "recent"],
        ["menu principal", "main menu", "hamburger menu"],
        ["deconnexion", "se deconnecter", "sign out", "log out", "logout"],
        ["connexion", "se connecter", "sign in", "log in", "login"],
        ["parametre", "reglage", "preference", "settings", "setting", "preferences", "option",
         "roue dentee", "roue", "engrenage", "rouage", "gear", "cog"],
        ["page precedente", "retour", "back", "previous page", "go back"],
        ["page suivante", "next page"],
        ["mes fichiers", "my files"],
        ["ordinateurs", "computers"],
        ["espace de stockage", "stockage", "storage"],
        ["nouvelle conversation", "nouvelle discussion", "nouveau chat", "new chat", "new conversation"],
        ["actu", "update", "status", "statut"],
        ["discussion", "chat", "conversation"],
        ["appel", "call"],
        ["communaute", "community"],
        ["chaine", "channel"],
        ["plein ecran", "full screen", "fullscreen"],
        ["agrandir", "zoom", "maximize"],
        ["reduire", "minimize", "minimise"],
        ["actualiser", "recharger", "reload", "refresh"],
        ["barre d adresse", "barre d adresse et de recherche", "address bar", "address and search bar"],
        ["nouvel onglet", "new tab"],
        ["nouvelle fenetre", "new window"],
        ["telechargement", "download"],
        ["historique", "history"],
        ["marque page", "favori", "bookmark"],
        ["aide", "help", "assistance", "support", "point d interrogation", "question mark"],
        ["piece jointe", "joindre", "attachment", "attach"],
        ["emoji", "emoticone", "emoticon"],
        ["en attente", "mis en attente", "reporte", "messages reporte", "snoozed"],
        ["principale", "boite principale", "primary"],
        ["reseaux sociaux", "reseau social", "social"],
        ["achats", "achat", "purchases", "purchase"],
        ["applications google", "grille d applications", "google apps", "app launcher", "lanceur d applications"],
        ["compte google", "mon compte", "my account", "google account", "profil", "profile"],
    ]

    /// Mots équivalents (normalisés, au singulier), toutes formes d'un même mot réunies.
    private static let words: [[String]] = [
        ["nouveau", "nouvelle", "nouvel", "nouveaux", "new"],
        ["message", "messages", "mail", "email", "courriel", "e mail"],
        ["enregistre", "enregistree", "sauvegarde", "saved", "save", "enregistrer", "sauvegarder"],
        ["brouillon", "draft"],
        ["contact"],
        ["compte", "account"],
        ["profil", "profile"],
        ["mon", "ma", "mes", "my"],
        ["moi", "me"],
        ["dossier", "folder"],
        ["fichier", "file"],
        ["document", "doc"],
        ["photo", "image", "picture"],
        ["video"],
        ["lien", "link"],
        ["bouton", "button"],
        ["onglet", "tab"],
        ["fenetre", "window"],
        ["page"],
        ["principal", "principale", "main"],
        ["menu"],
        ["liste", "list"],
        ["grille", "grid"],
        ["vue", "view", "affichage", "display"],
        ["detail", "details", "info", "information"],
        ["accueil", "home"],
        ["recherche", "rechercher", "chercher", "search", "find"],
        ["recherche avancee", "advanced search"],
        ["analyse", "analytics", "insight", "insights", "statistique", "statistics"],
        ["groupe", "group", "grouper", "group by"],
        ["libelle", "label", "etiquette", "libelles", "labels"],
        ["trier", "tri", "sort"],
        ["filtrer", "filtre", "filter"],
        ["type"],
        ["date"],
        ["modification", "modifie", "modified", "edited"],
        ["modifier", "editer", "edit"],
        ["source"],
        ["proprietaire", "owner"],
        ["personne", "people", "person"],
        ["suivant", "next"],
        ["precedent", "previous", "prev"],
        ["retour", "back", "revenir"],
        ["fermer", "close"],
        ["annuler", "cancel"],
        ["ouvrir", "open"],
        ["ajouter", "add"],
        ["creer", "create"],
        ["telecharger", "download"],
        ["importer", "upload", "televerser"],
        ["partager", "share", "partage", "shared"],
        ["copier", "copy"],
        ["coller", "paste"],
        ["couper", "cut"],
        ["renommer", "rename"],
        ["deplacer", "move"],
        ["epingler", "pin"],
        ["imprimer", "print"],
        ["exporter", "export"],
        ["valider", "confirmer", "confirm", "ok"],
        ["continuer", "continue"],
        ["terminer", "termine", "done", "finish"],
        ["appliquer", "apply"],
        ["plus", "more"],
        ["moins", "less"],
        ["tout", "tous", "toutes", "all"],
        ["aucun", "none"],
        ["autre", "other"],
        ["option", "options"],
        ["outil", "tool"],
        ["aide", "help"],
        ["parametre", "reglage", "setting", "preference", "engrenage", "rouage", "gear", "cog"],
        ["confidentialite", "privacy"],
        ["securite", "security"],
        ["notification"],
        ["son", "sound", "audio"],
        ["micro", "microphone", "mic"],
        ["camera"],
        ["appel", "call"],
        ["discussion", "chat", "conversation"],
        ["archive", "archives", "archiver", "archived"],
        ["important"],
        ["lu", "read"],
        ["non lu", "unread"],
        ["marquer", "mark"],
        ["repondre", "reponse", "reply"],
        ["transferer", "forward"],
        ["recent", "recents", "recently"],
        ["suivi", "starred", "followed"],
        ["element", "item"],
        ["corbeille", "trash", "bin"],
        ["stockage", "storage"],
        ["ordinateur", "computer"],
        ["agenda", "calendrier", "calendar"],
        ["tache", "task"],
        ["note"],
        ["applications", "application", "app", "apps"],
        ["extension"],
        ["favori", "favorite", "favourite", "bookmark"],
        ["historique", "history"],
        ["nuit", "night", "sombre", "dark"],
        ["mode"],
        ["clair", "light"],
        ["theme"],
        ["langue", "language"],
        ["traduire", "translate"],
        ["expliquer", "explain"],
        ["generer", "generate"],
        ["ecrire", "rediger", "write"],
        ["deboguer", "debug"],
        ["commencer", "start", "demarrer"],
        ["arreter", "stop"],
        ["envoyer", "send"],
        ["supprimer", "delete", "remove"],
        ["masquer", "cacher", "hide"],
        ["afficher", "montrer", "show"],
        ["developper", "deplier", "expand"],
        ["reduire", "replier", "collapse", "reduit", "collapsed"],
        ["panneau", "panel", "pane"],
        ["lateral", "side", "sidebar"],
        ["barre", "bar"],
        ["haut", "top"],
        ["bas", "bottom"],
        ["gauche", "left"],
        ["droite", "right"],
        ["equipe", "team"],
        ["espace", "space", "workspace"],
        ["projet", "project"],
        ["tableau de bord", "dashboard"],
        ["inviter", "invite"],
        ["avis", "commentaire", "feedback", "comment"],
        ["credit"],
        ["terminal"],
        ["telephone", "phone"],
        ["navigateur", "browser"],
        ["agent"],
        ["bibliotheque", "library"],
        ["plugin", "module"],
        ["flux de travail", "workflow"],
        ["code"],
        ["contexte", "context"],
        ["general"],
        ["approuver", "approve"],
        ["mettre a niveau", "upgrade"],
        ["installer", "install"],
        ["essayer", "try"],
    ]

    /// Petits mots ignorés dans la correspondance mot à mot.
    private static let stopWords: Set<String> = [
        "le", "la", "les", "l", "un", "une", "des", "de", "du", "d", "au", "aux", "a", "et", "en", "pour", "par", "sur", "dans", "avec",
        "the", "an", "of", "to", "for", "and", "on", "in", "with", "at", "by", "your", "this", "ce", "cette", "ces", "votre", "vos", "ton", "ta", "tes",
        "mon", "ma", "mes", "my",
    ]
    /// Mots de forme qu'un libellé n'a pas toujours (« List view » pour « Liste », « le filtre Type ») :
    /// ignorés s'ils n'ont pas d'équivalent dans le libellé.
    private static let optionalWords: Set<String> = ["vue", "view", "affichage", "icone", "icon", "bouton", "button", "filtre", "filter", "lien", "link", "onglet", "tab", "menu", "mode"]

    private static let wordIndex: [String: Int] = {
        var index: [String: Int] = [:]
        for (i, group) in words.enumerated() { for w in group where index[singular(w)] == nil { index[singular(w)] = i } }
        return index
    }()

    /// Clé singulier : retire un « s » (ou « x ») final à chaque mot (brouillons → brouillon, drafts → draft).
    static func singular(_ text: String) -> String {
        text.split(separator: " ").map { w in
            // anglais en -ies : communities → community
            if w.count > 4 && w.hasSuffix("ies") { return String(w.dropLast(3)) + "y" }
            return w.count > 3 && (w.hasSuffix("s") || w.hasSuffix("x")) && !w.hasSuffix("ss") ? String(w.dropLast()) : String(w)
        }.joined(separator: " ")
    }

    /// Mots normalisés (sans accents ni ponctuation).
    private static func tokens(_ text: String) -> [String] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "fr_FR"))
            .components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
    }

    /// Un nom d'interface connu : une expression de la liste (« Rédiger », « Récents »), ou des mots tous connus
    /// (« Brouillons »). D33 : seul un tel nom entre dans la liste des actions quand il ne vient pas d'un bouton.
    static func isKnown(_ label: String) -> Bool {
        let key = singular(tokens(label).joined(separator: " "))
        guard !key.isEmpty else { return false }
        if phrases.contains(where: { $0.map(singular).contains(key) }) { return true }
        let words = content(key)
        return !words.isEmpty && words.allSatisfy { wordIndex[$0] != nil }
    }

    /// Équivalents (normalisés) du nom demandé, sans le nom lui-même.
    static func equivalents(of normalizedName: String) -> [String] {
        let key = singular(tokens(normalizedName).joined(separator: " "))
        let groups = phrases.filter { $0.map(singular).contains(key) }
        return Array(Set(groups.flatMap { $0.map(singular) }).subtracting([key]))
    }

    /// Le libellé lu correspond-il au nom demandé ou à l'un de ses équivalents ?
    /// `contains` : le libellé peut porter d'autres mots que le nom (« Éléments récents » pour « Recent »).
    static func matches(_ normalizedLabel: String, name normalizedName: String, contains: Bool) -> Bool {
        let label = singular(tokens(normalizedLabel).joined(separator: " "))
        // mots entiers seulement : « bin » ≠ « combine », « new » ≠ « newsletter »
        if equivalents(of: normalizedName).contains(where: { eq in contains ? (" " + label + " ").contains(" " + eq + " ") : label == eq }) { return true }
        return wordMatch(label: label, name: singular(tokens(normalizedName).joined(separator: " ")), contains: contains)
    }

    /// Mot à mot : chaque mot du nom trouve un mot équivalent distinct dans le libellé.
    /// Au moins un mot doit être traduit (sinon le chemin exact l'aurait déjà trouvé).
    private static func wordMatch(label: String, name: String, contains: Bool) -> Bool {
        let nameWords = content(name), labelWords = content(label)
        // un mot de forme seul (« Filter ») est le nom lui-même
        let filtered = nameWords.filter { !optionalWords.contains($0) }
        let essential = filtered.isEmpty ? nameWords : filtered
        guard !essential.isEmpty, essential.count <= labelWords.count, contains || essential.count == labelWords.count || nameWords.count == labelWords.count else { return false }
        var remaining = labelWords
        var translated = false
        var skipped = false
        for w in nameWords {
            if let i = remaining.firstIndex(of: w) { remaining.remove(at: i); continue }
            if let group = wordIndex[w], let i = remaining.firstIndex(where: { wordIndex[$0] == group }) { remaining.remove(at: i); translated = true; continue }
            if optionalWords.contains(w) && !filtered.isEmpty { skipped = true; continue }
            return false
        }
        // au moins un vrai mot retrouvé ; l'écart peut n'être que de petits mots (« mon drive » / « My Drive »)
        _ = translated; _ = skipped
        return !essential.isEmpty
    }

    /// Mots de contenu ; une expression du dictionnaire (« tableau de bord ») compte pour un mot.
    private static func content(_ text: String) -> [String] {
        var ws = text.split(separator: " ").map(String.init)
        var out: [String] = []
        while !ws.isEmpty {
            if let n = (2...4).reversed().first(where: { $0 <= ws.count && wordIndex[ws.prefix($0).joined(separator: " ")] != nil }) {
                out.append(ws.prefix(n).joined(separator: " ")); ws.removeFirst(n); continue
            }
            let w = ws.removeFirst()
            if !stopWords.contains(w) { out.append(w) }
        }
        return out
    }
}
