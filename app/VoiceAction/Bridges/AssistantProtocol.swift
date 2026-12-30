import Foundation
import CryptoKit

/// JSON typé : booléens et nombres restent distincts à la frontière du pilote.
enum AssistantJSON: Codable, Sendable, Equatable {
    case object([String: AssistantJSON]), array([AssistantJSON]), string(String), bool(Bool), number(Double), null
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(String.self) { self = .string(v) }
        else if let v = try? c.decode(Double.self) { self = .number(v) }
        else if let v = try? c.decode([String: AssistantJSON].self) { self = .object(v) }
        else { self = .array(try c.decode([AssistantJSON].self)) }
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .object(let v): try c.encode(v)
        case .array(let v): try c.encode(v)
        case .string(let v): try c.encode(v)
        case .bool(let v): try c.encode(v)
        case .number(let v): try c.encode(v)
        case .null: try c.encodeNil()
        }
    }
    static func encoded<T: Encodable>(_ value: T) throws -> Self {
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
        return try JSONDecoder().decode(Self.self, from: encoder.encode(value))
    }
    var object: [String: Self]? { if case .object(let v) = self { v } else { nil } }
    var string: String? { if case .string(let v) = self { v } else { nil } }
    var bool: Bool? { if case .bool(let v) = self { v } else { nil } }
    var array: [Self]? { if case .array(let v) = self { v } else { nil } }
}

struct AssistantBridgeError: LocalizedError, Sendable {
    let code: String
    let message: String
    var errorDescription: String? { message }
    static func invalid(_ message: String) -> Self { .init(code: "invalid_request", message: message) }
}

extension Dictionary where Key == String, Value == AssistantJSON {
    func only(_ allowed: Set<String>) throws {
        guard Set(keys).isSubset(of: allowed) else { throw AssistantBridgeError.invalid("Paramètre inconnu : " + Set(keys).subtracting(allowed).sorted().joined(separator: ", ")) }
    }
    func text(_ name: String, max: Int = 4000) throws -> String {
        guard let value = self[name]?.string, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, value.count <= max else {
            throw AssistantBridgeError.invalid("Le paramètre \(name) doit être un texte non vide de \(max) caractères au maximum.")
        }
        return value
    }
}

struct AssistantRequest: Codable, Sendable {
    let id: String
    let method: String
    let params: AssistantJSON
}

/// Seules les opérations déjà vérifiées par ApplicationMission sont exposées.
/// Aucun script, touche arbitraire, coordonnée ou validation humaine distante.
enum AssistantActionDecoder {
    static let actions = ["open", "navigate", "search", "search_page", "click", "draft", "fill", "open_mail", "reply", "read_draft", "replace_draft", "replace_draft_fragment", "save_draft", "set_checked", "choose", "draft_document", "fill_document", "back", "new_tab", "scroll_down", "scroll_up", "close", "pause", "select_mode", "dismiss"]
    @MainActor static func commands(_ values: AssistantJSON) throws -> [ApplicationCommand] {
        guard let list = values.array, !list.isEmpty, list.count <= ApplicationCommandParser.maximumSteps else {
            throw AssistantBridgeError.invalid("Une mission contient entre 1 et 64 actions.")
        }
        let commands = try list.map(command)
        _ = try ApplicationSequence(commands: commands) // Valider tout avant le moindre effet.
        return commands
    }
    static func command(_ value: AssistantJSON) throws -> ApplicationCommand {
        guard let p = value.object, let app = SupportedApplication(rawValue: try p.text("app", max: 32)) else {
            throw AssistantBridgeError.invalid("Application non prise en charge.")
        }
        let action = try p.text("action", max: 32)
        var fields: Set<String> = ["app", "action"]
        let op: ApplicationOperation
        switch action {
        case "open": op = .open
        case "navigate":
            fields.insert("url")
            guard app.browser, let url = URL(string: try p.text("url", max: 2048)),
                  ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
                  url.host?.isEmpty == false, url.user == nil, url.password == nil else {
                throw AssistantBridgeError.invalid("La navigation exige une adresse HTTP(S), sans identifiants, dans un navigateur.")
            }
            op = .navigate(url)
        case "search": fields.insert("text"); op = .search(try p.text("text"))
        case "search_page":
            fields.insert("text")
            guard app.browser else { throw AssistantBridgeError.invalid("search_page est réservé aux navigateurs.") }
            op = .searchPage(try p.text("text"))
        case "click": fields.insert("label"); op = .click(try p.text("label", max: 256))
        case "draft": fields.insert("text"); op = .draft(try p.text("text"))
        case "fill": fields.formUnion(["label", "text"]); op = .fill(label: try p.text("label", max: 256), text: try p.text("text"))
        case "open_mail":
            fields.insert("rank")
            guard app.browser, case .number(let rank) = p["rank"], rank >= 1, rank <= 99, rank.rounded() == rank else {
                throw AssistantBridgeError.invalid("Le rang du mail doit être un entier de 1 à 99 dans un navigateur.")
            }
            op = .openMail(Int(rank))
        case "reply": guard app.browser else { throw AssistantBridgeError.invalid("Réponse au mail réservée aux navigateurs.") }; op = .reply
        case "read_draft": op = .readDraft
        case "replace_draft": fields.insert("text"); op = .replaceDraft(try p.text("text"))
        case "replace_draft_fragment": fields.formUnion(["old", "new"]); op = .replaceDraftFragment(old: try p.text("old"), new: try p.text("new"))
        case "save_draft": guard app.browser else { throw AssistantBridgeError.invalid("Vérification de sauvegarde réservée à Gmail dans un navigateur.") }; op = .saveDraft
        case "set_checked":
            fields.formUnion(["label", "checked"])
            guard let checked = p["checked"]?.bool else { throw AssistantBridgeError.invalid("checked doit être un booléen.") }
            op = .setChecked(label: try p.text("label", max: 256), checked: checked)
        case "choose": fields.formUnion(["option", "field"]); op = .choose(option: try p.text("option", max: 256), field: try p.text("field", max: 256))
        case "draft_document": fields.insert("reference"); op = .draftDocument(try p.text("reference", max: 256))
        case "fill_document": fields.formUnion(["label", "reference"]); op = .fillDocument(label: try p.text("label", max: 256), reference: try p.text("reference", max: 256))
        case "back": guard app.browser else { throw AssistantBridgeError.invalid("Retour réservé aux navigateurs.") }; op = .back
        case "new_tab": guard app.browser else { throw AssistantBridgeError.invalid("Onglets réservés aux navigateurs.") }; op = .newTab
        case "dismiss": op = .dismiss
        case "scroll_down": op = .scrollDown
        case "scroll_up": op = .scrollUp
        case "close": op = .close
        case "pause": op = .pause
        case "select_mode":
            fields.insert("mode")
            let mode = try p.text("mode", max: 32)
            guard app == .chatGPT, ["Chat", "Work"].contains(mode) else { throw AssistantBridgeError.invalid("Mode Chat ou Work dans ChatGPT uniquement.") }
            op = .selectMode(mode)
        default: throw AssistantBridgeError.invalid("Action non prise en charge : \(action).")
        }
        try p.only(fields)
        return .init(app: app, operation: op)
    }
    static func fingerprint(_ value: AssistantJSON) throws -> String {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        return SHA256.hash(data: try encoder.encode(value)).map { String(format: "%02x", $0) }.joined()
    }
}
