import Foundation
import FoundationModels

/// Adaptateur explicite pour un calcul entier simple. L'IA comprend la demande ;
/// les touches sont résolues à nouveau dans chaque observation, jamais mémorisées.
@Generable
struct CalculatorIntent {
    var supported: Bool
    var left: Int
    @Generable enum Operation { case add, subtract, multiply }
    var operation: Operation
    var right: Int

    var symbol: String {
        switch operation { case .add: "+"; case .subtract: "−"; case .multiply: "×" }
    }
    var expected: Int {
        switch operation { case .add: left + right; case .subtract: left - right; case .multiply: left * right }
    }
    func validated() throws -> Self {
        guard supported, (0...99999).contains(left), (0...99999).contains(right) else {
            throw MissionAgentError.unverified("Ce pilote accepte un calcul simple entre deux entiers de 0 à 99999 : addition, soustraction ou multiplication.")
        }
        return self
    }
    var keyIdentifiers: [String] {
        let digits = ["Zero", "One", "Two", "Three", "Four", "Five", "Six", "Seven", "Eight", "Nine"]
        let op: String
        switch operation { case .add: op = "Add"; case .subtract: op = "Subtract"; case .multiply: op = "Multiply" }
        return String(left).compactMap { $0.wholeNumberValue.map { digits[$0] } }
            + [op] + String(right).compactMap { $0.wholeNumberValue.map { digits[$0] } }
    }
}

@MainActor
enum CalculatorMission {
    static func run(goal: String, runtime: DesktopRuntime, record: (String) -> Void) async throws -> String {
        guard case .available = SystemLanguageModel.default.availability else { throw MissionAgentError.unavailable }
        let session = LanguageModelSession(instructions: """
        Extrais le calcul demandé, sans l'effectuer. supported=true uniquement pour UNE addition,
        soustraction ou multiplication de DEUX entiers positifs ou nuls de 0 à 99999.
        Exemple : « calcule 12 fois 8 » donne left=12, operation=multiply, right=8.
        Ne remplace pas les opérandes par le résultat. Toute autre tâche donne supported=false.
        """)
        let intent = try await session.respond(to: goal, generating: CalculatorIntent.self,
            options: GenerationOptions(temperature: 0)).content.validated()
        try Task.checkCancellation()
        record("Plan local : \(intent.left) \(intent.symbol) \(intent.right).")
        return try await execute(intent, runtime: runtime, record: record)
    }

    static func display(_ scene: DesktopScene) throws -> String {
        let values = scene.controls.filter { $0.role == "AXStaticText" && $0.ancestors.contains("StandardInputView") }
        guard values.count == 1, let value = values.first else {
            throw MissionAgentError.unverified("Le champ de calcul n'est pas identifié sans ambiguïté.")
        }
        return value.value
    }

    static func normalized(_ text: String) -> String {
        text.unicodeScalars.filter { !CharacterSet.whitespacesAndNewlines.contains($0)
            && !CharacterSet.controlCharacters.contains($0) && $0.value != 0x200E && $0.value != 0x200F }
            .map(String.init).joined().replacingOccurrences(of: "−", with: "-")
    }

    static func execute(_ rawIntent: CalculatorIntent, runtime: DesktopRuntime, record: (String) -> Void) async throws -> String {
        let intent = try rawIntent.validated()
        try await runtime.openApplication("com.apple.calculator")
        for _ in 0..<2 {
            let scene = try runtime.observe()
            let reset = scene.controls.contains { $0.identifier == "AllClear" } ? "AllClear" : "Clear"
            try await press(reset, runtime: runtime)
            if normalized(try display(runtime.observe())) == "0" { break }
        }
        guard normalized(try display(runtime.observe())) == "0" else {
            throw MissionAgentError.unverified("La remise à zéro de Calculatrice n'est pas confirmée.")
        }
        record("Remise à zéro confirmée dans Calculatrice.")
        for key in intent.keyIdentifiers {
            try await press(key, runtime: runtime)
            record("Touche \(key) → \(try display(runtime.observe()))")
        }
        let expression = try display(runtime.observe())
        let expectedExpression = "\(intent.left)\(intent.symbol)\(intent.right)"
        guard normalized(expression) == normalized(expectedExpression) else {
            throw MissionAgentError.unverified("Expression attendue : \(expectedExpression). Expression lue : \(expression).")
        }
        try await press("Equals", runtime: runtime)
        let result = try display(runtime.observe())
        guard normalized(result) == String(intent.expected) else {
            throw MissionAgentError.unverified("Résultat attendu : \(intent.expected). Résultat lu : \(result).")
        }
        let evidence = "\(expectedExpression) = \(result), relu dans le champ de Calculatrice."
        record(evidence)
        return evidence
    }

    private static func press(_ identifier: String, runtime: DesktopRuntime) async throws {
        let scene = try runtime.observe()
        let candidates = scene.controls.filter { $0.identifier == identifier && $0.enabled && $0.actions.contains("AXPress") }
        guard candidates.count == 1, let target = candidates.first else { throw DesktopRuntimeError.missingControl }
        let before = try display(scene)
        try await runtime.press(controlID: target.id, in: scene)
        for _ in 0..<30 {
            try await Task.sleep(for: .milliseconds(100))
            let fresh = try runtime.observe()
            let after = try display(fresh)
            if after != before { return }
            if ["Clear", "AllClear", "Zero"].contains(identifier), normalized(after) == "0" { return }
            if identifier == "Clear", fresh.controls.contains(where: { $0.identifier == "AllClear" }) { return }
        }
        throw MissionAgentError.unverified("La touche \(identifier) n'a pas modifié le champ de calcul.")
    }
}
