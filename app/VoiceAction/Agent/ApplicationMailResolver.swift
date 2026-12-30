import Foundation

/// Gestes demandés par l'humain, fondés sur les contrôles exposés au moment
/// du geste. Un rang est celui des messages visibles de la liste, pas des
/// contrôles AX ni de l'ensemble d'une boîte partiellement chargée.
enum ApplicationMailResolver {
    static func gmailURL(_ scene: DesktopScene) -> URL? {
        guard [SupportedApplication.chrome.bundleID, SupportedApplication.firefox.bundleID, SupportedApplication.safari.bundleID].contains(scene.bundleID) else { return nil }
        let webAreas = scene.controls.filter { $0.role == "AXWebArea" }
        let pages = webAreas.filter { area in
            !webAreas.contains { other in other.id != area.id && area.parentPath?.contains(other.id) == true }
        }.compactMap { URL(string: $0.url) }.filter { page in
            // Un panneau latéral d'extension est une surface du navigateur,
            // pas un second document Web. Deux documents restent ambigus.
            let extensionScheme = scene.bundleID == SupportedApplication.chrome.bundleID ? "chrome-extension" :
                scene.bundleID == SupportedApplication.firefox.bundleID ? "moz-extension" : nil
            return extensionScheme == nil || page.scheme != extensionScheme || page.host?.isEmpty != false
        }
        guard pages.count == 1, let page = pages.first, page.scheme == "https", page.host == "mail.google.com", page.path.hasPrefix("/mail/") else { return nil }
        return page
    }
    /// Dossier et message de l'adresse Gmail, sans la partie « ?compose=… » ajoutée quand un nouveau message est ouvert.
    static func gmailPlace(_ scene: DesktopScene) -> String? {
        gmailURL(scene)?.fragment.map { String($0.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first ?? "") }
    }
    static func gmailInbox(_ scene: DesktopScene) -> Bool { gmailPlace(scene) == "inbox" }
    static func gmailSubject(_ scene: DesktopScene) -> String? {
        guard let page = gmailURL(scene), page.fragment?.contains("/") == true else { return nil }
        let headings = scene.controls.filter { $0.role == "AXHeading" }
        let subjects = Set(headings.flatMap { heading -> [String] in
            let children = scene.controls.filter { $0.role == "AXStaticText" && $0.parentPath?.contains(heading.id) == true }.map(displayText)
            return ([heading.label] + children).filter { !$0.isEmpty && scene.windowTitle.hasPrefix($0 + " - ") }
        })
        return subjects.count == 1 ? subjects.first : nil
    }
    static func requiresNativeInput(_ item: DesktopControl, scene: DesktopScene) -> Bool {
        gmailURL(scene) != nil && item.role == "AXTextArea"
            && ["corps du message", "message body"].contains(ApplicationTargetResolver.normalized(item.label))
    }
    static func draftText(_ item: DesktopControl, scene: DesktopScene) -> String {
        // Chromium ajoute le saut de fin du bloc contenteditable à AXValue.
        // La sélection native ne contient pas ce séparateur terminal.
        requiresNativeInput(item, scene: scene) && item.value.hasSuffix("\n") ? String(item.value.dropLast()) : item.value
    }
    static func textMatches(_ item: DesktopControl, expected: String, scene: DesktopScene) -> Bool {
        item.value == expected || (requiresNativeInput(item, scene: scene) && item.value == expected + "\n")
    }
    static func fullNativeSelection(location: Int, length: Int, existing: String) -> Bool {
        location == 0 && (length == existing.utf16.count || (existing.hasSuffix("\n") && length == existing.utf16.count - 1))
    }
    /// Le sujet appartient au lien de sa ligne, par relation ou cadre visible.
    /// Ni l'expéditeur ni le texte d'une autre ligne ne conviennent.
    static func subject(of link: DesktopControl, scene: DesktopScene) -> String? {
        let texts = scene.controls.filter {
            $0.parentPath?.last == link.id && $0.role == "AXStaticText" && !ApplicationTargetResolver.normalized(displayText($0)).isEmpty
        }
        if texts.count == 1 { return displayText(texts[0]) }
        // Chromium peut partager les objets texte entre les cellules et le
        // lien, sans les réexposer comme ses enfants. Le sujet est alors le
        // premier texte visible du lien, à gauche de son extrait.
        guard let frame = link.frame else { return nil }
        let visible = scene.controls.filter {
            $0.role == "AXStaticText" && !ApplicationTargetResolver.normalized(displayText($0)).isEmpty
                && $0.frame.map { frame.contains($0) && $0.width > 1 && $0.height > 1 } == true
        }.sorted { ($0.frame!.minX, $0.frame!.minY) < ($1.frame!.minX, $1.frame!.minY) }
        guard let first = visible.first else { return nil }
        if visible.dropFirst().contains(where: { abs($0.frame!.minX - first.frame!.minX) < 1 && abs($0.frame!.minY - first.frame!.minY) < 1 && displayText($0) != displayText(first) }) { return nil }
        return displayText(first)
    }
    private static func displayText(_ control: DesktopControl) -> String { control.value.isEmpty ? control.label : control.value }
    static func target(in row: DesktopControl, scene: DesktopScene) throws -> DesktopControl {
        guard gmailInbox(scene) else { return row }
        let links = scene.controls.filter {
            let inRow = $0.parentPath?.contains(row.id) == true
                || ($0.frame.map { row.frame?.contains($0) == true } == true)
            return $0.role == "AXLink" && $0.enabled && inRow && subject(of: $0, scene: scene) != nil
        }
        guard links.count == 1, let link = links.first else { throw ApplicationActionError.clarification("Le sujet de cette ligne Gmail n'est pas identifiable de manière unique.") }
        return link
    }
    static func identity(_ target: DesktopControl, scene: DesktopScene) -> String {
        gmailInbox(scene) ? (subject(of: target, scene: scene) ?? "") : target.label
    }
    static func message(_ rank: Int, scene: DesktopScene) throws -> DesktopControl {
        guard (1...99).contains(rank) else { throw ApplicationActionError.clarification("Je ne peux pas déterminer l'ordre des messages visibles.") }
        let ordered = try inboxRows(scene)
        guard rank <= ordered.count else {
            throw ApplicationActionError.clarification("Je vois seulement \(ordered.count) messages identifiables. Fais défiler ou demande un autre rang.")
        }
        return try target(in: ordered[rank - 1], scene: scene)
    }
    /// Lignes de la liste de réception visibles, de haut en bas.
    /// visibleOnly: false ajoute les lignes déjà chargées par Gmail mais hors de l'écran (plus bas dans la liste).
    static func inboxRows(_ scene: DesktopScene, visibleOnly: Bool = true) throws -> [DesktopControl] {
        guard let window = scene.windowFrame else {
            throw ApplicationActionError.clarification("Je ne peux pas déterminer l'ordre des messages visibles.")
        }
        let candidates = scene.controls.filter { item in
            guard item.role == "AXRow", item.enabled, !item.label.isEmpty,
                  let collection = item.collectionPath?.last,
                  (gmailInbox(scene) || ["boite de reception", "inbox"].contains(where: { ApplicationTargetResolver.normalized(collection).contains($0) })),
                  let frame = item.frame, frame.width > 80, frame.height > 8 else { return false }
            guard visibleOnly else { return true }
            guard window.contains(frame) else { return false }
            // Exclure les éléments virtualisés au-dessus ou au-dessous du WebArea.
            let webAreas = scene.controls.filter { $0.role == "AXWebArea" && $0.frame?.contains(frame) == true }
            return webAreas.count == 1
        }
        // Une fenêtre Nouveau message ouverte ajoute ses propres petits tableaux : la liste des mails est le
        // tableau qui a nettement le plus de lignes. Deux listes de même taille restent ambiguës.
        let groups = Dictionary(grouping: candidates) { $0.collectionPath?.last ?? "" }.values.sorted { $0.count > $1.count }
        guard let rows = groups.first, groups.count == 1 || rows.count > groups[1].count else {
            throw ApplicationActionError.clarification("Je ne vois pas une seule liste de réception avec des messages identifiables. Ouvre la boîte de réception.")
        }
        let ordered = rows.sorted { ($0.frame?.minY ?? 0) < ($1.frame?.minY ?? 0) }
        for pair in zip(ordered, ordered.dropFirst()) {
            if abs(pair.0.frame!.midY - pair.1.frame!.midY) < 4 {
                throw ApplicationActionError.clarification("L'ordre des messages est ambigu. Nomme le message à ouvrir.")
            }
        }
        return ordered
    }

