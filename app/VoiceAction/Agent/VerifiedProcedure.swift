import Foundation
import Observation

struct ProcedureProof: Codable, Sendable, Equatable {
    let summary: String
    let facts: [String: String]
}

struct ProcedureReceipt: Codable, Sendable {
    let stepID: String
    let title: String
    let timestamp: Date
    let alreadySatisfied: Bool
    let proof: ProcedureProof
}

@MainActor
struct ProcedureStep {
    let id: String
    let title: String
    /// La preuve vient de l'état observé, indépendamment de l'action effectuée.
    let check: () async throws -> ProcedureProof?
    /// Action idempotente : une reprise vérifie d'abord si son effet est acquis.
    let perform: () async throws -> Void
}

enum ProcedureError: LocalizedError {
    case missingProof(String), invalidPlan, concurrentRun
    var errorDescription: String? {
        switch self {
        case .missingProof(let title): "L'étape « \(title) » n'a pas de preuve observable."
        case .invalidPlan: "La procédure est vide ou contient des étapes en double."
        case .concurrentRun: "Cette procédure est déjà en cours."
        }
    }
}

/// Exécuteur partagé : vérifier → agir si nécessaire → attendre la preuve.
/// Un arrêt garde le point de reprise mais aucune référence à un ancien contrôle.
@MainActor
@Observable
final class VerifiedProcedure {
    enum State: Equatable { case ready, running, paused, completed, failed(String) }
    private(set) var state: State = .ready
    private(set) var checkpoint = 0
    private(set) var receipts: [ProcedureReceipt] = []
    let steps: [ProcedureStep]
    private let attempts: Int
    private let interval: Duration
    private var pauseRequested = false
    var onProgress: ((String) -> Void)?

    init(steps: [ProcedureStep], verificationAttempts: Int = 30, interval: Duration = .milliseconds(100)) throws {
        guard !steps.isEmpty, steps.count <= 30, Set(steps.map(\.id)).count == steps.count,
              verificationAttempts > 0 else { throw ProcedureError.invalidPlan }
        self.steps = steps
        self.attempts = verificationAttempts
        self.interval = interval
    }

    func requestPause() { pauseRequested = true }

    func run() async throws -> [ProcedureReceipt] {
        guard state != .running else { throw ProcedureError.concurrentRun }
        // Même une procédure terminée doit revérifier son résultat si relancée.
        if state == .completed { checkpoint = steps.count - 1; receipts.removeLast() }
        state = .running
        do {
            while checkpoint < steps.count {
                try Task.checkCancellation()
                let step = steps[checkpoint]
                onProgress?("\(checkpoint + 1)/\(steps.count) — \(step.title)")
                var proof = try await step.check()
                try Task.checkCancellation()
                let alreadySatisfied = proof != nil
                if proof == nil {
                    try await step.perform()
                    try Task.checkCancellation()
                    for attempt in 0..<attempts {
                        proof = try await step.check()
                        try Task.checkCancellation()
                        if proof != nil { break }
                        if attempt + 1 < attempts { try await Task.sleep(for: interval) }
                    }
                }
                guard let proof, !proof.summary.isEmpty else { throw ProcedureError.missingProof(step.title) }
                let receipt = ProcedureReceipt(stepID: step.id, title: step.title, timestamp: Date(),
                    alreadySatisfied: alreadySatisfied, proof: proof)
                receipts.append(receipt)
                checkpoint += 1
                onProgress?("Vérifié : \(proof.summary)")
                if pauseRequested && checkpoint < steps.count {
                    pauseRequested = false
                    state = .paused
                    onProgress?("Procédure en pause après une étape vérifiée.")
                    return receipts
                }
            }
            state = .completed
            return receipts
        } catch is CancellationError {
            pauseRequested = false
            state = .paused
            throw CancellationError()
        } catch {
            state = .failed(error.localizedDescription)
            throw error
        }
    }
}
