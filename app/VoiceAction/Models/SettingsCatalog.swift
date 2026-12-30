//
//  SettingsCatalog.swift
//  VoiceAction
//
//  Application unique (demande d'Alex, 02/12/2026) : une seule fenêtre de réglages pour tout le
//  système local. Ce fichier décrit les rubriques et ce qu'elles montrent, sans interface :
//  il se teste seul.
//

import Foundation
import CoreGraphics

/// Les rubriques de la fenêtre de réglages, dans l'ordre de la colonne de gauche.
enum SettingsSection: String, CaseIterable {
    case home, commands, character, voice, brain, memory, arms, learning, sending, modules, journal, advanced

    var title: String {
        switch self {
        case .home: "Accueil"
        case .commands: "Consignes"
        case .character: "Personnage"
        case .voice: "Voix et micro"
        case .brain: "Cerveau"
        case .memory: "Mémoire"
        case .arms: "Bras"
        case .learning: "Apprentissage"
        case .sending: "Envois"
        case .modules: "Modules"
        case .journal: "Journal"
        case .advanced: "Avancé"
        }
    }

    var subtitle: String {
        switch self {
        case .home: "Tout l'assistant en un coup d'œil"
        case .commands: "Lui écrire, lui parler, suivre ce qu'elle fait"
        case .character: "Celui qu'on voit sur le bureau"
        case .voice: "Comment elle parle et t'entend"
        case .brain: "Celui qui comprend et décide"
        case .memory: "Ce qui est retenu"
        case .arms: "Ce qu'elle peut toucher sur le Mac"
        case .learning: "Entraîner les bras sur de vraies apps et de vrais sites"
        case .sending: "Ce qui a le droit de sortir, et vers qui"
        case .modules: "Ce qu'on branche en plus"
        case .journal: "Ce qui a été fait, avec les preuves"
        case .advanced: "Les essais intégrés, pour vérifier l'app"
        }
    }

    /// Nom d'un symbole SF Symbols.
    var symbol: String {
        switch self {
        case .home: "house"
        case .commands: "text.bubble"
        case .character: "person.crop.circle"
        case .voice: "mic"
        case .brain: "brain"
        case .memory: "book.closed"
        case .arms: "hand.tap"
        case .learning: "graduationcap"
        case .sending: "paperplane"
        case .modules: "powerplug"
        case .journal: "list.bullet.rectangle"
        case .advanced: "wrench.and.screwdriver"
        }
    }
}

/// Une famille de gestes que les bras refusent, avec des libellés d'exemple réellement refusés
/// par `ApplicationTargetResolver.protected` (vérifié par les tests).
struct RefusedFamily: Equatable {
    let title: String
    let examples: [String]
}

enum ProtectedActionCatalog {
    static let families: [RefusedFamily] = [
        .init(title: "Envoyer ou publier", examples: ["Envoyer", "Send", "Publier"]),
        .init(title: "Supprimer", examples: ["Supprimer", "Delete", "Effacer"]),
        .init(title: "Payer ou acheter", examples: ["Payer", "Acheter", "Checkout"]),
        .init(title: "Appeler", examples: ["Appeler", "Démarrer l'appel vocal", "Video call"]),
        .init(title: "Partager ou transférer", examples: ["Partager", "Share", "Transférer"]),
        .init(title: "Donner un accès", examples: ["Autoriser", "Allow", "Authorize"]),
    ]
    static let footnote = "Ces gestes sont refusés tant que leur interrupteur est éteint (ici, dans Envois)."
    /// Quand les interrupteurs existent (D30). Dit aussi ce qui n'est pas encore possible.
    static let switchNote = "Un interrupteur allumé ne laisse rien partir seul. Quand tu cliques toi-même (« clique sur Envoyer »), "
        + "une petite fenêtre te montre le destinataire et le texte en entier, puis demande ton empreinte. "
        + "Quand c'est Ana qui envoie un message, VoiceAction te le lit en entier à voix haute et attend ton « oui » pendant 30 secondes : "
        + "sans lui, rien ne part. Payer (sous ton plafond, montant lu à voix haute), donner un accès et supprimer pour de bon "
        + "suivent la même règle (D41) ; supprimer un compte reste refusé. Ana ne tape jamais une carte, un code ni un mot de passe."
}