    // MARK: Alex, 01/12 — ouvrir un mail visible par son nom ou le premier non lu, sans jamais cocher la ligne.
    // Dans Gmail (Firefox et Chrome), la case à cocher de chaque ligne porte TOUT le texte de la ligne : un clic
    // « par nom » la cochait. Le mail s'ouvre par le lien de son sujet ; la preuve est l'adresse du message.

    private static let rowStates: Set<String> = ["non lue", "lue", "unread", "read", "importante", "important", "brouillon", "draft"]
    static func words(_ text: String) -> [String] {
        ApplicationTargetResolver.normalized(text.replacingOccurrences(of: "\u{00A0}", with: " "))
            .split { !$0.isLetter && !$0.isNumber && $0 != "@" }.map(String.init)
    }
    /// Champs de la ligne (« non lue, Expéditeur, Sujet, heure, extrait »), séparateurs de Chrome compris (« , »).
    static func fields(_ row: DesktopControl) -> [String] {
        row.label.replacingOccurrences(of: "\u{00A0}", with: " ").components(separatedBy: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
    static func isUnread(_ row: DesktopControl) -> Bool {
        let first = ApplicationTargetResolver.normalized(fields(row).first ?? "")
        return first == "non lue" || first == "unread"
    }
    static func sender(_ row: DesktopControl) -> String {
        fields(row).first { !rowStates.contains(ApplicationTargetResolver.normalized($0)) } ?? ""
    }
    private static let fillers: Set<String> = ["le", "la", "les", "l", "de", "du", "des", "d", "un", "une", "mail", "mails", "message", "email", "e", "courriel", "mon", "ma", "ce"]
    /// 2 = l'expéditeur porte tous les mots ; 1 = la ligne (sujet, extrait) les porte ; 0 = rien.
    static func score(_ row: DesktopControl, name: String) -> Int {
        let wanted = words(name).filter { !fillers.contains($0) }
        guard !wanted.isEmpty else { return 0 }
        func covers(_ have: [String]) -> Bool {
            wanted.allSatisfy { w in have.contains { $0 == w || (w.count >= 3 && $0.hasPrefix(w)) } }
        }
        if covers(words(sender(row))) { return 2 }
        return covers(words(row.label)) ? 1 : 0
    }
    /// Le mail le plus récent (le plus haut) qui correspond le mieux au nom ; le nombre de candidats est rendu.
    /// Les mails à l'écran d'abord ; sinon ceux que Gmail a déjà chargés plus bas dans la liste (offscreen = true).
    static func row(named name: String, scene: DesktopScene) throws -> (row: DesktopControl, count: Int, offscreen: Bool) {
        for visibleOnly in [true, false] {
            guard let rows = try? inboxRows(scene, visibleOnly: visibleOnly) else { continue }
            let scored = rows.map { ($0, score($0, name: name)) }
            guard let best = scored.map(\.1).max(), best > 0 else { continue }
            let matching = scored.filter { $0.1 == best }.map(\.0)
            return (matching[0], matching.count, !visibleOnly)
        }
        _ = try inboxRows(scene)
        throw ApplicationActionError.clarification("Je ne vois aucun mail de « \(name) » dans la liste. Aucun clic effectué ; dis le nom de l'expéditeur tel qu'il s'affiche, ou fais défiler la liste.")
    }
    static func unreadRow(_ rank: Int, scene: DesktopScene) throws -> DesktopControl {
        let unread = try inboxRows(scene).filter(isUnread)
        guard rank >= 1, rank <= unread.count else {
            throw ApplicationActionError.clarification(unread.isEmpty ? "Je ne vois aucun mail non lu dans la liste visible. Aucun clic effectué."
                : "Je vois seulement \(unread.count) mails non lus. Aucun clic effectué.")
        }
        return unread[rank - 1]
    }
    /// Le lien du sujet dans la ligne : jamais la case à cocher, ni l'étoile, ni l'importance.
    static func subjectLink(in row: DesktopControl, scene: DesktopScene) throws -> DesktopControl {
        let links = scene.controls.filter { item in
            guard item.role == "AXLink", item.enabled else { return false }
            if item.parentPath?.contains(row.id) == true { return true }
            guard let frame = item.frame, let rowFrame = row.frame else { return false }
            return rowFrame.insetBy(dx: -1, dy: -1).contains(frame)
        }
        guard let link = links.max(by: { ($0.frame?.width ?? 0) < ($1.frame?.width ?? 0) }) else {
            throw ApplicationActionError.clarification("Je ne trouve pas le lien du sujet de ce mail. Aucun clic effectué.")
        }
        return link
    }
    /// Sujet lisible d'un lien « Sujet - extrait ».
    static func linkSubject(_ link: DesktopControl) -> String {
        let text = link.label.replacingOccurrences(of: "\u{00A0}", with: " ")
        let subject = text.components(separatedBy: " - ").first ?? text
        return subject.trimmingCharacters(in: .whitespaces)
    }
    /// Fenêtre « Nouveau message » de Gmail : destinataires, objet, corps.
    struct Compose { let to: DesktopControl?; let subject: DesktopControl?; let body: DesktopControl }
    /// needsRecipient : au début seulement. Une fois l'adresse saisie, Gmail la change en étiquette et le champ
    /// « À » n'est plus un champ de texte actif.
    static func composeFields(_ scene: DesktopScene, needsRecipient: Bool = true) throws -> Compose {
        guard gmailURL(scene) != nil else { throw ApplicationActionError.clarification("Gmail n'est pas la page ouverte.") }
        let inputs = scene.controls.filter { $0.enabled && $0.textInput }
        func named(_ names: [String]) -> [DesktopControl] {
            inputs.filter { c in let n = ApplicationTargetResolver.normalized(c.label); return names.contains { n == $0 || n.hasPrefix($0 + " ") } }
        }
        let bodies = named(["corps du message", "message body"])
        let recipients = named(["destinataires", "a", "to", "to recipients", "recipients"]).filter { $0.role != "AXTextArea" }
        let subjects = named(["objet", "subject"])
        guard bodies.count == 1 else {
            throw ApplicationActionError.clarification("La fenêtre Nouveau message n'est pas identifiable de manière unique.")
        }
        // Firefox n'expose le champ « À » que par le focus : à l'ouverture d'un nouveau message, c'est le champ actif.
        var to = recipients.count == 1 ? recipients[0] : nil
        if to == nil, let focused = scene.focusedControlID.flatMap({ id in inputs.first { $0.id == id } }),
           focused.id != bodies[0].id, !subjects.contains(where: { $0.id == focused.id }),
           !ApplicationTargetResolver.normalized(focused.label).contains("rechercher dans") { to = focused }
        guard to != nil || !needsRecipient else {
            throw ApplicationActionError.clarification("Je ne trouve pas le champ du destinataire dans le nouveau message.")
        }
        return .init(to: to, subject: subjects.count == 1 ? subjects[0] : nil, body: bodies[0])
    }
    static func composeButton(_ scene: DesktopScene) throws -> DesktopControl {
        let buttons = scene.controls.filter {
            $0.enabled && ["AXButton", "AXLink"].contains($0.role)
                && ["nouveau message", "composer", "compose", "nouveau"].contains(ApplicationTargetResolver.normalized($0.label))
        }
        guard buttons.count == 1 else { throw ApplicationActionError.clarification("Je ne vois pas un bouton Nouveau message unique dans Gmail.") }
        return buttons[0]
    }
    /// Le destinataire est accepté : resté dans le champ, ou transformé par Gmail en étiquette portant l'adresse.
    static func recipientShown(_ to: String, scene: DesktopScene) -> Bool {
        let wanted = ApplicationTargetResolver.normalized(to)
        return scene.controls.contains { c in
            [c.label, c.value, c.help].contains { ApplicationTargetResolver.normalized($0).contains(wanted) }
                && !(c.role == "AXRow" || c.role == "AXLink" && c.label.count > 80)
        }
    }

    /// Preuve d'ouverture : l'adresse Gmail désigne un message (#dossier/identifiant) et la ligne de liste a disparu.
    static func conversationOpened(_ scene: DesktopScene, row: DesktopControl) -> Bool {
        guard let fragment = gmailPlace(scene), fragment.contains("/"),
              !fragment.hasPrefix("search/"), !fragment.hasPrefix("label/") || fragment.split(separator: "/").count > 2 else { return false }
        return !scene.controls.contains { $0.role == "AXRow" && $0.label == row.label }
    }

    static func replyButton(_ scene: DesktopScene) throws -> DesktopControl {
        let buttons = scene.controls.filter {
            $0.enabled && ["AXButton", "AXLink"].contains($0.role)
                && ["repondre", "reply"].contains(ApplicationTargetResolver.normalized($0.label))
        }
        if buttons.count == 2, gmailSubject(scene) != nil {
            let links = buttons.filter { $0.role == "AXLink" }
            let headers = buttons.filter { $0.role == "AXButton" }
            // Gmail expose deux entrées de la même réponse dans une conversation
            // simple. Plusieurs boutons de messages restent une ambiguïté.
            if links.count == 1 && headers.count == 1 { return links[0] }
        }
        guard buttons.count == 1, let button = buttons.first else {
            throw ApplicationActionError.clarification("Je ne vois pas un bouton Répondre unique. Ouvre le message voulu ; plusieurs réponses possibles nécessitent une précision.")
        }
        return button
    }

    static func replyEditor(_ scene: DesktopScene) throws -> DesktopControl {
        let fields = scene.controls.filter {
            $0.enabled && $0.textInput && ["reponse", "reply", "message body", "corps du message"].contains(ApplicationTargetResolver.normalized($0.label))
        }
        guard fields.count == 1, let editor = fields.first else {
            throw ApplicationActionError.clarification("L'éditeur de réponse n'est pas identifiable de manière unique.")
        }
        return editor
    }

    /// Deux présentations de la même réponse Gmail, pas deux objectifs.
    /// Une position, un rang ou une taille demandés restent prioritaires.
    static func equivalentReply(_ description: String, candidates: [DesktopControl], scene: DesktopScene) -> DesktopControl? {
        let target = ApplicationClickPurpose.target(description) ?? description
        guard ["repondre", "bouton repondre", "le bouton repondre"].contains(ApplicationTargetResolver.normalized(target)),
              candidates.count == 2, gmailSubject(scene) != nil,
              candidates.allSatisfy({ ApplicationTargetResolver.normalized($0.label) == "repondre" }),
              let chosen = try? replyButton(scene), candidates.contains(where: { $0.id == chosen.id }) else { return nil }
        return chosen
    }

    static func opened(_ scene: DesktopScene, message: DesktopControl, identity: String? = nil) -> Bool {
        // Une interface qui change ne suffit pas : la même identité doit être
        // exposée dans le message et son bouton de réponse doit être disponible.
        let subject = identity ?? message.label
        guard !subject.isEmpty else { return false }
        return ((try? replyButton(scene)) != nil || (try? replyEditor(scene)) != nil)
            && !scene.controls.contains { $0.role == "AXRow" && $0.label == message.label }
            && (scene.windowTitle == subject || scene.windowTitle.hasPrefix(subject + " - ") || scene.controls.contains {
                ["AXStaticText", "AXHeading"].contains($0.role) && ($0.label == subject || $0.value == subject)
            })
    }
    static func savedMessage(subject: String, scene: DesktopScene) throws -> DesktopControl {
        guard gmailInbox(scene) else { throw ApplicationActionError.noEvidence("La réception Gmail n'est pas visible.") }
        let rows = scene.controls.filter { row in
            guard row.role == "AXRow", row.enabled,
                  ["brouillon", "draft"].contains(where: { ApplicationTargetResolver.normalized(row.label).contains($0) }),
                  let link = try? target(in: row, scene: scene) else { return false }
            return identity(link, scene: scene) == subject
        }
        guard rows.count == 1, let row = rows.first else { throw ApplicationActionError.noEvidence("Je ne retrouve pas une conversation unique marquée Brouillon avec le même sujet.") }
        return try target(in: row, scene: scene)
    }
}

enum ApplicationDraftCorrection {
    static func replacing(_ old: String, with new: String, in value: String) throws -> String {
        guard !old.isEmpty, !new.isEmpty, old.count <= 4000, new.count <= 4000 else { throw DesktopRuntimeError.unsupported }
        // Pas de normalisation : conserver exactement casse, accents et ponctuation.
        let occurrences = value.components(separatedBy: old).count - 1
        guard occurrences == 1 else {
            throw ApplicationActionError.clarification(occurrences == 0
                ? "Je ne retrouve pas ce texte dans le brouillon. Relis-le puis précise la correction."
                : "Ce texte apparaît plusieurs fois. Précise un passage plus long pour corriger un seul endroit.")
        }
        let corrected = value.replacingOccurrences(of: old, with: new)
        guard corrected.count <= 4000 else { throw ApplicationActionError.clarification("La correction dépasserait 4 000 caractères.") }
        return corrected
    }
}
