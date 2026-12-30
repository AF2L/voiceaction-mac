import Foundation
import Observation

extension ApplicationCommand {
    var title: String {
        let action: String
        switch operation {
        case .open: action = "ouvrir"
        case .navigate(let url): action = "naviguer vers \(url.host ?? "la page")"
        case .search: action = "rechercher"
        case .searchPage: action = "rechercher dans la page"
        case .click(let label): action = "activer \(label)"
        case .openMail(let rank): action = "ouvrir le message numéro \(rank)"
        case .openMailNamed(let name): action = "ouvrir le mail de \(name)"
        case .openUnreadMail(let rank): action = rank == 1 ? "ouvrir le premier mail non lu" : "ouvrir le mail non lu numéro \(rank)"
        case .replyWith: action = "préparer la réponse en brouillon"
        case .compose(let to, _, _): action = "préparer un brouillon pour \(to)"
        case .reply: action = "ouvrir la réponse"
        case .readDraft: action = "relire le brouillon"
        case .saveDraft: action = "vérifier la conservation du brouillon"
        case .replaceDraft, .replaceDraftFragment: action = "corriger le brouillon"
        case .draft: action = "préparer le brouillon"
        case .fill(let label, _): action = "remplir \(label)"
        case .setChecked(let label, let checked): action = "\(checked ? "cocher" : "décocher") \(label)"
        case .choose(let option, let field): action = "choisir \(option) dans \(field)"
        case .draftDocument: action = "préparer le document en brouillon"
        case .fillDocument(let label, _): action = "transférer le document dans \(label)"
        case .back: action = "revenir"
        case .newTab: action = "créer un onglet"
        case .scrollDown, .scrollUp: action = "défiler"
        case .close: action = "fermer"
        case .dismiss: action = "fermer le menu (Échap)"
        case .selectMode(let mode): action = "mode \(mode)"
        case .pause: action = "attendre ta validation"
        case .unsupported: action = "préciser la consigne"
        case .openItem(let name): action = "ouvrir \(name)"
        case .fillIdentity: action = "remplir le formulaire avec l'identité d'essai"
        case .closePopup: action = "fermer la fenêtre de la page"
        case .attach(let name): action = "joindre \(name)"
        }
        return app.name + " : " + action
    }
    var repeatSafe: Bool {
        switch operation {
        // défiler deux fois est sans conséquence : un défilement sans effet lisible échoue net, sans pause humaine
        case .open, .navigate, .search, .draft, .fill, .selectMode, .setChecked, .choose, .draftDocument, .fillDocument, .readDraft, .pause, .scrollDown, .scrollUp, .dismiss: true
        default: false
        }
    }
}

struct ApplicationSequenceReceipt: Codable, Sendable {
    let index: Int
    let title: String
    let timestamp: Date
    let seconds: Double
    let humanReviewed: Bool
    let proof: ProcedureProof
}
struct ApplicationSequenceReport: Codable {
    let date: Date
    let total: Int
    let checkpoint: Int
    let state: String
    let activeSeconds: Double
    let failure: String?
    let receipts: [ApplicationSequenceReceipt]
}
enum ApplicationSequenceError: LocalizedError {
    case invalid(String), concurrent, reviewRequired(String)
    var errorDescription: String? {
        switch self {
        case .invalid(let reason): reason
        case .concurrent: "Cette mission est déjà en cours."
        case .reviewRequired(let title): "L'effet de « \(title) » reste incertain. Vérifie cette étape à l'écran et dis je valide si elle est faite. Elle ne sera pas répétée automatiquement."
        }
    }
}

/// Conserve uniquement les preuves acquises. Aucun contrôle AX n'est stocké
/// ici : la reprise passe toujours par une nouvelle observation du pilote.
@MainActor @Observable
final class ApplicationSequence {
    enum State: String { case ready, running, paused, completed, failed, requiresReview, awaitingTarget, invalidated }
    let commands: [ApplicationCommand]
    private(set) var checkpoint = 0
    private(set) var receipts: [ApplicationSequenceReceipt] = []
    private(set) var state: State = .ready
    private(set) var activeSeconds = 0.0
    private(set) var failure: String?
    private var executing = false
    private var pauseRequested = false
    private var uncertain = false
    var onProgress: ((String) -> Void)?
    var onCheckpoint: ((ApplicationSequenceReport) -> Void)?
    /// Un refus de la garde des gestes protégés : terminé, rien à reprendre (D31).
    private(set) var refusedByGuard = false
    var canResume: Bool { !executing && !refusedByGuard && [.paused, .failed, .requiresReview].contains(state) }
    var canValidate: Bool { !executing && [.paused, .requiresReview].contains(state) }