/// La porte pour les IA : le petit programme rangé dans l'app qu'une IA (Claude Code, Yukkai…)
/// lance pour parler aux bras. Plus besoin d'un chemin vers le dossier du code.
enum AssistantGateway {
    static let scriptName = "server"
    static let scriptExtension = "py"

    static func scriptURL(bundle: Bundle = .main) -> URL? {
        bundle.url(forResource: scriptName, withExtension: scriptExtension)
    }

    /// Entoure un chemin pour le Terminal, même s'il contient des espaces ou des apostrophes.
    static func shellQuoted(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// La commande à coller dans le Terminal pour brancher Claude Code sur les bras.
    static func claudeCommand(script: URL) -> String {
        "claude mcp add --scope user voiceaction -- /usr/bin/python3 " + shellQuoted(script.path)
    }
}

/// Où se pose le petit panneau de suivi (le seul morceau hors de la fenêtre unique).
enum HUDPlacement: String, CaseIterable {
    case underMic, bottomRight, bottomLeft, confirmOnly

    var title: String {
        switch self {
        case .underMic: "En haut, sous le micro"
        case .bottomRight: "En bas à droite"
        case .bottomLeft: "En bas à gauche"
        case .confirmOnly: "Seulement pour valider"
        }
    }

    static let key = "hudPlacement"
    static var current: HUDPlacement {
        get { UserDefaults.standard.string(forKey: key).flatMap(HUDPlacement.init(rawValue:)) ?? .underMic }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: key) }
    }

    /// « Seulement pour valider » : caché pendant un geste, montré quand il attend un oui ou un non.
    func shows(active: Bool, awaitingConfirmation: Bool) -> Bool {
        self == .confirmOnly ? awaitingConfirmation : active
    }

    /// Coin bas-gauche du panneau (repère de l'écran, origine en bas). `anchor` = l'icône du micro ;
    /// `screen` = la zone libre de l'écran. Le panneau reste toujours dans cette zone.
    func origin(panel: CGSize, anchor: CGRect?, screen: CGRect, margin: CGFloat = 16) -> CGPoint {
        var point: CGPoint
        switch self {
        case .bottomRight: point = CGPoint(x: screen.maxX - panel.width - margin, y: screen.minY + margin)
        case .bottomLeft: point = CGPoint(x: screen.minX + margin, y: screen.minY + margin)
        case .underMic, .confirmOnly:
            if let anchor { point = CGPoint(x: anchor.midX - panel.width / 2, y: anchor.minY - panel.height - 8) }
            else { point = CGPoint(x: screen.maxX - panel.width - margin, y: screen.maxY - panel.height - margin) }
        }
        point.x = min(max(point.x, screen.minX + 4), screen.maxX - panel.width - 4)
        point.y = min(max(point.y, screen.minY + 4), screen.maxY - panel.height - 4)
        return point
    }
}

/// Les seules lignes qui ont le droit d'afficher « Bientôt » : ce qui n'existe nulle part aujourd'hui.
/// Tout le reste marche déjà (dans l'app, ou avec Ana) et doit le dire. Correction d'Alex du 02/12/2026 :
/// Yukkai était affiché « Bientôt » alors qu'il est branché et essayé depuis novembre.
enum NotYetBuilt {
    static let rows: Set<String> = ["Autre cerveau", "Ajouter une app", "Echo Show"]
    static let withAnaNote = "« Avec Ana » : cela marche avec Ana, dans l'app ; "
        + "ce réglage n'est pas encore dans cette fenêtre."
}

