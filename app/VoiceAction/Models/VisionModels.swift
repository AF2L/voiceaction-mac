//
//  VisionModels.swift
//  VoiceAction
//
//  Types du contrat serveur (vision/src/server.py). Décodage tolérant :
//  les champs inattendus ou manquants ne cassent jamais l'app.
//

import Foundation

// MARK: - Requêtes

struct ResolveRequest: Encodable, Sendable {
    let imagePng: String
    let instruction: String
    let appId: String
    let windowTitle: String
    let conf: Double
    /// Rang déterministe (carte N° N) — le comptage géométrique côté serveur
    /// remplace le pointage LLM, imprécis sur les listes (bug « vidéo 3 »).
    var rank: Int? = nil
    var useCache: Bool = true

    enum CodingKeys: String, CodingKey {
        case imagePng = "image_png"
        case instruction
        case appId = "app_id"
        case windowTitle = "window_title"
        case conf
        case rank
        case useCache = "use_cache"
    }
}

struct VerifyRequest: Encodable, Sendable {
    let beforePng: String
    let afterPng: String
    let instruction: String
    let deep: Bool

    enum CodingKeys: String, CodingKey {
        case beforePng = "before_png"
        case afterPng = "after_png"
        case instruction
        case deep
    }
}

// MARK: - Réponses

struct HealthResponse: Decodable, Sendable {
    let status: String
    let modelLoaded: Bool

    enum CodingKeys: String, CodingKey {
        case status
        case modelLoaded = "model_loaded"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        status = try container.decodeIfPresent(String.self, forKey: .status) ?? "unknown"
        modelLoaded = try container.decodeIfPresent(Bool.self, forKey: .modelLoaded) ?? false
    }
}

struct ResolveResponse: Decodable, Sendable {
    /// cache_L1 | cache_L2 | vision
    let source: String
    /// Coordonnées en pixels de l'image envoyée. -1 = élément non trouvé.
    let x: Int
    let y: Int
    let elementCount: Int
    let seconds: Double
    let raw: String?
    /// Ligne de cache créée/confirmée par cette résolution — clé de la boucle
    /// d'apprentissage (le verdict réel du clic est reporté via /feedback).
    let resolutionId: Int?
    /// Succès déjà validés pour ce point exact — signal du mode auto
    /// (≥ 2 = l'utilisateur a confirmé ce même clic plusieurs fois).
    let successCount: Int
    /// Boîtes des éléments détectés (pixels image) — signal de visibilité
    /// réel : un point qui tombe DANS une boîte détectée est fiable, un point
    /// hors de toute boîte = le modèle a inventé (élément hors écran).
    /// Optionnel : anciens serveurs sans ce champ → tableau vide.
    let elementBoxes: [[Double]]

    enum CodingKeys: String, CodingKey {
        case source, x, y
        case elementCount = "element_count"
        case seconds, raw
        case resolutionId = "resolution_id"
        case successCount = "success_count"
        case elementBoxes = "element_boxes"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        source = try container.decodeIfPresent(String.self, forKey: .source) ?? "unknown"
        x = try container.decodeIfPresent(Int.self, forKey: .x) ?? -1
        y = try container.decodeIfPresent(Int.self, forKey: .y) ?? -1
        elementCount = try container.decodeIfPresent(Int.self, forKey: .elementCount) ?? 0
        seconds = try container.decodeIfPresent(Double.self, forKey: .seconds) ?? 0
        raw = try container.decodeIfPresent(String.self, forKey: .raw)
        resolutionId = try container.decodeIfPresent(Int.self, forKey: .resolutionId)
        successCount = try container.decodeIfPresent(Int.self, forKey: .successCount) ?? 0
        elementBoxes = (try? container.decodeIfPresent([[Double]].self, forKey: .elementBoxes)) ?? []
    }

    /// Le point proposé tombe-t-il dans un élément réellement détecté ?
    /// C'est LA différence entre « l'élément est visible » et « le modèle
    /// hallucine des coordonnées » (bug « scroll jusqu'à la 3ᵉ vidéo » :
    /// la cible était hors écran, le modèle pointait quand même).
    var isGrounded: Bool { x >= 0 && y >= 0 }
    var isVisuallyBacked: Bool {
        guard isGrounded else { return false }
        guard !elementBoxes.isEmpty else { return false }
        return elementBoxes.contains { box in
            box.count >= 4
                && Double(x) >= box[0] && Double(x) <= box[2]
                && Double(y) >= box[1] && Double(y) <= box[3]
        }
    }
}

struct VerifyResponse: Decodable, Sendable {
    let changed: Bool
    let elementGone: Bool
    let confirmed: Bool?
    /// changed_confirmed | changed_unconfirmed | unchanged | ...
    let verdict: String

    enum CodingKeys: String, CodingKey {
        case changed
        case elementGone = "element_gone"
        case confirmed
        case verdict
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        changed = try container.decodeIfPresent(Bool.self, forKey: .changed) ?? false
        elementGone = try container.decodeIfPresent(Bool.self, forKey: .elementGone) ?? false
        confirmed = try container.decodeIfPresent(Bool.self, forKey: .confirmed)
        verdict = try container.decodeIfPresent(String.self, forKey: .verdict) ?? "unknown"
    }

    /// Le serveur historique peut dire changed_confirmed avec confirmed=null.
    /// Ce libellé seul ne prouve pas que l'objectif est atteint.
    var isTaskConfirmed: Bool { confirmed == true && verdict == "changed_confirmed" }

    var humanVerdict: String {
        if isTaskConfirmed { return "✅ Résultat confirmé" }
        if confirmed == false { return "❌ Le résultat demandé n'est pas atteint" }
        if !changed { return "⚠️ Rien n'a changé — résultat non vérifié" }
        return "⚠️ L'écran a changé, mais le résultat demandé reste à vérifier"
    }

    var outcome: String {
        if isTaskConfirmed { return "success" }
        if confirmed == false { return "failure" }
        return "neutral"
    }
}