    /// `allowed` : les familles de gestes protégés allumées par l'humain (D30). Vide : tout ce qui est protégé est refusé.
    init(commands: [ApplicationCommand], allowed: Set<ProtectedFamily> = []) throws {
        guard !commands.isEmpty, commands.count <= ApplicationCommandParser.maximumSteps else {
            throw ApplicationSequenceError.invalid("La mission doit contenir entre 1 et 64 étapes.")
        }
        // Valider TOUT le plan avant la première action.
        for command in commands {
            // un clic protégé ne passe que si sa famille est allumée : il attendra alors l'accord de l'humain, à l'exécution
            // D40 : une étape de PANIER (« Supprimer », « Passer commande ») est décidée au clic, sur la page et le vrai bouton
            if case .click(let label) = command.operation, ApplicationTargetResolver.protected(label), !GuardRules.cartStepLabel(label),
               ProtectedGestures.decide(label: label, enabled: allowed).families == nil { throw ApplicationActionError.protectedAction }
            if case .openItem(let name) = command.operation, ApplicationTargetResolver.protected(name) { throw ApplicationActionError.protectedAction }
            if case .fill(let label, _) = command.operation, ApplicationTargetResolver.protected(label) { throw ApplicationActionError.protectedAction }
            switch command.operation {
            case .setChecked(let label, _), .choose(_, let label), .fillDocument(let label, _):
                if ApplicationTargetResolver.protected(label) { throw ApplicationActionError.protectedAction }
                if case .choose(let option, _) = command.operation, ApplicationTargetResolver.protected(option) { throw ApplicationActionError.protectedAction }
            case .unsupported(let reason): throw ApplicationSequenceError.invalid(reason)
            case .openMail(let rank):
                if !command.app.browser || !(1...99).contains(rank) { throw ApplicationSequenceError.invalid("Choisis un mail de 1 à 99 dans un navigateur.") }
            case .replaceDraftFragment(let old, let new):
                if old.isEmpty || new.isEmpty || old.count > 4000 || new.count > 4000 { throw ApplicationSequenceError.invalid("Les textes de correction doivent contenir entre 1 et 4 000 caractères.") }
            case .draft(let text), .fill(_, let text), .replaceDraft(let text):
                if text.isEmpty || text.count > 4000 { throw ApplicationSequenceError.invalid("Un texte doit contenir entre 1 et 4 000 caractères.") }
            default: break
            }
        }
        self.commands = commands
    }
    func requestPause() { pauseRequested = true }

    func awaitTarget(_ reason: String) { guard !executing else { return }; state = .awaitingTarget; uncertain = false; failure = reason; onCheckpoint?(report) }
    func continueAfterTargetChoice() throws {
        guard !executing, state == .awaitingTarget else { throw ApplicationSequenceError.invalid("Aucune cible n'attend une précision.") }
        state = .ready; failure = nil; uncertain = false
    }
    func invalidateTargetChoice(_ reason: String) { guard !executing else { return }; state = .invalidated; failure = reason; uncertain = false; onCheckpoint?(report) }
    func pauseTargetChoice() { if state == .awaitingTarget && !executing { state = .paused; uncertain = false } }

    /// Une validation humaine explicite peut constater une action interrompue
    /// dont l'effet n'est pas automatiquement prouvé ; sa provenance est notée.
    func confirmUncertainStep() throws {
        guard !executing, state == .requiresReview, checkpoint < commands.count else {
            throw ApplicationSequenceError.invalid("Aucune étape incertaine n'attend de revue.")
        }
        let command = commands[checkpoint]
        receipts.append(.init(index: checkpoint, title: command.title, timestamp: Date(), seconds: 0,
                              humanReviewed: true, proof: .init(summary: command.title + " : résultat confirmé par toi.", facts: ["source": "human_review"])))
        checkpoint += 1
        uncertain = false
        state = .paused
        onCheckpoint?(report)
    }

    /// Effet attendu déclaré par un assistant puis OBSERVÉ par VoiceAction (faux avant le
    /// geste, vrai après) : c'est une preuve, pas une validation à distance. Provenance notée.
    func confirmByObservedEffect(_ evidence: String) throws {
        guard !executing, state == .requiresReview, checkpoint < commands.count else {
            throw ApplicationSequenceError.invalid("Aucune étape incertaine n'attend de preuve.")
        }
        let command = commands[checkpoint]
        receipts.append(.init(index: checkpoint, title: command.title, timestamp: Date(), seconds: 0, humanReviewed: false,
                              proof: .init(summary: command.title + " : " + evidence, facts: ["source": "observed_expected_effect", "evidence": evidence])))
        checkpoint += 1
        uncertain = false
        state = checkpoint == commands.count ? .completed : .paused
        onCheckpoint?(report)
    }