/// Yukkai : les bras agissent dans sa fenêtre (app pilotable), et Ana lui pose des questions par sa fenêtre.
enum YukkaiModule {
    static func label(installed: Bool) -> String { installed ? "Activé" : "Absent de ce Mac" }
    static func hint(installed: Bool, running: Bool) -> String {
        guard installed else { return "Installe Yukkai pour que les bras et Ana puissent s'en servir" }
        return "Les bras agissent dans sa fenêtre ; Ana lui pose une question et dit la réponse. "
            + (running ? "Yukkai est ouvert." : "Yukkai est fermé : Ana l'ouvre seule au besoin.")
    }
}

/// Le tableau de santé de l'Accueil (07/12/2026) : chaque pièce de l'app unique, son état, d'un coup d'œil.
/// Ce qui est lu : la voix (service joint, sa dernière panne), Ana (son programme, surveillée ou non), son cerveau et son
/// écoute (leurs serveurs locaux en marche), le personnage (affiché ou caché). Aucun texte, aucune donnée d'Alex.
struct AppHealth: Equatable {
    var voiceReady = false
    var voiceName = ""
    var voiceProblem: String?
    var anaRunning = false
    var anaSupervised = false
    var brain = false
    var hearing = false
    var characterAvailable = false
    var characterShown = false
    /// La raison de son dernier arrêt imprévu (lue dans son journal), dite telle quelle.
    var anaProblem: String?
    /// Ana vient d'être lancée et se prépare (une vingtaine de secondes) : « Démarre… », pas encore « En marche ».
    var anaStarting = false
    /// Son micro, tel que son écran le dit : allumé, coupé ; nil : inconnu (Ana arrêtée ou pas encore prête).
    var anaMicro: Bool?

    enum Level: Equatable { case ok, quiet, warn }
    struct Line: Equatable {
        let title: String, state: String, level: Level
        init(_ title: String, _ state: String, _ level: Level) { self.title = title; self.state = state; self.level = level }
    }

    static let titles = ["Voix", "Ana", "Son cerveau", "Son écoute", "Micro d'Ana", "Personnage"]

    var lines: [Line] {
        var out: [Line] = []
        if voiceReady { out.append(.init("Voix", "Prête · \(voiceName)", .ok)) }
        else { out.append(.init("Voix", voiceProblem.map { "Pas prête : \($0)" } ?? "Pas encore prête", .warn)) }
        if anaRunning, anaStarting, !(brain && hearing) { out.append(.init("Ana", "Démarre…", .quiet)) }
        else if anaRunning { out.append(.init("Ana", anaSupervised ? "En marche, surveillée" : "En marche", .ok)) }
        else if let anaProblem { out.append(.init("Ana", "Arrêtée : \(anaProblem.prefix(90))", .warn)) }
        else { out.append(.init("Ana", "Arrêtée", .quiet)) }
        for (title, on) in [("Son cerveau", brain), ("Son écoute", hearing)] {
            if on { out.append(.init(title, "En marche", .ok)) }
            else if anaRunning, anaStarting { out.append(.init(title, "Démarre…", .quiet)) }
            else if anaRunning { out.append(.init(title, "Pas lancé", .warn)) }
            else { out.append(.init(title, "Arrêté", .quiet)) }
        }
        // « Son écoute » dit que son serveur d'écoute tourne ; le micro, lui, peut être coupé (relecture du 07/12)
        if anaRunning, let anaMicro { out.append(.init("Micro d'Ana", anaMicro ? "Allumé" : "Coupé", anaMicro ? .ok : .warn)) }
        else { out.append(.init("Micro d'Ana", anaRunning ? "Démarre…" : "—", .quiet)) }
        if characterAvailable { out.append(.init("Personnage", characterShown ? "Affiché" : "Caché", characterShown ? .ok : .quiet)) }
        return out
    }
}
