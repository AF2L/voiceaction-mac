//
//  MissionLedger.swift
//  VoiceAction
//
//  Le registre d'une mission menée par une IA (Ana) par la porte : chaque geste, sa preuve, et l'état rendu à chaque
//  geste. Banc des missions longues du 06/12 (docs/capacites-ana.md) : le cerveau d'Ana mène seul 20 missions courtes
//  sur 24 quand il garde son historique ; le suivi doit S'AJOUTER à l'historique, et c'est le PROGRAMME qui arrête une
//  boucle ou un dépassement, pas le modèle. VoiceAction tient les faits ; l'intelligence reste chez Ana (D34).
//  Gardé sur le disque (dossier privé, 24 h) : une mission se reprend après une coupure.
//

import CryptoKit
import Foundation

struct MissionStep: Codable, Equatable, Sendable {
    let n: Int
    let requestID: String
    let signature: String      // empreinte SHA256 du geste (app, action, nom visé, texte) : deux gestes identiques ont la même
    let resume: String         // le geste, sans nom ni texte (« click #12 dans chrome ») : rien de personnel sur le disque
    let etat: String
    let prouve: Bool
}

struct MissionLedger: Codable, Equatable, Sendable {
    static let maxDefault = 15
    let id: String
    var objectif: String
    var gestesMax: Int
    var steps: [MissionStep] = []
    var updated: Date = Date()

    /// Le geste demandé, réduit à ce qui le rend identique à un autre (pour voir une boucle avant de la refaire). Une
    /// EMPREINTE seulement (relecture à froid du 06/12 : le texte d'un message et les noms restaient 24 h sur le disque).
    static func signature(of params: [String: AssistantJSON]) -> String {
        let action = params["action"]?.object ?? [:]
        let parts = ["app", "action", "label", "text", "url", "menu", "item"].map { action[$0]?.string ?? "" } + [params["target"]?.string ?? ""]
        let digest = SHA256.hash(data: Data(parts.joined(separator: "\u{1F}").lowercased().utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    /// Le geste, lisible sans rien de personnel : son verbe, son numéro de scène s'il en a un, son app.
    static func summary(of params: [String: AssistantJSON]) -> String {
        let action = params["action"]?.object ?? [:]
        let verb = action["action"]?.string ?? "geste"
        let target = params["target"]?.string.flatMap { $0.range(of: #"^#[0-9]{1,4}$"#, options: .regularExpression) != nil ? $0 : nil }
        let app = action["app"]?.string ?? ""
        return ([verb, target, app.isEmpty ? nil : "dans \(app.prefix(80))"] as [String?]).compactMap { $0 }.joined(separator: " ")
    }

    /// Le programme refuse avant de jouer : limite atteinte, ou le même geste une 3e fois après deux échecs sans effet.
    func refusal(for signature: String) -> AssistantBridgeError? {
        if steps.count >= gestesMax {
            return .init(code: "mission_limit", message: "Limite de \(gestesMax) gestes atteinte pour cette mission : arrête-toi et dis à Alex où tu en es.")
        }
        let last = steps.suffix(2)
        if last.count == 2, last.allSatisfy({ $0.signature == signature && !$0.prouve }) {
            return .init(code: "mission_boucle", message: "Ce geste a déjà été fait deux fois sans effet : change d'approche (relis la scène, défile, un autre contrôle) ou demande à Alex.")
        }
        return nil
    }

    /// Un geste a-t-il un effet prouvé ? Fait (« completed ») et, s'il y a une preuve ou un effet attendu, prouvé par eux.
    static func proven(_ result: [String: AssistantJSON]) -> Bool {
        guard result["state"]?.string == "completed" else { return false }
        if let expect = result["expect"]?.object, let met = expect["met"]?.bool {
            return met && expect["already_true_before"]?.bool != true
        }
        return result["proof"]?.bool ?? true
    }

    mutating func record(requestID: String, signature: String, summary: String, result: [String: AssistantJSON]?, error: String?) {
        guard !steps.contains(where: { $0.requestID == requestID }) else { return }  // une réponse perdue redemandée ne compte pas deux fois
        let etat = error ?? result?["state"]?.string ?? "inconnu"
        steps.append(.init(n: steps.count + 1, requestID: requestID, signature: signature, resume: summary, etat: etat,
                           prouve: result.map(Self.proven) ?? false))
        updated = Date()
    }

    /// L'état court rendu à l'IA à chaque geste (il s'ajoute à son historique, il ne le remplace pas).
    var state: AssistantJSON {
        let proved = steps.filter(\.prouve).count
        let last = steps.suffix(2)
        let loop = last.count == 2 && Set(last.map(\.signature)).count == 1 && last.allSatisfy { !$0.prouve }
        return .object(["id": .string(id), "objectif": .string(objectif), "gestes_faits": .number(Double(steps.count)),
                        "gestes_max": .number(Double(gestesMax)), "gestes_restants": .number(Double(max(0, gestesMax - steps.count))),
                        "prouves": .number(Double(proved)), "sans_effet": .number(Double(steps.count - proved)), "boucle": .bool(loop),
                        "derniers": .array(steps.suffix(5).map { .string("\($0.n). \($0.resume) → \($0.prouve ? "effet prouvé" : $0.etat)") })])
    }
}

/// Les missions en cours, sur le disque (dossier privé), oubliées après 24 h.
struct MissionStore: Sendable {
    let folder: URL
    init(folder: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("VoiceAction/missions", isDirectory: true)) { self.folder = folder }

    static func validID(_ id: String) -> Bool {
        (1...64).contains(id.count) && id.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" } && id.unicodeScalars.allSatisfy(\.isASCII)
    }

    func load(_ id: String) -> MissionLedger? {
        guard Self.validID(id), let data = try? Data(contentsOf: folder.appendingPathComponent(id + ".json")),
              let ledger = try? JSONDecoder.mission.decode(MissionLedger.self, from: data),
              Date().timeIntervalSince(ledger.updated) < 86_400 else { return nil }
        return ledger
    }

    func save(_ ledger: MissionLedger) {
        guard Self.validID(ledger.id) else { return }
        let fm = FileManager.default
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        let file = folder.appendingPathComponent(ledger.id + ".json")
        guard let data = try? JSONEncoder.mission.encode(ledger) else { return }
        try? data.write(to: file, options: .atomic)
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        // ménage : les missions de plus de 24 h
        for old in (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        where ((try? old.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date()) < Date().addingTimeInterval(-86_400) {
            try? fm.removeItem(at: old)
        }
    }
}

// dates gardées à la fraction de seconde près (l'ISO 8601 les arrondissait : une mission relue n'était plus la même)
extension JSONEncoder { static var mission: JSONEncoder { JSONEncoder() } }
extension JSONDecoder { static var mission: JSONDecoder { JSONDecoder() } }