    @discardableResult
    func run(execute: (ApplicationCommand) async throws -> ProcedureProof) async throws -> [ApplicationSequenceReceipt] {
        guard !executing else { throw ApplicationSequenceError.concurrent }
        if state == .completed { return receipts }
        guard state != .awaitingTarget && state != .invalidated else { throw ApplicationSequenceError.invalid("Précise la cible ou redonne la consigne avant de continuer.") }
        if uncertain, checkpoint < commands.count, !commands[checkpoint].repeatSafe {
            state = .requiresReview
            throw ApplicationSequenceError.reviewRequired(commands[checkpoint].title)
        }
        executing = true
        state = .running
        failure = nil
        pauseRequested = false
        let started = ProcessInfo.processInfo.systemUptime
        defer { executing = false; activeSeconds += ProcessInfo.processInfo.systemUptime - started; onCheckpoint?(report) }
        do {
            while checkpoint < commands.count {
                try Task.checkCancellation()
                let command = commands[checkpoint]
                onProgress?("Étape \(checkpoint + 1)/\(commands.count) — " + command.title)
                let stepStart = ProcessInfo.processInfo.systemUptime
                uncertain = true
                let proof: ProcedureProof
                if command.operation == .pause {
                    proof = .init(summary: "Point de revue atteint. Les étapes précédentes sont conservées.", facts: ["source": "workflow", "state": "review_checkpoint"])
                } else { proof = try await execute(command) }
                guard !proof.summary.isEmpty else { throw ApplicationSequenceError.invalid("Cette étape n'a pas de preuve.") }
                // Enregistrer une preuve rendue avant d'observer une annulation
                // tardive : une étape réellement prouvée ne doit pas être rejouée.
                receipts.append(.init(index: checkpoint, title: command.title, timestamp: Date(),
                                      seconds: ProcessInfo.processInfo.systemUptime - stepStart,
                                      humanReviewed: false, proof: proof))
                checkpoint += 1
                uncertain = false
                onProgress?("Étape vérifiée : " + proof.summary)
                onCheckpoint?(report)
                try Task.checkCancellation()
                if (pauseRequested || command.operation == .pause) && checkpoint < commands.count {
                    state = .paused
                    return receipts
                }
            }
            state = .completed
            return receipts
        } catch {
            // L'exécuteur peut prouver qu'il n'a pas encore tenté le geste.
            // Une cible absente avant le clic ne demande pas à l'humain de
            // confirmer un clic qui n'a jamais eu lieu.
            if case ApplicationActionError.targetChoice = error {
                uncertain = false; state = .awaitingTarget; failure = error.localizedDescription
                throw error
            }
            if case ApplicationActionError.notExecuted = error { uncertain = false }
            if case ApplicationActionError.guarded = error { uncertain = false; refusedByGuard = true }
            failure = error is CancellationError ? nil : error.localizedDescription
            if uncertain, checkpoint < commands.count, !commands[checkpoint].repeatSafe { state = .requiresReview }
            else { state = error is CancellationError ? .paused : .failed }
            throw error
        }
    }
    var report: ApplicationSequenceReport {
        .init(date: Date(), total: commands.count, checkpoint: checkpoint, state: state.rawValue,
              activeSeconds: activeSeconds, failure: failure, receipts: receipts)
    }
    static func save(_ report: ApplicationSequenceReport) throws -> URL {
        let folder = (RunContext.underTests ? FileManager.default.temporaryDirectory
                      : FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0])
            .appendingPathComponent("VoiceAction/Diagnostics")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("application-sequence-latest.json")
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]; encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(report).write(to: url, options: .atomic)
        return url
    }
}

/// Les tests unitaires tournent DANS l'app (TEST_HOST) : sans ce garde, leurs missions
/// simulées s'écrivaient dans le vrai journal et les vrais diagnostics (vu le 16/10 :
/// 80 lignes « Chrome : activer Continuer » à 20:55:00 mêlées aux essais au micro).
enum RunContext {
    static let underTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        || ProcessInfo.processInfo.environment["XCTestBundlePath"] != nil
        || NSClassFromString("XCTestCase") != nil
}
